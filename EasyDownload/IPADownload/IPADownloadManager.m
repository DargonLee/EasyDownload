#import "IPADownloadManager.h"
#import "AFURLSessionManager.h"

#define ILCLog(fmt, ...) NSLog(@"[IPALocalCache] " fmt, ##__VA_ARGS__)

NSString * const IPADownloadManagerDidFinishNotification = @"IPADownloadManagerDidFinish";
NSString * const IPADownloadManagerDidFailNotification = @"IPADownloadManagerDidFail";
NSString * const IPADownloadManagerDidFinishEventsNotification = @"IPADownloadManagerDidFinishEvents";
NSString * const IPADownloadManagerQueueDidChangeNotification = @"IPADownloadManagerQueueDidChange";

@implementation IPADownloadTask
- (instancetype)initWithURLString:(NSString *)urlString fileName:(NSString *)fileName {
    self = [super init];
    if (self) {
        _taskId = [[NSUUID UUID] UUIDString];
        _urlString = urlString;
        _fileName = fileName;
        _status = IPADownloadTaskStatusWaiting;
        _createdDate = [NSDate date];
        _progress = [[NSProgress alloc] init];
    }
    return self;
}
@end

static NSString *IPAStorageDirectoryPath(void) {
#if DEBUG
    static NSString *sandboxDirectory = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        NSString *documentsDirectory = paths.firstObject ?: NSTemporaryDirectory();
        sandboxDirectory = [documentsDirectory stringByAppendingPathComponent:@"IPALocalCache"];
        ILCLog(@"Using sandbox storage directory: %@", sandboxDirectory);
    });
    return sandboxDirectory;
#else
    static NSString * const productionDirectory = @"/var/jb/var/mobile/Documents/IPALocalCache";
    return productionDirectory;
#endif
}

static NSString * const kIPADownloadBackgroundSessionIdentifier = @"com.ipadownload.manager.background";
static NSUInteger const kIPADownloadDefaultMaxConnectionsPerHost = 4;
static NSUInteger const kIPADownloadMaxConcurrentDownloads = 5;  // 最大并发下载数

@interface IPADownloadManager ()
@property (nonatomic, strong) AFURLSessionManager *sessionManager;
@property (nonatomic, strong) NSMutableArray<IPADownloadTask *> *downloadQueue;        // 等待队列
@property (nonatomic, strong) NSMutableArray<IPADownloadTask *> *activeDownloads;    // 正在下载的任务
@property (nonatomic, strong) NSMutableDictionary<NSString *, IPADownloadTask *> *allTasks;  // 所有任务（按taskId索引）
@property (nonatomic, strong) NSLock *queueLock;  // 队列锁
@end

@implementation IPADownloadManager

+ (instancetype)sharedManager {
    static IPADownloadManager *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [[self alloc] initPrivate];
    });
    return sharedInstance;
}

+ (void)downloadFileInBackground:(NSString *)urlString fileName:(NSString *)fileName {
    [[self sharedManager] enqueueDownloadWithURLString:urlString fileName:fileName];
}

#pragma mark - Private

- (instancetype)init {
    @throw [NSException exceptionWithName:NSInternalInconsistencyException
                                   reason:@"Use +[IPADownloadManager sharedManager] instead"
                                 userInfo:nil];
    return nil;
}

- (instancetype)initPrivate {
    self = [super init];
    if (!self) {
        return nil;
    }

    // 初始化队列管理相关属性
    _downloadQueue = [[NSMutableArray alloc] init];
    _activeDownloads = [[NSMutableArray alloc] init];
    _allTasks = [[NSMutableDictionary alloc] init];
    _queueLock = [[NSLock alloc] init];

    NSURLSessionConfiguration *configuration = [self.class backgroundConfiguration];
    configuration.HTTPMaximumConnectionsPerHost = kIPADownloadDefaultMaxConnectionsPerHost;
    configuration.discretionary = NO;
    configuration.allowsCellularAccess = YES;

    _sessionManager = [[AFURLSessionManager alloc] initWithSessionConfiguration:configuration];
    _sessionManager.completionQueue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);

    __weak typeof(self) weakSelf = self;
    [_sessionManager setDidFinishEventsForBackgroundURLSessionBlock:^(NSURLSession *session) {
        // Notify any interested observers (e.g. AppDelegate) that all background events have completed.
        ILCLog(@"Background events finished for session: %@", session.configuration.identifier);
        [[NSNotificationCenter defaultCenter] postNotificationName:IPADownloadManagerDidFinishEventsNotification object:weakSelf];
    }];

    return self;
}

+ (NSURLSessionConfiguration *)backgroundConfiguration {
    NSURLSessionConfiguration *configuration = nil;
    if (!configuration) {
        configuration = [NSURLSessionConfiguration defaultSessionConfiguration];
        configuration.sessionSendsLaunchEvents = YES;
        configuration.allowsExpensiveNetworkAccess = YES;
    }
    return configuration;
}

#pragma mark - Queue Management

- (void)addTaskToQueue:(IPADownloadTask *)task {
    [self.queueLock lock];
    [self.downloadQueue addObject:task];
    [self.allTasks setObject:task forKey:task.taskId];
    [self.queueLock unlock];
    
    ILCLog(@"Added task to queue: %@ (Queue size: %lu)", task.fileName, (unsigned long)self.downloadQueue.count);
    [self notifyQueueChange];
    [self processQueue];
}

- (void)processQueue {
    [self.queueLock lock];
    
    // 移除已完成的任务
    NSMutableArray *tasksToRemove = [[NSMutableArray alloc] init];
    for (IPADownloadTask *task in self.activeDownloads) {
        if (task.status == IPADownloadTaskStatusCompleted || 
            task.status == IPADownloadTaskStatusFailed || 
            task.status == IPADownloadTaskStatusCancelled) {
            [tasksToRemove addObject:task];
        }
    }
    [self.activeDownloads removeObjectsInArray:tasksToRemove];
    
    // 启动新的下载任务（如果队列中有等待的任务且未达到并发限制）
    while (self.activeDownloads.count < kIPADownloadMaxConcurrentDownloads && self.downloadQueue.count > 0) {
        IPADownloadTask *nextTask = [self.downloadQueue firstObject];
        [self.downloadQueue removeObjectAtIndex:0];
        [self.activeDownloads addObject:nextTask];
        
        [self startDownloadTask:nextTask];
    }
    
    [self.queueLock unlock];
}

- (void)startDownloadTask:(IPADownloadTask *)task {
    if (!task.urlString || task.urlString.length == 0) {
        ILCLog(@"Invalid URL for task: %@", task.fileName);
        task.status = IPADownloadTaskStatusFailed;
        task.error = [NSError errorWithDomain:@"IPADownloadManager" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"Invalid URL"}];
        [self notifyTaskCompletion:task];
        return;
    }
    
    NSURL *url = [NSURL URLWithString:task.urlString];
    if (!url) {
        ILCLog(@"Failed to build URL from string: %@", task.urlString);
        task.status = IPADownloadTaskStatusFailed;
        task.error = [NSError errorWithDomain:@"IPADownloadManager" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"Invalid URL format"}];
        [self notifyTaskCompletion:task];
        return;
    }
    
    NSURLRequest *request = [NSURLRequest requestWithURL:url];
    task.status = IPADownloadTaskStatusDownloading;
    task.startDate = [NSDate date];
    
    __weak typeof(self) weakSelf = self;
    NSURLSessionDownloadTask *downloadTask = [self.sessionManager downloadTaskWithRequest:request
                                                                                 progress:^(NSProgress *progress) {
        task.progress = progress;
    } destination:^NSURL * _Nonnull(NSURL * _Nonnull targetPath, NSURLResponse * _Nonnull response) {
        return [weakSelf destinationURLForFileName:task.fileName];
    } completionHandler:^(NSURLResponse * _Nonnull response, NSURL * _Nullable filePath, NSError * _Nullable error) {
        [weakSelf handleDownloadCompletion:task response:response filePath:filePath error:error];
    }];
    
    task.downloadTask = downloadTask;
    [downloadTask resume];
    
    ILCLog(@"Started download task: %@ (%@)", task.fileName, task.urlString);
    [self notifyQueueChange];
}

- (void)handleDownloadCompletion:(IPADownloadTask *)task response:(NSURLResponse *)response filePath:(NSURL *)filePath error:(NSError *)error {
    if (error) {
        ILCLog(@"Download failed for %@ (%@): %@", task.fileName, task.urlString, error);
        task.status = IPADownloadTaskStatusFailed;
        task.error = error;
        [[NSNotificationCenter defaultCenter] postNotificationName:IPADownloadManagerDidFailNotification object:self userInfo:@{
            @"error" : error,
            @"url" : task.urlString,
            @"fileName" : task.fileName,
            @"taskId" : task.taskId
        }];
    } else {
        ILCLog(@"Download completed for %@ (%@) -> %@", task.fileName, task.urlString, filePath.path);
        task.status = IPADownloadTaskStatusCompleted;
        task.completedDate = [NSDate date];
        [[NSNotificationCenter defaultCenter] postNotificationName:IPADownloadManagerDidFinishNotification object:self userInfo:@{
            @"fileURL" : filePath ?: [NSNull null],
            @"url" : task.urlString,
            @"fileName" : task.fileName,
            @"taskId" : task.taskId
        }];
    }
    
    [self notifyTaskCompletion:task];
    [self processQueue]; // 处理队列中的下一个任务
}

- (void)notifyTaskCompletion:(IPADownloadTask *)task {
    [self.queueLock lock];
    [self.activeDownloads removeObject:task];
    [self.queueLock unlock];
    
    [self notifyQueueChange];
}

- (void)notifyQueueChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:IPADownloadManagerQueueDidChangeNotification object:self userInfo:@{
            @"waitingCount" : @(self.downloadQueue.count),
            @"activeCount" : @(self.activeDownloads.count),
            @"totalCount" : @(self.allTasks.count)
        }];
    });
}

#pragma mark - Public Queue Management Methods

- (NSArray<IPADownloadTask *> *)getAllTasks {
    [self.queueLock lock];
    NSArray *tasks = [self.allTasks.allValues copy];
    [self.queueLock unlock];
    return tasks;
}

- (NSArray<IPADownloadTask *> *)getWaitingTasks {
    [self.queueLock lock];
    NSArray *tasks = [self.downloadQueue copy];
    [self.queueLock unlock];
    return tasks;
}

- (NSArray<IPADownloadTask *> *)getActiveTasks {
    [self.queueLock lock];
    NSArray *tasks = [self.activeDownloads copy];
    [self.queueLock unlock];
    return tasks;
}

- (IPADownloadTask *)getTaskById:(NSString *)taskId {
    [self.queueLock lock];
    IPADownloadTask *task = [self.allTasks objectForKey:taskId];
    [self.queueLock unlock];
    return task;
}

- (void)cancelTask:(NSString *)taskId {
    [self.queueLock lock];
    IPADownloadTask *task = [self.allTasks objectForKey:taskId];
    if (task) {
        if (task.status == IPADownloadTaskStatusWaiting) {
            [self.downloadQueue removeObject:task];
        } else if (task.status == IPADownloadTaskStatusDownloading) {
            [task.downloadTask cancel];
            [self.activeDownloads removeObject:task];
        }
        task.status = IPADownloadTaskStatusCancelled;
        [self notifyQueueChange];
    }
    [self.queueLock unlock];
}

- (void)cancelAllTasks {
    [self.queueLock lock];
    
    // 取消所有等待中的任务
    for (IPADownloadTask *task in self.downloadQueue) {
        task.status = IPADownloadTaskStatusCancelled;
    }
    [self.downloadQueue removeAllObjects];
    
    // 取消所有正在下载的任务
    for (IPADownloadTask *task in self.activeDownloads) {
        [task.downloadTask cancel];
        task.status = IPADownloadTaskStatusCancelled;
    }
    [self.activeDownloads removeAllObjects];
    
    [self.queueLock unlock];
    [self notifyQueueChange];
}

#pragma mark - Original Download Method

- (void)enqueueDownloadWithURLString:(NSString *)urlString fileName:(NSString *)fileName {
    if (urlString.length == 0 || fileName.length == 0) {
        ILCLog(@"Ignoring download request due to missing url or filename (url: %@, file: %@)", urlString, fileName);
        return;
    }

    // 创建下载任务并添加到队列
    IPADownloadTask *task = [[IPADownloadTask alloc] initWithURLString:urlString fileName:fileName];
    [self addTaskToQueue:task];
}

- (NSURL *)destinationURLForFileName:(NSString *)fileName {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSURL *directoryURL = [NSURL fileURLWithPath:IPAStorageDirectoryPath() isDirectory:YES];

    if (![fileManager fileExistsAtPath:directoryURL.path]) {
        NSError *createError = nil;
        BOOL created = [fileManager createDirectoryAtURL:directoryURL
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:&createError];
        if (!created) {
            ILCLog(@"Failed to create storage directory at %@: %@", directoryURL.path, createError);
            ILCLog(@"Falling back to temporary directory for %@", fileName);
            return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:fileName]];
        }
        ILCLog(@"Created storage directory at %@", directoryURL.path);
    }

    NSURL *destinationURL = [directoryURL URLByAppendingPathComponent:fileName];

    if ([fileManager fileExistsAtPath:destinationURL.path]) {
        NSError *removeError = nil;
        [fileManager removeItemAtURL:destinationURL error:&removeError];
        if (removeError) {
            ILCLog(@"Failed to remove existing file at %@: %@", destinationURL.path, removeError);
        }
    }

    return destinationURL;
}

@end


#import "IPADownloadManager.h"
#import "AFURLSessionManager.h"

#define ILCLog(fmt, ...) NSLog(@"[IPALocalCache] " fmt, ##__VA_ARGS__)

NSString * const IPADownloadManagerDidFinishNotification = @"IPADownloadManagerDidFinish";
NSString * const IPADownloadManagerDidFailNotification = @"IPADownloadManagerDidFail";
NSString * const IPADownloadManagerDidFinishEventsNotification = @"IPADownloadManagerDidFinishEvents";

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

@interface IPADownloadManager ()
@property (nonatomic, strong) AFURLSessionManager *sessionManager;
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

- (void)enqueueDownloadWithURLString:(NSString *)urlString fileName:(NSString *)fileName {
    if (urlString.length == 0 || fileName.length == 0) {
        ILCLog(@"Ignoring download request due to missing url or filename (url: %@, file: %@)", urlString, fileName);
        return;
    }

    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        ILCLog(@"Failed to build URL from string: %@", urlString);
        return;
    }

    NSURLRequest *request = [NSURLRequest requestWithURL:url];
    __weak typeof(self) weakSelf = self;

    NSURLSessionDownloadTask *downloadTask = [self.sessionManager downloadTaskWithRequest:request
                                                                                 progress:nil
                                                                              destination:^NSURL * _Nonnull(NSURL * _Nonnull targetPath, NSURLResponse * _Nonnull response) {
        return [weakSelf destinationURLForFileName:fileName];
    } completionHandler:^(NSURLResponse * _Nonnull response, NSURL * _Nullable filePath, NSError * _Nullable error) {
        if (error) {
            ILCLog(@"Download failed for %@ (%@): %@", fileName, urlString, error);
            [[NSNotificationCenter defaultCenter] postNotificationName:IPADownloadManagerDidFailNotification object:weakSelf userInfo:@{
                @"error" : error,
                @"url" : urlString,
                @"fileName" : fileName
            }];
        } else {
            ILCLog(@"Download completed for %@ (%@) -> %@", fileName, urlString, filePath.path);
            [[NSNotificationCenter defaultCenter] postNotificationName:IPADownloadManagerDidFinishNotification object:weakSelf userInfo:@{
                @"fileURL" : filePath ?: [NSNull null],
                @"url" : urlString,
                @"fileName" : fileName
            }];
        }
    }];

    ILCLog(@"Enqueued download for %@ (%@)", fileName, urlString);
    [downloadTask resume];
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


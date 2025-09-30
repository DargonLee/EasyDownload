//
//  IPADownloadManager.h
//  TestDownload
//
//  Created by Harlan on 2025/9/24.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const IPADownloadManagerDidFinishNotification;
FOUNDATION_EXPORT NSString * const IPADownloadManagerDidFailNotification;
FOUNDATION_EXPORT NSString * const IPADownloadManagerDidFinishEventsNotification;
FOUNDATION_EXPORT NSString * const IPADownloadManagerQueueDidChangeNotification;

// 下载任务状态枚举
typedef NS_ENUM(NSInteger, IPADownloadTaskStatus) {
    IPADownloadTaskStatusWaiting = 0,    // 等待中
    IPADownloadTaskStatusDownloading,    // 下载中
    IPADownloadTaskStatusCompleted,      // 已完成
    IPADownloadTaskStatusFailed,         // 失败
    IPADownloadTaskStatusCancelled       // 已取消
};

@interface IPADownloadTask : NSObject

@property (nonatomic, strong) NSString *taskId;
@property (nonatomic, strong) NSString *urlString;
@property (nonatomic, strong) NSString *fileName;
@property (nonatomic, assign) IPADownloadTaskStatus status;
@property (nonatomic, strong) NSURLSessionDownloadTask *downloadTask;
@property (nonatomic, strong) NSProgress *progress;
@property (nonatomic, strong) NSDate *createdDate;
@property (nonatomic, strong) NSDate *startDate;
@property (nonatomic, strong) NSDate *completedDate;
@property (nonatomic, strong) NSError *error;

- (instancetype)initWithURLString:(NSString *)urlString fileName:(NSString *)fileName;

@end

@interface IPADownloadManager : NSObject

/// Schedules a background download for the given URL into the app's documents directory.
+ (void)downloadFileInBackground:(NSString *)urlString fileName:(NSString *)fileName;

/// 获取单例实例
+ (instancetype)sharedManager;

/// 获取所有任务
- (NSArray<IPADownloadTask *> *)getAllTasks;

/// 获取等待中的任务
- (NSArray<IPADownloadTask *> *)getWaitingTasks;

/// 获取正在下载的任务
- (NSArray<IPADownloadTask *> *)getActiveTasks;

/// 根据任务ID获取任务
- (IPADownloadTask *)getTaskById:(NSString *)taskId;

/// 取消指定任务
- (void)cancelTask:(NSString *)taskId;

/// 取消所有任务
- (void)cancelAllTasks;

@end

NS_ASSUME_NONNULL_END


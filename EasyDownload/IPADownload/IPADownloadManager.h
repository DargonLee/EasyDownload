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

@interface IPADownloadManager : NSObject

/// Schedules a background download for the given URL into the app's documents directory.
+ (void)downloadFileInBackground:(NSString *)urlString fileName:(NSString *)fileName;

@end

NS_ASSUME_NONNULL_END


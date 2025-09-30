//
//  ViewController.m
//  EasyDownload
//
//  Created by Harlan on 2025/9/30.
//

#import "ViewController.h"
#import "IPADownloadManager.h"

@interface ViewController ()

@property (nonatomic, strong) UIButton *singleDownloadButton;
@property (nonatomic, strong) UIButton *multiDownloadButton;
@property (nonatomic, strong) UIButton *enqueueDownloadButton;
@property (nonatomic, strong) UITextView *logTextView;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *downloadItems;
@property (nonatomic, assign) NSUInteger nextDownloadIndex;

@end

@implementation ViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Download Tester";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    [self configureDownloadItems];
    [self configureUI];
    [self registerNotifications];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Configuration

- (void)configureDownloadItems {
    self.downloadItems = @[
        @{ @"url" : @"https://cdn.pixabay.com/photo/2025/09/22/07/38/cat-9847968_1280.jpg", @"fileName" : @"file1" },
        @{ @"url" : @"https://cdn.pixabay.com/photo/2025/09/26/02/30/kitten-9855903_1280.png", @"fileName" : @"file2" },
        @{ @"url" : @"https://cdn.pixabay.com/photo/2025/09/25/13/36/sunflower-9855168_1280.png", @"fileName" : @"file3" }
    ];
    self.nextDownloadIndex = 0;
}

- (void)configureUI {
    self.singleDownloadButton = [self buildActionButtonWithTitle:@"Single File Download" action:@selector(handleSingleDownload)];
    self.multiDownloadButton = [self buildActionButtonWithTitle:@"Download All Files" action:@selector(handleMultiDownload)];
    self.enqueueDownloadButton = [self buildActionButtonWithTitle:@"Queue Next Download" action:@selector(handleEnqueueNextDownload)];

    UIStackView *buttonStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.singleDownloadButton,
        self.multiDownloadButton,
        self.enqueueDownloadButton
    ]];
    buttonStack.axis = UILayoutConstraintAxisVertical;
    buttonStack.spacing = 12.0;
    buttonStack.distribution = UIStackViewDistributionFillEqually;
    buttonStack.translatesAutoresizingMaskIntoConstraints = NO;

    self.logTextView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.logTextView.translatesAutoresizingMaskIntoConstraints = NO;
    self.logTextView.editable = NO;
    self.logTextView.selectable = NO;
    self.logTextView.alwaysBounceVertical = YES;
    self.logTextView.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.logTextView.layer.borderColor = [UIColor separatorColor].CGColor;
    self.logTextView.layer.borderWidth = 1.0;
    self.logTextView.layer.cornerRadius = 8.0;

    UILabel *hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    hintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    hintLabel.text = @"Replace the URLs in code before running tests.";
    hintLabel.numberOfLines = 0;
    hintLabel.textAlignment = NSTextAlignmentCenter;
    hintLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];

    [self.view addSubview:buttonStack];
    [self.view addSubview:self.logTextView];
    [self.view addSubview:hintLabel];

    UILayoutGuide *guide = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [buttonStack.topAnchor constraintEqualToAnchor:guide.topAnchor constant:24.0],
        [buttonStack.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:20.0],
        [buttonStack.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-20.0],

        [hintLabel.topAnchor constraintEqualToAnchor:buttonStack.bottomAnchor constant:16.0],
        [hintLabel.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:20.0],
        [hintLabel.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-20.0],

        [self.logTextView.topAnchor constraintEqualToAnchor:hintLabel.bottomAnchor constant:20.0],
        [self.logTextView.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:20.0],
        [self.logTextView.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-20.0],
        [self.logTextView.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor constant:-20.0]
    ]];
}

- (UIButton *)buildActionButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.heightAnchor constraintEqualToConstant:48.0].active = YES;
    button.layer.cornerRadius = 10.0;
    button.layer.borderWidth = 1.0;
    button.layer.borderColor = [UIColor systemBlueColor].CGColor;
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)registerNotifications {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(handleDownloadFinished:) name:IPADownloadManagerDidFinishNotification object:nil];
    [center addObserver:self selector:@selector(handleDownloadFailed:) name:IPADownloadManagerDidFailNotification object:nil];
    [center addObserver:self selector:@selector(handleBackgroundEventsFinished:) name:IPADownloadManagerDidFinishEventsNotification object:nil];
}

#pragma mark - Actions

- (void)handleSingleDownload {
    NSDictionary<NSString *, NSString *> *item = self.downloadItems.firstObject;
    if (!item) {
        [self appendLog:@"No download items configured\n"];
        return;
    }
    [self triggerDownloadForItem:item index:0];
    if (self.downloadItems.count > 0) {
        self.nextDownloadIndex = (self.downloadItems.count > 1) ? 1 : 0;
    }
}

- (void)handleMultiDownload {
    [self.downloadItems enumerateObjectsUsingBlock:^(NSDictionary<NSString *,NSString *> * _Nonnull item, NSUInteger idx, BOOL * _Nonnull stop) {
        [self triggerDownloadForItem:item index:idx];
    }];
    if (self.downloadItems.count > 0) {
        self.nextDownloadIndex = 0;
    }
}

- (void)handleEnqueueNextDownload {
    if (self.downloadItems.count == 0) {
        [self appendLog:@"No download items configured\n"];
        return;
    }

    NSUInteger index = self.nextDownloadIndex;
    if (index >= self.downloadItems.count) {
        index = 0;
    }

    NSDictionary<NSString *, NSString *> *item = self.downloadItems[index];
    [self triggerDownloadForItem:item index:index];

    index += 1;
    if (index >= self.downloadItems.count) {
        index = 0;
    }
    self.nextDownloadIndex = index;
}

- (void)triggerDownloadForItem:(NSDictionary<NSString *, NSString *> *)item index:(NSUInteger)index {
    NSString *url = item[@"url"] ?: @"";
    NSString *fileName = item[@"fileName"] ?: [NSString stringWithFormat:@"file_%lu", (unsigned long)index];

    if (url.length == 0) {
        [self appendLog:[NSString stringWithFormat:@"[%@] Missing URL; skipping\n", fileName]];
        return;
    }

    [self appendLog:[NSString stringWithFormat:@"Start downloading %@ (%@)\n", fileName, url]];
    [IPADownloadManager downloadFileInBackground:url fileName:fileName];
}

#pragma mark - Notifications

- (void)handleDownloadFinished:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    NSString *fileName = info[@"fileName"] ?: @"<unknown>";
    id fileURLValue = info[@"fileURL"];
    NSString *path = nil;
    if ([fileURLValue isKindOfClass:[NSURL class]]) {
        path = [(NSURL *)fileURLValue path];
    }
    [self appendLog:[NSString stringWithFormat:@"Finished %@ -> %@\n", fileName, (path ?: @"<no path>")]];
}

- (void)handleDownloadFailed:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    NSString *fileName = info[@"fileName"] ?: @"<unknown>";
    NSError *error = info[@"error"];
    [self appendLog:[NSString stringWithFormat:@"Failed %@ (%@)\n", fileName, error.localizedDescription]];
}

- (void)handleBackgroundEventsFinished:(NSNotification *)notification {
    [self appendLog:@"All background events finished\n"];
}

#pragma mark - Logging

- (void)appendLog:(NSString *)logLine {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *existingText = self.logTextView.text ?: @"";
        self.logTextView.text = [existingText stringByAppendingString:logLine];

        if (self.logTextView.text.length > 0) {
            NSRange bottom = NSMakeRange(self.logTextView.text.length - 1, 1);
            [self.logTextView scrollRangeToVisible:bottom];
        }
    });
}

@end

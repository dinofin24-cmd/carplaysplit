#import "CPSLogProbeViewerController.h"
#import "CPSCommon.h"
#import "CPSLogger.h"
#import "CPSRuntimeInspector.h"

@interface CPSLogProbeViewerController ()
@property (nonatomic, strong) UISegmentedControl *tabControl;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIStackView *actionBar;
@end

@implementation CPSLogProbeViewerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Báo cáo iOS 26 & Log";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    _tabControl = [[UISegmentedControl alloc] initWithItems:@[@"Runtime Probe iOS 26", @"CarPlaySplit.log"]];
    _tabControl.selectedSegmentIndex = 0;
    [_tabControl addTarget:self action:@selector(reloadDisplayedText) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_tabControl];

    _textView = [[UITextView alloc] initWithFrame:CGRectZero];
    _textView.editable = NO;
    _textView.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    _textView.backgroundColor = [UIColor secondarySystemBackgroundColor];
    _textView.layer.cornerRadius = 10.0;
    [self.view addSubview:_textView];

    UIButton *copyBtn = [self makeActionBtn:@"Sao chép" bg:[UIColor systemBlueColor] action:@selector(handleCopyAll)];
    UIButton *shareBtn = [self makeActionBtn:@"Chia sẻ" bg:[UIColor systemGreenColor] action:@selector(handleShare)];
    UIButton *probeBtn = [self makeActionBtn:@"Quét lại" bg:[UIColor systemIndigoColor] action:@selector(handleRescan)];
    UIButton *clearBtn = [self makeActionBtn:@"Xóa Log" bg:[UIColor systemRedColor] action:@selector(handleClearLog)];

    _actionBar = [[UIStackView alloc] initWithArrangedSubviews:@[copyBtn, shareBtn, probeBtn, clearBtn]];
    _actionBar.axis = UILayoutConstraintAxisHorizontal;
    _actionBar.distribution = UIStackViewDistributionFillEqually;
    _actionBar.spacing = 8.0;
    [self.view addSubview:_actionBar];

    if (self.navigationController && self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng"
                                                                                  style:UIBarButtonItemStyleDone
                                                                                 target:self
                                                                                 action:@selector(handleModalClose)];
    }

    [self reloadDisplayedText];
}

- (void)handleModalClose {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (UIButton *)makeActionBtn:(NSString *)title bg:(UIColor *)bg action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    b.backgroundColor = bg;
    b.layer.cornerRadius = 9.0;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;

    CGFloat topY = safe.top + 8.0;
    self.tabControl.frame = CGRectMake(12.0, topY, w - 24.0, 32.0);

    CGFloat barH = 40.0;
    CGFloat barY = h - safe.bottom - barH - 10.0;
    self.actionBar.frame = CGRectMake(12.0, barY, w - 24.0, barH);

    CGFloat tvY = CGRectGetMaxY(self.tabControl.frame) + 8.0;
    self.textView.frame = CGRectMake(12.0, tvY, w - 24.0, MAX(120.0, barY - tvY - 10.0));
}

- (void)reloadDisplayedText {
    if (self.tabControl.selectedSegmentIndex == 0) {
        self.textView.text = [CPSRuntimeInspector readCombinedProbeReports];
    } else {
        self.textView.text = CPSLogReadAll();
    }
}

- (void)handleCopyAll {
    [UIPasteboard generalPasteboard].string = self.textView.text ?: @"";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đã sao chép!"
                                                                message:@"Bạn có thể dán trực tiếp vào chat để hiệu chỉnh hook cho iOS 26.0.1."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)handleShare {
    NSString *txt = self.textView.text ?: @"";
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[txt] applicationActivities:nil];
    if (avc.popoverPresentationController) {
        avc.popoverPresentationController.sourceView = self.actionBar;
    }
    [self presentViewController:avc animated:YES completion:nil];
}

- (void)handleRescan {
    notify_post(kCPSDarwinRuntimeProbe);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf reloadDisplayedText];
    });
}

- (void)handleClearLog {
    CPSLogClear();
    [self reloadDisplayedText];
}

@end

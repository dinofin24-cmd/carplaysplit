#import "CPSCinemaControlBarView.h"

@interface CPSCinemaControlBarView ()
@property (nonatomic, strong) UIButton *returnButton;
@property (nonatomic, strong) UIButton *toggleHudButton;
@property (nonatomic, strong) UIView *hudContainer;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *playPauseBtn;
@property (nonatomic, strong) UIButton *zoomBtn;
@property (nonatomic, assign) BOOL hudVisible;
@property (nonatomic, strong) NSTimer *autoHideTimer;
@end

@implementation CPSCinemaControlBarView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        _hudVisible = NO;

        // Always-reachable "← Trở về" pill (top-left)
        _returnButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_returnButton setTitle:@"← Trở về" forState:UIControlStateNormal];
        [_returnButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _returnButton.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
        _returnButton.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.78];
        _returnButton.layer.cornerRadius = 15.0;
        _returnButton.layer.borderWidth = 1.0;
        _returnButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        [_returnButton addTarget:self action:@selector(handleExit) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_returnButton];

        // Compact toggle pill for playback controls (top-right)
        _toggleHudButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_toggleHudButton setImage:[UIImage systemImageNamed:@"slider.horizontal.3"] forState:UIControlStateNormal];
        _toggleHudButton.tintColor = [UIColor whiteColor];
        _toggleHudButton.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.74];
        _toggleHudButton.layer.cornerRadius = 15.0;
        _toggleHudButton.layer.borderWidth = 1.0;
        _toggleHudButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        [_toggleHudButton addTarget:self action:@selector(handleToggleHud) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_toggleHudButton];

        // Collapsible bottom Cinema HUD
        _hudContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _hudContainer.backgroundColor = [UIColor colorWithRed:0.06 green:0.07 blue:0.10 alpha:0.88];
        _hudContainer.layer.cornerRadius = 16.0;
        _hudContainer.layer.borderWidth = 1.0;
        _hudContainer.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        _hudContainer.hidden = YES;
        [self addSubview:_hudContainer];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
        _titleLabel.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.text = @"Chế độ Cinema Full-Screen";
        [_hudContainer addSubview:_titleLabel];

        UIButton *prevBtn = [self makeHudIcon:@"backward.end.fill" tag:1];
        UIButton *back15 = [self makeHudIcon:@"gobackward.15" tag:2];
        _playPauseBtn = [self makeHudIcon:@"playpause.fill" tag:3];
        UIButton *fwd15 = [self makeHudIcon:@"goforward.15" tag:4];
        UIButton *nextBtn = [self makeHudIcon:@"forward.end.fill" tag:5];

        _zoomBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_zoomBtn setTitle:@"100%" forState:UIControlStateNormal];
        [_zoomBtn setTitleColor:[UIColor systemCyanColor] forState:UIControlStateNormal];
        _zoomBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
        [_zoomBtn addTarget:self action:@selector(handleZoom) forControlEvents:UIControlEventTouchUpInside];

        UIButton *splitBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [splitBtn setTitle:@"2 Màn" forState:UIControlStateNormal];
        [splitBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
        splitBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
        [splitBtn addTarget:self action:@selector(handleSplit) forControlEvents:UIControlEventTouchUpInside];

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[prevBtn, back15, _playPauseBtn, fwd15, nextBtn, _zoomBtn, splitBtn]];
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.distribution = UIStackViewDistributionFillEqually;
        stack.spacing = 4.0;
        stack.tag = 9001;
        [_hudContainer addSubview:stack];
    }
    return self;
}

- (UIButton *)makeHudIcon:(NSString *)symbol tag:(NSInteger)tag {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold];
    [btn setImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] forState:UIControlStateNormal];
    btn.tintColor = [UIColor whiteColor];
    btn.tag = tag;
    [btn addTarget:self action:@selector(handleMediaTap:) forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return (hit == self) ? nil : hit;
}

- (void)layoutForBounds:(CGRect)bounds {
    self.frame = bounds;
    self.returnButton.frame = CGRectMake(12.0, 10.0, 86.0, 30.0);
    self.toggleHudButton.frame = CGRectMake(bounds.size.width - 46.0, 10.0, 34.0, 30.0);

    CGFloat hudW = MIN(bounds.size.width - 24.0, 440.0);
    CGFloat hudH = 68.0;
    self.hudContainer.frame = CGRectMake((bounds.size.width - hudW) / 2.0, bounds.size.height - hudH - 12.0, hudW, hudH);
    self.titleLabel.frame = CGRectMake(10.0, 5.0, hudW - 20.0, 16.0);
    UIView *stack = [self.hudContainer viewWithTag:9001];
    stack.frame = CGRectMake(8.0, 24.0, hudW - 16.0, 38.0);
}

- (void)updatePlayingState:(BOOL)isPlaying title:(NSString *)title zoomMode:(CPSCinemaZoomMode)zoomMode {
    if (title.length) {
        self.titleLabel.text = title;
    }
    NSString *zTxt = (zoomMode == CPSCinemaZoomFill115) ? @"115%" :
                     (zoomMode == CPSCinemaZoomUltra128) ? @"128%" : @"100%";
    [self.zoomBtn setTitle:zTxt forState:UIControlStateNormal];
    NSString *sym = isPlaying ? @"pause.fill" : @"play.fill";
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold];
    [self.playPauseBtn setImage:[UIImage systemImageNamed:sym withConfiguration:cfg] forState:UIControlStateNormal];
}

- (void)resetAutoHideTimer {
    [self.autoHideTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.autoHideTimer = [NSTimer scheduledTimerWithTimeInterval:6.0 repeats:NO block:^(__unused NSTimer *t) {
        weakSelf.hudVisible = NO;
        weakSelf.hudContainer.hidden = YES;
    }];
}

- (void)handleToggleHud {
    self.hudVisible = !self.hudVisible;
    self.hudContainer.hidden = !self.hudVisible;
    if (self.hudVisible) [self resetAutoHideTimer];
    else [self.autoHideTimer invalidate];
}

- (void)handleExit {
    [self.autoHideTimer invalidate];
    if (self.onExitFullscreen) self.onExitFullscreen();
}

- (void)handleSplit {
    [self.autoHideTimer invalidate];
    if (self.onOpenSplit) self.onOpenSplit();
}

- (void)handleZoom {
    [self resetAutoHideTimer];
    if (self.onCycleZoom) self.onCycleZoom();
}

- (void)handleMediaTap:(UIButton *)sender {
    [self resetAutoHideTimer];
    NSString *cmd = nil;
    switch (sender.tag) {
        case 1: cmd = @"prev"; break;
        case 2: cmd = @"skip-15"; break;
        case 3: cmd = @"playpause"; break;
        case 4: cmd = @"skip+15"; break;
        case 5: cmd = @"next"; break;
        default: break;
    }
    if (cmd && self.onMediaCommand) self.onMediaCommand(cmd);
}

@end

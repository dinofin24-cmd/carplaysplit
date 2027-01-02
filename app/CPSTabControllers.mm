#import "CPSTabControllers.h"
#import "CPSAppModals.h"
#import "CPSQCVNSignRenderer.h"

#pragma mark - Tab 1: Màn hình (Split Layout, Display & 4-Position Dock)

@implementation CPSDisplayTabController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Màn hình";
}

- (void)rebuildSections {
    __weak typeof(self) weakSelf = self;
    CPSPreferences *prefs = [CPSPreferences sharedInstance];

    // Section 0: Mẫu Yêu Thích & Màn Hình Chờ 3D
    CPSSettingRow *standbyRow = [CPSSettingRow modalRow:@"Màn hình chờ 3D (Tucson 2025)"
                                                 symbol:@"car.fill"
                                                   tint:CPSOLEDSkyBlue()
                                                 detail:^NSString * {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        return p.standbyGreetingName.length ? p.standbyGreetingName : @"Tucson 2025";
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSStandbySettingsModalController alloc] init]);
    }];

    CPSSettingRow *managePresetsRow = [CPSSettingRow modalRow:@"Quản lý & Tạo Mẫu yêu thích"
                                                       symbol:@"star.fill"
                                                         tint:[UIColor systemYellowColor]
                                                       detail:^NSString * {
        NSUInteger c = [CPSPreferences sharedInstance].favoritePresets.count;
        return [NSString stringWithFormat:@"%lu / %d mẫu", (unsigned long)c, kCPSMaxFavoritePresets];
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSFavoritePresetsListController alloc] init]);
    }];

    CPSSettingRow *autoLaunchPresetRow = [CPSSettingRow modalRow:@"Tự mở khi kết nối CarPlay"
                                                          symbol:@"bolt.car.fill"
                                                            tint:CPSOLEDEmerald()
                                                          detail:^NSString * {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        NSInteger idx = p.autoLaunchPresetIndex;
        if (idx == kCPSAutoLaunchStandbySentinel) {
            return @"Màn chờ 3D";
        }
        if (idx >= 0 && idx < (NSInteger)p.favoritePresets.count) {
            CPSFavoritePreset *fp = p.favoritePresets[(NSUInteger)idx];
            return [NSString stringWithFormat:@"★ %@", fp.name ?: @"Mẫu"];
        }
        return @"Trang chủ";
    } onTap:^{
        CPSDisplayTabController *ss = weakSelf;
        if (!ss) return;
        CPSPreferences *p = [CPSPreferences sharedInstance];
        [p reload];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Tự mở khi kết nối CarPlay"
                                                                    message:@"Chọn giao diện tự động mở ngay khi cắm CarPlay."
                                                             preferredStyle:UIAlertControllerStyleActionSheet];
        ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        NSString *homeTitle = (p.autoLaunchPresetIndex == -1) ? @"✓ Trang chủ ứng dụng" : @"Trang chủ ứng dụng";
        [ac addAction:[UIAlertAction actionWithTitle:homeTitle style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [[CPSPreferences sharedInstance] updateValue:@(-1) forKey:@"autoLaunchPresetIndex"];
            [ss rebuildSections];
            [ss.tableView reloadData];
        }]];
        NSString *standbyTitle = (p.autoLaunchPresetIndex == kCPSAutoLaunchStandbySentinel)
            ? @"✓ Màn hình chờ 3D (Tucson 2025)"
            : @"Màn hình chờ 3D (Tucson 2025)";
        [ac addAction:[UIAlertAction actionWithTitle:standbyTitle style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [[CPSPreferences sharedInstance] updateValue:@(kCPSAutoLaunchStandbySentinel) forKey:@"autoLaunchPresetIndex"];
            [ss rebuildSections];
            [ss.tableView reloadData];
        }]];
        NSArray<CPSFavoritePreset *> *list = p.favoritePresets ?: @[];
        for (NSInteger i = 0; i < (NSInteger)list.count; i++) {
            CPSFavoritePreset *fp = list[(NSUInteger)i];
            NSString *prefix = (p.autoLaunchPresetIndex == i) ? @"✓ " : @"";
            NSString *t = [NSString stringWithFormat:@"%@★ %@ (%@)", prefix, fp.name ?: @"Mẫu", [fp shortStyleTitle]];
            [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [[CPSPreferences sharedInstance] updateValue:@(i) forKey:@"autoLaunchPresetIndex"];
                [ss rebuildSections];
                [ss.tableView reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
        if (ac.popoverPresentationController) {
            ac.popoverPresentationController.sourceView = ss.view;
            ac.popoverPresentationController.sourceRect = CGRectMake(ss.view.bounds.size.width * 0.5, 160.0, 1.0, 1.0);
        }
        [ss presentViewController:ac animated:YES completion:nil];
    }];

    CPSSettingSection *presetSec = [CPSSettingSection sectionWithHeader:@"MÀN HÌNH CHỜ 3D & MẪU YÊU THÍCH"
                                                                 footer:@"Bấm nút Bố cục → Màn chờ trên màn hình xe để bật Màn hình chờ 3D (Tucson 2025 + Thời tiết AQI 5 giờ + Ô Nhạc/App giải trí), hoặc chọn tự động mở ngay khi cắm CarPlay."
                                                                   rows:@[standbyRow, managePresetsRow, autoLaunchPresetRow]];

    // Section 1: Bố cục Chia Đôi CarPlay
    CPSSettingRow *modeRow = [CPSSettingRow segmentRow:@"Chế độ chia mặc định"
                                                titles:@[@"Hybrid (Nhẹ RAM)", @"Dual 2 App"]
                                                   get:^NSInteger {
        return ([CPSPreferences sharedInstance].defaultLayoutMode == CPSLayoutModeDualSplit) ? 1 : 0;
    } set:^(NSInteger idx) {
        CPSLayoutMode m = (idx == 1) ? CPSLayoutModeDualSplit : CPSLayoutModeHybridLeftNative;
        [[CPSPreferences sharedInstance] updateValue:@(m) forKey:@"defaultLayoutMode"];
    }];

    CPSSettingRow *ratioRow = [CPSSettingRow segmentRow:@"Tỷ lệ chia màn hình"
                                                 titles:@[@"40 : 60", @"50 : 50", @"60 : 40", @"70 : 30"]
                                                    get:^NSInteger {
        CGFloat r = [CPSPreferences sharedInstance].defaultSplitRatio;
        if (r < 0.45) return 0;
        if (r < 0.55) return 1;
        if (r < 0.65) return 2;
        return 3;
    } set:^(NSInteger idx) {
        CGFloat vals[] = {0.40, 0.50, 0.60, 0.70};
        if (idx >= 0 && idx < 4) {
            [[CPSPreferences sharedInstance] updateValue:@(vals[idx]) forKey:@"defaultSplitRatio"];
        }
    }];

    CPSSettingRow *scaleRow = [CPSSettingRow sliderRow:@"Tỷ lệ thu phóng mặc định (UI Phone)"
                                                   min:0.50
                                                   max:1.50
                                                  step:0.05
                                          defaultValue:1.00
                                                accent:CPSOLEDEmerald()
                                                   get:^CGFloat {
        return [CPSPreferences sharedInstance].contentScale;
    } onLiveChange:nil onCommit:^(CGFloat val) {
        [[CPSPreferences sharedInstance] updateValue:@(val) forKey:@"contentScale"];
    }];

    CPSSettingRow *perAppScaleRow = [CPSSettingRow modalRow:@"Thu phóng riêng từng app (UI Phone)"
                                                     symbol:@"textformat.size"
                                                       tint:CPSOLEDSkyBlue()
                                                     detail:^NSString * {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        NSUInteger c = p.perAppContentScales.count;
        return (c == 0)
            ? [NSString stringWithFormat:@"Theo mặc định (%ld%%)", (long)llround(p.contentScale * 100.0)]
            : [NSString stringWithFormat:@"%lu app (ưu tiên riêng)", (unsigned long)c];
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSPerAppScaleModalController alloc] init]);
    }];

    CPSSettingRow *defAppsRow = [CPSSettingRow modalRow:@"App mặc định (Trái / Phải)"
                                                 symbol:@"square.split.2x1.fill"
                                                   tint:CPSOLEDEmerald()
                                                 detail:^NSString * {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        return [NSString stringWithFormat:@"%@ • %@",
                CPSFriendlyNameForBundleID(p.defaultLeftBundleID),
                CPSFriendlyNameForBundleID(p.defaultRightBundleID)];
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSDefaultAppsModalController alloc] init]);
    }];

    CPSSettingRow *cinemaRow = [CPSSettingRow switchRow:@"Chế độ 1 màn Cinema Full-Screen"
                                                 symbol:@"arrow.up.left.and.arrow.down.right"
                                                   tint:CPSOLEDEmerald()
                                                    get:^BOOL { return [CPSPreferences sharedInstance].cinemaFullscreenEnabled; }
                                                    set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"cinemaFullscreenEnabled"]; }];

    CPSSettingRow *kbRow = [CPSSettingRow switchRow:@"Bàn phím cảm ứng trên màn xe"
                                             symbol:@"keyboard.fill"
                                               tint:CPSOLEDSkyBlue()
                                                get:^BOOL { return [CPSPreferences sharedInstance].onCarKeyboardEnabled; }
                                                set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"onCarKeyboardEnabled"]; }];

    CPSSettingRow *ytRow = [CPSSettingRow switchRow:@"YouTube giao diện iPad (2 cột)"
                                             symbol:@"play.rectangle.on.rectangle.fill"
                                               tint:[UIColor systemRedColor]
                                                get:^BOOL { return [CPSPreferences sharedInstance].youtubeIPad2ColEnabled; }
                                                set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"youtubeIPad2ColEnabled"]; }];

    CPSSettingRow *carPlayAppsRow = [CPSSettingRow modalRow:@"Quản lý ứng dụng trên CarPlay"
                                                     symbol:@"square.grid.3x2.fill"
                                                       tint:CPSOLEDSkyBlue()
                                                     detail:^NSString * {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        NSUInteger hiddenCnt = p.carPlayHiddenBundleIDs.count;
        BOOL hasOrder = (p.carPlayAppOrderBundleIDs.count > 0);
        if (hiddenCnt > 0 && hasOrder) {
            return [NSString stringWithFormat:@"Ẩn %lu • Đã xếp", (unsigned long)hiddenCnt];
        } else if (hiddenCnt > 0) {
            return [NSString stringWithFormat:@"Đang ẩn %lu app", (unsigned long)hiddenCnt];
        } else if (hasOrder) {
            return @"Đã tùy chỉnh thứ tự";
        }
        return @"Hiện tất cả";
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSCarPlayAppsManagerModalController alloc] init]);
    }];

    CPSSettingSection *splitSec = [CPSSettingSection sectionWithHeader:@"BỐ CỤC & ỨNG DỤNG CARPLAY"
                                                                footer:@"Quản lý ứng dụng cho phép ẩn/hiện và kéo thả sắp xếp thứ tự trang 1, 2, 3 cho cả Màn hình chính lẫn bảng Đổi app trên xe. Kéo vạch giữa để chỉnh tỷ lệ 25–75%, chạm đúp để đổi bên. Chạm ô % để về 100%."
                                                                  rows:@[carPlayAppsRow, modeRow, ratioRow, scaleRow, perAppScaleRow, defAppsRow, cinemaRow, kbRow, ytRow]];

    // Section 2: Thanh Dock 4 Vị Trí
    CPSSettingRow *dockOnRow = [CPSSettingRow switchRow:@"Hiển thị Thanh Dock CarPlaySplit"
                                                 symbol:@"dock.rectangle"
                                                   tint:CPSOLEDEmerald()
                                                    get:^BOOL { return [CPSPreferences sharedInstance].dockEnabled; }
                                                    set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"dockEnabled"]; }];

    CPSSettingRow *dockAutoHideRow = [CPSSettingRow switchRow:@"Tự động ẩn thanh Dock"
                                                       symbol:@"rectangle.expand.vertical"
                                                         tint:CPSOLEDSkyBlue()
                                                          get:^BOOL { return [CPSPreferences sharedInstance].dockAutoHideEnabled; }
                                                          set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"dockAutoHideEnabled"]; }];

    CPSSettingRow *dockPosRow = [CPSSettingRow segmentRow:@"Vị trí thanh Dock (mặc định: Trái)"
                                                   titles:@[@"Trái", @"Phải", @"Trên", @"Dưới"]
                                                      get:^NSInteger { return (NSInteger)[CPSPreferences sharedInstance].dockPosition; }
                                                      set:^(NSInteger idx) { [[CPSPreferences sharedInstance] updateValue:@(idx) forKey:@"dockPosition"]; }];

    CPSSettingRow *dockAppsRow = [CPSSettingRow modalRow:@"Chọn 4 ứng dụng trên thanh Dock"
                                                  symbol:@"square.grid.2x2.fill"
                                                    tint:CPSOLEDSkyBlue()
                                                  detail:^NSString * {
        NSUInteger cnt = [CPSPreferences sharedInstance].dockBundleIDs.count;
        return [NSString stringWithFormat:@"%lu / 4 app", (unsigned long)cnt];
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSDockAppPickerController alloc] init]);
    }];

    CPSSettingSection *dockSec = [CPSSettingSection sectionWithHeader:@"THANH DOCK TÙY BIẾN (24H · ÂM LỊCH · NHIỆT ĐỘ)"
                                                               footer:@"Hiển thị giờ 24h, ngày dương/âm lịch Việt Nam, nhiệt độ iPhone, 4 app ghim và nút Home. Khi bật Tự động ẩn, vuốt từ mép chỗ thanh Dock vào trong để hiện lại — màn hình ứng dụng sẽ tự lấp đầy khi Dock ẩn."
                                                                 rows:@[dockOnRow, dockAutoHideRow, dockPosRow, dockAppsRow]];

    // Section 3: Xem trước nhanh
    CPSSettingRow *simRow = [CPSSettingRow actionRow:@"Bật Giả lập CarPlay (Ngang Toàn Màn Hình)"
                                              symbol:@"car.fill"
                                              accent:CPSOLEDEmerald()
                                               onTap:^{
        notify_post(kCPSDarwinDebugToggle);
    }];

    CPSSettingSection *simSec = [CPSSettingSection sectionWithHeader:@"XEM TRƯỚC TẠI BÀN"
                                                              footer:@"Chỉ nút này mới có quyền mở cửa sổ Giả lập CarPlay dạng iPhone nằm ngang toàn màn hình. Bấm nút ✕ đỏ ở góc trên bên phải để tắt."
                                                                rows:@[simRow]];

    (void)prefs;
    self.sections = @[presetSec, splitSec, dockSec, simSec];
}

@end

#pragma mark - Tab 2: HUD (Glass-Pill Traffic Alert HUD & 16 QCVN Signs)

@interface CPSHUDTabController ()
@property (nonatomic, strong) UIView *previewPill;
@property (nonatomic, strong) UILabel *previewMetaLabel;
@property (nonatomic, assign) CGFloat previewBaseWidth;
@property (nonatomic, assign) CGFloat previewDisplayScale;
@end

@implementation CPSHUDTabController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"HUD";
    [self installHUDPreviewHeader];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self installHUDPreviewHeader];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.previewPill) {
        [self updateHUDPreviewForScale:(self.previewDisplayScale > 0.1 ? self.previewDisplayScale : [CPSPreferences sharedInstance].hudScale)];
    }
}

- (void)installHUDPreviewHeader {
    CPSPreferences *p = [CPSPreferences sharedInstance];
    CGFloat w = self.view.bounds.size.width > 100.0 ? self.view.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 142.0)];
    wrap.backgroundColor = [UIColor clearColor];

    BOOL showNextSpeed = [p isHUDSignEnabled:CPSHUDSignNextSpeed];
    BOOL showCam = [p isHUDSignEnabled:CPSHUDSignEmergencyCamera];
    NSInteger signSlots = (showNextSpeed ? 1 : 0) + (showCam ? 1 : 0);

    // Compact native-proportioned HUD preview pill that scales smoothly 50%..200%
    CGFloat pillH = 48.0;
    CGFloat pillW = (signSlots == 2) ? 204.0 : ((signSlots == 1) ? 154.0 : 102.0);
    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, pillW, pillH)];
    pill.backgroundColor = [UIColor colorWithRed:0.06 green:0.10 blue:0.16 alpha:0.94];
    pill.layer.cornerRadius = pillH * 0.5;
    pill.layer.borderWidth = 1.4;
    pill.layer.borderColor = [UIColor colorWithRed:0.36 green:0.66 blue:1.0 alpha:0.78].CGColor;
    [wrap addSubview:pill];

    UIImageView *curSign = [[UIImageView alloc] initWithFrame:CGRectMake(6.0, 5.0, 38.0, 38.0)];
    curSign.image = CPSRenderCurrentSpeedLimitSign(60, 38.0);
    [pill addSubview:curSign];

    UILabel *spd = [[UILabel alloc] initWithFrame:CGRectMake(46.0, 0, 44.0, pillH)];
    spd.text = @"54";
    spd.textAlignment = NSTextAlignmentCenter;
    spd.font = [UIFont monospacedDigitSystemFontOfSize:25.0 weight:UIFontWeightHeavy];
    spd.textColor = [UIColor colorWithRed:0.94 green:1.0 blue:0.96 alpha:1.0];
    [pill addSubview:spd];

    if (signSlots > 0) {
        UIView *div = [[UIView alloc] initWithFrame:CGRectMake(94.0, 9.0, 1.0, pillH - 18.0)];
        div.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.22];
        [pill addSubview:div];
    }

    // Mini upcoming slots respecting current 16-sign mask
    CGFloat sx = 102.0;
    if (showNextSpeed) {
        UIImageView *s1 = [[UIImageView alloc] initWithFrame:CGRectMake(sx + 9.0, 4.0, 24.0, 24.0)];
        s1.image = CPSRenderQCVNSignImage(CPSHUDSignNextSpeed, 24.0, 80, YES, NO);
        [pill addSubview:s1];
        UILabel *d1 = [[UILabel alloc] initWithFrame:CGRectMake(sx, 31.0, 42.0, 13.0)];
        d1.text = @"200m";
        d1.textAlignment = NSTextAlignmentCenter;
        d1.font = [UIFont monospacedDigitSystemFontOfSize:8.5 weight:UIFontWeightHeavy];
        d1.textColor = [UIColor whiteColor];
        d1.backgroundColor = [UIColor colorWithRed:0.09 green:0.15 blue:0.22 alpha:0.92];
        d1.layer.cornerRadius = 6.5;
        d1.layer.borderWidth = 0.8;
        d1.layer.borderColor = [UIColor colorWithRed:0.62 green:0.78 blue:0.95 alpha:0.55].CGColor;
        d1.clipsToBounds = YES;
        [pill addSubview:d1];
        sx += 48.0;
    }
    if (showCam) {
        UIImageView *s2 = [[UIImageView alloc] initWithFrame:CGRectMake(sx + 9.0, 4.0, 24.0, 24.0)];
        s2.image = CPSRenderQCVNSignImage(CPSHUDSignEmergencyCamera, 24.0, 0, YES, NO);
        [pill addSubview:s2];
        UILabel *d2 = [[UILabel alloc] initWithFrame:CGRectMake(sx, 31.0, 42.0, 13.0)];
        d2.text = @"350m";
        d2.textAlignment = NSTextAlignmentCenter;
        d2.font = [UIFont monospacedDigitSystemFontOfSize:8.5 weight:UIFontWeightHeavy];
        d2.textColor = [UIColor whiteColor];
        d2.backgroundColor = [UIColor colorWithRed:0.91 green:0.28 blue:0.14 alpha:0.96];
        d2.layer.cornerRadius = 6.5;
        d2.clipsToBounds = YES;
        [pill addSubview:d2];
    }

    // Status caption underneath preview pill
    UILabel *meta = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 96.0, w - 32.0, 38.0)];
    meta.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    meta.textAlignment = NSTextAlignmentCenter;
    meta.numberOfLines = 2;
    meta.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    meta.textColor = CPSOLEDTextMuted();
    [wrap addSubview:meta];

    self.previewPill = pill;
    self.previewMetaLabel = meta;
    self.previewBaseWidth = pillW;
    self.tableView.tableHeaderView = wrap;

    [self updateHUDPreviewForScale:p.hudScale];
}

- (void)updateHUDPreviewForScale:(CGFloat)scale {
    CGFloat s = MIN(MAX(scale, 0.50), 2.00);
    self.previewDisplayScale = s;
    CPSPreferences *p = [CPSPreferences sharedInstance];

    if (self.previewPill) {
        CGFloat w = self.tableView.tableHeaderView.bounds.size.width;
        if (w < 100.0) w = self.view.bounds.size.width > 100.0 ? self.view.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
        CGFloat maxScaleW = (w - 24.0) / MAX(80.0, self.previewBaseWidth);
        CGFloat maxScaleH = 82.0 / 48.0;
        CGFloat visualScale = MIN(s * 0.82, MIN(maxScaleW, maxScaleH));
        self.previewPill.transform = CGAffineTransformIdentity;
        self.previewPill.center = CGPointMake(w * 0.5, 49.0);
        self.previewPill.transform = CGAffineTransformMakeScale(visualScale, visualScale);
    }

    if (self.previewMetaLabel) {
        self.previewMetaLabel.text = [NSString stringWithFormat:@"Nguồn: %@  •  Cỡ: %ld%%  •  %lu/16 biển  •  R411: %@\nKéo thả để di chuyển • Luôn hiển thị đầy đủ • Ấn giữ đổi nguồn",
                                      CPSHUDSourceDisplayName(p.hudSource),
                                      (long)llround(s * 100.0),
                                      (unsigned long)CPSHUDSignEnabledCount(p.hudEnabledSignMask),
                                      p.hudLaneGuidanceEnabled ? @"Bật" : @"Tắt"];
    }
}

- (void)handleInternalPrefsUpdate {
    [super handleInternalPrefsUpdate];
    [self installHUDPreviewHeader];
}

- (void)rebuildSections {
    __weak typeof(self) weakSelf = self;

    // Section 1: Nguồn, Kích thước & Bật/Tắt HUD
    CPSSettingRow *hudOnRow = [CPSSettingRow switchRow:@"Bật HUD cảnh báo giao thông"
                                                symbol:@"speedometer"
                                                  tint:CPSOLEDSkyBlue()
                                                   get:^BOOL { return [CPSPreferences sharedInstance].hudEnabled; }
                                                   set:^(BOOL v) {
        [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"hudEnabled"];
        [weakSelf installHUDPreviewHeader];
    }];

    CPSSettingRow *srcRow = [CPSSettingRow segmentRow:@"Nguồn dữ liệu cảnh báo"
                                               titles:@[@"Tự động", @"Vietmap", @"GOFA", @"Waze"]
                                                  get:^NSInteger { return (NSInteger)[CPSPreferences sharedInstance].hudSource; }
                                                  set:^(NSInteger idx) {
        [[CPSPreferences sharedInstance] updateValue:@(idx) forKey:@"hudSource"];
        [weakSelf installHUDPreviewHeader];
    }];

    CPSSettingRow *hudScaleRow = [CPSSettingRow sliderRow:@"Kích thước viên thuốc HUD"
                                                      min:0.50
                                                      max:2.00
                                                     step:0.05
                                             defaultValue:1.00
                                                   accent:CPSOLEDSkyBlue()
                                                      get:^CGFloat {
        return [CPSPreferences sharedInstance].hudScale;
    } onLiveChange:^(CGFloat val) {
        [weakSelf updateHUDPreviewForScale:val];
    } onCommit:^(CGFloat val) {
        [[CPSPreferences sharedInstance] updateValue:@(val) forKey:@"hudScale"];
        [weakSelf updateHUDPreviewForScale:val];
    }];

    CPSSettingRow *hudDistOffsetRow = [CPSSettingRow sliderRow:@"Bù trễ khoảng cách biển báo"
                                                           min:-50.0
                                                           max:50.0
                                                          step:5.0
                                                  defaultValue:-20.0
                                                        accent:[UIColor systemOrangeColor]
                                                           get:^CGFloat {
        return (CGFloat)[CPSPreferences sharedInstance].hudDistanceOffsetMeters;
    } onLiveChange:nil onCommit:^(CGFloat val) {
        NSInteger m = (NSInteger)llround(val);
        [[CPSPreferences sharedInstance] updateValue:@(m) forKey:@"hudDistanceOffsetMeters"];
    }];
    hudDistOffsetRow.sliderFormatter = ^NSString *(CGFloat val) {
        NSInteger m = (NSInteger)llround(val);
        if (m > 0) return [NSString stringWithFormat:@"+%ldm", (long)m];
        return [NSString stringWithFormat:@"%ldm", (long)m];
    };

    CPSSettingRow *dbgRow = [CPSSettingRow switchRow:@"Ghi log chẩn đoán nguồn HUD"
                                              symbol:@"waveform.path.ecg"
                                                tint:[UIColor systemOrangeColor]
                                                 get:^BOOL { return [CPSPreferences sharedInstance].hudDebugLogEnabled; }
                                                 set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"hudDebugLogEnabled"]; }];

    CPSSettingSection *srcSec = [CPSSettingSection sectionWithHeader:@"NGUỒN DỮ LIỆU & KÍCH THƯỚC HUD"
                                                              footer:@"Kéo để chỉnh cỡ viên thuốc HUD (50%–200%) và bù trễ GPS khoảng cách biển báo (mặc định -20m cho VietMap Live; chạm ô giá trị để về mặc định)."
                                                                rows:@[hudOnRow, srcRow, hudScaleRow, hudDistOffsetRow, dbgRow]];

    // Section 2: Biển báo & Tùy chỉnh hiển thị (Modals)
    CPSSettingRow *signsRow = [CPSSettingRow modalRow:@"Chọn 16 loại biển cảnh báo"
                                               symbol:@"exclamationmark.triangle.fill"
                                                 tint:[UIColor systemYellowColor]
                                               detail:^NSString * {
        NSUInteger c = CPSHUDSignEnabledCount([CPSPreferences sharedInstance].hudEnabledSignMask);
        return [NSString stringWithFormat:@"%lu/16 bật", (unsigned long)c];
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSHUDSignsController alloc] init]);
    }];

    CPSSettingRow *dispRow = [CPSSettingRow modalRow:@"Tùy chỉnh hiển thị & vị trí HUD"
                                              symbol:@"slider.horizontal.3"
                                                tint:CPSOLEDSkyBlue()
                                              detail:^NSString * {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        return p.hudLaneGuidanceEnabled ? @"R411 Bật" : @"R411 Tắt";
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSHUDDisplayModalController alloc] init]);
    }];

    CPSSettingSection *custSec = [CPSSettingSection sectionWithHeader:@"BIỂN BÁO QCVN & TÙY CHỈNH"
                                                               footer:@"Tắt biển nào sẽ ẩn ngay biểu tượng đó trên HUD mà không ảnh hưởng dữ liệu hay âm báo của ứng dụng dẫn đường."
                                                                 rows:@[signsRow, dispRow]];

    // Section 3: Mô phỏng trực tiếp
    CPSSettingRow *demoRow = [CPSSettingRow actionRow:@"Thử mô phỏng cảnh báo HUD ngay (11 giây)"
                                               symbol:@"play.circle.fill"
                                               accent:CPSOLEDSkyBlue()
                                                onTap:^{
        notify_post(kCPSDarwinHUDTestDemo);
        CPSShowOLEDToast(weakSelf, @"Mô phỏng HUD giao thông",
                         @"Đã gửi lệnh chạy thử HUD 11 giây. Lưu ý: chỉ hiển thị khi xe đang cắm CarPlay hoặc bạn đã bấm bật 'Giả lập CarPlay' ở tab Màn hình.");
    }];

    CPSSettingSection *demoSec = [CPSSettingSection sectionWithHeader:@"KIỂM THỬ TRỰC TIẾP"
                                                               footer:@"Chạy luân phiên các biển tốc độ, camera phạt nguội, cấm vượt, đường sắt... trên màn CarPlay hoặc cửa sổ Giả lập đang mở (không tự bật Giả lập)."
                                                                 rows:@[demoRow]];

    self.sections = @[srcSec, custSec, demoSec];
}

@end

#pragma mark - Tab 3: Chung (Master Toggle, OLED/RAM Optimizer, Audio & Diagnostics)

@implementation CPSGeneralTabController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chung";
    [self installBrandHeaderCard];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self installBrandHeaderCard];
}

- (void)installBrandHeaderCard {
    CPSPreferences *p = [CPSPreferences sharedInstance];
    CGFloat w = self.view.bounds.size.width > 100.0 ? self.view.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 108.0)];
    wrap.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 8.0, w - 32.0, 90.0)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = CPSOLEDCardBg();
    card.layer.cornerRadius = 18.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [CPSOLEDEmerald() colorWithAlphaComponent:0.35].CGColor;
    [wrap addSubview:card];

    UIImage *icon = [UIImage imageNamed:@"HeaderIcon@3x.png"]
                 ?: [UIImage imageNamed:@"AppIcon60x60@3x.png"]
                 ?: [UIImage imageNamed:@"icon@3x.png"];
    UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(14.0, 15.0, 60.0, 60.0)];
    iv.image = icon;
    iv.layer.cornerRadius = 14.0;
    iv.clipsToBounds = YES;
    [card addSubview:iv];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(86.0, 15.0, card.bounds.size.width - 168.0, 24.0)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = [NSString stringWithFormat:@"CarPlaySplit v%@", kCPSVersionString];
    title.textColor = CPSOLEDTextPrimary();
    title.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightHeavy];
    [card addSubview:title];

    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(card.bounds.size.width - 78.0, 16.0, 64.0, 22.0)];
    badge.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    badge.text = p.enabled ? @"Đang bật" : @"Đang tắt";
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    badge.textColor = p.enabled ? [UIColor blackColor] : [UIColor whiteColor];
    badge.backgroundColor = p.enabled ? CPSOLEDEmerald() : CPSOLEDDangerRed();
    badge.layer.cornerRadius = 11.0;
    badge.clipsToBounds = YES;
    [card addSubview:badge];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(86.0, 42.0, card.bounds.size.width - 100.0, 36.0)];
    sub.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sub.text = @"iPhone 11 / 11 Pro Max • iOS 26.0.1\nDopamine 3.0 Rootless • Nền tối OLED";
    sub.textColor = CPSOLEDTextMuted();
    sub.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    sub.numberOfLines = 2;
    [card addSubview:sub];

    self.tableView.tableHeaderView = wrap;
}

- (void)handleInternalPrefsUpdate {
    [super handleInternalPrefsUpdate];
    [self installBrandHeaderCard];
}

- (void)rebuildSections {
    __weak typeof(self) weakSelf = self;

    // Section 1: Master Control
    CPSSettingRow *enRow = [CPSSettingRow switchRow:@"Kích hoạt CarPlaySplit"
                                             symbol:@"power.circle.fill"
                                               tint:CPSOLEDEmerald()
                                                get:^BOOL { return [CPSPreferences sharedInstance].enabled; }
                                                set:^(BOOL v) {
        [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"enabled"];
        [weakSelf installBrandHeaderCard];
    }];

    CPSSettingSection *masterSec = [CPSSettingSection sectionWithHeader:@"ĐIỀU KHIỂN CHÍNH"
                                                                 footer:nil
                                                                   rows:@[enRow]];

    // Section 2: Power, Thermal & OLED 11 Pro Max
    CPSSettingRow *gpuRow = [CPSSettingRow switchRow:@"Tối ưu GPU @3x & Giới hạn 24/30 FPS"
                                              symbol:@"cpu.fill"
                                                tint:CPSOLEDEmerald()
                                                 get:^BOOL { return [CPSPreferences sharedInstance].gpu3xThermalCapEnabled; }
                                                 set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"gpu3xThermalCapEnabled"]; }];

    CPSSettingRow *freezeRow = [CPSSettingRow switchRow:@"Đóng băng Bản đồ chạy ẩn (trừ nguồn HUD)"
                                                 symbol:@"snowflake"
                                                   tint:CPSOLEDSkyBlue()
                                                    get:^BOOL { return [CPSPreferences sharedInstance].deepMapFreezeEnabled; }
                                                    set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"deepMapFreezeEnabled"]; }];

    CPSSettingRow *oledRow = [CPSSettingRow switchRow:@"Khóa màn OLED đen 0 mW vẫn chạy GPU mượt"
                                               symbol:@"moon.stars.fill"
                                                 tint:[UIColor systemIndigoColor]
                                                  get:^BOOL { return [CPSPreferences sharedInstance].oledPostLockGPUUnblank; }
                                                  set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"oledPostLockGPUUnblank"]; }];

    CPSSettingRow *dimRow = [CPSSettingRow switchRow:@"Tự giảm độ sáng iPhone sau 15s khi lái"
                                              symbol:@"sun.min.fill"
                                                tint:[UIColor systemYellowColor]
                                                 get:^BOOL { return [CPSPreferences sharedInstance].autoDimPhoneOnCarPlay; }
                                                 set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"autoDimPhoneOnCarPlay"]; }];

    CPSSettingRow *killRow = [CPSSettingRow actionRow:@"Tắt hẳn Bản đồ chạy ngầm ngay"
                                               symbol:@"flame.fill"
                                               accent:[UIColor systemOrangeColor]
                                                onTap:^{
        notify_post(kCPSDarwinKillMaps);
        CPSShowOLEDToast(weakSelf, @"Zero Idle Drain", @"Đã gửi lệnh tắt các app bản đồ chạy ngầm (giữ nguyên app đang làm nguồn HUD).");
    }];

    CPSSettingSection *powerSec = [CPSSettingSection sectionWithHeader:@"TỐI ƯU PIN, NHIỆT & MÀN OLED (11 PRO MAX)"
                                                                footer:@"Khóa trần độ phân giải logic ≤ 680pt & 24/30 FPS giảm ~48% VRAM Metal trên màn hình @3x. Giữ đèn nền OLED tắt đen chống lưu ảnh (burn-in)."
                                                                  rows:@[gpuRow, freezeRow, oledRow, dimRow, killRow]];

    // Section 3: Audio & Wireless
    CPSSettingRow *audioRow = [CPSSettingRow switchRow:@"Trộn âm thanh giữ nút vô-lăng (Bản đồ + Nhạc)"
                                                symbol:@"speaker.wave.2.fill"
                                                  tint:CPSOLEDEmerald()
                                                   get:^BOOL { return [CPSPreferences sharedInstance].smartAudioMixEnabled; }
                                                   set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"smartAudioMixEnabled"]; }];

    CPSSettingRow *wireRow = [CPSSettingRow switchRow:@"Fix CarPlay không dây & Tự phát sau Cam lùi"
                                               symbol:@"wifi"
                                                 tint:CPSOLEDSkyBlue()
                                                  get:^BOOL { return [CPSPreferences sharedInstance].wirelessAndCameraFixEnabled; }
                                                  set:^(BOOL v) { [[CPSPreferences sharedInstance] updateValue:@(v) forKey:@"wirelessAndCameraFixEnabled"]; }];

    CPSSettingSection *audioSec = [CPSSettingSection sectionWithHeader:@"ÂM THANH VÔ-LĂNG & CARPLAY KHÔNG DÂY"
                                                                footer:@"Chỉ gắn MixWithOthers cho App Bản đồ (không ép dìm âm lượng nhạc), giữ nguyên âm lượng gốc 100% và các phím Next/Prev/Play trên vô-lăng."
                                                                  rows:@[audioRow, wireRow]];

    // Section 4: Excluded DRM & Diagnostics
    CPSSettingRow *drmRow = [CPSSettingRow modalRow:@"Ứng dụng loại trừ (DRM)"
                                             symbol:@"hand.raised.fill"
                                               tint:CPSOLEDDangerRed()
                                             detail:^NSString * {
        NSUInteger c = [CPSPreferences sharedInstance].excludedBundleIDs.count;
        return [NSString stringWithFormat:@"%lu app", (unsigned long)c];
    } onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSExcludedAppsModalController alloc] init]);
    }];

    CPSSettingRow *logRow = [CPSSettingRow modalRow:@"Xem & Sao chép Báo cáo iOS 26 / Log"
                                             symbol:@"doc.text.magnifyingglass"
                                               tint:CPSOLEDSkyBlue()
                                             detail:^NSString * { return @"1 chạm"; }
                                              onTap:^{
        CPSPresentOLEDModal(weakSelf, [[CPSLogProbeViewerController alloc] init]);
    }];

    CPSSettingRow *probeRow = [CPSSettingRow actionRow:@"Quét Runtime iOS 26.0.1 ngay"
                                                symbol:@"antenna.radiowaves.left.and.right"
                                                accent:CPSOLEDSkyBlue()
                                                 onTap:^{
        notify_post(kCPSDarwinRuntimeProbe);
        CPSShowOLEDToast(weakSelf, @"Đang quét Runtime iOS 26",
                         @"Đã gửi lệnh quét SpringBoard & CarPlayApp. Chờ 2 giây rồi mở mục 'Xem & Sao chép Báo cáo' để Copy.");
    }];

    CPSSettingRow *respringRow = [CPSSettingRow actionRow:@"Áp dụng & Respring (sbreload)"
                                                   symbol:@"arrow.clockwise.circle.fill"
                                                   accent:CPSOLEDDangerRed()
                                                    onTap:^{
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Respring thiết bị?"
                                                                    message:@"SpringBoard sẽ khởi động lại nhanh trong vài giây để áp dụng thay đổi."
                                                             preferredStyle:UIAlertControllerStyleAlert];
        ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Respring" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
            CPSPerformDeviceRespring();
        }]];
        [weakSelf presentViewController:ac animated:YES completion:nil];
    }];

    CPSSettingSection *diagSec = [CPSSettingSection sectionWithHeader:@"LOẠI TRỪ & CHẨN ĐOÁN IOS 26 (KHÔNG CẦN PC)"
                                                               footer:@"Tất cả thay đổi đều tự động đồng bộ tức thời; chỉ cần Respring khi nâng cấp phiên bản tweak mới."
                                                                 rows:@[drmRow, logRow, probeRow, respringRow]];

    self.sections = @[masterSec, powerSec, audioSec, diagSec];
}

@end

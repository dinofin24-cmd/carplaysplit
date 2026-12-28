#import "CPSAppModals.h"
#import "CPSAppTheme.h"
#import "CPSPreferences.h"
#import "CPSQCVNSignRenderer.h"
#import "CPSLogger.h"
#import "CPSRuntimeInspector.h"

static void CPSPostInternalPrefsChanged(void) {
    [[NSNotificationCenter defaultCenter] postNotificationName:kCPSAppPrefsDidUpdateNotification object:nil];
}

static void CPSStyleOLEDTable(UITableViewController *vc) {
    vc.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    vc.view.backgroundColor = CPSOLEDBlack();
    vc.tableView.backgroundColor = CPSOLEDBlack();
    vc.tableView.separatorColor = CPSOLEDSeparator();
}

#pragma mark - 1. Modal: Chọn 4 App Thanh Dock

@interface CPSDockAppPickerController ()
@property (nonatomic, strong) NSArray<CPSAppCatalogEntry *> *allApps;
@property (nonatomic, strong) NSMutableArray<NSString *> *selectedBundleIDs;
@property (nonatomic, strong) UILabel *headerStatusLabel;
@end

@implementation CPSDockAppPickerController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = @"Chọn 4 App Thanh Dock";
    self.tableView.rowHeight = 54.0;

    [[CPSPreferences sharedInstance] reload];
    self.selectedBundleIDs = [NSMutableArray arrayWithArray:[CPSPreferences sharedInstance].dockBundleIDs ?: @[]];
    if (self.selectedBundleIDs.count > 4) {
        [self.selectedBundleIDs removeObjectsInRange:NSMakeRange(4, self.selectedBundleIDs.count - 4)];
    }

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(dismissSelf)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Mặc định"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(resetDefaults)];
    [self setupHeaderStatus];
    [self reloadCatalog];
}

- (void)setupHeaderStatus {
    UIView *hdr = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 52.0)];
    _headerStatusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20.0, 8.0, self.view.bounds.size.width - 40.0, 36.0)];
    _headerStatusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _headerStatusLabel.numberOfLines = 2;
    _headerStatusLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    _headerStatusLabel.textColor = CPSOLEDTextMuted();
    [hdr addSubview:_headerStatusLabel];
    self.tableView.tableHeaderView = hdr;
}

- (void)updateHeaderStatusText {
    self.headerStatusLabel.text = [NSString stringWithFormat:
        @"Đã chọn %lu / 4 ứng dụng (hiển thị theo thứ tự #1 → #4 trên thanh Dock).",
        (unsigned long)self.selectedBundleIDs.count];
}

- (void)reloadCatalog {
    NSArray<CPSAppCatalogEntry *> *raw = CPSFetchInstalledAppCatalog();
    NSMutableSet<NSString *> *installed = [NSMutableSet set];
    for (CPSAppCatalogEntry *e in raw) [installed addObject:e.bundleID];

    NSMutableArray<NSString *> *valid = [NSMutableArray array];
    for (NSString *bid in self.selectedBundleIDs) {
        if ([installed containsObject:bid] && ![valid containsObject:bid]) [valid addObject:bid];
    }
    self.selectedBundleIDs = valid;

    self.allApps = [raw sortedArrayUsingComparator:^NSComparisonResult(CPSAppCatalogEntry *a, CPSAppCatalogEntry *b) {
        NSUInteger ia = [self.selectedBundleIDs indexOfObject:a.bundleID];
        NSUInteger ib = [self.selectedBundleIDs indexOfObject:b.bundleID];
        if (ia != ib) {
            if (ia == NSNotFound) return NSOrderedDescending;
            if (ib == NSNotFound) return NSOrderedAscending;
            return (ia < ib) ? NSOrderedAscending : NSOrderedDescending;
        }
        return NSOrderedSame;
    }];
    [self updateHeaderStatusText];
    [self.tableView reloadData];
}

- (void)resetDefaults {
    self.selectedBundleIDs = [NSMutableArray arrayWithArray:@[
        @"vn.vietmap.live", @"com.google.ios.youtube", @"com.google.Maps", @"com.waze.iphone"
    ]];
    [[CPSPreferences sharedInstance] updateValue:[self.selectedBundleIDs copy] forKey:@"dockBundleIDs"];
    CPSPostInternalPrefsChanged();
    [self reloadCatalog];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.allApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DockAppCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DockAppCell"];
        cell.backgroundColor = CPSOLEDCardBg();
    }
    CPSAppCatalogEntry *entry = self.allApps[(NSUInteger)indexPath.row];
    NSUInteger idx = [self.selectedBundleIDs indexOfObject:entry.bundleID];

    cell.textLabel.text = entry.displayName;
    cell.textLabel.textColor = CPSOLEDTextPrimary();
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:(idx != NSNotFound ? UIFontWeightBold : UIFontWeightRegular)];
    cell.detailTextLabel.text = entry.bundleID;
    cell.detailTextLabel.textColor = CPSOLEDTextMuted();
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0];

    if (entry.iconImage) {
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(32.0, 32.0)];
        cell.imageView.image = [r imageWithActions:^(__unused UIGraphicsImageRendererContext *rc) {
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 32.0, 32.0) cornerRadius:7.5] addClip];
            [entry.iconImage drawInRect:CGRectMake(0, 0, 32.0, 32.0)];
        }];
    } else {
        cell.imageView.image = nil;
    }

    if (idx != NSNotFound) {
        UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 32.0, 22.0)];
        badge.text = [NSString stringWithFormat:@"#%lu", (unsigned long)(idx + 1)];
        badge.textAlignment = NSTextAlignmentCenter;
        badge.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightHeavy];
        badge.textColor = [UIColor blackColor];
        badge.backgroundColor = CPSOLEDEmerald();
        badge.layer.cornerRadius = 11.0;
        badge.clipsToBounds = YES;
        cell.accessoryView = badge;
    } else {
        cell.accessoryView = nil;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    CPSAppCatalogEntry *entry = self.allApps[(NSUInteger)indexPath.row];
    NSUInteger idx = [self.selectedBundleIDs indexOfObject:entry.bundleID];
    if (idx != NSNotFound) {
        [self.selectedBundleIDs removeObjectAtIndex:idx];
    } else {
        if (self.selectedBundleIDs.count >= 4) {
            CPSShowOLEDToast(self, @"Đã đủ 4 ứng dụng", @"Bỏ chọn 1 ứng dụng đang ghim trước khi thêm ứng dụng mới.");
            return;
        }
        [self.selectedBundleIDs addObject:entry.bundleID];
    }
    [[CPSPreferences sharedInstance] updateValue:[self.selectedBundleIDs copy] forKey:@"dockBundleIDs"];
    CPSPostInternalPrefsChanged();
    [self updateHeaderStatusText];
    [self.tableView reloadData];
}

@end

#pragma mark - 2. Modal: Chọn App Mặc Định (Ô Trái / Ô Phải)

@interface CPSDefaultAppsModalController ()
@property (nonatomic, strong) UISegmentedControl *paneSeg;
@property (nonatomic, strong) NSArray<CPSAppCatalogEntry *> *allApps;
@property (nonatomic, copy) NSString *leftBid;
@property (nonatomic, copy) NSString *rightBid;
@end

@implementation CPSDefaultAppsModalController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = @"App Mặc Định Trái / Phải";
    self.tableView.rowHeight = 54.0;

    [[CPSPreferences sharedInstance] reload];
    self.leftBid = [CPSPreferences sharedInstance].defaultLeftBundleID ?: @"com.google.ios.youtube";
    self.rightBid = [CPSPreferences sharedInstance].defaultRightBundleID ?: @"com.google.Maps";

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(dismissSelf)];

    UIView *hdr = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 56.0)];
    _paneSeg = [[UISegmentedControl alloc] initWithItems:@[@"Chọn Ô Trái", @"Chọn Ô Phải"]];
    _paneSeg.selectedSegmentIndex = 0;
    _paneSeg.frame = CGRectMake(16.0, 10.0, self.view.bounds.size.width - 32.0, 36.0);
    _paneSeg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _paneSeg.selectedSegmentTintColor = CPSOLEDEmerald();
    [_paneSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: CPSOLEDTextPrimary()} forState:UIControlStateNormal];
    [_paneSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor],
                                       NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold]}
                            forState:UIControlStateSelected];
    [_paneSeg addTarget:self action:@selector(paneSegmentChanged) forControlEvents:UIControlEventValueChanged];
    [hdr addSubview:_paneSeg];
    self.tableView.tableHeaderView = hdr;

    self.allApps = CPSFetchInstalledAppCatalog();
}

- (void)paneSegmentChanged {
    [self.tableView reloadData];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"Ô Trái: %@  •  Ô Phải: %@",
            CPSFriendlyNameForBundleID(self.leftBid), CPSFriendlyNameForBundleID(self.rightBid)];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.allApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DefAppCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DefAppCell"];
        cell.backgroundColor = CPSOLEDCardBg();
    }
    CPSAppCatalogEntry *e = self.allApps[(NSUInteger)indexPath.row];
    NSString *activeBid = (self.paneSeg.selectedSegmentIndex == 0) ? self.leftBid : self.rightBid;
    BOOL selected = [e.bundleID isEqualToString:activeBid];

    cell.textLabel.text = e.displayName;
    cell.textLabel.textColor = selected ? CPSOLEDEmerald() : CPSOLEDTextPrimary();
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:(selected ? UIFontWeightBold : UIFontWeightRegular)];
    cell.detailTextLabel.text = e.bundleID;
    cell.detailTextLabel.textColor = CPSOLEDTextMuted();
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0];

    if (e.iconImage) {
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(32.0, 32.0)];
        cell.imageView.image = [r imageWithActions:^(__unused UIGraphicsImageRendererContext *rc) {
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 32.0, 32.0) cornerRadius:7.5] addClip];
            [e.iconImage drawInRect:CGRectMake(0, 0, 32.0, 32.0)];
        }];
    } else {
        cell.imageView.image = nil;
    }

    cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = CPSOLEDEmerald();
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    CPSAppCatalogEntry *e = self.allApps[(NSUInteger)indexPath.row];
    if (self.paneSeg.selectedSegmentIndex == 0) {
        self.leftBid = e.bundleID;
        [[CPSPreferences sharedInstance] updateValue:e.bundleID forKey:@"defaultLeftBundleID"];
    } else {
        self.rightBid = e.bundleID;
        [[CPSPreferences sharedInstance] updateValue:e.bundleID forKey:@"defaultRightBundleID"];
    }
    CPSPostInternalPrefsChanged();
    [self.tableView reloadData];
}

@end

#pragma mark - 3. Modal: Chọn 16 Loại Biển Cảnh Báo HUD

@interface CPSHUDSignsController ()
@property (nonatomic, assign) uint32_t signMask;
@end

@implementation CPSHUDSignsController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = @"16 Biển Cảnh Báo HUD";
    self.tableView.rowHeight = 56.0;

    [[CPSPreferences sharedInstance] reload];
    self.signMask = ([CPSPreferences sharedInstance].hudEnabledSignMask & kCPSHUDSignMaskAll);

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(dismissSelf)];
    [self updateToggleAllButton];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)updateToggleAllButton {
    BOOL allOn = (CPSHUDSignEnabledCount(self.signMask) == kCPSHUDSignTotalCount);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:(allOn ? @"Tắt hết" : @"Bật hết")
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(toggleAllSigns)];
}

- (void)toggleAllSigns {
    BOOL next = (CPSHUDSignEnabledCount(self.signMask) != kCPSHUDSignTotalCount);
    [[CPSPreferences sharedInstance] setAllHUDSignsEnabled:next];
    self.signMask = ([CPSPreferences sharedInstance].hudEnabledSignMask & kCPSHUDSignMaskAll);
    CPSPostInternalPrefsChanged();
    [self updateToggleAllButton];
    [self.tableView reloadData];
}

- (void)handleSignSwitch:(UISwitch *)sw {
    NSUInteger idx = (NSUInteger)sw.tag;
    if (idx >= kCPSHUDSignTotalCount) return;
    [[CPSPreferences sharedInstance] setHUDSign:(CPSHUDSignType)idx enabled:sw.isOn];
    self.signMask = ([CPSPreferences sharedInstance].hudEnabledSignMask & kCPSHUDSignMaskAll);
    CPSPostInternalPrefsChanged();
    [self updateToggleAllButton];
    UITableViewHeaderFooterView *hv = [self.tableView headerViewForSection:0];
    if (hv) {
        hv.textLabel.text = [self sectionHeaderText];
        [hv setNeedsLayout];
    }
}

- (NSString *)sectionHeaderText {
    return [NSString stringWithFormat:@"Đang bật %lu / %lu loại biển báo (mặc định bật hết)",
            (unsigned long)CPSHUDSignEnabledCount(self.signMask), (unsigned long)kCPSHUDSignTotalCount];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)kCPSHUDSignTotalCount;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [self sectionHeaderText];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"Lọc biểu tượng biển báo hiển thị trên HUD, không ảnh hưởng dữ liệu hoặc âm báo của ứng dụng dẫn đường.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"HUDSignCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"HUDSignCell"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = CPSOLEDCardBg();
    }
    CPSHUDSignType type = (CPSHUDSignType)indexPath.row;
    cell.textLabel.text = CPSHUDSignDisplayName(type);
    cell.textLabel.textColor = CPSOLEDTextPrimary();
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    cell.imageView.image = CPSRenderQCVNSignImage(type, 34.0, 60, NO, NO);

    UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]]
        ? (UISwitch *)cell.accessoryView
        : [[UISwitch alloc] initWithFrame:CGRectZero];
    sw.onTintColor = CPSOLEDEmerald();
    sw.tag = indexPath.row;
    sw.on = ((self.signMask & CPSHUDSignBit(type)) != 0);
    [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    [sw addTarget:self action:@selector(handleSignSwitch:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

@end

#pragma mark - 4. Modal: Tùy Chỉnh Hiển Thị & Vị Trí HUD

@implementation CPSHUDDisplayModalController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = @"Hiển Thị & Vị Trí HUD";
    self.tableView.rowHeight = 54.0;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(dismissSelf)];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (section == 0) ? 2 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return (section == 0) ? @"Thành phần hiển thị trên HUD" : @"Vị trí viên thuốc HUD";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        return [NSString stringWithFormat:@"Vị trí hiện tại: X = %.0f%%, Y = %.0f%%. Bạn cũng có thể kéo thả trực tiếp viên thuốc HUD ngay trên màn xe.",
                p.hudPosX * 100.0, p.hudPosY * 100.0];
    }
    return @"Các thay đổi áp dụng ngay lên HUD đang hiển thị mà không cần Respring.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    CPSPreferences *p = [CPSPreferences sharedInstance];
    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"HUDOptSw"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"HUDOptSw"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.backgroundColor = CPSOLEDCardBg();
        }
        cell.textLabel.textColor = CPSOLEDTextPrimary();
        cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        cell.textLabel.text = (indexPath.row == 0)
            ? @"Hiển thị thanh chỉ làn đường R411"
            : @"Nháy viền đỏ khi vượt quá tốc độ";

        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]]
            ? (UISwitch *)cell.accessoryView
            : [[UISwitch alloc] initWithFrame:CGRectZero];
        sw.onTintColor = CPSOLEDEmerald();
        sw.tag = indexPath.row;
        sw.on = (indexPath.row == 0) ? p.hudLaneGuidanceEnabled : p.hudOverspeedFlashEnabled;
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
        [sw addTarget:self action:@selector(handleSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"HUDResetPos"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"HUDResetPos"];
        cell.backgroundColor = CPSOLEDCardBg();
    }
    cell.textLabel.text = @"Đặt lại vị trí HUD về giữa phía trên";
    cell.textLabel.textColor = CPSOLEDSkyBlue();
    cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
    cell.textLabel.textAlignment = NSTextAlignmentCenter;
    return cell;
}

- (void)handleSwitch:(UISwitch *)sw {
    NSString *key = (sw.tag == 0) ? @"hudLaneGuidanceEnabled" : @"hudOverspeedFlashEnabled";
    [[CPSPreferences sharedInstance] updateValue:@(sw.isOn) forKey:key];
    CPSPostInternalPrefsChanged();
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        [[CPSPreferences sharedInstance] resetHUDPositionToDefault];
        CPSPostInternalPrefsChanged();
        [self.tableView reloadData];
        CPSShowOLEDToast(self, @"Đã đặt lại vị trí HUD", @"Viên thuốc HUD đã trở về chính giữa mép trên màn hình.");
    }
}

@end

#pragma mark - 5. Modal: Ứng Dụng Loại Trừ (DRM)

@interface CPSExcludedAppsModalController ()
@property (nonatomic, strong) NSArray<CPSAppCatalogEntry *> *allApps;
@property (nonatomic, strong) NSMutableSet<NSString *> *excludedSet;
@end

@implementation CPSExcludedAppsModalController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = @"Ứng Dụng Loại Trừ (DRM)";
    self.tableView.rowHeight = 52.0;

    [[CPSPreferences sharedInstance] reload];
    self.excludedSet = [NSMutableSet setWithArray:[CPSPreferences sharedInstance].excludedBundleIDs ?: @[]];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(dismissSelf)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Mặc định"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(resetDefaults)];
    [self reloadCatalog];
}

- (void)reloadCatalog {
    NSMutableArray<CPSAppCatalogEntry *> *list = [NSMutableArray arrayWithArray:CPSFetchInstalledAppCatalog()];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (CPSAppCatalogEntry *e in list) [seen addObject:e.bundleID];

    // Ensure currently excluded DRM IDs always appear even if not currently installed
    for (NSString *bid in self.excludedSet) {
        if (![seen containsObject:bid]) {
            CPSAppCatalogEntry *e = [[CPSAppCatalogEntry alloc] init];
            e.bundleID = bid;
            e.displayName = CPSFriendlyNameForBundleID(bid);
            [list addObject:e];
        }
    }
    [list sortUsingComparator:^NSComparisonResult(CPSAppCatalogEntry *a, CPSAppCatalogEntry *b) {
        BOOL ea = [self.excludedSet containsObject:a.bundleID];
        BOOL eb = [self.excludedSet containsObject:b.bundleID];
        if (ea != eb) return ea ? NSOrderedAscending : NSOrderedDescending;
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];
    self.allApps = list;
    [self.tableView reloadData];
}

- (void)resetDefaults {
    self.excludedSet = [NSMutableSet setWithArray:@[
        @"com.netflix.Netflix", @"com.hulu.plus", @"com.amazon.aiv.AIVApp", @"com.disney.disneyplus"
    ]];
    [[CPSPreferences sharedInstance] updateValue:[self.excludedSet allObjects] forKey:@"excludedBundleIDs"];
    CPSPostInternalPrefsChanged();
    [self reloadCatalog];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"Đang loại trừ %lu ứng dụng khỏi bảng chia đôi", (unsigned long)self.excludedSet.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"Các ứng dụng bảo vệ bản quyền DRM (Netflix, Disney+, Apple TV+...) sẽ hiện màn đen trên CarPlay nên được loại trừ sẵn.";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.allApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ExclCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ExclCell"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = CPSOLEDCardBg();
    }
    CPSAppCatalogEntry *e = self.allApps[(NSUInteger)indexPath.row];
    cell.textLabel.text = e.displayName;
    cell.textLabel.textColor = CPSOLEDTextPrimary();
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    cell.detailTextLabel.text = e.bundleID;
    cell.detailTextLabel.textColor = CPSOLEDTextMuted();
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0];

    UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]]
        ? (UISwitch *)cell.accessoryView
        : [[UISwitch alloc] initWithFrame:CGRectZero];
    sw.onTintColor = CPSOLEDDangerRed();
    sw.tag = indexPath.row;
    sw.on = [self.excludedSet containsObject:e.bundleID];
    [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    [sw addTarget:self action:@selector(handleSwitch:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (void)handleSwitch:(UISwitch *)sw {
    if (sw.tag < 0 || sw.tag >= (NSInteger)self.allApps.count) return;
    CPSAppCatalogEntry *e = self.allApps[(NSUInteger)sw.tag];
    if (sw.isOn) [self.excludedSet addObject:e.bundleID];
    else [self.excludedSet removeObject:e.bundleID];
    [[CPSPreferences sharedInstance] updateValue:[self.excludedSet allObjects] forKey:@"excludedBundleIDs"];
    CPSPostInternalPrefsChanged();
}

@end

#pragma mark - 6. Modal: Xem & Sao Chép Báo Cáo iOS 26 / Log

@interface CPSLogProbeViewerController ()
@property (nonatomic, strong) UISegmentedControl *tabControl;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIStackView *actionBar;
@end

@implementation CPSLogProbeViewerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.title = @"Báo cáo iOS 26 & Log";
    self.view.backgroundColor = CPSOLEDBlack();

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(handleModalClose)];

    _tabControl = [[UISegmentedControl alloc] initWithItems:@[@"Runtime Probe iOS 26", @"CarPlaySplit.log"]];
    _tabControl.selectedSegmentIndex = 0;
    _tabControl.selectedSegmentTintColor = CPSOLEDEmerald();
    [_tabControl setTitleTextAttributes:@{NSForegroundColorAttributeName: CPSOLEDTextPrimary()} forState:UIControlStateNormal];
    [_tabControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor],
                                          NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold]}
                               forState:UIControlStateSelected];
    [_tabControl addTarget:self action:@selector(reloadDisplayedText) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_tabControl];

    _textView = [[UITextView alloc] initWithFrame:CGRectZero];
    _textView.editable = NO;
    _textView.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    _textView.backgroundColor = CPSOLEDCardBg();
    _textView.textColor = [UIColor colorWithRed:0.86 green:0.93 blue:0.90 alpha:1.0];
    _textView.layer.cornerRadius = 12.0;
    _textView.layer.borderWidth = 1.0;
    _textView.layer.borderColor = CPSOLEDSeparator().CGColor;
    [self.view addSubview:_textView];

    UIButton *copyBtn = [self makeActionBtn:@"Sao chép" bg:CPSOLEDSkyBlue() action:@selector(handleCopyAll)];
    UIButton *shareBtn = [self makeActionBtn:@"Chia sẻ" bg:CPSOLEDEmerald() action:@selector(handleShare)];
    UIButton *probeBtn = [self makeActionBtn:@"Quét lại" bg:[UIColor systemIndigoColor] action:@selector(handleRescan)];
    UIButton *clearBtn = [self makeActionBtn:@"Xóa Log" bg:CPSOLEDDangerRed() action:@selector(handleClearLog)];

    _actionBar = [[UIStackView alloc] initWithArrangedSubviews:@[copyBtn, shareBtn, probeBtn, clearBtn]];
    _actionBar.axis = UILayoutConstraintAxisHorizontal;
    _actionBar.distribution = UIStackViewDistributionFillEqually;
    _actionBar.spacing = 8.0;
    [self.view addSubview:_actionBar];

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
    b.layer.cornerRadius = 10.0;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;

    CGFloat topY = safe.top + 8.0;
    self.tabControl.frame = CGRectMake(12.0, topY, w - 24.0, 34.0);

    CGFloat barH = 42.0;
    CGFloat barY = h - safe.bottom - barH - 10.0;
    self.actionBar.frame = CGRectMake(12.0, barY, w - 24.0, barH);

    CGFloat tvY = CGRectGetMaxY(self.tabControl.frame) + 8.0;
    self.textView.frame = CGRectMake(12.0, tvY, w - 24.0, MAX(120.0, barY - tvY - 10.0));
}

- (void)reloadDisplayedText {
    self.textView.text = (self.tabControl.selectedSegmentIndex == 0)
        ? [CPSRuntimeInspector readCombinedProbeReports]
        : CPSLogReadAll();
}

- (void)handleCopyAll {
    [UIPasteboard generalPasteboard].string = self.textView.text ?: @"";
    CPSShowOLEDToast(self, @"Đã sao chép!", @"Bạn có thể dán trực tiếp nội dung vào chat để chẩn đoán.");
}

- (void)handleShare {
    NSString *txt = self.textView.text ?: @"";
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[txt] applicationActivities:nil];
    if (avc.popoverPresentationController) avc.popoverPresentationController.sourceView = self.actionBar;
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

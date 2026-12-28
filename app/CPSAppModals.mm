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

#pragma mark - 2B. Modal: Thu Phóng Riêng Từng Ứng Dụng (UI Phone 50%–150%)

@interface CPSPerAppScaleCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *bundleLabel;
@property (nonatomic, strong) UIButton *valueBadge;
@property (nonatomic, strong) UILabel *minLabel;
@property (nonatomic, strong) UILabel *maxLabel;
@property (nonatomic, strong) UISlider *scaleSlider;
@property (nonatomic, assign) CGFloat defaultScale;
@property (nonatomic, assign) BOOL isCustomized;
@property (nonatomic, assign) NSInteger lastPercent;
@property (nonatomic, copy) void (^onCommitScale)(CGFloat scale);
@property (nonatomic, copy) void (^onResetToDefault)(void);
@end

@implementation CPSPerAppScaleCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = CPSOLEDCardBg();

        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.layer.cornerRadius = 7.0;
        _iconView.clipsToBounds = YES;
        _iconView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        [self.contentView addSubview:_iconView];

        _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
        _nameLabel.textColor = CPSOLEDTextPrimary();
        [self.contentView addSubview:_nameLabel];

        _bundleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _bundleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        _bundleLabel.textColor = CPSOLEDTextMuted();
        [self.contentView addSubview:_bundleLabel];

        _valueBadge = [UIButton buttonWithType:UIButtonTypeSystem];
        _valueBadge.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightBold];
        _valueBadge.layer.cornerRadius = 12.0;
        _valueBadge.layer.borderWidth = 1.0;
        _valueBadge.clipsToBounds = YES;
        [_valueBadge addTarget:self action:@selector(handleBadgeTap) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_valueBadge];

        _minLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _minLabel.text = @"50%";
        _minLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightMedium];
        _minLabel.textColor = CPSOLEDTextMuted();
        [self.contentView addSubview:_minLabel];

        _maxLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _maxLabel.text = @"150%";
        _maxLabel.textAlignment = NSTextAlignmentRight;
        _maxLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightMedium];
        _maxLabel.textColor = CPSOLEDTextMuted();
        [self.contentView addSubview:_maxLabel];

        _scaleSlider = [[UISlider alloc] initWithFrame:CGRectZero];
        _scaleSlider.minimumValue = 0.50f;
        _scaleSlider.maximumValue = 1.50f;
        _scaleSlider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.16];
        _scaleSlider.continuous = YES;
        [_scaleSlider addTarget:self action:@selector(handleSliderDrag) forControlEvents:UIControlEventValueChanged];
        [_scaleSlider addTarget:self action:@selector(handleSliderCommit)
               forControlEvents:(UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel)];
        [self.contentView addSubview:_scaleSlider];
    }
    return self;
}

- (CGFloat)snappedValue:(float)raw {
    CGFloat v = round((CGFloat)raw / 0.05) * 0.05;
    return MIN(MAX(v, 0.50), 1.50);
}

- (void)applyBadgeStyleForScale:(CGFloat)scale customized:(BOOL)custom {
    self.isCustomized = custom;
    NSInteger pct = (NSInteger)llround(scale * 100.0);
    self.lastPercent = pct;
    if (custom) {
        UIColor *accent = CPSOLEDEmerald();
        [self.valueBadge setTitle:[NSString stringWithFormat:@"%ld%%", (long)pct] forState:UIControlStateNormal];
        [self.valueBadge setTitleColor:accent forState:UIControlStateNormal];
        self.valueBadge.backgroundColor = [accent colorWithAlphaComponent:0.18];
        self.valueBadge.layer.borderColor = [accent colorWithAlphaComponent:0.55].CGColor;
        self.scaleSlider.minimumTrackTintColor = accent;
    } else {
        [self.valueBadge setTitle:[NSString stringWithFormat:@"%ld%% MĐ", (long)pct] forState:UIControlStateNormal];
        [self.valueBadge setTitleColor:CPSOLEDTextMuted() forState:UIControlStateNormal];
        self.valueBadge.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
        self.valueBadge.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        self.scaleSlider.minimumTrackTintColor = [UIColor colorWithWhite:0.55 alpha:0.85];
    }
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleSliderCommit) object:nil];
}

- (void)configureWithEntry:(CPSAppCatalogEntry *)entry
            effectiveScale:(CGFloat)effectiveScale
              defaultScale:(CGFloat)defaultScale
                customized:(BOOL)customized
                  onCommit:(void (^)(CGFloat scale))onCommit
                   onReset:(void (^)(void))onReset {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleSliderCommit) object:nil];
    self.iconView.image = entry.iconImage;
    self.nameLabel.text = entry.displayName;
    self.bundleLabel.text = entry.bundleID;
    self.defaultScale = defaultScale;
    self.onCommitScale = onCommit;
    self.onResetToDefault = onReset;

    CGFloat clamped = MIN(MAX(effectiveScale, 0.50), 1.50);
    self.scaleSlider.value = (float)clamped;
    [self applyBadgeStyleForScale:clamped customized:customized];
}

- (void)handleSliderDrag {
    CGFloat snapped = [self snappedValue:self.scaleSlider.value];
    NSInteger pct = (NSInteger)llround(snapped * 100.0);
    if (pct != self.lastPercent || !self.isCustomized) {
        [self applyBadgeStyleForScale:snapped customized:YES];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleSliderCommit) object:nil];
        [self performSelector:@selector(handleSliderCommit) withObject:nil afterDelay:0.18];
    }
}

- (void)handleSliderCommit {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleSliderCommit) object:nil];
    CGFloat snapped = [self snappedValue:self.scaleSlider.value];
    self.scaleSlider.value = (float)snapped;
    [self applyBadgeStyleForScale:snapped customized:YES];
    if (self.onCommitScale) self.onCommitScale(snapped);
}

- (void)handleBadgeTap {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(handleSliderCommit) object:nil];
    if (!self.isCustomized) return;
    CGFloat def = MIN(MAX(self.defaultScale, 0.50), 1.50);
    self.scaleSlider.value = (float)def;
    [self applyBadgeStyleForScale:def customized:NO];
    if (self.onResetToDefault) self.onResetToDefault();
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;

    self.iconView.frame = CGRectMake(14.0, 11.0, 30.0, 30.0);
    CGFloat badgeW = 76.0;
    self.valueBadge.frame = CGRectMake(w - 14.0 - badgeW, 13.0, badgeW, 24.0);

    CGFloat textX = 52.0;
    CGFloat textW = MAX(60.0, CGRectGetMinX(self.valueBadge.frame) - textX - 8.0);
    self.nameLabel.frame = CGRectMake(textX, 9.0, textW, 18.0);
    self.bundleLabel.frame = CGRectMake(textX, 28.0, textW, 14.0);

    CGFloat sliderY = 48.0;
    self.minLabel.frame = CGRectMake(14.0, sliderY + 9.0, 32.0, 14.0);
    self.maxLabel.frame = CGRectMake(w - 14.0 - 36.0, sliderY + 9.0, 36.0, 14.0);
    self.scaleSlider.frame = CGRectMake(48.0, sliderY, MAX(80.0, w - 48.0 - 54.0), 32.0);
}

@end

@interface CPSPerAppScaleModalController ()
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) NSArray<CPSAppCatalogEntry *> *allApps;
@property (nonatomic, strong) NSArray<CPSAppCatalogEntry *> *filteredApps;
@property (nonatomic, copy) NSString *searchQuery;
@end

@implementation CPSPerAppScaleModalController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = @"Thu Phóng Riêng Từng App";
    self.tableView.rowHeight = 88.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    [[CPSPreferences sharedInstance] reload];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(dismissSelf)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đặt lại hết"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(confirmResetAll)];

    UIView *hdr = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 54.0)];
    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(8.0, 4.0, self.view.bounds.size.width - 16.0, 46.0)];
    _searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _searchBar.searchBarStyle = UISearchBarStyleMinimal;
    _searchBar.barStyle = UIBarStyleBlack;
    _searchBar.tintColor = CPSOLEDEmerald();
    _searchBar.placeholder = @"Tìm app (YouTube, Vietmap, Zalo...)";
    _searchBar.delegate = self;
    [hdr addSubview:_searchBar];
    self.tableView.tableHeaderView = hdr;

    [self reloadCatalogAndSort];
}

- (void)dismissSelf {
    [self.searchBar resignFirstResponder];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)reloadCatalogAndSort {
    CPSPreferences *p = [CPSPreferences sharedInstance];
    NSArray<CPSAppCatalogEntry *> *raw = CPSFetchInstalledAppCatalog();
    self.allApps = [raw sortedArrayUsingComparator:^NSComparisonResult(CPSAppCatalogEntry *a, CPSAppCatalogEntry *b) {
        BOOL ca = [p hasCustomContentScaleForBundleID:a.bundleID];
        BOOL cb = [p hasCustomContentScaleForBundleID:b.bundleID];
        if (ca != cb) return ca ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    [self applySearchFilter];
}

- (void)applySearchFilter {
    NSString *q = [self.searchQuery stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!q.length) {
        self.filteredApps = self.allApps;
    } else {
        NSMutableArray<CPSAppCatalogEntry *> *m = [NSMutableArray array];
        for (CPSAppCatalogEntry *e in self.allApps) {
            if ([e.displayName localizedCaseInsensitiveContainsString:q] ||
                [e.bundleID localizedCaseInsensitiveContainsString:q]) {
                [m addObject:e];
            }
        }
        self.filteredApps = m;
    }
    [self.tableView reloadData];
}

- (void)confirmResetAll {
    NSUInteger cnt = [CPSPreferences sharedInstance].perAppContentScales.count;
    if (cnt == 0) {
        CPSShowOLEDToast(self, @"Đã ở mặc định", @"Hiện chưa có ứng dụng nào đặt tỷ lệ thu phóng riêng.");
        return;
    }
    __weak typeof(self) weakSelf = self;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đặt lại toàn bộ tỷ lệ riêng?"
                                                                message:[NSString stringWithFormat:@"Xóa cấu hình thu phóng riêng của %lu ứng dụng và đưa về tỷ lệ mặc định.", (unsigned long)cnt]
                                                         preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đặt lại hết" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        [[CPSPreferences sharedInstance] resetAllPerAppContentScales];
        CPSPostInternalPrefsChanged();
        [weakSelf reloadCatalogAndSort];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (NSString *)sectionHeaderText {
    CPSPreferences *p = [CPSPreferences sharedInstance];
    NSUInteger cnt = p.perAppContentScales.count;
    NSInteger defPct = (NSInteger)llround(p.contentScale * 100.0);
    if (cnt == 0) {
        return [NSString stringWithFormat:@"Đang dùng tỷ lệ mặc định (%ld%%) cho tất cả app", (long)defPct];
    }
    return [NSString stringWithFormat:@"Đang tùy chỉnh riêng %lu app • Mặc định: %ld%%", (unsigned long)cnt, (long)defPct];
}

- (void)refreshSectionHeaderLive {
    UITableViewHeaderFooterView *hv = [self.tableView headerViewForSection:0];
    if (hv) {
        hv.textLabel.text = [self sectionHeaderText];
        [hv setNeedsLayout];
    }
}

#pragma mark - UISearchBarDelegate

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    self.searchQuery = searchText;
    [self applySearchFilter];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.filteredApps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [self sectionHeaderText];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"Chỉ áp dụng cho ứng dụng giao diện iPhone (UI Phone) khi mở trong khung chia đôi — không ảnh hưởng ứng dụng CarPlay gốc. Chạm vào ô % màu xanh của từng app để đưa về mặc định.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    CPSPerAppScaleCell *cell = [tableView dequeueReusableCellWithIdentifier:@"PerAppScaleCell"];
    if (!cell) {
        cell = [[CPSPerAppScaleCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"PerAppScaleCell"];
    }
    CPSAppCatalogEntry *e = self.filteredApps[(NSUInteger)indexPath.row];
    CPSPreferences *p = [CPSPreferences sharedInstance];
    BOOL custom = [p hasCustomContentScaleForBundleID:e.bundleID];
    CGFloat eff = [p effectiveContentScaleForBundleID:e.bundleID];
    NSString *bid = [e.bundleID copy];

    __weak typeof(self) weakSelf = self;
    [cell configureWithEntry:e
              effectiveScale:eff
                defaultScale:p.contentScale
                  customized:custom
                    onCommit:^(CGFloat scale) {
        [[CPSPreferences sharedInstance] setCustomContentScale:scale forBundleID:bid];
        CPSPostInternalPrefsChanged();
        [weakSelf refreshSectionHeaderLive];
    } onReset:^{
        [[CPSPreferences sharedInstance] setCustomContentScale:0.0 forBundleID:bid];
        CPSPostInternalPrefsChanged();
        [weakSelf refreshSectionHeaderLive];
    }];
    return cell;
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
    return (section == 0) ? 2 : 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return (section == 0) ? @"Thành phần hiển thị trên HUD" : @"Vị trí & kích thước viên thuốc HUD";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        return [NSString stringWithFormat:@"Vị trí hiện tại: X = %.0f%%, Y = %.0f%% • Kích thước: %ld%%. Bạn cũng có thể kéo thả trực tiếp viên thuốc HUD ngay trên màn xe.",
                p.hudPosX * 100.0, p.hudPosY * 100.0, (long)llround(p.hudScale * 100.0)];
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
    cell.textLabel.text = (indexPath.row == 0)
        ? @"Đặt lại vị trí HUD về giữa phía trên"
        : @"Đặt lại kích thước HUD về 100%";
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
        if (indexPath.row == 0) {
            [[CPSPreferences sharedInstance] resetHUDPositionToDefault];
            CPSPostInternalPrefsChanged();
            [self.tableView reloadData];
            CPSShowOLEDToast(self, @"Đã đặt lại vị trí HUD", @"Viên thuốc HUD đã trở về chính giữa mép trên màn hình.");
        } else {
            [[CPSPreferences sharedInstance] updateValue:@(1.00) forKey:@"hudScale"];
            CPSPostInternalPrefsChanged();
            [self.tableView reloadData];
            CPSShowOLEDToast(self, @"Đã đặt lại kích thước HUD", @"Kích thước viên thuốc HUD đã trở về chuẩn 100%.");
        }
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
    _tabControl.selectedSegmentIndex = 1;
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

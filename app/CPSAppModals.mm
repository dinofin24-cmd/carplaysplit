#import "CPSAppModals.h"
#import "CPSAppTheme.h"
#import "CPSPreferences.h"
#import "CPSQCVNSignRenderer.h"
#import "CPSLunarCalendar.h"
#import "CPSLogger.h"
#import "CPSRuntimeInspector.h"
#import <QuartzCore/QuartzCore.h>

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

#pragma mark - 8. Modal: Mẫu Yêu Thích (Tối đa 3 mẫu — Bento 3 Ô / Hybrid / Chia đôi)

static NSSet<NSString *> *CPSAppKnownNativeCarPlaySet(void) {
    static NSSet<NSString *> *sSet = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sSet = [NSSet setWithArray:@[
            @"vn.vietmap.live", @"com.vietmap.live", @"vn.gofa", @"com.gofa",
            @"com.google.Maps", @"com.waze.iphone", @"com.apple.Maps",
            @"com.apple.mobilephone", @"com.apple.MobileSMS", @"com.apple.Music",
            @"com.apple.mobilecal", @"com.apple.podcasts", @"com.apple.iBooks",
            @"com.apple.CarPlaySettings", @"com.spotify.client",
            @"com.google.ios.youtubemusic", @"vn.com.vng.zingmp3",
            @"vn.com.vng.zalo", @"ph.telegra.Telegraph", @"net.whatsapp.WhatsApp"
        ]];
    });
    return sSet;
}

static NSString *CPSPresetSlotSummaryText(CPSPresetSlotKind kind, NSString *bundleID) {
    switch (kind) {
        case CPSPresetSlotInfoWidget:
            return @"Thẻ Thông Tin";
        case CPSPresetSlotMusicWidget:
            return @"Thẻ Phát Nhạc";
        case CPSPresetSlotNativeApp:
            return bundleID.length ? CPSFriendlyNameForBundleID(bundleID) : @"Chưa chọn (CarPlay gốc)";
        case CPSPresetSlotUIPhoneApp:
            return bundleID.length ? CPSFriendlyNameForBundleID(bundleID) : @"Để trống";
    }
    return @"Để trống";
}

@interface CPSPresetSlotPickerController : UITableViewController
- (instancetype)initWithTitle:(NSString *)title
                   nativeOnly:(BOOL)nativeOnly
                  currentKind:(CPSPresetSlotKind)currentKind
              currentBundleID:(NSString *)currentBundleID
           disallowedBundleID:(NSString *)disallowedBundleID
                     onSelect:(void (^)(CPSPresetSlotKind kind, NSString *bundleID))onSelect;
@end

@interface CPSPresetSlotPickerController ()
@property (nonatomic, assign) BOOL nativeOnly;
@property (nonatomic, assign) CPSPresetSlotKind currentKind;
@property (nonatomic, copy) NSString *currentBundleID;
@property (nonatomic, copy) NSString *disallowedBundleID;
@property (nonatomic, copy) void (^onSelect)(CPSPresetSlotKind kind, NSString *bundleID);
@property (nonatomic, strong) NSArray<CPSAppCatalogEntry *> *filteredApps;
@end

@implementation CPSPresetSlotPickerController

- (instancetype)initWithTitle:(NSString *)title
                   nativeOnly:(BOOL)nativeOnly
                  currentKind:(CPSPresetSlotKind)currentKind
              currentBundleID:(NSString *)currentBundleID
           disallowedBundleID:(NSString *)disallowedBundleID
                     onSelect:(void (^)(CPSPresetSlotKind kind, NSString *bundleID))onSelect {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = title;
        _nativeOnly = nativeOnly;
        _currentKind = currentKind;
        _currentBundleID = [currentBundleID copy] ?: @"";
        _disallowedBundleID = [disallowedBundleID copy] ?: @"";
        _onSelect = [onSelect copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.tableView.rowHeight = 52.0;

    NSSet<NSString *> *natSet = CPSAppKnownNativeCarPlaySet();
    NSArray<CPSAppCatalogEntry *> *all = CPSFetchInstalledAppCatalog();
    NSMutableArray<CPSAppCatalogEntry *> *res = [NSMutableArray array];
    for (CPSAppCatalogEntry *e in all) {
        BOOL isNat = [natSet containsObject:e.bundleID];
        if (self.nativeOnly && !isNat) continue;
        if (!self.nativeOnly && isNat) continue;
        if (self.disallowedBundleID.length &&
            [e.bundleID.lowercaseString isEqualToString:self.disallowedBundleID.lowercaseString]) {
            continue;
        }
        [res addObject:e];
    }
    self.filteredApps = [res copy];
}

- (NSInteger)numberOfSectionsInTableView:(__unused UITableView *)tv {
    return 2;
}

- (NSString *)tableView:(__unused UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    if (section == 0) {
        return self.nativeOnly ? @"TÙY CHỌN Ô CHÍNH" : @"THẺ TIỆN ÍCH KÍNH SAPPHIRE";
    }
    return self.nativeOnly ? @"ỨNG DỤNG CARPLAY GỐC" : @"ỨNG DỤNG UI PHONE";
}

- (NSInteger)tableView:(__unused UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return self.nativeOnly ? 1 : 3;
    }
    return (NSInteger)self.filteredApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"SlotPickCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"SlotPickCell"];
        cell.backgroundColor = CPSOLEDCardBg();
    }
    cell.textLabel.textColor = CPSOLEDTextPrimary();
    cell.detailTextLabel.textColor = CPSOLEDTextMuted();
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11.5];
    cell.tintColor = CPSOLEDEmerald();
    cell.accessoryType = UITableViewCellAccessoryNone;

    if (indexPath.section == 0) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:18.0 weight:UIImageSymbolWeightSemibold];
        if (self.nativeOnly) {
            cell.textLabel.text = @"Không mở sẵn (giữ app CarPlay hiện tại)";
            cell.detailTextLabel.text = @"Chỉ áp dụng khung bố cục, không ép chuyển app bản đồ";
            cell.imageView.image = [UIImage systemImageNamed:@"car.fill" withConfiguration:cfg];
            cell.imageView.tintColor = CPSOLEDEmerald();
            if (!self.currentBundleID.length) cell.accessoryType = UITableViewCellAccessoryCheckmark;
        } else if (indexPath.row == 0) {
            cell.textLabel.text = @"Thẻ Thông Tin Tổng Hợp";
            cell.detailTextLabel.text = @"Giờ 24h · Ngày Dương/Âm lịch · Thời tiết · Nhiệt độ iPhone";
            cell.imageView.image = [UIImage systemImageNamed:@"clock.badge.checkmark.fill" withConfiguration:cfg];
            cell.imageView.tintColor = [UIColor systemYellowColor];
            if (self.currentKind == CPSPresetSlotInfoWidget) cell.accessoryType = UITableViewCellAccessoryCheckmark;
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"Thẻ Trình Phát Nhạc (Now Playing)";
            cell.detailTextLabel.text = @"Ảnh bìa · Tên bài hát · Thanh tiến trình · Điều khiển nhạc";
            cell.imageView.image = [UIImage systemImageNamed:@"music.note.list" withConfiguration:cfg];
            cell.imageView.tintColor = CPSOLEDSkyBlue();
            if (self.currentKind == CPSPresetSlotMusicWidget) cell.accessoryType = UITableViewCellAccessoryCheckmark;
        } else {
            cell.textLabel.text = @"Để trống ô này";
            cell.detailTextLabel.text = @"Hiện nút + Thêm App khi mở mẫu trên xe";
            cell.imageView.image = [UIImage systemImageNamed:@"square.dashed" withConfiguration:cfg];
            cell.imageView.tintColor = CPSOLEDTextMuted();
            if (self.currentKind == CPSPresetSlotUIPhoneApp && !self.currentBundleID.length) {
                cell.accessoryType = UITableViewCellAccessoryCheckmark;
            }
        }
        return cell;
    }

    CPSAppCatalogEntry *e = self.filteredApps[(NSUInteger)indexPath.row];
    cell.textLabel.text = e.displayName;
    cell.detailTextLabel.text = e.bundleID;
    if (e.iconImage) {
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(30.0, 30.0)];
        cell.imageView.image = [r imageWithActions:^(__unused UIGraphicsImageRendererContext *rc) {
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 30.0, 30.0) cornerRadius:7.0] addClip];
            [e.iconImage drawInRect:CGRectMake(0, 0, 30.0, 30.0)];
        }];
    } else {
        cell.imageView.image = [UIImage systemImageNamed:@"app.fill"];
        cell.imageView.tintColor = CPSOLEDSkyBlue();
    }
    CPSPresetSlotKind expectedKind = self.nativeOnly ? CPSPresetSlotNativeApp : CPSPresetSlotUIPhoneApp;
    if (self.currentKind == expectedKind && [self.currentBundleID isEqualToString:e.bundleID]) {
        cell.accessoryType = UITableViewCellAccessoryCheckmark;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tv deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        if (self.nativeOnly) {
            if (self.onSelect) self.onSelect(CPSPresetSlotNativeApp, @"");
        } else if (indexPath.row == 0) {
            if (self.onSelect) self.onSelect(CPSPresetSlotInfoWidget, @"");
        } else if (indexPath.row == 1) {
            if (self.onSelect) self.onSelect(CPSPresetSlotMusicWidget, @"");
        } else {
            if (self.onSelect) self.onSelect(CPSPresetSlotUIPhoneApp, @"");
        }
    } else {
        CPSAppCatalogEntry *e = self.filteredApps[(NSUInteger)indexPath.row];
        CPSPresetSlotKind kind = self.nativeOnly ? CPSPresetSlotNativeApp : CPSPresetSlotUIPhoneApp;
        if (self.onSelect) self.onSelect(kind, e.bundleID);
    }
    [self.navigationController popViewControllerAnimated:YES];
}

@end

// Live interactive 8:3 miniature preview of the user's car display inside Preset Editor
@interface CPSPresetVisualPreviewView : UIView
@property (nonatomic, copy) void (^onTapSlot)(NSInteger slotIndex); // 0=Primary, 1=Secondary, 2=Tertiary
- (void)updateWithPreset:(CPSFavoritePreset *)preset;
@end

@interface CPSPresetVisualPreviewView ()
@property (nonatomic, strong) UIView *screenFrame;
@property (nonatomic, strong) UIButton *slot0Btn;
@property (nonatomic, strong) UIButton *slot1Btn;
@property (nonatomic, strong) UIButton *slot2Btn;
@property (nonatomic, strong) UILabel *captionLabel;
@property (nonatomic, strong) CPSFavoritePreset *preset;
@end

@implementation CPSPresetVisualPreviewView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];

        _screenFrame = [[UIView alloc] initWithFrame:CGRectZero];
        _screenFrame.backgroundColor = [UIColor blackColor];
        _screenFrame.layer.cornerRadius = 14.0;
        _screenFrame.layer.borderWidth = 1.2;
        _screenFrame.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        _screenFrame.clipsToBounds = YES;
        [self addSubview:_screenFrame];

        _slot0Btn = [self makeSlotButtonWithTag:0];
        _slot1Btn = [self makeSlotButtonWithTag:1];
        _slot2Btn = [self makeSlotButtonWithTag:2];
        [_screenFrame addSubview:_slot0Btn];
        [_screenFrame addSubview:_slot1Btn];
        [_screenFrame addSubview:_slot2Btn];

        _captionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _captionLabel.textAlignment = NSTextAlignmentCenter;
        _captionLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
        _captionLabel.textColor = CPSOLEDTextMuted();
        _captionLabel.text = @"Xem trước tỷ lệ 8:3 — Chạm trực tiếp vào từng ô để đổi app / thẻ";
        [self addSubview:_captionLabel];
    }
    return self;
}

- (UIButton *)makeSlotButtonWithTag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.tag = tag;
    b.layer.cornerRadius = 9.0;
    b.layer.borderWidth = 1.1;
    b.titleLabel.numberOfLines = 3;
    b.titleLabel.textAlignment = NSTextAlignmentCenter;
    b.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.72;
    b.contentEdgeInsets = UIEdgeInsetsMake(4.0, 5.0, 4.0, 5.0);
    [b addTarget:self action:@selector(handleSlotTap:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)handleSlotTap:(UIButton *)sender {
    if (self.onTapSlot) self.onTapSlot(sender.tag);
}

- (void)styleSlotButton:(UIButton *)btn
                   kind:(CPSPresetSlotKind)kind
               bundleID:(NSString *)bundleID
          infoFieldMask:(uint32_t)mask
               roleHint:(NSString *)roleHint {
    if (kind == CPSPresetSlotNativeApp) {
        btn.backgroundColor = [UIColor colorWithRed:0.05 green:0.24 blue:0.20 alpha:0.96];
        btn.layer.borderColor = [UIColor colorWithRed:0.20 green:0.86 blue:0.64 alpha:0.80].CGColor;
        NSString *name = bundleID.length ? CPSFriendlyNameForBundleID(bundleID) : @"CarPlay gốc";
        [btn setTitle:[NSString stringWithFormat:@"%@\n%@", roleHint, name] forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    } else if (kind == CPSPresetSlotInfoWidget) {
        btn.backgroundColor = [UIColor colorWithRed:0.05 green:0.16 blue:0.35 alpha:0.98];
        btn.layer.borderColor = [UIColor colorWithRed:0.24 green:0.62 blue:1.0 alpha:0.82].CGColor;
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        if (mask & CPSInfoFieldClock24h) [parts addObject:@"14:16"];
        if (mask & CPSInfoFieldWeather) [parts addObject:@"28°C"];
        NSString *line1 = parts.count ? [parts componentsJoinedByString:@"  ·  "] : @"Thẻ Thông Tin";
        NSMutableArray<NSString *> *sub = [NSMutableArray array];
        if (mask & CPSInfoFieldSolarDate) [sub addObject:@"Dương lịch"];
        if (mask & CPSInfoFieldLunarDate) {
            NSString *sol = nil, *lun = nil;
            CPSFormatCurrentSolarAndLunarVN([NSDate date], &sol, &lun);
            [sub addObject:[NSString stringWithFormat:@"%@ ÂL", lun ?: @"Âm lịch"]];
        }
        if (mask & CPSInfoFieldPhoneThermal) [sub addObject:@"iPhone: Mát"];
        NSString *line2 = sub.count ? [sub componentsJoinedByString:@" · "] : @"Chạm để đổi";
        [btn setTitle:[NSString stringWithFormat:@"%@\n%@", line1, line2] forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor colorWithRed:0.96 green:0.98 blue:1.0 alpha:1.0] forState:UIControlStateNormal];
    } else if (kind == CPSPresetSlotMusicWidget) {
        btn.backgroundColor = [UIColor colorWithRed:0.05 green:0.15 blue:0.32 alpha:0.98];
        btn.layer.borderColor = [UIColor colorWithRed:0.24 green:0.62 blue:1.0 alpha:0.82].CGColor;
        [btn setTitle:@"♫ Thẻ Phát Nhạc\n⏮  ⏸  ⏭" forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor colorWithRed:0.78 green:0.92 blue:1.0 alpha:1.0] forState:UIControlStateNormal];
    } else {
        btn.backgroundColor = [UIColor colorWithRed:0.08 green:0.12 blue:0.20 alpha:0.96];
        btn.layer.borderColor = [UIColor colorWithRed:0.35 green:0.68 blue:1.0 alpha:0.55].CGColor;
        NSString *name = bundleID.length ? CPSFriendlyNameForBundleID(bundleID) : @"+ Chạm chọn app";
        [btn setTitle:[NSString stringWithFormat:@"%@\n%@", roleHint, name] forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    }
}

- (void)updateWithPreset:(CPSFavoritePreset *)preset {
    self.preset = [preset copy];
    [self.preset sanitizeInPlace];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat availW = MAX(220.0, w - 32.0);
    // Exact 8:3 (2.67:1) car screen ratio clamped nicely to header height
    CGFloat scrW = MIN(availW, 344.0);
    CGFloat scrH = round(scrW / 2.667);
    scrH = MIN(MAX(scrH, 108.0), 132.0);
    self.screenFrame.frame = CGRectMake(round((w - scrW) * 0.5), 10.0, scrW, scrH);
    self.captionLabel.frame = CGRectMake(16.0, CGRectGetMaxY(self.screenFrame.frame) + 6.0, w - 32.0, 18.0);

    CPSFavoritePreset *p = self.preset;
    if (!p) return;

    CGFloat pad = 5.0;
    CGFloat gap = 5.0;
    CGFloat innerW = scrW - pad * 2.0;
    CGFloat innerH = scrH - pad * 2.0;
    CGFloat splitW = round((innerW - gap) * p.splitRatio);
    CGFloat otherW = MAX(40.0, innerW - gap - splitW);

    CGRect leftR = CGRectMake(pad, pad, splitW, innerH);
    CGRect rightR = CGRectMake(pad + splitW + gap, pad, otherW, innerH);

    if (p.style == CPSPresetLayoutStyleBento3) {
        CGRect primaryR = p.primaryOnRight ? rightR : leftR;
        CGRect stackR = p.primaryOnRight ? leftR : rightR;
        CGFloat topH = round((stackR.size.height - gap) * p.bentoTopRatio);
        CGFloat botH = MAX(24.0, stackR.size.height - gap - topH);

        self.slot0Btn.hidden = NO;
        self.slot1Btn.hidden = NO;
        self.slot2Btn.hidden = NO;
        self.slot0Btn.frame = primaryR;
        self.slot1Btn.frame = CGRectMake(stackR.origin.x, stackR.origin.y, stackR.size.width, topH);
        self.slot2Btn.frame = CGRectMake(stackR.origin.x, stackR.origin.y + topH + gap, stackR.size.width, botH);

        [self styleSlotButton:self.slot0Btn kind:CPSPresetSlotNativeApp bundleID:p.primaryBundleID infoFieldMask:p.infoFieldMask roleHint:@"Ô Lớn · CarPlay gốc"];
        [self styleSlotButton:self.slot1Btn kind:p.slotSecondaryKind bundleID:p.secondaryBundleID infoFieldMask:p.infoFieldMask roleHint:@"Ô Trên"];
        [self styleSlotButton:self.slot2Btn kind:p.slotTertiaryKind bundleID:p.tertiaryBundleID infoFieldMask:p.infoFieldMask roleHint:@"Ô Dưới"];
    } else if (p.style == CPSPresetLayoutStyleHybrid) {
        CGRect primaryR = p.primaryOnRight ? rightR : leftR;
        CGRect secR = p.primaryOnRight ? leftR : rightR;
        self.slot0Btn.hidden = NO;
        self.slot1Btn.hidden = NO;
        self.slot2Btn.hidden = YES;
        self.slot0Btn.frame = primaryR;
        self.slot1Btn.frame = secR;

        [self styleSlotButton:self.slot0Btn kind:CPSPresetSlotNativeApp bundleID:p.primaryBundleID infoFieldMask:p.infoFieldMask roleHint:@"CarPlay gốc"];
        [self styleSlotButton:self.slot1Btn kind:p.slotSecondaryKind bundleID:p.secondaryBundleID infoFieldMask:p.infoFieldMask roleHint:@"UI Phone / Thẻ"];
    } else {
        self.slot0Btn.hidden = NO;
        self.slot1Btn.hidden = NO;
        self.slot2Btn.hidden = YES;
        self.slot0Btn.frame = leftR;
        self.slot1Btn.frame = rightR;

        [self styleSlotButton:self.slot0Btn kind:p.slotPrimaryKind bundleID:p.primaryBundleID infoFieldMask:p.infoFieldMask roleHint:@"Ô Trái"];
        [self styleSlotButton:self.slot1Btn kind:p.slotSecondaryKind bundleID:p.secondaryBundleID infoFieldMask:p.infoFieldMask roleHint:@"Ô Phải"];
    }
}

@end

@interface CPSFavoritePresetEditorController ()
@property (nonatomic, strong) CPSFavoritePreset *workingPreset;
@property (nonatomic, assign) NSInteger presetIndex;
@property (nonatomic, copy) void (^onSave)(CPSFavoritePreset *savedPreset);
@property (nonatomic, strong) CPSPresetVisualPreviewView *previewHeader;
@end

@implementation CPSFavoritePresetEditorController

- (instancetype)initWithPreset:(CPSFavoritePreset *)preset
                   presetIndex:(NSInteger)presetIndex
                        onSave:(void (^)(CPSFavoritePreset *savedPreset))onSave {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _workingPreset = preset ? [preset copy] : [CPSFavoritePreset newEmptyPresetWithIndex:(presetIndex + 1)];
        [_workingPreset sanitizeInPlace];
        _presetIndex = presetIndex;
        _onSave = [onSave copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = self.workingPreset.name ?: @"Chỉnh sửa Mẫu";

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Hủy"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(handleCancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu mẫu"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(handleSave)];
    self.navigationItem.rightBarButtonItem.tintColor = CPSOLEDEmerald();

    CGFloat w = self.view.bounds.size.width > 100.0 ? self.view.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
    _previewHeader = [[CPSPresetVisualPreviewView alloc] initWithFrame:CGRectMake(0, 0, w, 166.0)];
    __weak typeof(self) weakSelf = self;
    _previewHeader.onTapSlot = ^(NSInteger slotIdx) {
        [weakSelf openSlotPickerForSlotIndex:slotIdx];
    };
    self.tableView.tableHeaderView = _previewHeader;
    [self refreshPreviewAndTable];
}

- (void)refreshPreviewAndTable {
    [self.workingPreset sanitizeInPlace];
    self.title = self.workingPreset.name ?: @"Mẫu yêu thích";
    [self.previewHeader updateWithPreset:self.workingPreset];
    [self.tableView reloadData];
}

- (BOOL)presetUsesInfoWidget {
    CPSFavoritePreset *p = self.workingPreset;
    if (p.style == CPSPresetLayoutStyleBento3) {
        return (p.slotSecondaryKind == CPSPresetSlotInfoWidget || p.slotTertiaryKind == CPSPresetSlotInfoWidget);
    }
    if (p.style == CPSPresetLayoutStyleHybrid) {
        return (p.slotSecondaryKind == CPSPresetSlotInfoWidget);
    }
    return (p.slotPrimaryKind == CPSPresetSlotInfoWidget || p.slotSecondaryKind == CPSPresetSlotInfoWidget);
}

- (void)handleCancel {
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)handleSave {
    [self.workingPreset sanitizeInPlace];
    if (self.onSave) {
        self.onSave([self.workingPreset copy]);
    }
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)openRenameDialog {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đặt tên Mẫu yêu thích"
                                                                message:@"Tên ngắn sẽ hiện trực tiếp trong nút Bố cục trên xe."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    __weak typeof(self) weakSelf = self;
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = weakSelf.workingPreset.name;
        tf.placeholder = @"VD: Đi làm, Đường dài, Bento...";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đổi tên" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSString *txt = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (txt.length > 0) {
            weakSelf.workingPreset.name = txt;
            [weakSelf refreshPreviewAndTable];
        }
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)openSlotPickerForSlotIndex:(NSInteger)slotIndex {
    CPSFavoritePreset *p = self.workingPreset;
    BOOL nativeOnly = NO;
    NSString *title = @"Chọn nội dung ô";
    CPSPresetSlotKind curKind = CPSPresetSlotUIPhoneApp;
    NSString *curBid = @"";
    NSString *disallowed = @"";

    if (slotIndex == 0) {
        nativeOnly = (p.style == CPSPresetLayoutStyleBento3 || p.style == CPSPresetLayoutStyleHybrid);
        title = nativeOnly ? @"Ô Lớn — App CarPlay gốc" : @"Ô Trái — App / Thẻ";
        curKind = p.slotPrimaryKind;
        curBid = p.primaryBundleID;
        if (!nativeOnly && p.slotSecondaryKind == CPSPresetSlotUIPhoneApp) disallowed = p.secondaryBundleID;
    } else if (slotIndex == 1) {
        nativeOnly = NO;
        title = (p.style == CPSPresetLayoutStyleBento3) ? @"Ô Trên — App / Thẻ" : @"Ô Phải — App / Thẻ";
        curKind = p.slotSecondaryKind;
        curBid = p.secondaryBundleID;
        if (p.style == CPSPresetLayoutStyleBento3 && p.slotTertiaryKind == CPSPresetSlotUIPhoneApp) {
            disallowed = p.tertiaryBundleID;
        } else if (p.style == CPSPresetLayoutStyleDual && p.slotPrimaryKind == CPSPresetSlotUIPhoneApp) {
            disallowed = p.primaryBundleID;
        }
    } else {
        nativeOnly = NO;
        title = @"Ô Dưới — App / Thẻ";
        curKind = p.slotTertiaryKind;
        curBid = p.tertiaryBundleID;
        if (p.slotSecondaryKind == CPSPresetSlotUIPhoneApp) disallowed = p.secondaryBundleID;
    }

    __weak typeof(self) weakSelf = self;
    CPSPresetSlotPickerController *picker = [[CPSPresetSlotPickerController alloc]
        initWithTitle:title
           nativeOnly:nativeOnly
          currentKind:curKind
      currentBundleID:curBid
   disallowedBundleID:disallowed
             onSelect:^(CPSPresetSlotKind kind, NSString *bundleID) {
        CPSFavoritePresetEditorController *ss = weakSelf;
        if (!ss) return;
        if (slotIndex == 0) {
            ss.workingPreset.slotPrimaryKind = kind;
            ss.workingPreset.primaryBundleID = bundleID ?: @"";
        } else if (slotIndex == 1) {
            ss.workingPreset.slotSecondaryKind = kind;
            ss.workingPreset.secondaryBundleID = bundleID ?: @"";
        } else {
            ss.workingPreset.slotTertiaryKind = kind;
            ss.workingPreset.tertiaryBundleID = bundleID ?: @"";
        }
        [ss refreshPreviewAndTable];
    }];
    [self.navigationController pushViewController:picker animated:YES];
}

#pragma mark - Editor TableView

- (NSInteger)numberOfSectionsInTableView:(__unused UITableView *)tv {
    return [self presetUsesInfoWidget] ? 3 : 2;
}

- (NSString *)tableView:(__unused UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"KIỂU BỐ CỤC & TỶ LỆ";
    if (section == 1) return @"GÁN ỨNG DỤNG & THẺ VÀO TỪNG Ô";
    return @"TÙY BIẾN MỤC TRONG THẺ THÔNG TIN";
}

- (NSString *)tableView:(__unused UITableView *)tv titleForFooterInSection:(NSInteger)section {
    if (section == 1 && self.workingPreset.style == CPSPresetLayoutStyleBento3) {
        return @"Trong Bento 3 Ô, Ô Lớn luôn chạy App CarPlay gốc để tối ưu RAM 4GB cho iPhone 11 / 11 Pro Max; 2 ô xếp dọc có thể gắn tự do Thẻ Thông Tin, Thẻ Nhạc hoặc App UI Phone.";
    }
    if (section == 2) {
        return @"Nhiệt độ hiển thị ở đáy thẻ là mức nhiệt hiện tại của iPhone (Mát / Ấm / Nóng). Tắt bớt mục sẽ tự căn lại bố cục thẻ cho gọn đẹp.";
    }
    return nil;
}

- (NSInteger)tableView:(__unused UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return (self.workingPreset.style == CPSPresetLayoutStyleDual) ? 4 : 5;
    }
    if (section == 1) {
        return (self.workingPreset.style == CPSPresetLayoutStyleBento3) ? 3 : 2;
    }
    return 5;
}

- (CGFloat)tableView:(__unused UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0 && (indexPath.row == 1 || indexPath.row == 2 || indexPath.row == 3)) {
        if (indexPath.row == 1) return 68.0; // Style segmented
        if (self.workingPreset.style != CPSPresetLayoutStyleDual && indexPath.row == 2) return 64.0; // Side segmented
        if ((self.workingPreset.style == CPSPresetLayoutStyleDual && indexPath.row == 2) ||
            (self.workingPreset.style != CPSPresetLayoutStyleDual && indexPath.row == 3)) {
            return 66.0; // Ratio slider
        }
    }
    return 50.0;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    CPSFavoritePreset *p = self.workingPreset;

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.backgroundColor = CPSOLEDCardBg();
            cell.textLabel.text = @"Tên mẫu";
            cell.textLabel.textColor = CPSOLEDTextPrimary();
            cell.detailTextLabel.text = p.name;
            cell.detailTextLabel.textColor = CPSOLEDEmerald();
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (indexPath.row == 1) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.backgroundColor = CPSOLEDCardBg();
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 6.0, tv.bounds.size.width - 64.0, 18.0)];
            lbl.text = @"Kiểu bố cục";
            lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
            lbl.textColor = CPSOLEDTextMuted();
            [cell.contentView addSubview:lbl];

            UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Bento 3 Ô", @"Hybrid 2 Ô", @"Chia đôi 2 Ô"]];
            seg.frame = CGRectMake(16.0, 28.0, MAX(200.0, tv.bounds.size.width - 64.0), 30.0);
            seg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            seg.selectedSegmentTintColor = CPSOLEDEmerald();
            [seg setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor], NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold]} forState:UIControlStateSelected];
            [seg setTitleTextAttributes:@{NSForegroundColorAttributeName: CPSOLEDTextPrimary(), NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold]} forState:UIControlStateNormal];
            NSInteger selIdx = (p.style == CPSPresetLayoutStyleBento3) ? 0 : ((p.style == CPSPresetLayoutStyleHybrid) ? 1 : 2);
            seg.selectedSegmentIndex = selIdx;
            [seg addTarget:self action:@selector(handleStyleChanged:) forControlEvents:UIControlEventValueChanged];
            [cell.contentView addSubview:seg];
            return cell;
        }
        BOOL hasPrimarySideRow = (p.style != CPSPresetLayoutStyleDual);
        if (hasPrimarySideRow && indexPath.row == 2) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.backgroundColor = CPSOLEDCardBg();
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 6.0, tv.bounds.size.width - 64.0, 18.0)];
            lbl.text = @"Vị trí ô CarPlay gốc";
            lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
            lbl.textColor = CPSOLEDTextMuted();
            [cell.contentView addSubview:lbl];

            UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Bên Trái", @"Bên Phải"]];
            seg.frame = CGRectMake(16.0, 26.0, MAX(200.0, tv.bounds.size.width - 64.0), 28.0);
            seg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            seg.selectedSegmentTintColor = CPSOLEDSkyBlue();
            [seg setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor], NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold]} forState:UIControlStateSelected];
            [seg setTitleTextAttributes:@{NSForegroundColorAttributeName: CPSOLEDTextPrimary(), NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold]} forState:UIControlStateNormal];
            seg.selectedSegmentIndex = p.primaryOnRight ? 1 : 0;
            [seg addTarget:self action:@selector(handlePrimarySideChanged:) forControlEvents:UIControlEventValueChanged];
            [cell.contentView addSubview:seg];
            return cell;
        }

        NSInteger ratioRowIdx = hasPrimarySideRow ? 3 : 2;
        if (indexPath.row == ratioRowIdx) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.backgroundColor = CPSOLEDCardBg();
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            NSInteger pct = (NSInteger)llround(p.splitRatio * 100.0);
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 6.0, tv.bounds.size.width - 64.0, 18.0)];
            lbl.tag = 501;
            lbl.text = [NSString stringWithFormat:@"Tỷ lệ chia ngang: %ld%% / %ld%%", (long)pct, (long)(100 - pct)];
            lbl.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightSemibold];
            lbl.textColor = CPSOLEDTextPrimary();
            [cell.contentView addSubview:lbl];

            UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(16.0, 28.0, MAX(200.0, tv.bounds.size.width - 64.0), 30.0)];
            sl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            sl.minimumValue = 0.35f;
            sl.maximumValue = 0.70f;
            sl.value = (float)p.splitRatio;
            sl.minimumTrackTintColor = CPSOLEDEmerald();
            [sl addTarget:self action:@selector(handleRatioSliderChanged:) forControlEvents:UIControlEventValueChanged];
            [cell.contentView addSubview:sl];
            return cell;
        }

        // Last row in section 0: Auto-hide Dock toggle
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor = CPSOLEDCardBg();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"Tự động ẩn thanh Dock (full màn hình)";
        cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
        cell.textLabel.textColor = CPSOLEDTextPrimary();
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = p.autoHideDock;
        sw.onTintColor = CPSOLEDEmerald();
        [sw addTarget:self action:@selector(handleAutoHideDockToggled:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.backgroundColor = CPSOLEDCardBg();
        cell.textLabel.textColor = CPSOLEDTextPrimary();
        cell.detailTextLabel.textColor = CPSOLEDSkyBlue();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

        if (indexPath.row == 0) {
            if (p.style == CPSPresetLayoutStyleBento3) {
                cell.textLabel.text = @"Ô Lớn (CarPlay gốc)";
                cell.detailTextLabel.text = CPSPresetSlotSummaryText(CPSPresetSlotNativeApp, p.primaryBundleID);
                cell.detailTextLabel.textColor = CPSOLEDEmerald();
            } else if (p.style == CPSPresetLayoutStyleHybrid) {
                cell.textLabel.text = @"Ô CarPlay gốc";
                cell.detailTextLabel.text = CPSPresetSlotSummaryText(CPSPresetSlotNativeApp, p.primaryBundleID);
                cell.detailTextLabel.textColor = CPSOLEDEmerald();
            } else {
                cell.textLabel.text = @"Ô Trái";
                cell.detailTextLabel.text = CPSPresetSlotSummaryText(p.slotPrimaryKind, p.primaryBundleID);
            }
        } else if (indexPath.row == 1) {
            cell.textLabel.text = (p.style == CPSPresetLayoutStyleBento3) ? @"Ô Trên" : @"Ô Phải";
            cell.detailTextLabel.text = CPSPresetSlotSummaryText(p.slotSecondaryKind, p.secondaryBundleID);
        } else {
            cell.textLabel.text = @"Ô Dưới";
            cell.detailTextLabel.text = CPSPresetSlotSummaryText(p.slotTertiaryKind, p.tertiaryBundleID);
        }
        return cell;
    }

    // Section 2: 5 Info Card Field Switches
    static NSString *const kTitles[5] = {
        @"Giờ hiện tại (24h)",
        @"Thứ & Ngày Dương lịch",
        @"Ngày Âm lịch (hoa sen vàng)",
        @"Thời tiết & Vị trí GPS",
        @"Nhiệt độ iPhone hiện tại (Mát / Ấm / Nóng)"
    };
    static const uint32_t kBits[5] = {
        CPSInfoFieldClock24h,
        CPSInfoFieldSolarDate,
        CPSInfoFieldLunarDate,
        CPSInfoFieldWeather,
        CPSInfoFieldPhoneThermal
    };
    NSInteger r = indexPath.row;
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = CPSOLEDCardBg();
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = kTitles[r];
    cell.textLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    cell.textLabel.textColor = CPSOLEDTextPrimary();
    UISwitch *sw = [[UISwitch alloc] init];
    sw.tag = (NSInteger)kBits[r];
    sw.on = ((p.infoFieldMask & kBits[r]) != 0);
    sw.onTintColor = CPSOLEDSkyBlue();
    [sw addTarget:self action:@selector(handleInfoFieldToggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tv deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 0) {
        [self openRenameDialog];
    } else if (indexPath.section == 1) {
        [self openSlotPickerForSlotIndex:indexPath.row];
    }
}

- (void)handleStyleChanged:(UISegmentedControl *)seg {
    NSInteger idx = seg.selectedSegmentIndex;
    if (idx == 0) {
        self.workingPreset.style = CPSPresetLayoutStyleBento3;
        self.workingPreset.splitRatio = 0.58;
        self.workingPreset.autoHideDock = YES;
        self.workingPreset.slotPrimaryKind = CPSPresetSlotNativeApp;
        if (!self.workingPreset.primaryBundleID.length) self.workingPreset.primaryBundleID = @"com.google.Maps";
    } else if (idx == 1) {
        self.workingPreset.style = CPSPresetLayoutStyleHybrid;
        self.workingPreset.splitRatio = 0.50;
        self.workingPreset.slotPrimaryKind = CPSPresetSlotNativeApp;
    } else {
        self.workingPreset.style = CPSPresetLayoutStyleDual;
        self.workingPreset.splitRatio = 0.50;
        if (self.workingPreset.slotPrimaryKind == CPSPresetSlotNativeApp) {
            self.workingPreset.slotPrimaryKind = CPSPresetSlotUIPhoneApp;
            self.workingPreset.primaryBundleID = @"com.google.ios.youtube";
        }
    }
    [self refreshPreviewAndTable];
}

- (void)handlePrimarySideChanged:(UISegmentedControl *)seg {
    self.workingPreset.primaryOnRight = (seg.selectedSegmentIndex == 1);
    [self.previewHeader updateWithPreset:self.workingPreset];
}

- (void)handleRatioSliderChanged:(UISlider *)sl {
    CGFloat stepped = round(sl.value * 20.0) / 20.0;
    self.workingPreset.splitRatio = MIN(MAX(stepped, 0.35), 0.70);
    UIView *content = sl.superview;
    UILabel *lbl = (UILabel *)[content viewWithTag:501];
    if ([lbl isKindOfClass:[UILabel class]]) {
        NSInteger pct = (NSInteger)llround(self.workingPreset.splitRatio * 100.0);
        lbl.text = [NSString stringWithFormat:@"Tỷ lệ chia ngang: %ld%% / %ld%%", (long)pct, (long)(100 - pct)];
    }
    [self.previewHeader updateWithPreset:self.workingPreset];
}

- (void)handleAutoHideDockToggled:(UISwitch *)sw {
    self.workingPreset.autoHideDock = sw.isOn;
}

- (void)handleInfoFieldToggled:(UISwitch *)sw {
    uint32_t bit = (uint32_t)sw.tag;
    if (sw.isOn) {
        self.workingPreset.infoFieldMask |= bit;
    } else {
        self.workingPreset.infoFieldMask &= ~bit;
    }
    [self.previewHeader updateWithPreset:self.workingPreset];
}

@end

// Preset List Manager (up to 3 saved favorite presets)
@interface CPSFavoritePresetsListController ()
@property (nonatomic, strong) NSMutableArray<CPSFavoritePreset *> *presets;
@end

@implementation CPSFavoritePresetsListController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = @"Mẫu yêu thích";
    self.tableView.rowHeight = 62.0;

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(dismissSelf)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self
                                                                                           action:@selector(handleCreateNewPreset)];
    [self reloadPresets];
}

- (void)reloadPresets {
    [[CPSPreferences sharedInstance] reload];
    self.presets = [NSMutableArray array];
    for (CPSFavoritePreset *p in ([CPSPreferences sharedInstance].favoritePresets ?: @[])) {
        [self.presets addObject:[p copy]];
    }
    self.navigationItem.rightBarButtonItem.enabled = ((NSInteger)self.presets.count < kCPSMaxFavoritePresets);
    [self.tableView reloadData];
}

- (void)persistPresets {
    [[CPSPreferences sharedInstance] saveFavoritePresets:[self.presets copy]];
    CPSPostInternalPrefsChanged();
    self.navigationItem.rightBarButtonItem.enabled = ((NSInteger)self.presets.count < kCPSMaxFavoritePresets);
    [self.tableView reloadData];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)handleCreateNewPreset {
    if ((NSInteger)self.presets.count >= kCPSMaxFavoritePresets) {
        CPSShowOLEDToast(self, @"Đã đủ 3/3 mẫu", @"Vuốt trái để xóa bớt mẫu cũ trước khi tạo thêm.");
        return;
    }
    NSInteger nextIdx = (NSInteger)self.presets.count;
    CPSFavoritePreset *fresh = [CPSFavoritePreset newEmptyPresetWithIndex:(nextIdx + 1)];
    __weak typeof(self) weakSelf = self;
    CPSFavoritePresetEditorController *editor = [[CPSFavoritePresetEditorController alloc]
        initWithPreset:fresh
           presetIndex:nextIdx
                onSave:^(CPSFavoritePreset *savedPreset) {
        CPSFavoritePresetsListController *ss = weakSelf;
        if (!ss || !savedPreset) return;
        [ss.presets addObject:savedPreset];
        [ss persistPresets];
    }];
    [self.navigationController pushViewController:editor animated:YES];
}

- (void)handleAddDefaultBentoSample {
    if ((NSInteger)self.presets.count >= kCPSMaxFavoritePresets) return;
    CPSFavoritePreset *sample = [CPSFavoritePreset defaultBentoSamplePreset];
    sample.presetID = [[NSUUID UUID] UUIDString];
    [self.presets addObject:sample];
    [self persistPresets];
}

- (NSInteger)numberOfSectionsInTableView:(__unused UITableView *)tv {
    return 2;
}

- (NSString *)tableView:(__unused UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    if (section == 0) {
        return [NSString stringWithFormat:@"DANH SÁCH MẪU ĐÃ LƯU (%lu / %d)", (unsigned long)self.presets.count, kCPSMaxFavoritePresets];
    }
    return @"THÊM MẪU MỚI";
}

- (NSString *)tableView:(__unused UITableView *)tv titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"Chạm vào mẫu để chỉnh sửa trực quan; vuốt sang trái để xóa. Các mẫu đã lưu sẽ xuất hiện ngay trong menu Bố cục trên màn hình CarPlay.";
    }
    return nil;
}

- (NSInteger)tableView:(__unused UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return MAX(1, (NSInteger)self.presets.count);
    return ((NSInteger)self.presets.count < kCPSMaxFavoritePresets) ? 2 : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        if (self.presets.count == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.backgroundColor = CPSOLEDCardBg();
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"Chưa có mẫu nào — bấm \"+ Tạo Mẫu yêu thích mới\" bên dưới";
            cell.textLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
            cell.textLabel.textColor = CPSOLEDTextMuted();
            cell.textLabel.numberOfLines = 2;
            return cell;
        }
        CPSFavoritePreset *p = self.presets[(NSUInteger)indexPath.row];
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.backgroundColor = CPSOLEDCardBg();
        cell.textLabel.text = [NSString stringWithFormat:@"★ %@", p.name ?: @"Mẫu"];
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightBold];
        cell.textLabel.textColor = CPSOLEDTextPrimary();

        NSString *desc = nil;
        if (p.style == CPSPresetLayoutStyleBento3) {
            desc = [NSString stringWithFormat:@"Bento 3 Ô · %@ | %@ + %@",
                    CPSPresetSlotSummaryText(CPSPresetSlotNativeApp, p.primaryBundleID),
                    CPSPresetSlotSummaryText(p.slotSecondaryKind, p.secondaryBundleID),
                    CPSPresetSlotSummaryText(p.slotTertiaryKind, p.tertiaryBundleID)];
        } else if (p.style == CPSPresetLayoutStyleHybrid) {
            desc = [NSString stringWithFormat:@"Hybrid · %@ | %@",
                    CPSPresetSlotSummaryText(CPSPresetSlotNativeApp, p.primaryBundleID),
                    CPSPresetSlotSummaryText(p.slotSecondaryKind, p.secondaryBundleID)];
        } else {
            desc = [NSString stringWithFormat:@"Chia đôi · %@ | %@",
                    CPSPresetSlotSummaryText(p.slotPrimaryKind, p.primaryBundleID),
                    CPSPresetSlotSummaryText(p.slotSecondaryKind, p.secondaryBundleID)];
        }
        cell.detailTextLabel.text = desc;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11.5];
        cell.detailTextLabel.textColor = CPSOLEDTextMuted();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    // Section 1: Actions
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = CPSOLEDCardBg();
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightBold];
    if ((NSInteger)self.presets.count >= kCPSMaxFavoritePresets) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"Đã đạt tối đa 3 / 3 mẫu (vuốt trái mẫu cũ để xóa)";
        cell.textLabel.textColor = CPSOLEDTextMuted();
        cell.textLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
        return cell;
    }
    if (indexPath.row == 0) {
        cell.textLabel.text = @"Tạo Mẫu yêu thích mới";
        cell.textLabel.textColor = CPSOLEDEmerald();
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightBold];
        cell.imageView.image = [UIImage systemImageNamed:@"plus.circle.fill" withConfiguration:cfg];
        cell.imageView.tintColor = CPSOLEDEmerald();
    } else {
        cell.textLabel.text = @"Thêm nhanh Mẫu Bento chuẩn (Bản đồ + Thông Tin + Nhạc)";
        cell.textLabel.textColor = CPSOLEDSkyBlue();
        cell.textLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        cell.imageView.image = [UIImage systemImageNamed:@"sparkles.rectangle.stack.fill" withConfiguration:cfg];
        cell.imageView.tintColor = CPSOLEDSkyBlue();
    }
    return cell;
}

- (BOOL)tableView:(__unused UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return (indexPath.section == 0 && self.presets.count > 0);
}

- (void)tableView:(__unused UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.section == 0 && indexPath.row < (NSInteger)self.presets.count) {
        [self.presets removeObjectAtIndex:(NSUInteger)indexPath.row];
        [self persistPresets];
    }
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tv deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && self.presets.count > 0) {
        NSInteger idx = indexPath.row;
        CPSFavoritePreset *existing = self.presets[(NSUInteger)idx];
        __weak typeof(self) weakSelf = self;
        CPSFavoritePresetEditorController *editor = [[CPSFavoritePresetEditorController alloc]
            initWithPreset:existing
               presetIndex:idx
                    onSave:^(CPSFavoritePreset *savedPreset) {
            CPSFavoritePresetsListController *ss = weakSelf;
            if (!ss || !savedPreset || idx >= (NSInteger)ss.presets.count) return;
            ss.presets[(NSUInteger)idx] = savedPreset;
            [ss persistPresets];
        }];
        [self.navigationController pushViewController:editor animated:YES];
    } else if (indexPath.section == 1 && (NSInteger)self.presets.count < kCPSMaxFavoritePresets) {
        if (indexPath.row == 0) {
            [self handleCreateNewPreset];
        } else {
            [self handleAddDefaultBentoSample];
        }
    }
}

@end

#pragma mark - 8. Modal: Quản Lý Ứng Dụng Hiển Thị Trên CarPlay (Ẩn/Hiện & Sắp Xếp Trang 1, 2, 3)

@interface CPSCarPlayManagedAppItem : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UIImage *iconImage;
@property (nonatomic, assign) BOOL isNativeCarPlay;
@property (nonatomic, assign) NSInteger defaultRank;
@end

@implementation CPSCarPlayManagedAppItem
@end

static NSSet<NSString *> *CPSManagerKnownNativeBundleIDs(void) {
    static NSSet<NSString *> *sSet = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sSet = [NSSet setWithArray:@[
            @"com.apple.Maps",
            @"com.apple.Music",
            @"com.apple.MobileSMS",
            @"com.apple.mobilephone",
            @"com.apple.mobilecal",
            @"com.apple.CarPlaySettings",
            @"com.apple.podcasts",
            @"com.apple.iBooks",
            @"com.google.Maps",
            @"com.waze.iphone",
            @"vn.vietmap.live",
            @"com.vietmap.live",
            @"com.spotify.client",
            @"vn.com.vng.zingmp3",
            @"vn.com.vng.zalo",
            @"com.soundcloud.TouchApp",
            @"com.nhaccuatui.nct"
        ]];
    });
    return sSet;
}

static NSInteger CPSManagerDefaultPriorityRank(NSString *bid, BOOL isNative) {
    static NSArray<NSString *> *sOrder = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sOrder = @[
            @"vn.vietmap.live",
            @"com.vietmap.live",
            @"com.google.Maps",
            @"com.google.ios.youtube",
            @"com.waze.iphone",
            @"com.apple.Maps",
            @"com.apple.mobilephone",
            @"com.apple.MobileSMS",
            @"com.apple.Music",
            @"com.zhiliaoapp.musically",
            @"com.ss.iphone.ugc.Ame",
            @"com.apple.mobilesafari",
            @"vn.com.vng.zalo",
            @"com.spotify.client",
            @"vn.com.vng.zingmp3",
            @"com.apple.mobilecal",
            @"com.apple.CarPlaySettings"
        ];
    });
    NSUInteger idx = [sOrder indexOfObject:bid];
    if (idx != NSNotFound) return (NSInteger)idx;
    return isNative ? 100 : 200;
}

static UIImage *CPSManagerFallbackIconForBundleID(NSString *bid) {
    NSString *sym = @"app.fill";
    UIColor *bg = [UIColor colorWithRed:0.18 green:0.24 blue:0.34 alpha:1.0];
    if ([bid isEqualToString:@"com.apple.CarPlaySettings"]) {
        sym = @"gearshape.fill";
        bg = [UIColor colorWithRed:0.34 green:0.38 blue:0.44 alpha:1.0];
    } else if ([bid isEqualToString:@"com.apple.mobilephone"]) {
        sym = @"phone.fill";
        bg = [UIColor systemGreenColor];
    } else if ([bid isEqualToString:@"com.apple.MobileSMS"]) {
        sym = @"message.fill";
        bg = [UIColor systemGreenColor];
    } else if ([bid isEqualToString:@"com.apple.Music"]) {
        sym = @"music.note";
        bg = [UIColor systemPinkColor];
    } else if ([bid isEqualToString:@"com.apple.Maps"] || [bid isEqualToString:@"com.google.Maps"]) {
        sym = @"map.fill";
        bg = [UIColor systemBlueColor];
    } else if ([bid isEqualToString:@"com.apple.mobilecal"]) {
        sym = @"calendar";
        bg = [UIColor systemRedColor];
    }
    CGSize sz = CGSizeMake(36.0, 36.0);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 0.0);
    UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:8.5];
    [bg setFill];
    [bp fill];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:18.0 weight:UIImageSymbolWeightSemibold];
    UIImage *glyph = [[UIImage systemImageNamed:sym withConfiguration:cfg] imageWithTintColor:[UIColor whiteColor]
                                                                                renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (glyph) {
        CGSize gs = glyph.size;
        [glyph drawInRect:CGRectMake((sz.width - gs.width) * 0.5, (sz.height - gs.height) * 0.5, gs.width, gs.height)];
    }
    UIImage *outImg = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return outImg;
}

static NSString *CPSManagerFriendlyNameForBundleID(NSString *bid) {
    if ([bid isEqualToString:@"com.apple.CarPlaySettings"]) return @"Cài đặt CarPlay";
    if ([bid isEqualToString:@"com.apple.mobilephone"]) return @"Điện thoại";
    if ([bid isEqualToString:@"com.apple.MobileSMS"]) return @"Tin nhắn";
    if ([bid isEqualToString:@"com.apple.Music"]) return @"Nhạc";
    if ([bid isEqualToString:@"com.apple.Maps"]) return @"Bản đồ Apple";
    if ([bid isEqualToString:@"com.apple.mobilecal"]) return @"Lịch";
    if ([bid isEqualToString:@"com.apple.mobilesafari"]) return @"Safari";
    return CPSFriendlyNameForBundleID(bid);
}

@interface CPSCarPlayAppsManagerModalController ()
@property (nonatomic, strong) NSMutableArray<CPSCarPlayManagedAppItem *> *visibleApps;
@property (nonatomic, strong) NSMutableArray<CPSCarPlayManagedAppItem *> *hiddenApps;
@property (nonatomic, strong) NSArray<CPSCarPlayManagedAppItem *> *filteredSearchApps;
@property (nonatomic, strong) NSMutableSet<NSString *> *hiddenSet;
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UILabel *summaryLabel;
@end

@implementation CPSCarPlayAppsManagerModalController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    CPSStyleOLEDTable(self);
    self.title = @"Ứng Dụng Trên CarPlay";
    self.tableView.rowHeight = 58.0;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    _visibleApps = [NSMutableArray array];
    _hiddenApps = [NSMutableArray array];
    _filteredSearchApps = @[];
    _hiddenSet = [NSMutableSet set];
    _searchQuery = @"";

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self
                                                                            action:@selector(dismissSelf)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Tùy chọn"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(showQuickOptions)];

    [self setupHeaderControls];
    [self reloadCatalogFromPreferences];
    self.tableView.editing = YES;
}

- (void)setupHeaderControls {
    CGFloat w = self.view.bounds.size.width > 100.0 ? self.view.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
    UIView *hdr = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 102.0)];
    hdr.backgroundColor = CPSOLEDBlack();

    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(8.0, 2.0, w - 16.0, 46.0)];
    _searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _searchBar.searchBarStyle = UISearchBarStyleMinimal;
    _searchBar.barStyle = UIBarStyleBlack;
    _searchBar.placeholder = @"Tìm tên ứng dụng hoặc Bundle ID...";
    _searchBar.delegate = self;
    _searchBar.tintColor = CPSOLEDEmerald();
    [hdr addSubview:_searchBar];

    _summaryLabel = [[UILabel alloc] initWithFrame:CGRectMake(20.0, 50.0, w - 40.0, 46.0)];
    _summaryLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _summaryLabel.numberOfLines = 2;
    _summaryLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    _summaryLabel.textColor = CPSOLEDTextMuted();
    [hdr addSubview:_summaryLabel];

    self.tableView.tableHeaderView = hdr;
}

- (BOOL)isSearching {
    return (self.searchQuery.length > 0);
}

- (void)updateSummaryBanner {
    NSUInteger visCnt = self.visibleApps.count;
    NSUInteger hidCnt = self.hiddenApps.count;
    NSUInteger pages = (visCnt == 0) ? 0 : ((visCnt + 7) / 8);
    if (visCnt == 0) {
        self.summaryLabel.text = [NSString stringWithFormat:
            @"Đang ẩn toàn bộ %lu ứng dụng. Bật ít nhất 1 app để hiện trên CarPlay.",
            (unsigned long)hidCnt];
        self.summaryLabel.textColor = [UIColor systemOrangeColor];
    } else {
        self.summaryLabel.text = [NSString stringWithFormat:
            @"Đang hiện %lu app (%lu trang • lưới 2×4) · Đã ẩn %lu\nGạt công tắc để ẩn/hiện • Kéo ☰ để xếp vị trí Trang 1, 2, 3.",
            (unsigned long)visCnt, (unsigned long)pages, (unsigned long)hidCnt];
        self.summaryLabel.textColor = CPSOLEDTextMuted();
    }
}

- (void)reloadCatalogFromPreferences {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    [prefs reload];

    NSSet<NSString *> *excludedSet = [NSSet setWithArray:prefs.excludedBundleIDs ?: @[]];
    self.hiddenSet = [NSMutableSet setWithArray:prefs.carPlayHiddenBundleIDs ?: @[]];
    NSArray<NSString *> *savedOrder = prefs.carPlayAppOrderBundleIDs ?: @[];
    NSMutableDictionary<NSString *, NSNumber *> *orderMap = [NSMutableDictionary dictionaryWithCapacity:savedOrder.count];
    for (NSUInteger i = 0; i < savedOrder.count; i++) {
        orderMap[savedOrder[i]] = @(i);
    }

    NSMutableSet<NSString *> *nativeSet = [NSMutableSet setWithSet:CPSManagerKnownNativeBundleIDs()];
    if (prefs.cachedNativeCarPlayBundleIDs.count > 0) {
        [nativeSet addObjectsFromArray:prefs.cachedNativeCarPlayBundleIDs];
    }

    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    id ws = CPSSafeInvoke(wsCls, @"defaultWorkspace");
    NSArray *proxies = CPSSafeInvoke(ws, @"allInstalledApplications");

    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    BOOL hasIconSel = [[UIImage class] respondsToSelector:iconSel];
    CGFloat scale = [UIScreen mainScreen].scale;

    NSMutableDictionary<NSString *, CPSCarPlayManagedAppItem *> *byBundle = [NSMutableDictionary dictionary];

    for (id p in proxies) {
        NSString *bid = CPSAllowedHomeScreenBundleIDFromProxy(p, excludedSet);
        if (!bid.length) continue;

        BOOL isNative = [nativeSet containsObject:bid];
        NSString *name = CPSSafeInvoke(p, @"localizedName");
        if (!name.length) name = CPSManagerFriendlyNameForBundleID(bid);

        UIImage *icon = nil;
        if (hasIconSel) {
            icon = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)([UIImage class], iconSel, bid, 0, scale);
        }
        if (!icon) icon = CPSManagerFallbackIconForBundleID(bid);

        CPSCarPlayManagedAppItem *item = [[CPSCarPlayManagedAppItem alloc] init];
        item.bundleID = bid;
        item.displayName = name;
        item.iconImage = icon;
        item.isNativeCarPlay = isNative;
        item.defaultRank = CPSManagerDefaultPriorityRank(bid, isNative);
        byBundle[bid] = item;
    }

    NSMutableArray<CPSCarPlayManagedAppItem *> *vis = [NSMutableArray array];
    NSMutableArray<CPSCarPlayManagedAppItem *> *hid = [NSMutableArray array];
    for (CPSCarPlayManagedAppItem *item in [byBundle allValues]) {
        if ([self.hiddenSet containsObject:item.bundleID]) {
            [hid addObject:item];
        } else {
            [vis addObject:item];
        }
    }

    [vis sortUsingComparator:^NSComparisonResult(CPSCarPlayManagedAppItem *a, CPSCarPlayManagedAppItem *b) {
        NSNumber *oa = orderMap[a.bundleID];
        NSNumber *ob = orderMap[b.bundleID];
        if (oa && ob && oa.unsignedIntegerValue != ob.unsignedIntegerValue) {
            return (oa.unsignedIntegerValue < ob.unsignedIntegerValue) ? NSOrderedAscending : NSOrderedDescending;
        }
        if (oa && !ob) return NSOrderedAscending;
        if (!oa && ob) return NSOrderedDescending;
        if (a.defaultRank != b.defaultRank) {
            return (a.defaultRank < b.defaultRank) ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    [hid sortUsingComparator:^NSComparisonResult(CPSCarPlayManagedAppItem *a, CPSCarPlayManagedAppItem *b) {
        if (a.defaultRank != b.defaultRank) {
            return (a.defaultRank < b.defaultRank) ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    self.visibleApps = vis;
    self.hiddenApps = hid;
    [self rebuildSearchResults];
    [self updateSummaryBanner];
    [self.tableView reloadData];
}

- (void)rebuildSearchResults {
    if (!self.searchQuery.length) {
        self.filteredSearchApps = @[];
        return;
    }
    NSString *q = self.searchQuery.lowercaseString;
    NSMutableArray<CPSCarPlayManagedAppItem *> *matches = [NSMutableArray array];
    for (CPSCarPlayManagedAppItem *item in self.visibleApps) {
        if ([item.displayName.lowercaseString containsString:q] || [item.bundleID.lowercaseString containsString:q]) {
            [matches addObject:item];
        }
    }
    for (CPSCarPlayManagedAppItem *item in self.hiddenApps) {
        if ([item.displayName.lowercaseString containsString:q] || [item.bundleID.lowercaseString containsString:q]) {
            [matches addObject:item];
        }
    }
    self.filteredSearchApps = matches;
}

- (void)persistCurrentState {
    NSMutableArray<NSString *> *orderedVis = [NSMutableArray arrayWithCapacity:self.visibleApps.count];
    for (CPSCarPlayManagedAppItem *item in self.visibleApps) {
        [orderedVis addObject:item.bundleID];
    }
    NSArray<NSString *> *hiddenList = [[self.hiddenSet allObjects] sortedArrayUsingSelector:@selector(compare:)];
    [[CPSPreferences sharedInstance] saveCarPlayAppVisibilityHidden:hiddenList order:orderedVis];
    CPSPostInternalPrefsChanged();
    [self updateSummaryBanner];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)showQuickOptions {
    __weak typeof(self) weakSelf = self;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Tùy chọn nhanh danh sách App"
                                                                message:@"Thay đổi có hiệu lực ngay trên Màn hình chính & bảng Đổi app CarPlay."
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    [ac addAction:[UIAlertAction actionWithTitle:@"Hiện tất cả ứng dụng" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        CPSCarPlayAppsManagerModalController *ss = weakSelf;
        if (!ss) return;
        [ss.hiddenSet removeAllObjects];
        [ss.visibleApps addObjectsFromArray:ss.hiddenApps];
        [ss.hiddenApps removeAllObjects];
        [ss persistCurrentState];
        [ss rebuildSearchResults];
        [ss.tableView reloadData];
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"Chỉ giữ app CarPlay gốc" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        CPSCarPlayAppsManagerModalController *ss = weakSelf;
        if (!ss) return;
        NSMutableArray<CPSCarPlayManagedAppItem *> *all = [NSMutableArray arrayWithArray:ss.visibleApps];
        [all addObjectsFromArray:ss.hiddenApps];
        [ss.visibleApps removeAllObjects];
        [ss.hiddenApps removeAllObjects];
        [ss.hiddenSet removeAllObjects];
        for (CPSCarPlayManagedAppItem *it in all) {
            if (it.isNativeCarPlay) {
                [ss.visibleApps addObject:it];
            } else {
                [ss.hiddenApps addObject:it];
                [ss.hiddenSet addObject:it.bundleID];
            }
        }
        [ss persistCurrentState];
        [ss rebuildSearchResults];
        [ss.tableView reloadData];
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"Chỉ giữ 8 app đầu tiên (gọn 1 trang)" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        CPSCarPlayAppsManagerModalController *ss = weakSelf;
        if (!ss) return;
        while (ss.visibleApps.count > 8) {
            CPSCarPlayManagedAppItem *it = [ss.visibleApps lastObject];
            [ss.visibleApps removeLastObject];
            [ss.hiddenSet addObject:it.bundleID];
            [ss.hiddenApps insertObject:it atIndex:0];
        }
        [ss persistCurrentState];
        [ss rebuildSearchResults];
        [ss.tableView reloadData];
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"Ẩn tất cả (tự chọn lại)" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        CPSCarPlayAppsManagerModalController *ss = weakSelf;
        if (!ss) return;
        for (CPSCarPlayManagedAppItem *it in ss.visibleApps) {
            [ss.hiddenSet addObject:it.bundleID];
            [ss.hiddenApps addObject:it];
        }
        [ss.visibleApps removeAllObjects];
        [ss.hiddenApps sortUsingComparator:^NSComparisonResult(CPSCarPlayManagedAppItem *a1, CPSCarPlayManagedAppItem *b1) {
            if (a1.defaultRank != b1.defaultRank) return (a1.defaultRank < b1.defaultRank) ? NSOrderedAscending : NSOrderedDescending;
            return [a1.displayName localizedCaseInsensitiveCompare:b1.displayName];
        }];
        [ss persistCurrentState];
        [ss rebuildSearchResults];
        [ss.tableView reloadData];
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"Khôi phục thứ tự & hiển thị mặc định" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        CPSCarPlayAppsManagerModalController *ss = weakSelf;
        if (!ss) return;
        [[CPSPreferences sharedInstance] saveCarPlayAppVisibilityHidden:@[] order:@[]];
        CPSPostInternalPrefsChanged();
        [ss reloadCatalogFromPreferences];
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    if (ac.popoverPresentationController) {
        ac.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    }
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - UISearchBarDelegate

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    self.searchQuery = [searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    BOOL searching = [self isSearching];
    if (self.tableView.editing == searching) {
        [self.tableView setEditing:!searching animated:NO];
    }
    [self rebuildSearchResults];
    [self.tableView reloadData];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

#pragma mark - UITableViewDataSource & Reorder

- (NSInteger)numberOfSectionsInTableView:(__unused UITableView *)tableView {
    return [self isSearching] ? 1 : 2;
}

- (NSInteger)tableView:(__unused UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ([self isSearching]) {
        return (NSInteger)self.filteredSearchApps.count;
    }
    return (section == 0) ? (NSInteger)self.visibleApps.count : (NSInteger)self.hiddenApps.count;
}

- (NSString *)tableView:(__unused UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self isSearching]) {
        return [NSString stringWithFormat:@"Kết quả tìm kiếm (%lu)", (unsigned long)self.filteredSearchApps.count];
    }
    if (section == 0) {
        NSUInteger pages = (self.visibleApps.count == 0) ? 0 : ((self.visibleApps.count + 7) / 8);
        return [NSString stringWithFormat:@"ĐANG HIỂN THỊ TRÊN CARPLAY (%lu APP • %lu TRANG) — KÉO ☰ ĐỂ XẾP",
                (unsigned long)self.visibleApps.count, (unsigned long)pages];
    }
    return [NSString stringWithFormat:@"ĐÃ ẨN KHỎI MÀN HÌNH CHÍNH & ĐỔI APP (%lu)", (unsigned long)self.hiddenApps.count];
}

- (NSString *)tableView:(__unused UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (![self isSearching] && section == 0) {
        return @"8 ứng dụng đầu tiên (Ô 1 → Ô 8) xuất hiện ngay tại Trang 1 khi cắm CarPlay vào ô tô. Thứ tự này cũng được áp dụng trong bảng chọn Đổi app.";
    }
    return nil;
}

- (BOOL)tableView:(__unused UITableView *)tableView canEditRowAtIndexPath:(__unused NSIndexPath *)indexPath {
    return ![self isSearching];
}

- (UITableViewCellEditingStyle)tableView:(__unused UITableView *)tableView editingStyleForRowAtIndexPath:(__unused NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(__unused UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(__unused NSIndexPath *)indexPath {
    return NO;
}

- (BOOL)tableView:(__unused UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return (![self isSearching] && indexPath.section == 0);
}

- (NSIndexPath *)tableView:(__unused UITableView *)tableView
targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)sourceIndexPath
       toProposedIndexPath:(NSIndexPath *)proposedDestinationIndexPath {
    if (proposedDestinationIndexPath.section != 0) {
        NSInteger lastRow = MAX((NSInteger)0, (NSInteger)self.visibleApps.count - 1);
        return [NSIndexPath indexPathForRow:lastRow inSection:0];
    }
    return proposedDestinationIndexPath;
}

- (void)tableView:(__unused UITableView *)tableView
moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
      toIndexPath:(NSIndexPath *)destinationIndexPath {
    if (sourceIndexPath.section != 0 || destinationIndexPath.section != 0) return;
    if (sourceIndexPath.row == destinationIndexPath.row) return;
    if (sourceIndexPath.row >= (NSInteger)self.visibleApps.count || destinationIndexPath.row >= (NSInteger)self.visibleApps.count) return;

    CPSCarPlayManagedAppItem *moved = self.visibleApps[(NSUInteger)sourceIndexPath.row];
    [self.visibleApps removeObjectAtIndex:(NSUInteger)sourceIndexPath.row];
    [self.visibleApps insertObject:moved atIndex:(NSUInteger)destinationIndexPath.row];

    [self persistCurrentState];
    // Refresh live "Trang X · Ô Y" subtitles smoothly after drop completes
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    });
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CPManagedAppCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"CPManagedAppCell"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = CPSOLEDCardBg();
        cell.imageView.layer.cornerRadius = 8.0;
        cell.imageView.clipsToBounds = YES;
    }

    CPSCarPlayManagedAppItem *item = nil;
    BOOL isVisible = YES;
    NSInteger visIdx = NSNotFound;

    if ([self isSearching]) {
        item = self.filteredSearchApps[(NSUInteger)indexPath.row];
        isVisible = ![self.hiddenSet containsObject:item.bundleID];
        if (isVisible) {
            NSUInteger idx = [self.visibleApps indexOfObject:item];
            visIdx = (idx == NSNotFound) ? NSNotFound : (NSInteger)idx;
        }
    } else if (indexPath.section == 0) {
        item = self.visibleApps[(NSUInteger)indexPath.row];
        isVisible = YES;
        visIdx = indexPath.row;
    } else {
        item = self.hiddenApps[(NSUInteger)indexPath.row];
        isVisible = NO;
    }

    cell.textLabel.text = item.displayName;
    cell.textLabel.textColor = isVisible ? CPSOLEDTextPrimary() : CPSOLEDTextMuted();
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];

    NSString *kindTag = item.isNativeCarPlay ? @"CarPlay gốc" : @"UI Phone";
    if (isVisible && visIdx != NSNotFound) {
        NSInteger page = (visIdx / 8) + 1;
        NSInteger slot = (visIdx % 8) + 1;
        cell.detailTextLabel.text = [NSString stringWithFormat:@"Trang %ld · Ô %ld  •  %@", (long)page, (long)slot, kindTag];
        cell.detailTextLabel.textColor = (page == 1)
            ? (item.isNativeCarPlay ? CPSOLEDEmerald() : CPSOLEDSkyBlue())
            : CPSOLEDTextMuted();
    } else {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"Đã ẩn  •  %@", kindTag];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.46 alpha:1.0];
    }
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];

    cell.imageView.image = item.iconImage ?: CPSManagerFallbackIconForBundleID(item.bundleID);
    cell.imageView.alpha = isVisible ? 1.0 : 0.45;
    cell.showsReorderControl = (![self isSearching] && indexPath.section == 0);

    UISwitch *sw = [cell.editingAccessoryView isKindOfClass:[UISwitch class]]
        ? (UISwitch *)cell.editingAccessoryView
        : ([cell.accessoryView isKindOfClass:[UISwitch class]] ? (UISwitch *)cell.accessoryView : [[UISwitch alloc] initWithFrame:CGRectZero]);
    sw.onTintColor = CPSOLEDEmerald();
    sw.on = isVisible;
    sw.accessibilityIdentifier = item.bundleID;
    [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    [sw addTarget:self action:@selector(handleVisibilitySwitch:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    cell.editingAccessoryView = sw;

    return cell;
}

- (void)handleVisibilitySwitch:(UISwitch *)sw {
    NSString *bid = sw.accessibilityIdentifier;
    if (!bid.length) return;

    if (sw.isOn) {
        [self.hiddenSet removeObject:bid];
        CPSCarPlayManagedAppItem *found = nil;
        for (NSUInteger i = 0; i < self.hiddenApps.count; i++) {
            if ([self.hiddenApps[i].bundleID isEqualToString:bid]) {
                found = self.hiddenApps[i];
                [self.hiddenApps removeObjectAtIndex:i];
                break;
            }
        }
        if (found) {
            [self.visibleApps addObject:found];
        }
    } else {
        [self.hiddenSet addObject:bid];
        CPSCarPlayManagedAppItem *found = nil;
        for (NSUInteger i = 0; i < self.visibleApps.count; i++) {
            if ([self.visibleApps[i].bundleID isEqualToString:bid]) {
                found = self.visibleApps[i];
                [self.visibleApps removeObjectAtIndex:i];
                break;
            }
        }
        if (found) {
            [self.hiddenApps insertObject:found atIndex:0];
        }
    }

    [self persistCurrentState];
    if ([self isSearching]) {
        [self rebuildSearchResults];
    }
    [self.tableView reloadData];
}

@end

#pragma mark - 3D Standby Screen Settings Modal (Tucson 2025 White + Custom Photo + Entertainment Slot)

@interface CPSStandbySettingsModalController ()
@property (nonatomic, strong) UIView *previewHeaderView;
@property (nonatomic, strong) CAGradientLayer *previewGradLayer;
@property (nonatomic, strong) UILabel *previewGreetingLabel;
@property (nonatomic, strong) UIImageView *previewCarImageView;
@property (nonatomic, strong) UILabel *previewBadgeLabel;
@end

@implementation CPSStandbySettingsModalController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Màn hình chờ 3D";
    CPSStyleOLEDTable(self);

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(handleDone)];
    self.navigationItem.rightBarButtonItem.tintColor = CPSOLEDEmerald();

    [self buildPreviewHeader];
    [self refreshPreview];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[CPSPreferences sharedInstance] reload];
    [self refreshPreview];
    [self.tableView reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.previewHeaderView && self.previewGradLayer) {
        UIView *card = self.previewHeaderView.subviews.firstObject;
        if (card) {
            self.previewGradLayer.frame = card.bounds;
        }
    }
}

- (void)handleDone {
    CPSPostInternalPrefsChanged();
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)buildPreviewHeader {
    CGFloat w = self.view.bounds.size.width > 120.0 ? self.view.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
    _previewHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 178.0)];
    _previewHeaderView.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 10.0, w - 32.0, 158.0)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.layer.cornerRadius = 18.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithRed:0.32 green:0.64 blue:1.0 alpha:0.38].CGColor;
    card.clipsToBounds = YES;
    [_previewHeaderView addSubview:card];

    _previewGradLayer = [CAGradientLayer layer];
    _previewGradLayer.frame = card.bounds;
    _previewGradLayer.startPoint = CGPointMake(0.0, 0.0);
    _previewGradLayer.endPoint = CGPointMake(1.0, 1.0);
    [card.layer addSublayer:_previewGradLayer];

    _previewGreetingLabel = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 10.0, card.bounds.size.width - 28.0, 20.0)];
    _previewGreetingLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _previewGreetingLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
    _previewGreetingLabel.textColor = [UIColor colorWithWhite:0.95 alpha:0.95];
    [card addSubview:_previewGreetingLabel];

    _previewCarImageView = [[UIImageView alloc] initWithFrame:CGRectMake(18.0, 30.0, card.bounds.size.width - 36.0, 102.0)];
    _previewCarImageView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _previewCarImageView.contentMode = UIViewContentModeScaleAspectFit;
    _previewCarImageView.layer.shadowColor = [UIColor blackColor].CGColor;
    _previewCarImageView.layer.shadowOpacity = 0.65;
    _previewCarImageView.layer.shadowRadius = 10.0;
    _previewCarImageView.layer.shadowOffset = CGSizeMake(0, 5.0);
    [card addSubview:_previewCarImageView];

    _previewBadgeLabel = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 134.0, card.bounds.size.width - 28.0, 18.0)];
    _previewBadgeLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _previewBadgeLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    _previewBadgeLabel.textColor = [UIColor colorWithRed:0.56 green:0.86 blue:1.0 alpha:0.92];
    _previewBadgeLabel.textAlignment = NSTextAlignmentCenter;
    [card addSubview:_previewBadgeLabel];

    self.tableView.tableHeaderView = _previewHeaderView;
}

- (void)refreshPreview {
    CPSPreferences *p = [CPSPreferences sharedInstance];
    NSArray *colors = nil;
    NSString *themeName = @"Sapphire";
    switch (p.standbyThemeIndex) {
        case 1:
            themeName = @"Aurora";
            colors = @[(id)[UIColor colorWithRed:0.03 green:0.20 blue:0.26 alpha:1.0].CGColor,
                       (id)[UIColor colorWithRed:0.06 green:0.08 blue:0.20 alpha:1.0].CGColor];
            break;
        case 2:
            themeName = @"OLED";
            colors = @[(id)[UIColor colorWithRed:0.05 green:0.06 blue:0.08 alpha:1.0].CGColor,
                       (id)[UIColor colorWithRed:0.01 green:0.01 blue:0.02 alpha:1.0].CGColor];
            break;
        case 3:
            themeName = @"Hoàng hôn";
            colors = @[(id)[UIColor colorWithRed:0.20 green:0.09 blue:0.15 alpha:1.0].CGColor,
                       (id)[UIColor colorWithRed:0.06 green:0.05 blue:0.11 alpha:1.0].CGColor];
            break;
        default:
            themeName = @"Sapphire";
            colors = @[(id)[UIColor colorWithRed:0.06 green:0.18 blue:0.34 alpha:1.0].CGColor,
                       (id)[UIColor colorWithRed:0.14 green:0.08 blue:0.26 alpha:1.0].CGColor];
            break;
    }
    self.previewGradLayer.colors = colors;
    self.previewGreetingLabel.text = [NSString stringWithFormat:@"● Chào buổi sáng, %@",
                                      p.standbyGreetingName.length ? p.standbyGreetingName : @"Tucson 2025"];

    UIImage *img = nil;
    BOOL usingCustom = NO;
    if (p.standbyUseCustomCarPhoto && [[NSFileManager defaultManager] fileExistsAtPath:kCPSStandbyCustomCarPath]) {
        img = [UIImage imageWithContentsOfFile:kCPSStandbyCustomCarPath];
        usingCustom = (img != nil);
    }
    if (!img && [[NSFileManager defaultManager] fileExistsAtPath:kCPSStandbyCarAssetPath]) {
        img = [UIImage imageWithContentsOfFile:kCPSStandbyCarAssetPath];
    }
    if (img) {
        self.previewCarImageView.image = img;
        self.previewCarImageView.layer.cornerRadius = usingCustom ? 10.0 : 0.0;
        self.previewCarImageView.clipsToBounds = usingCustom;
    } else {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:52.0 weight:UIImageSymbolWeightLight];
        self.previewCarImageView.image = [UIImage systemImageNamed:@"car.side.fill" withConfiguration:cfg];
        self.previewCarImageView.tintColor = [UIColor whiteColor];
    }

    self.previewBadgeLabel.text = [NSString stringWithFormat:@"%@  ·  Nền: %@  ·  Đèn LED: %@  ·  3D: %@",
                                   usingCustom ? @"Ảnh xe tùy chỉnh" : @"Tucson 2025 Trắng 3D",
                                   themeName,
                                   p.standbyLightsEnabled ? @"Bật" : @"Tắt",
                                   p.standbyMotion3DEnabled ? @"Bật" : @"Tắt"];
}

- (NSString *)bottomSlotDescriptionForPrefs:(CPSPreferences *)p {
    if (p.standbyBottomKind == CPSPresetSlotUIPhoneApp) {
        NSString *bid = p.standbyBottomBundleID.length ? p.standbyBottomBundleID : @"com.google.ios.youtube";
        return [NSString stringWithFormat:@"App: %@", CPSFriendlyNameForBundleID(bid)];
    }
    if (p.standbyBottomKind == CPSPresetSlotInfoWidget) {
        return @"Thẻ Thông Tin";
    }
    return @"Thẻ Phát Nhạc (Now Playing)";
}

- (NSInteger)numberOfSectionsInTableView:(__unused UITableView *)tv {
    return 3;
}

- (NSString *)tableView:(__unused UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"GIAO DIỆN & HIỆU ỨNG 3D";
    if (section == 1) return @"Ô GIẢI TRÍ GÓC DƯỚI BÊN PHẢI";
    return @"MÔ HÌNH XE 3D";
}

- (NSString *)tableView:(__unused UITableView *)tv titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"Bạn có thể gắn Thẻ Phát Nhạc hoặc bất kỳ ứng dụng UI Phone nào (YouTube, TikTok, Zing MP3...) vào góc dưới bên phải và đổi nhanh trực tiếp trên màn hình xe.";
    }
    if (section == 2) {
        return @"Mặc định sử dụng ảnh 3D Hyundai Tucson 2025 trắng bản Đặc biệt nền trong suốt chuẩn 8:3. Nên chọn ảnh xe đã tách nền PNG để hiển thị đẹp nhất.";
    }
    return nil;
}

- (NSInteger)tableView:(__unused UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 4;
    if (section == 1) return 1;
    return 2;
}

- (CGFloat)tableView:(__unused UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0 && indexPath.row == 1) return 68.0;
    return 50.0;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    CPSPreferences *p = [CPSPreferences sharedInstance];

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
            cell.backgroundColor = CPSOLEDCardBg();
            cell.textLabel.text = @"Lời chào trên xe";
            cell.textLabel.textColor = CPSOLEDTextPrimary();
            cell.detailTextLabel.text = p.standbyGreetingName.length ? p.standbyGreetingName : @"Tucson 2025";
            cell.detailTextLabel.textColor = CPSOLEDEmerald();
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (indexPath.row == 1) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.backgroundColor = CPSOLEDCardBg();
            cell.selectionStyle = UITableViewCellSelectionStyleNone;

            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 6.0, tv.bounds.size.width - 64.0, 18.0)];
            lbl.text = @"Chủ đề màu nền";
            lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
            lbl.textColor = CPSOLEDTextMuted();
            [cell.contentView addSubview:lbl];

            UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Sapphire", @"Aurora", @"OLED", @"Hoàng hôn"]];
            seg.frame = CGRectMake(16.0, 28.0, MAX(200.0, tv.bounds.size.width - 64.0), 30.0);
            seg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            seg.selectedSegmentIndex = MIN(MAX(p.standbyThemeIndex, 0), 3);
            seg.selectedSegmentTintColor = CPSOLEDSkyBlue();
            [seg setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor]} forState:UIControlStateSelected];
            [seg setTitleTextAttributes:@{NSForegroundColorAttributeName: CPSOLEDTextMuted()} forState:UIControlStateNormal];
            [seg addTarget:self action:@selector(handleThemeSegmentChanged:) forControlEvents:UIControlEventValueChanged];
            [cell.contentView addSubview:seg];
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor = CPSOLEDCardBg();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.textColor = CPSOLEDTextPrimary();
        UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
        sw.onTintColor = CPSOLEDEmerald();
        if (indexPath.row == 2) {
            cell.textLabel.text = @"Bật đèn LED DRL & ánh sáng gầm xe";
            sw.on = p.standbyLightsEnabled;
            sw.tag = 1;
        } else {
            cell.textLabel.text = @"Hiệu ứng 3D nổi & nghiêng mượt";
            sw.on = p.standbyMotion3DEnabled;
            sw.tag = 2;
        }
        [sw addTarget:self action:@selector(handleStandbySwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.backgroundColor = CPSOLEDCardBg();
        cell.textLabel.text = @"Ô góc dưới phải";
        cell.textLabel.textColor = CPSOLEDTextPrimary();
        cell.detailTextLabel.text = [self bottomSlotDescriptionForPrefs:p];
        cell.detailTextLabel.textColor = CPSOLEDSkyBlue();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = CPSOLEDCardBg();
    if (indexPath.row == 0) {
        cell.textLabel.text = @"Chọn ảnh xe từ Thư viện ảnh";
        cell.textLabel.textColor = CPSOLEDSkyBlue();
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        cell.imageView.image = [UIImage systemImageNamed:@"photo.on.rectangle.angled"];
        cell.imageView.tintColor = CPSOLEDSkyBlue();
    } else {
        cell.textLabel.text = @"Dùng lại Tucson 2025 Trắng 3D mặc định";
        cell.textLabel.textColor = CPSOLEDEmerald();
        cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
        cell.imageView.image = [UIImage systemImageNamed:@"car.fill"];
        cell.imageView.tintColor = CPSOLEDEmerald();
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tv deselectRowAtIndexPath:indexPath animated:YES];
    CPSPreferences *p = [CPSPreferences sharedInstance];

    if (indexPath.section == 0 && indexPath.row == 0) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Tên xe / Lời chào"
                                                                    message:@"Hiển thị ở góc trên bên trái Màn hình chờ 3D (VD: Tucson 2025)."
                                                             preferredStyle:UIAlertControllerStyleAlert];
        ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        __weak typeof(self) weakSelf = self;
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = p.standbyGreetingName;
            tf.placeholder = @"Tucson 2025";
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSString *txt = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (txt.length > 0) {
                [[CPSPreferences sharedInstance] updateValue:txt forKey:@"standbyGreetingName"];
                [weakSelf refreshPreview];
                [weakSelf.tableView reloadData];
            }
        }]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 1 && indexPath.row == 0) {
        __weak typeof(self) weakSelf = self;
        CPSPresetSlotPickerController *picker = [[CPSPresetSlotPickerController alloc]
            initWithTitle:@"Ô góc dưới phải (Màn chờ)"
               nativeOnly:NO
              currentKind:p.standbyBottomKind
          currentBundleID:p.standbyBottomBundleID
       disallowedBundleID:@""
                 onSelect:^(CPSPresetSlotKind kind, NSString *bundleID) {
            CPSPreferences *prefs = [CPSPreferences sharedInstance];
            prefs.standbyBottomKind = kind;
            if (kind == CPSPresetSlotUIPhoneApp && bundleID.length > 0) {
                prefs.standbyBottomBundleID = bundleID;
            }
            [prefs save];
            [weakSelf.tableView reloadData];
        }];
        [self.navigationController pushViewController:picker animated:YES];
        return;
    }

    if (indexPath.section == 2 && indexPath.row == 0) {
        if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
        UIImagePickerController *imgPicker = [[UIImagePickerController alloc] init];
        imgPicker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        imgPicker.delegate = self;
        imgPicker.modalPresentationStyle = UIModalPresentationPageSheet;
        [self presentViewController:imgPicker animated:YES completion:nil];
        return;
    }

    if (indexPath.section == 2 && indexPath.row == 1) {
        [[CPSPreferences sharedInstance] updateValue:@(NO) forKey:@"standbyUseCustomCarPhoto"];
        [self refreshPreview];
        [self.tableView reloadData];
    }
}

- (void)handleThemeSegmentChanged:(UISegmentedControl *)seg {
    [[CPSPreferences sharedInstance] updateValue:@(seg.selectedSegmentIndex) forKey:@"standbyThemeIndex"];
    [self refreshPreview];
}

- (void)handleStandbySwitchChanged:(UISwitch *)sw {
    if (sw.tag == 1) {
        [[CPSPreferences sharedInstance] updateValue:@(sw.isOn) forKey:@"standbyLightsEnabled"];
    } else if (sw.tag == 2) {
        [[CPSPreferences sharedInstance] updateValue:@(sw.isOn) forKey:@"standbyMotion3DEnabled"];
    }
    [self refreshPreview];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *picked = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!picked) return;

    // Downsample safely to max 680px width so 4GB iPhone 11 RAM stays ultra-light
    CGFloat maxDim = 680.0;
    CGSize orig = picked.size;
    CGFloat scale = MIN(1.0, maxDim / MAX(orig.width, orig.height));
    CGSize dstSize = CGSizeMake(round(orig.width * scale), round(orig.height * scale));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1.0;
    fmt.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:dstSize format:fmt];
    UIImage *resized = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
        [picked drawInRect:CGRectMake(0, 0, dstSize.width, dstSize.height)];
    }];
    NSData *png = UIImagePNGRepresentation(resized);
    if (png.length > 0) {
        [png writeToFile:kCPSStandbyCustomCarPath atomically:YES];
        [[CPSPreferences sharedInstance] updateValue:@(YES) forKey:@"standbyUseCustomCarPhoto"];
        [self refreshPreview];
        [self.tableView reloadData];
    }
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

@end


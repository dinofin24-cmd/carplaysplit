#import "CPSAppTheme.h"
#include <spawn.h>
#include <unistd.h>

extern char **environ;

NSString *const kCPSAppPrefsDidUpdateNotification = @"CPSAppPrefsDidUpdateNotification";

#pragma mark - True-Black OLED Palette

UIColor *CPSOLEDBlack(void)       { return [UIColor blackColor]; }
UIColor *CPSOLEDCardBg(void)      { return [UIColor colorWithRed:0.063 green:0.078 blue:0.110 alpha:1.0]; }
UIColor *CPSOLEDSeparator(void)   { return [UIColor colorWithWhite:1.0 alpha:0.09]; }
UIColor *CPSOLEDEmerald(void)     { return [UIColor colorWithRed:0.12 green:0.83 blue:0.56 alpha:1.0]; }
UIColor *CPSOLEDSkyBlue(void)     { return [UIColor colorWithRed:0.30 green:0.65 blue:1.00 alpha:1.0]; }
UIColor *CPSOLEDTextPrimary(void) { return [UIColor colorWithRed:0.96 green:0.97 blue:0.99 alpha:1.0]; }
UIColor *CPSOLEDTextMuted(void)   { return [UIColor colorWithRed:0.55 green:0.60 blue:0.68 alpha:1.0]; }
UIColor *CPSOLEDDangerRed(void)   { return [UIColor colorWithRed:1.00 green:0.27 blue:0.23 alpha:1.0]; }

void CPSApplyOLEDAppearanceToNavController(UINavigationController *nav) {
    if (!nav) return;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.navigationBar.prefersLargeTitles = YES;
    nav.navigationBar.tintColor = CPSOLEDEmerald();

    UINavigationBarAppearance *app = [[UINavigationBarAppearance alloc] init];
    [app configureWithOpaqueBackground];
    app.backgroundColor = CPSOLEDBlack();
    app.shadowColor = CPSOLEDSeparator();
    app.titleTextAttributes = @{NSForegroundColorAttributeName: CPSOLEDTextPrimary()};
    app.largeTitleTextAttributes = @{NSForegroundColorAttributeName: CPSOLEDTextPrimary()};

    nav.navigationBar.standardAppearance = app;
    nav.navigationBar.scrollEdgeAppearance = app;
    nav.navigationBar.compactAppearance = app;
}

void CPSPresentOLEDModal(UIViewController *presenter, UIViewController *contentVC) {
    if (!presenter || !contentVC) return;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:contentVC];
    CPSApplyOLEDAppearanceToNavController(nav);
    nav.navigationBar.prefersLargeTitles = NO;
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [presenter presentViewController:nav animated:YES completion:nil];
}

void CPSShowOLEDToast(UIViewController *presenter, NSString *title, NSString *message) {
    if (!presenter) return;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:message
                                                         preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [presenter presentViewController:ac animated:YES completion:nil];
}

void CPSPerformDeviceRespring(void) {
    pid_t pid = 0;
    const char *sbreload = ROOT_PATH("/usr/bin/sbreload");
    if (access(sbreload, X_OK) == 0) {
        const char *argv[] = { sbreload, NULL };
        posix_spawn(&pid, sbreload, NULL, NULL, (char * const *)argv, environ);
        return;
    }
    const char *killall = ROOT_PATH("/usr/bin/killall");
    const char *argv[] = { killall, "-9", "SpringBoard", NULL };
    posix_spawn(&pid, killall, NULL, NULL, (char * const *)argv, environ);
}

#pragma mark - Installed App Catalog

@implementation CPSAppCatalogEntry
@end

NSArray<CPSAppCatalogEntry *> *CPSFetchInstalledAppCatalog(void) {
    NSMutableArray<CPSAppCatalogEntry *> *list = [NSMutableArray array];

    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    id ws = CPSSafeInvoke(wsCls, @"defaultWorkspace");
    NSArray *proxies = CPSSafeInvoke(ws, @"allInstalledApplications");

    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    BOOL hasIconSel = [[UIImage class] respondsToSelector:iconSel];
    CGFloat scale = [UIScreen mainScreen].scale;

    for (id p in proxies) {
        NSString *bid = CPSSafeInvoke(p, @"applicationIdentifier");
        if (!bid.length || [bid isEqualToString:@"com.carplaysplit.app"]) continue;
        if (CPSSafeInvokeBool(p, @"isPlaceholder", NO) || CPSSafeInvokeBool(p, @"isLaunchProhibited", NO)) continue;
        NSArray *tags = CPSSafeInvoke(p, @"appTags");
        if ([tags isKindOfClass:[NSArray class]] && [tags containsObject:@"hidden"]) continue;

        BOOL isAppleStock = [bid hasPrefix:@"com.apple."];
        BOOL allowApple = ([bid isEqualToString:@"com.apple.Maps"] ||
                           [bid isEqualToString:@"com.apple.mobilesafari"] ||
                           [bid isEqualToString:@"com.apple.Music"] ||
                           [bid isEqualToString:@"com.apple.MobileSMS"] ||
                           [bid isEqualToString:@"com.apple.mobilephone"]);
        if (isAppleStock && !allowApple) continue;

        NSString *name = CPSSafeInvoke(p, @"localizedName");
        if (!name.length) name = [[bid componentsSeparatedByString:@"."] lastObject] ?: bid;

        CPSAppCatalogEntry *entry = [[CPSAppCatalogEntry alloc] init];
        entry.bundleID = bid;
        entry.displayName = name;
        if (hasIconSel) {
            entry.iconImage = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)([UIImage class], iconSel, bid, 0, scale);
        }
        [list addObject:entry];
    }

    [list sortUsingComparator:^NSComparisonResult(CPSAppCatalogEntry *a, CPSAppCatalogEntry *b) {
        BOOL aFav = CPSIsNavigationBundleID(a.bundleID) || CPSIsMediaBundleID(a.bundleID);
        BOOL bFav = CPSIsNavigationBundleID(b.bundleID) || CPSIsMediaBundleID(b.bundleID);
        if (aFav != bFav) return aFav ? NSOrderedAscending : NSOrderedDescending;
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    return list;
}

NSString *CPSFriendlyNameForBundleID(NSString *bundleID) {
    if (!bundleID.length) return @"Chưa chọn";
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    if (proxyCls) {
        id p = CPSSafeInvoke1(proxyCls, @"applicationProxyForIdentifier:", bundleID);
        NSString *name = CPSSafeInvoke(p, @"localizedName");
        if ([name isKindOfClass:[NSString class]] && name.length) return name;
    }
    NSString *low = bundleID.lowercaseString;
    if ([low containsString:@"youtube"]) return @"YouTube";
    if ([low isEqualToString:@"com.google.maps"]) return @"Google Maps";
    if ([low containsString:@"vietmap"]) return @"Vietmap LIVE";
    if ([low containsString:@"gofa"]) return @"GOFA";
    if ([low containsString:@"waze"]) return @"Waze";
    if ([low containsString:@"netflix"]) return @"Netflix";
    if ([low containsString:@"disney"]) return @"Disney+";
    if ([low containsString:@"hulu"]) return @"Hulu";
    if ([low containsString:@"aiv"]) return @"Prime Video";
    return [[bundleID componentsSeparatedByString:@"."] lastObject] ?: bundleID;
}

#pragma mark - Declarative Setting Models

@implementation CPSSettingRow

+ (instancetype)switchRow:(NSString *)title
                   symbol:(NSString *)symbol
                     tint:(UIColor *)tint
                      get:(BOOL (^)(void))getter
                      set:(void (^)(BOOL value))setter {
    CPSSettingRow *r = [[CPSSettingRow alloc] init];
    r.kind = CPSRowKindSwitch;
    r.title = title;
    r.symbolName = symbol;
    r.symbolTint = tint;
    r.boolGetter = getter;
    r.boolSetter = setter;
    return r;
}

+ (instancetype)segmentRow:(NSString *)title
                    titles:(NSArray<NSString *> *)titles
                       get:(NSInteger (^)(void))getter
                       set:(void (^)(NSInteger index))setter {
    CPSSettingRow *r = [[CPSSettingRow alloc] init];
    r.kind = CPSRowKindSegment;
    r.title = title;
    r.segmentTitles = titles;
    r.segmentGetter = getter;
    r.segmentSetter = setter;
    return r;
}

+ (instancetype)modalRow:(NSString *)title
                  symbol:(NSString *)symbol
                    tint:(UIColor *)tint
                  detail:(NSString *(^)(void))detailGetter
                   onTap:(void (^)(void))onTap {
    CPSSettingRow *r = [[CPSSettingRow alloc] init];
    r.kind = CPSRowKindModal;
    r.title = title;
    r.symbolName = symbol;
    r.symbolTint = tint;
    r.detailGetter = detailGetter;
    r.onTap = onTap;
    return r;
}

+ (instancetype)actionRow:(NSString *)title
                   symbol:(NSString *)symbol
                   accent:(UIColor *)accent
                    onTap:(void (^)(void))onTap {
    CPSSettingRow *r = [[CPSSettingRow alloc] init];
    r.kind = CPSRowKindAction;
    r.title = title;
    r.symbolName = symbol;
    r.accentColor = accent;
    r.onTap = onTap;
    return r;
}

@end

@implementation CPSSettingSection

+ (instancetype)sectionWithHeader:(NSString *)header footer:(NSString *)footer rows:(NSArray<CPSSettingRow *> *)rows {
    CPSSettingSection *s = [[CPSSettingSection alloc] init];
    s.header = header;
    s.footer = footer;
    s.rows = rows ?: @[];
    return s;
}

@end

#pragma mark - Segment Cell

@interface CPSSegmentTableCell : UITableViewCell
@property (nonatomic, strong) UILabel *captionLabel;
@property (nonatomic, strong) UISegmentedControl *segControl;
@property (nonatomic, copy) void (^onChange)(NSInteger index);
@end

@implementation CPSSegmentTableCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = CPSOLEDCardBg();

        _captionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _captionLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        _captionLabel.textColor = CPSOLEDTextMuted();
        [self.contentView addSubview:_captionLabel];

        _segControl = [[UISegmentedControl alloc] initWithItems:@[@"-"]];
        _segControl.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
        _segControl.selectedSegmentTintColor = CPSOLEDEmerald();
        [_segControl setTitleTextAttributes:@{NSForegroundColorAttributeName: CPSOLEDTextPrimary(),
                                              NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold]}
                                   forState:UIControlStateNormal];
        [_segControl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor blackColor],
                                              NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold]}
                                   forState:UIControlStateSelected];
        [_segControl addTarget:self action:@selector(handleSegChanged) forControlEvents:UIControlEventValueChanged];
        [self.contentView addSubview:_segControl];
    }
    return self;
}

- (void)configureWithTitle:(NSString *)title items:(NSArray<NSString *> *)items selectedIndex:(NSInteger)idx onChange:(void (^)(NSInteger))onChange {
    self.captionLabel.text = title;
    self.onChange = onChange;
    [self.segControl removeAllSegments];
    for (NSUInteger i = 0; i < items.count; i++) {
        [self.segControl insertSegmentWithTitle:items[i] atIndex:i animated:NO];
    }
    if (idx >= 0 && idx < (NSInteger)items.count) {
        self.segControl.selectedSegmentIndex = idx;
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    BOOL hasTitle = (self.captionLabel.text.length > 0);
    if (hasTitle) {
        self.captionLabel.hidden = NO;
        self.captionLabel.frame = CGRectMake(16.0, 9.0, w - 32.0, 17.0);
        self.segControl.frame = CGRectMake(14.0, 31.0, w - 28.0, 32.0);
    } else {
        self.captionLabel.hidden = YES;
        self.segControl.frame = CGRectMake(14.0, 10.0, w - 28.0, 34.0);
    }
}

- (void)handleSegChanged {
    if (self.onChange) self.onChange(self.segControl.selectedSegmentIndex);
}

@end

#pragma mark - Base OLED Settings Table Controller

static UIImage *CPSMakeRoundedSymbolBadge(NSString *symbolName, UIColor *tint) {
    if (!symbolName.length) return nil;
    CGFloat s = 29.0;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s, s) format:fmt];
    return [r imageWithActions:^(__unused UIGraphicsImageRendererContext *rc) {
        UIColor *bg = [(tint ?: CPSOLEDEmerald()) colorWithAlphaComponent:0.18];
        [bg setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, s, s) cornerRadius:7.5] fill];

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightSemibold];
        UIImage *sym = [[UIImage systemImageNamed:symbolName withConfiguration:cfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        if (sym) {
            [(tint ?: CPSOLEDEmerald()) setFill];
            UIImage *tinted = [sym imageWithTintColor:(tint ?: CPSOLEDEmerald()) renderingMode:UIImageRenderingModeAlwaysOriginal];
            CGSize isz = tinted.size;
            CGFloat maxD = 17.0;
            CGFloat scale = MIN(maxD / MAX(1.0, isz.width), maxD / MAX(1.0, isz.height));
            CGFloat dw = isz.width * scale;
            CGFloat dh = isz.height * scale;
            [tinted drawInRect:CGRectMake((s - dw) * 0.5, (s - dh) * 0.5, dw, dh)];
        }
    }];
}

@implementation CPSBaseSettingsTableController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = CPSOLEDBlack();
    self.tableView.backgroundColor = CPSOLEDBlack();
    self.tableView.separatorColor = CPSOLEDSeparator();
    self.tableView.sectionHeaderTopPadding = 10.0;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleInternalPrefsUpdate)
                                                 name:kCPSAppPrefsDidUpdateNotification
                                               object:nil];
    [self rebuildSections];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[CPSPreferences sharedInstance] reload];
    [self rebuildSections];
    [self.tableView reloadData];
}

- (void)handleInternalPrefsUpdate {
    [[CPSPreferences sharedInstance] reload];
    [self rebuildSections];
    [self.tableView reloadData];
}

- (void)rebuildSections {
    // Subclasses override
}

- (CPSSettingRow *)rowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section < 0 || ip.section >= (NSInteger)self.sections.count) return nil;
    CPSSettingSection *sec = self.sections[(NSUInteger)ip.section];
    if (ip.row < 0 || ip.row >= (NSInteger)sec.rows.count) return nil;
    return sec.rows[(NSUInteger)ip.row];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.sections[(NSUInteger)section].rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section].header;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section].footer;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    CPSSettingRow *row = [self rowAtIndexPath:indexPath];
    if (row.kind == CPSRowKindSegment) {
        return row.title.length ? 74.0 : 54.0;
    }
    return 52.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    CPSSettingRow *row = [self rowAtIndexPath:indexPath];

    if (row.kind == CPSRowKindSegment) {
        CPSSegmentTableCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CPSSegCell"];
        if (!cell) {
            cell = [[CPSSegmentTableCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CPSSegCell"];
        }
        NSInteger cur = row.segmentGetter ? row.segmentGetter() : 0;
        [cell configureWithTitle:row.title items:row.segmentTitles selectedIndex:cur onChange:row.segmentSetter];
        return cell;
    }

    if (row.kind == CPSRowKindSwitch) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CPSSwitchCell"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CPSSwitchCell"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.backgroundColor = CPSOLEDCardBg();
        }
        cell.textLabel.text = row.title;
        cell.textLabel.textColor = CPSOLEDTextPrimary();
        cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        cell.textLabel.numberOfLines = 2;
        cell.imageView.image = CPSMakeRoundedSymbolBadge(row.symbolName, row.symbolTint);

        UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]]
            ? (UISwitch *)cell.accessoryView
            : [[UISwitch alloc] initWithFrame:CGRectZero];
        sw.onTintColor = CPSOLEDEmerald();
        sw.on = row.boolGetter ? row.boolGetter() : NO;
        sw.tag = (indexPath.section << 12) | (indexPath.row & 0xFFF);
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
        [sw addTarget:self action:@selector(handleRowSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    if (row.kind == CPSRowKindModal) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CPSModalCell"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"CPSModalCell"];
            cell.backgroundColor = CPSOLEDCardBg();
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        cell.textLabel.text = row.title;
        cell.textLabel.textColor = CPSOLEDTextPrimary();
        cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        cell.detailTextLabel.text = row.detailGetter ? row.detailGetter() : @"";
        cell.detailTextLabel.textColor = CPSOLEDTextMuted();
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        cell.imageView.image = CPSMakeRoundedSymbolBadge(row.symbolName, row.symbolTint);
        return cell;
    }

    // Action row
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CPSActionCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CPSActionCell"];
        cell.backgroundColor = CPSOLEDCardBg();
    }
    UIColor *accent = row.accentColor ?: CPSOLEDEmerald();
    cell.textLabel.text = row.title;
    cell.textLabel.textColor = accent;
    cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    cell.imageView.image = CPSMakeRoundedSymbolBadge(row.symbolName, accent);
    cell.accessoryType = UITableViewCellAccessoryNone;
    return cell;
}

- (void)handleRowSwitch:(UISwitch *)sw {
    NSInteger sec = (sw.tag >> 12);
    NSInteger r = (sw.tag & 0xFFF);
    CPSSettingRow *row = [self rowAtIndexPath:[NSIndexPath indexPathForRow:r inSection:sec]];
    if (row.boolSetter) {
        row.boolSetter(sw.isOn);
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    CPSSettingRow *row = [self rowAtIndexPath:indexPath];
    if ((row.kind == CPSRowKindModal || row.kind == CPSRowKindAction) && row.onTap) {
        row.onTap();
    }
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        UITableViewHeaderFooterView *hv = (UITableViewHeaderFooterView *)view;
        hv.textLabel.textColor = CPSOLEDTextMuted();
        hv.textLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
        UITableViewHeaderFooterView *fv = (UITableViewHeaderFooterView *)view;
        fv.textLabel.textColor = [UIColor colorWithWhite:0.50 alpha:1.0];
        fv.textLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    }
}

@end

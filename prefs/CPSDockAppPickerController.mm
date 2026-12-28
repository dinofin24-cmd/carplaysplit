#import "CPSDockAppPickerController.h"
#import "CPSCommon.h"
#import "CPSPreferences.h"

@interface CPSPrefsAppEntry : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UIImage *iconImage;
@end

@implementation CPSPrefsAppEntry
@end

@interface CPSDockAppPickerController ()
@property (nonatomic, strong) NSArray<CPSPrefsAppEntry *> *allApps;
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
    self.title = @"Chọn 4 App Thanh Dock";

    [[CPSPreferences sharedInstance] reload];
    NSArray<NSString *> *saved = [CPSPreferences sharedInstance].dockBundleIDs ?: @[];
    self.selectedBundleIDs = [NSMutableArray arrayWithArray:saved];
    if (self.selectedBundleIDs.count > 4) {
        [self.selectedBundleIDs removeObjectsInRange:NSMakeRange(4, self.selectedBundleIDs.count - 4)];
    }

    UIBarButtonItem *resetBtn = [[UIBarButtonItem alloc] initWithTitle:@"Mặc định"
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self
                                                                action:@selector(resetDefaults)];
    self.navigationItem.rightBarButtonItem = resetBtn;

    if (self.presentingViewController && self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
                                                                                 style:UIBarButtonItemStyleDone
                                                                                target:self
                                                                                action:@selector(dismissSelf)];
    }

    [self setupHeaderStatus];
    [self loadInstalledApps];
}

- (void)setupHeaderStatus {
    UIView *hdr = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 54.0)];
    _headerStatusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20.0, 8.0, self.view.bounds.size.width - 40.0, 38.0)];
    _headerStatusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _headerStatusLabel.numberOfLines = 2;
    _headerStatusLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    _headerStatusLabel.textColor = [UIColor secondaryLabelColor];
    [hdr addSubview:_headerStatusLabel];
    self.tableView.tableHeaderView = hdr;
    [self updateHeaderStatusText];
}

- (void)updateHeaderStatusText {
    self.headerStatusLabel.text = [NSString stringWithFormat:
        @"Đã chọn %lu / 4 app (theo đúng thứ tự #1 → #4 trên thanh Dock). Chạm để bật/tắt.",
        (unsigned long)self.selectedBundleIDs.count];
}

- (void)loadInstalledApps {
    NSMutableArray<CPSPrefsAppEntry *> *list = [NSMutableArray array];
    NSMutableSet<NSString *> *installedIDs = [NSMutableSet set];

    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    id ws = CPSSafeInvoke(wsCls, @"defaultWorkspace");
    NSArray *proxies = CPSSafeInvoke(ws, @"allInstalledApplications");

    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    BOOL hasIconSel = [[UIImage class] respondsToSelector:iconSel];
    CGFloat scale = [UIScreen mainScreen].scale;

    for (id p in proxies) {
        NSString *bid = CPSSafeInvoke(p, @"applicationIdentifier");
        if (!bid.length) continue;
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

        CPSPrefsAppEntry *entry = [[CPSPrefsAppEntry alloc] init];
        entry.bundleID = bid;
        entry.displayName = name;
        if (hasIconSel) {
            entry.iconImage = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)([UIImage class], iconSel, bid, 0, scale);
        }
        [list addObject:entry];
        [installedIDs addObject:bid];
    }

    // Filter out non-installed saved IDs so user sees clean live selection count
    NSMutableArray<NSString *> *validSel = [NSMutableArray array];
    for (NSString *bid in self.selectedBundleIDs) {
        if ([installedIDs containsObject:bid] && ![validSel containsObject:bid]) {
            [validSel addObject:bid];
        }
    }
    self.selectedBundleIDs = validSel;

    // Sort: currently selected first (#1..#4), then popular driving/media apps, then alphabetical
    [list sortUsingComparator:^NSComparisonResult(CPSPrefsAppEntry *a, CPSPrefsAppEntry *b) {
        NSUInteger ia = [self.selectedBundleIDs indexOfObject:a.bundleID];
        NSUInteger ib = [self.selectedBundleIDs indexOfObject:b.bundleID];
        if (ia != ib) {
            if (ia == NSNotFound) return NSOrderedDescending;
            if (ib == NSNotFound) return NSOrderedAscending;
            return (ia < ib) ? NSOrderedAscending : NSOrderedDescending;
        }
        BOOL aFav = CPSIsNavigationBundleID(a.bundleID) || CPSIsMediaBundleID(a.bundleID);
        BOOL bFav = CPSIsNavigationBundleID(b.bundleID) || CPSIsMediaBundleID(b.bundleID);
        if (aFav != bFav) return aFav ? NSOrderedAscending : NSOrderedDescending;
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    self.allApps = list;
    [self updateHeaderStatusText];
    [self.tableView reloadData];
}

- (void)saveSelection {
    [[CPSPreferences sharedInstance] updateValue:[self.selectedBundleIDs copy] forKey:@"dockBundleIDs"];
    [self updateHeaderStatusText];
    [self.tableView reloadData];
}

- (void)resetDefaults {
    self.selectedBundleIDs = [NSMutableArray arrayWithArray:@[
        @"com.vietmap.live",
        @"com.google.ios.youtube",
        @"com.google.Maps",
        @"com.waze.iphone"
    ]];
    [[CPSPreferences sharedInstance] updateValue:[self.selectedBundleIDs copy] forKey:@"dockBundleIDs"];
    [self loadInstalledApps];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - UITableViewDataSource / Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.allApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *const kCellID = @"CPSDockAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:kCellID];
    }

    CPSPrefsAppEntry *entry = self.allApps[(NSUInteger)indexPath.row];
    cell.textLabel.text = entry.displayName;
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    cell.detailTextLabel.text = entry.bundleID;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0];

    if (entry.iconImage) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(30.0, 30.0), NO, 0.0);
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 30.0, 30.0) cornerRadius:7.0] addClip];
        [entry.iconImage drawInRect:CGRectMake(0, 0, 30.0, 30.0)];
        cell.imageView.image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    } else {
        cell.imageView.image = [UIImage systemImageNamed:@"app.fill"];
    }

    NSUInteger selIdx = [self.selectedBundleIDs indexOfObject:entry.bundleID];
    if (selIdx != NSNotFound) {
        UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 38.0, 24.0)];
        badge.text = [NSString stringWithFormat:@"#%lu", (unsigned long)(selIdx + 1)];
        badge.textAlignment = NSTextAlignmentCenter;
        badge.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
        badge.textColor = [UIColor whiteColor];
        badge.backgroundColor = [UIColor colorWithRed:0.10 green:0.70 blue:0.48 alpha:1.0];
        badge.layer.cornerRadius = 12.0;
        badge.clipsToBounds = YES;
        cell.accessoryView = badge;
    } else {
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
    }

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    CPSPrefsAppEntry *entry = self.allApps[(NSUInteger)indexPath.row];
    NSUInteger existing = [self.selectedBundleIDs indexOfObject:entry.bundleID];
    if (existing != NSNotFound) {
        [self.selectedBundleIDs removeObjectAtIndex:existing];
        [self saveSelection];
        return;
    }

    if (self.selectedBundleIDs.count >= 4) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đã đủ 4 ứng dụng"
                                                                    message:@"Thanh Dock hiển thị tối đa 4 ứng dụng. Hãy bỏ chọn 1 ứng dụng đang đánh dấu (#1–#4) rồi chọn ứng dụng mới."
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    [self.selectedBundleIDs addObject:entry.bundleID];
    [self saveSelection];
}

@end

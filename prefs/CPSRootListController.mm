#import "CPSRootListController.h"
#import "CPSLogProbeViewerController.h"
#import "CPSDockAppPickerController.h"
#import "CPSHUDSignsController.h"
#import "CPSCommon.h"
#import "CPSPreferences.h"
#import <Preferences/PSSpecifier.h>
#include <spawn.h>
#include <unistd.h>

extern char **environ;

@interface PSListController (CPSPrivate)
- (PSSpecifier *)specifierForID:(NSString *)identifier;
- (void)reloadSpecifier:(PSSpecifier *)specifier animated:(BOOL)animated;
@end

@implementation CPSRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self setupHeaderCard];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[CPSPreferences sharedInstance] reload];
    [self setupHeaderCard];
    [self refreshHUDSignsButtonTitle];
}

- (void)refreshHUDSignsButtonTitle {
    if (![self respondsToSelector:@selector(specifierForID:)]) return;
    PSSpecifier *spec = [self specifierForID:@"HUDSignsButton"];
    if (!spec) return;
    NSUInteger onCount = CPSHUDSignEnabledCount([CPSPreferences sharedInstance].hudEnabledSignMask);
    spec.name = [NSString stringWithFormat:@"Chọn 16 loại biển cảnh báo (%lu/16 bật)", (unsigned long)onCount];
    if ([self respondsToSelector:@selector(reloadSpecifier:animated:)]) {
        [self reloadSpecifier:spec animated:NO];
    }
}

- (UITableView *)cps_resolvedTableView {
    if ([self respondsToSelector:@selector(table)]) {
        id tv = ((id (*)(id, SEL))objc_msgSend)(self, @selector(table));
        if ([tv isKindOfClass:[UITableView class]]) return (UITableView *)tv;
    }
    @try {
        id tv = [self valueForKey:@"_table"];
        if ([tv isKindOfClass:[UITableView class]]) return (UITableView *)tv;
    } @catch (__unused NSException *e) {}
    if ([self.view isKindOfClass:[UITableView class]]) return (UITableView *)self.view;
    for (UIView *sub in self.view.subviews) {
        if ([sub isKindOfClass:[UITableView class]]) return (UITableView *)sub;
    }
    return nil;
}

- (void)setupHeaderCard {
    UITableView *tv = [self cps_resolvedTableView];
    if (!tv) return;

    CGFloat w = tv.bounds.size.width > 100.0 ? tv.bounds.size.width : [UIScreen mainScreen].bounds.size.width;
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 108.0)];
    container.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 10.0, w - 32.0, 88.0)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = [UIColor colorWithRed:0.06 green:0.10 blue:0.15 alpha:1.0];
    card.layer.cornerRadius = 16.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithRed:0.14 green:0.78 blue:0.56 alpha:0.38].CGColor;

    NSBundle *b = [NSBundle bundleForClass:[self class]];
    UIImage *icon = [UIImage imageNamed:@"HeaderIcon" inBundle:b compatibleWithTraitCollection:nil]
                 ?: [UIImage imageNamed:@"HeaderIcon@3x.png" inBundle:b compatibleWithTraitCollection:nil]
                 ?: [UIImage imageNamed:@"icon@3x.png" inBundle:b compatibleWithTraitCollection:nil];
    UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(14.0, 14.0, 60.0, 60.0)];
    iv.image = icon;
    iv.layer.cornerRadius = 14.0;
    iv.clipsToBounds = YES;
    [card addSubview:iv];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(86.0, 14.0, card.bounds.size.width - 100.0, 24.0)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = [NSString stringWithFormat:@"CarPlaySplit v%@", kCPSVersionString];
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightHeavy];
    [card addSubview:title];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(86.0, 40.0, card.bounds.size.width - 100.0, 36.0)];
    sub.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sub.text = @"iPhone 11 / 11 Pro Max • iOS 26.0.1\nDopamine 3.0 Rootless (Dock 4 vị trí & HUD 16 biển)";
    sub.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    sub.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    sub.numberOfLines = 2;
    [card addSubview:sub];

    [container addSubview:card];
    tv.tableHeaderView = container;
}

#pragma mark - Direct Rootless Plist Binding (Zero cfprefsd mismatch)

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) return [super readPreferenceValue:specifier];
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:kCPSPreferencesPath];
    id val = dict[key];
    return (val != nil) ? val : [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) {
        [super setPreferenceValue:value specifier:specifier];
        return;
    }
    [[CPSPreferences sharedInstance] updateValue:value forKey:key];
}

#pragma mark - Quick Actions

- (void)openDockAppPicker {
    CPSDockAppPickerController *vc = [[CPSDockAppPickerController alloc] init];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)openHUDSignsPicker {
    CPSHUDSignsController *vc = [[CPSHUDSignsController alloc] init];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)testTrafficHUDDemo {
    notify_post(kCPSDarwinHUDTestDemo);
    [self showToastTitle:@"Mô phỏng HUD giao thông"
                 message:@"Đã kích hoạt xem thử HUD kính mờ viền xanh (60 | 54 | 80/200m | Cam/350m + làn R411) trong 11 giây theo đúng danh sách 16 biển bạn đang bật."];
}

- (void)toggleDeskSimulator {
    notify_post(kCPSDarwinDebugToggle);
    [self showToastTitle:@"Giả lập CarPlay" message:@"Đã gửi lệnh Bật/Tắt màn Giả lập CarPlay trên SpringBoard."];
}

- (void)killBackgroundMapsNow {
    notify_post(kCPSDarwinKillMaps);
    [self showToastTitle:@"Zero Idle Drain" message:@"Đã gửi lệnh tắt hẳn các app bản đồ chạy ngầm (trừ app nguồn HUD)."];
}

- (void)triggerRuntimeProbeNow {
    notify_post(kCPSDarwinRuntimeProbe);
    [self showToastTitle:@"Đang quét Runtime iOS 26"
                 message:@"Đã gửi lệnh quét SpringBoard & CarPlayApp. Chờ 2 giây rồi mở mục 'Xem & Sao chép Báo cáo' để Copy gửi lại."];
}

- (void)openLogProbeViewer {
    CPSLogProbeViewerController *vc = [[CPSLogProbeViewerController alloc] init];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)respringDevice {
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

- (void)showToastTitle:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end

#import "CPSHUDSignsController.h"
#import "CPSPreferences.h"
#import "CPSQCVNSignRenderer.h"

@interface CPSHUDSignsController ()
@property (nonatomic, assign) uint32_t signMask;
@end

@implementation CPSHUDSignsController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"16 Biển Cảnh Báo HUD";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[CPSPreferences sharedInstance] reload];
    self.signMask = ([CPSPreferences sharedInstance].hudEnabledSignMask & kCPSHUDSignMaskAll);
    self.tableView.rowHeight = 56.0;
    [self updateNavigationToggleButton];
}

- (void)updateNavigationToggleButton {
    NSUInteger count = CPSHUDSignEnabledCount(self.signMask);
    BOOL allOn = (count == kCPSHUDSignTotalCount);
    NSString *btnTitle = allOn ? @"Tắt hết" : @"Bật hết";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:btnTitle
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(toggleAllSigns)];
}

- (void)toggleAllSigns {
    BOOL allOn = (CPSHUDSignEnabledCount(self.signMask) == kCPSHUDSignTotalCount);
    BOOL nextState = !allOn;
    [[CPSPreferences sharedInstance] setAllHUDSignsEnabled:nextState];
    self.signMask = ([CPSPreferences sharedInstance].hudEnabledSignMask & kCPSHUDSignMaskAll);
    [self updateNavigationToggleButton];
    [self.tableView reloadData];
}

- (void)handleSignSwitch:(UISwitch *)sw {
    NSUInteger idx = (NSUInteger)sw.tag;
    if (idx >= kCPSHUDSignTotalCount) return;
    CPSHUDSignType type = (CPSHUDSignType)idx;
    [[CPSPreferences sharedInstance] setHUDSign:type enabled:sw.isOn];
    self.signMask = ([CPSPreferences sharedInstance].hudEnabledSignMask & kCPSHUDSignMaskAll);
    [self updateNavigationToggleButton];

    // Refresh section header count smoothly without interrupting switch animation
    UITableViewHeaderFooterView *hdr = [self.tableView headerViewForSection:0];
    if (hdr) {
        hdr.textLabel.text = [self sectionHeaderText];
        [hdr setNeedsLayout];
    }
}

- (NSString *)sectionHeaderText {
    NSUInteger onCount = CPSHUDSignEnabledCount(self.signMask);
    return [NSString stringWithFormat:@"Đang bật %lu / %lu loại biển báo (mặc định bật hết)",
            (unsigned long)onCount, (unsigned long)kCPSHUDSignTotalCount];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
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
    static NSString *cellID = @"CPSHUDSignCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cellID];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }

    CPSHUDSignType type = (CPSHUDSignType)indexPath.row;
    cell.textLabel.text = CPSHUDSignDisplayName(type);
    cell.textLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightMedium];
    cell.textLabel.numberOfLines = 1;
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    // Render crisp 34x34pt QCVN vector icon matching Settings visual design
    cell.imageView.image = CPSRenderQCVNSignImage(type, 34.0, 60, NO, NO);

    UISwitch *sw = [cell.accessoryView isKindOfClass:[UISwitch class]]
        ? (UISwitch *)cell.accessoryView
        : [[UISwitch alloc] initWithFrame:CGRectZero];
    sw.tag = indexPath.row;
    sw.on = ((self.signMask & CPSHUDSignBit(type)) != 0);
    [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    [sw addTarget:self action:@selector(handleSignSwitch:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;

    return cell;
}

@end

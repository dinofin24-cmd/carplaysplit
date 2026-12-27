#import "CPSOnCarKeyboardView.h"

@interface CPSOnCarKeyboardView ()
@property (nonatomic, strong) UILabel *previewLabel;
@property (nonatomic, strong) UIStackView *rowsStack;
@property (nonatomic, assign) BOOL numericMode;
@end

@implementation CPSOnCarKeyboardView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:0.96];
        self.layer.cornerRadius = 14.0;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        self.clipsToBounds = YES;

        _previewLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _previewLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        _previewLabel.textColor = [UIColor whiteColor];
        _previewLabel.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.09];
        _previewLabel.layer.cornerRadius = 8.0;
        _previewLabel.clipsToBounds = YES;
        _previewLabel.text = @"  Nhập từ khóa...";
        [self addSubview:_previewLabel];

        _rowsStack = [[UIStackView alloc] initWithFrame:CGRectZero];
        _rowsStack.axis = UILayoutConstraintAxisVertical;
        _rowsStack.distribution = UIStackViewDistributionFillEqually;
        _rowsStack.spacing = 5.0;
        [self addSubview:_rowsStack];

        [self rebuildKeyRows];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    self.previewLabel.frame = CGRectMake(8.0, 6.0, MAX(0, w - 16.0), 26.0);
    self.rowsStack.frame = CGRectMake(6.0, 36.0, MAX(0, w - 12.0), MAX(0, h - 42.0));
}

- (void)updateTargetName:(NSString *)appName previewText:(NSString *)previewText {
    if (previewText.length) {
        self.previewLabel.text = [NSString stringWithFormat:@"  %@: %@", appName ?: @"App", previewText];
    } else {
        self.previewLabel.text = [NSString stringWithFormat:@"  %@ — Gõ phím trên xe...", appName ?: @"App"];
    }
}

- (UIButton *)makeKeyButton:(NSString *)title color:(UIColor *)bg action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    btn.backgroundColor = bg ?: [UIColor colorWithWhite:0.22 alpha:1.0];
    btn.layer.cornerRadius = 6.0;
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)rebuildKeyRows {
    for (UIView *v in [self.rowsStack.arrangedSubviews copy]) {
        [self.rowsStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }

    NSArray<NSArray<NSString *> *> *rows = self.numericMode ? @[
        @[@"1", @"2", @"3", @"4", @"5", @"6", @"7", @"8", @"9", @"0"],
        @[@"-", @"/", @":", @";", @"(", @")", @"@", @".", @",", @"?"],
        @[@"a", @"e", @"i", @"o", @"u", @"y", @"d", @"_", @"!"]
    ] : @[
        @[@"q", @"w", @"e", @"r", @"t", @"y", @"u", @"i", @"o", @"p"],
        @[@"a", @"s", @"d", @"f", @"g", @"h", @"j", @"k", @"l"],
        @[@"z", @"x", @"c", @"v", @"b", @"n", @"m", @"⌫"]
    ];

    for (NSArray<NSString *> *keys in rows) {
        UIStackView *row = [[UIStackView alloc] init];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 4.0;
        for (NSString *k in keys) {
            if ([k isEqualToString:@"⌫"]) {
                [row addArrangedSubview:[self makeKeyButton:k color:[UIColor colorWithRed:0.65 green:0.22 blue:0.22 alpha:1.0] action:@selector(handleBackspace)]];
            } else {
                [row addArrangedSubview:[self makeKeyButton:k color:nil action:@selector(handleCharKey:)]];
            }
        }
        [self.rowsStack addArrangedSubview:row];
    }

    // Bottom action row
    UIStackView *bottom = [[UIStackView alloc] init];
    bottom.axis = UILayoutConstraintAxisHorizontal;
    bottom.distribution = UIStackViewDistributionFillEqually;
    bottom.spacing = 5.0;

    [bottom addArrangedSubview:[self makeKeyButton:(self.numericMode ? @"ABC" : @"123") color:[UIColor colorWithWhite:0.16 alpha:1.0] action:@selector(handleToggleNumeric)]];
    [bottom addArrangedSubview:[self makeKeyButton:@"Xóa" color:[UIColor colorWithWhite:0.16 alpha:1.0] action:@selector(handleClear)]];
    [bottom addArrangedSubview:[self makeKeyButton:@"Cách" color:[UIColor colorWithWhite:0.26 alpha:1.0] action:@selector(handleSpace)]];
    [bottom addArrangedSubview:[self makeKeyButton:@"Tìm ↵" color:[UIColor systemBlueColor] action:@selector(handleReturn)]];
    [bottom addArrangedSubview:[self makeKeyButton:@"Ẩn ⌄" color:[UIColor colorWithWhite:0.16 alpha:1.0] action:@selector(handleDismiss)]];
    [self.rowsStack addArrangedSubview:bottom];
}

- (void)handleCharKey:(UIButton *)sender {
    NSString *ch = [sender titleForState:UIControlStateNormal];
    if (ch.length && self.onInsertText) self.onInsertText(ch);
}

- (void)handleSpace { if (self.onInsertText) self.onInsertText(@" "); }
- (void)handleBackspace { if (self.onBackspace) self.onBackspace(); }
- (void)handleClear { if (self.onClear) self.onClear(); }
- (void)handleReturn { if (self.onReturnKey) self.onReturnKey(); }
- (void)handleDismiss { if (self.onDismiss) self.onDismiss(); }
- (void)handleToggleNumeric {
    self.numericMode = !self.numericMode;
    [self rebuildKeyRows];
}

@end

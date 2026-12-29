#pragma once

#import <UIKit/UIKit.h>
#import "CPSCommon.h"
#import "CPSPreferences.h"

// Notification posted internally inside CarPlaySplit.app whenever any modal updates preferences
extern NSString *const kCPSAppPrefsDidUpdateNotification;

#pragma mark - True-Black OLED Palette (0 mW on iPhone 11 Pro Max)

UIColor *CPSOLEDBlack(void);       // #000000 pure OLED black canvas
UIColor *CPSOLEDCardBg(void);      // #10141C elevated obsidian card
UIColor *CPSOLEDSeparator(void);   // subtle white 10% hairline
UIColor *CPSOLEDEmerald(void);     // #1FD28F CarPlaySplit primary accent
UIColor *CPSOLEDSkyBlue(void);     // #4DA6FF HUD accent
UIColor *CPSOLEDTextPrimary(void); // #F5F8FC
UIColor *CPSOLEDTextMuted(void);   // #8B97AA
UIColor *CPSOLEDDangerRed(void);   // #FF453A

void CPSApplyOLEDAppearanceToNavController(UINavigationController *nav);
void CPSPresentOLEDModal(UIViewController *presenter, UIViewController *contentVC);
void CPSShowOLEDToast(UIViewController *presenter, NSString *title, NSString *message);
void CPSPerformDeviceRespring(void);

#pragma mark - Installed App Catalog

@interface CPSAppCatalogEntry : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UIImage *iconImage;
@end

NSArray<CPSAppCatalogEntry *> *CPSFetchInstalledAppCatalog(void);
NSString *CPSFriendlyNameForBundleID(NSString *bundleID);

#pragma mark - Declarative OLED Settings Table Engine

typedef NS_ENUM(NSInteger, CPSRowKind) {
    CPSRowKindSwitch = 0,
    CPSRowKindSegment,
    CPSRowKindSlider,
    CPSRowKindModal,
    CPSRowKindAction
};

@interface CPSSettingRow : NSObject
@property (nonatomic, assign) CPSRowKind kind;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, strong) UIColor *symbolTint;
@property (nonatomic, strong) UIColor *accentColor;

// Switch
@property (nonatomic, copy) BOOL (^boolGetter)(void);
@property (nonatomic, copy) void (^boolSetter)(BOOL value);

// Segment
@property (nonatomic, copy) NSArray<NSString *> *segmentTitles;
@property (nonatomic, copy) NSInteger (^segmentGetter)(void);
@property (nonatomic, copy) void (^segmentSetter)(NSInteger index);

// Slider
@property (nonatomic, assign) CGFloat sliderMin;
@property (nonatomic, assign) CGFloat sliderMax;
@property (nonatomic, assign) CGFloat sliderStep;
@property (nonatomic, assign) CGFloat sliderDefault;
@property (nonatomic, copy) CGFloat (^sliderGetter)(void);
@property (nonatomic, copy) NSString *(^sliderFormatter)(CGFloat value);
@property (nonatomic, copy) void (^sliderLiveChanged)(CGFloat value);
@property (nonatomic, copy) void (^sliderCommitted)(CGFloat value);

// Modal / Action
@property (nonatomic, copy) NSString *(^detailGetter)(void);
@property (nonatomic, copy) void (^onTap)(void);

+ (instancetype)switchRow:(NSString *)title
                   symbol:(NSString *)symbol
                     tint:(UIColor *)tint
                      get:(BOOL (^)(void))getter
                      set:(void (^)(BOOL value))setter;

+ (instancetype)segmentRow:(NSString *)title
                    titles:(NSArray<NSString *> *)titles
                       get:(NSInteger (^)(void))getter
                       set:(void (^)(NSInteger index))setter;

+ (instancetype)sliderRow:(NSString *)title
                      min:(CGFloat)minVal
                      max:(CGFloat)maxVal
                     step:(CGFloat)step
             defaultValue:(CGFloat)defaultVal
                   accent:(UIColor *)accent
                      get:(CGFloat (^)(void))getter
             onLiveChange:(void (^)(CGFloat value))onLiveChange
                 onCommit:(void (^)(CGFloat value))onCommit;

+ (instancetype)modalRow:(NSString *)title
                  symbol:(NSString *)symbol
                    tint:(UIColor *)tint
                  detail:(NSString *(^)(void))detailGetter
                   onTap:(void (^)(void))onTap;

+ (instancetype)actionRow:(NSString *)title
                   symbol:(NSString *)symbol
                   accent:(UIColor *)accent
                    onTap:(void (^)(void))onTap;
@end

@interface CPSSettingSection : NSObject
@property (nonatomic, copy) NSString *header;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, copy) NSArray<CPSSettingRow *> *rows;

+ (instancetype)sectionWithHeader:(NSString *)header footer:(NSString *)footer rows:(NSArray<CPSSettingRow *> *)rows;
@end

@interface CPSBaseSettingsTableController : UITableViewController
@property (nonatomic, copy) NSArray<CPSSettingSection *> *sections;
- (void)rebuildSections;
- (void)handleInternalPrefsUpdate;
@end

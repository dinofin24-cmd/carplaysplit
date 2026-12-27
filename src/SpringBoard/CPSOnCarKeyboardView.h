#pragma once

#import "CPSCommon.h"

@interface CPSOnCarKeyboardView : UIView

@property (nonatomic, copy) NSString *targetBundleID;
@property (nonatomic, copy) void (^onInsertText)(NSString *text);
@property (nonatomic, copy) void (^onBackspace)(void);
@property (nonatomic, copy) void (^onClear)(void);
@property (nonatomic, copy) void (^onReturnKey)(void);
@property (nonatomic, copy) void (^onDismiss)(void);

- (void)updateTargetName:(NSString *)appName previewText:(NSString *)previewText;

@end

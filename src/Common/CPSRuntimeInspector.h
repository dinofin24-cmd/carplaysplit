#pragma once

#import <Foundation/Foundation.h>

@interface CPSRuntimeInspector : NSObject

+ (void)registerDarwinProbeListener;
+ (NSString *)runProbeForCurrentProcessAndSave;
+ (NSString *)readCombinedProbeReports;

@end

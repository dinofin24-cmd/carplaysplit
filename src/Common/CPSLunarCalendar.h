#pragma once

#import <Foundation/Foundation.h>

typedef struct {
    NSInteger day;
    NSInteger month;
    NSInteger year;
    BOOL isLeapMonth;
} CPSLunarDate;

#ifdef __cplusplus
extern "C" {
#endif

/// Converts a Gregorian date to the Vietnamese Lunar Calendar (UTC+7, Ho Ngoc Duc astronomical algorithm).
CPSLunarDate CPSConvertSolarToVietnameseLunar(NSInteger dd, NSInteger mm, NSInteger yy);

/// Convenience formatter for the current date in Asia/Ho_Chi_Minh (UTC+7):
/// e.g. solarOut = @"28/12", lunarOut = @"20/11" (or @"20/11N" if leap month).
void CPSFormatCurrentSolarAndLunarVN(NSDate *date, NSString * __autoreleasing *solarOut, NSString * __autoreleasing *lunarOut);

#ifdef __cplusplus
}
#endif

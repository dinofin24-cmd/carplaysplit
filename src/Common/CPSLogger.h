#pragma once

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

void CPSLogWrite(NSString *tag, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
void CPSLogAppendRawLine(NSString *line);
NSString *CPSLogReadAll(void);
void CPSLogClear(void);

#ifdef __cplusplus
}
#endif

#define CPSLog(tag, fmt, ...) CPSLogWrite(tag, fmt, ##__VA_ARGS__)

#import "CPSLunarCalendar.h"
#include <math.h>

static const double kCPSPi = 3.14159265358979323846;

static long cps_jdFromDate(NSInteger dd, NSInteger mm, NSInteger yy) {
    long a = (14 - (long)mm) / 12;
    long y = (long)yy + 4800 - a;
    long m = (long)mm + 12 * a - 3;
    long jd = (long)dd + (153 * m + 2) / 5 + 365 * y + y / 4 - y / 100 + y / 400 - 32045;
    if (jd < 2299161) {
        jd = (long)dd + (153 * m + 2) / 5 + 365 * y + y / 4 - 32083;
    }
    return jd;
}

static double cps_newMoon(long k) {
    double T = (double)k / 1236.85;
    double T2 = T * T;
    double T3 = T2 * T;
    double dr = kCPSPi / 180.0;
    double Jd1 = 2415020.75933 + 29.53058868 * (double)k + 0.0001178 * T2 - 0.000000155 * T3;
    Jd1 += 0.00033 * sin((166.56 + 132.87 * T - 0.009173 * T2) * dr);
    double M = 359.2242 + 29.10535608 * (double)k - 0.0000333 * T2 - 0.00000347 * T3;
    double Mpr = 306.0253 + 385.81691806 * (double)k + 0.0107306 * T2 + 0.00001236 * T3;
    double F = 21.2964 + 390.67050646 * (double)k - 0.0016528 * T2 - 0.00000239 * T3;
    double C1 = (0.1734 - 0.000393 * T) * sin(M * dr) + 0.0021 * sin(2.0 * dr * M);
    C1 = C1 - 0.4068 * sin(Mpr * dr) + 0.0161 * sin(dr * 2.0 * Mpr);
    C1 = C1 - 0.0004 * sin(dr * 3.0 * Mpr);
    C1 = C1 + 0.0104 * sin(dr * 2.0 * F) - 0.0051 * sin(dr * (M + Mpr));
    C1 = C1 - 0.0074 * sin(dr * (M - Mpr)) + 0.0004 * sin(dr * (2.0 * F + M));
    C1 = C1 - 0.0004 * sin(dr * (2.0 * F - M)) - 0.0006 * sin(dr * (2.0 * F + Mpr));
    C1 = C1 + 0.0010 * sin(dr * (2.0 * F - Mpr)) + 0.0005 * sin(dr * (2.0 * Mpr + M));
    double deltat;
    if (T < -11.0) {
        deltat = 0.001 + 0.000839 * T + 0.0002261 * T2 - 0.00000845 * T3 - 0.000000081 * T * T3;
    } else {
        deltat = -0.000278 + 0.000265 * T + 0.000262 * T2;
    }
    return Jd1 + C1 - deltat;
}

static long cps_getNewMoonDay(long k, double timeZone) {
    return (long)floor(cps_newMoon(k) + 0.5 + timeZone / 24.0);
}

static double cps_sunLongitude(double jdn) {
    double T = (jdn - 2451545.0) / 36525.0;
    double T2 = T * T;
    double dr = kCPSPi / 180.0;
    double M = 357.52910 + 35999.05030 * T - 0.0001559 * T2 - 0.00000048 * T * T2;
    double L0 = 280.46645 + 36000.76983 * T + 0.0003032 * T2;
    double DL = (1.914600 - 0.004817 * T - 0.000014 * T2) * sin(dr * M);
    DL += (0.019993 - 0.000101 * T) * sin(dr * 2.0 * M) + 0.000290 * sin(dr * 3.0 * M);
    double L = (L0 + DL) * dr;
    L = L - 2.0 * kCPSPi * floor(L / (2.0 * kCPSPi));
    return L;
}

static long cps_getSunLongitudeSector(long dayNumber, double timeZone) {
    return (long)floor(cps_sunLongitude((double)dayNumber - 0.5 - timeZone / 24.0) / kCPSPi * 6.0);
}

static long cps_getLunarMonth11(NSInteger yy, double timeZone) {
    long off = cps_jdFromDate(31, 12, yy) - 2415021;
    long k = (long)floor((double)off / 29.530588853);
    long nm = cps_getNewMoonDay(k, timeZone);
    long sunLong = cps_getSunLongitudeSector(nm, timeZone);
    if (sunLong >= 9) {
        nm = cps_getNewMoonDay(k - 1, timeZone);
    }
    return nm;
}

static long cps_getLeapMonthOffset(long a11, double timeZone) {
    long k = (long)floor(((double)a11 - 2415021.076998695) / 29.530588853 + 0.5);
    long last = 0;
    long i = 1;
    long arc = cps_getSunLongitudeSector(cps_getNewMoonDay(k + i, timeZone), timeZone);
    do {
        last = arc;
        i++;
        arc = cps_getSunLongitudeSector(cps_getNewMoonDay(k + i, timeZone), timeZone);
    } while (arc != last && i < 14);
    return i - 1;
}

CPSLunarDate CPSConvertSolarToVietnameseLunar(NSInteger dd, NSInteger mm, NSInteger yy) {
    const double tz = 7.0; // Asia/Ho_Chi_Minh UTC+7
    long dayNumber = cps_jdFromDate(dd, mm, yy);
    long k = (long)floor(((double)dayNumber - 2415021.076998695) / 29.530588853);
    long monthStart = cps_getNewMoonDay(k + 1, tz);
    if (monthStart > dayNumber) {
        monthStart = cps_getNewMoonDay(k, tz);
    }
    long a11 = cps_getLunarMonth11(yy, tz);
    long b11 = a11;
    NSInteger lunarYear;
    if (a11 >= monthStart) {
        lunarYear = yy;
        a11 = cps_getLunarMonth11(yy - 1, tz);
    } else {
        lunarYear = yy + 1;
        b11 = cps_getLunarMonth11(yy + 1, tz);
    }

    NSInteger lunarDay = (NSInteger)(dayNumber - monthStart + 1);
    long diff = (long)floor((double)(monthStart - a11) / 29.0);
    BOOL isLeap = NO;
    NSInteger lunarMonth = (NSInteger)(diff + 11);

    if (b11 - a11 > 365) {
        long leapMonthDiff = cps_getLeapMonthOffset(a11, tz);
        if (diff >= leapMonthDiff) {
            lunarMonth = (NSInteger)(diff + 10);
            if (diff == leapMonthDiff) {
                isLeap = YES;
            }
        }
    }
    if (lunarMonth > 12) {
        lunarMonth -= 12;
    }
    if (lunarMonth >= 11 && diff < 4) {
        lunarYear -= 1;
    }

    CPSLunarDate out = { lunarDay, lunarMonth, lunarYear, isLeap };
    return out;
}

void CPSFormatCurrentSolarAndLunarVN(NSDate *date, NSString * __autoreleasing *solarOut, NSString * __autoreleasing *lunarOut) {
    static NSCalendar *sCal = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sCal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        NSTimeZone *vnTZ = [NSTimeZone timeZoneWithName:@"Asia/Ho_Chi_Minh"] ?: [NSTimeZone timeZoneForSecondsFromGMT:7 * 3600];
        sCal.timeZone = vnTZ;
    });

    NSDate *now = date ?: [NSDate date];
    NSDateComponents *c = [sCal components:(NSCalendarUnitDay | NSCalendarUnitMonth | NSCalendarUnitYear) fromDate:now];
    CPSLunarDate lun = CPSConvertSolarToVietnameseLunar(c.day, c.month, c.year);

    if (solarOut) {
        *solarOut = [NSString stringWithFormat:@"%02ld/%02ld", (long)c.day, (long)c.month];
    }
    if (lunarOut) {
        *lunarOut = lun.isLeapMonth
            ? [NSString stringWithFormat:@"%02ld/%02ldN", (long)lun.day, (long)lun.month]
            : [NSString stringWithFormat:@"%02ld/%02ld", (long)lun.day, (long)lun.month];
    }
}

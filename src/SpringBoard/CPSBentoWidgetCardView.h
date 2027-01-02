#pragma once

#import "CPSCommon.h"
#import "CPSPreferences.h"

@class CPSBentoWidgetCardView;

extern NSString * const kCPSWeatherDidUpdateNotification;
UIImage *CPSRenderWeatherGraphic(NSInteger wmoCode, BOOL isDay, CGSize size);
void CPSPurgeBentoGraphicCaches(void);

@interface CPSWeatherService : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, readonly) BOOL hasWeather;
@property (nonatomic, readonly) NSInteger temperatureCelsius;
@property (nonatomic, readonly) NSInteger highCelsius;
@property (nonatomic, readonly) NSInteger lowCelsius;
@property (nonatomic, readonly) NSInteger humidityPercent;
@property (nonatomic, readonly) NSInteger wmoWeatherCode;
@property (nonatomic, readonly) BOOL isDaytime;
@property (nonatomic, readonly) NSInteger usAQI; // -1 if unavailable
@property (nonatomic, copy, readonly) NSString *aqiVietnameseLabel;
@property (nonatomic, copy, readonly) NSString *conditionVietnamese;
@property (nonatomic, copy, readonly) NSString *locationName;
@property (nonatomic, copy, readonly) NSString *cityCountryUpper;
@property (nonatomic, copy, readonly) NSArray<NSDictionary *> *hourlyForecast; // 5 items: @{label, temp, code, isDay}

- (void)startPassiveUpdatesIfNeeded;
- (void)updateCoordinateLatitude:(double)latitude longitude:(double)longitude;
- (void)requestRefreshIfNeeded;

@end

@protocol CPSBentoWidgetCardViewDelegate <NSObject>
@optional
- (void)bentoWidgetCardDidTapSwitchSlot:(CPSBentoWidgetCardView *)cardView;
- (void)bentoWidgetCardDidInteract:(CPSBentoWidgetCardView *)cardView;
@end

@interface CPSBentoWidgetCardView : UIView

@property (nonatomic, weak) id<CPSBentoWidgetCardViewDelegate> delegate;
@property (nonatomic, assign) NSInteger slotTag;
@property (nonatomic, assign) CPSPresetSlotKind widgetKind;     // CPSPresetSlotInfoWidget or CPSPresetSlotMusicWidget
@property (nonatomic, assign) uint32_t infoFieldMask;           // CPSInfoFieldMask bitmask
@property (nonatomic, assign) BOOL chromeHidden;

- (void)setChromeHidden:(BOOL)chromeHidden animated:(BOOL)animated;
- (void)refreshContentNow;
- (void)stopTimers;

@end

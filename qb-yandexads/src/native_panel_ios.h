#pragma once
#if defined(DM_PLATFORM_IOS)
#import <UIKit/UIKit.h>
#import <YandexMobileAds/YandexMobileAds-Swift.h>

namespace yandexads {
/// Создаёт native-панель заданной ширины в points; при нехватке места или ошибке SDK возвращает nil и NSError.
YMANativeAdView* CreateNativePanel(id<YMANativeAd> ad, CGFloat width, CGFloat availableHeight, NSError** error);
}
#endif

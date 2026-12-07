#if defined(DM_PLATFORM_IOS)
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <YandexMobileAds/YandexMobileAds-Swift.h>
#import "native_panel_ios.h"
#include "bridge.h"
#include "ad_state.h"
#include <atomic>

namespace {
static const int64_t kTimeoutSeconds = 120;
static const double kAppOpenMaxAgeSeconds = 4 * 60 * 60;
static const long kQueueCapacity = 256;
static bool sdkLoggingEnabled = false;

/// Преобразует NSData в строку UTF-8 без потери нулевых байтов.
static std::string Bytes(NSData* data) {
    return data.length ? std::string(static_cast<const char*>(data.bytes), data.length) : std::string();
}

/// Ищет корневой контроллер активного окна приложения на главном потоке.
static UIViewController* RootController() {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return nil;
    UIWindow* candidate = nil;
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow* window in ((UIWindowScene*)scene).windows) {
            if (window.isKeyWindow) return window.rootViewController;
            if (!window.hidden && window.rootViewController) candidate = window;
        }
    }
    if (!candidate) {
        id<UIApplicationDelegate> delegate = UIApplication.sharedApplication.delegate;
        if ([delegate respondsToSelector:@selector(window)]) candidate = delegate.window;
    }
    return candidate.rootViewController;
}

/// Возвращает верхний контроллер, из которого разрешено открыть рекламный экран.
static UIViewController* PresentingController() {
    UIViewController* controller = RootController();
    while (controller) {
        if (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed) {
            controller = controller.presentedViewController;
        } else if ([controller isKindOfClass:UINavigationController.class]) {
            UIViewController* visible = ((UINavigationController*)controller).visibleViewController;
            if (!visible || visible == controller) break;
            controller = visible;
        } else if ([controller isKindOfClass:UITabBarController.class]) {
            UIViewController* selected = ((UITabBarController*)controller).selectedViewController;
            if (!selected || selected == controller) break;
            controller = selected;
        } else break;
    }
    return controller;
}

/// Применяет поддерживаемые настройки SDK; логирование iOS можно только включить.
static BOOL Configure(NSDictionary* args, NSString** message) {
    if (args[@"logs_enabled"] && ![args[@"logs_enabled"] boolValue] && sdkLoggingEnabled) {
        if (message) *message = @"SDK iOS не позволяет выключить логирование после включения; нужен перезапуск приложения";
        return NO;
    }
    if (args[@"user_consent"]) [YMAYandexAds setUserConsent:[args[@"user_consent"] boolValue]];
    if (args[@"age_restricted"]) [YMAYandexAds setAgeRestricted:[args[@"age_restricted"] boolValue]];
    if (args[@"location_tracking"]) [YMAYandexAds setLocationTracking:[args[@"location_tracking"] boolValue]];
    if ([args[@"logs_enabled"] boolValue]) { [YMAYandexAds enableLogging]; sdkLoggingEnabled = true; }
    return YES;
}
}

@class QBAdsBridge;

/// Владеет SDK-объектами одного формата и отбрасывает callbacks освобождённого объявления.
@interface QBAdsSlot : NSObject <YMABannerAdViewDelegate, YMAInterstitialAdDelegate,
    YMARewardedAdDelegate, YMAAppOpenAdDelegate, YMANativeAdDelegate> {
@public
    yandexads::AdState state;
}
@property(nonatomic, weak) QBAdsBridge* owner;
@property(nonatomic, copy) NSString* format;
@property(nonatomic, copy) NSString* unitId;
@property(nonatomic, strong) NSMutableDictionary* options;
@property(nonatomic) uint64_t requestId;
@property(nonatomic) uint64_t loadToken;
@property(nonatomic) CFTimeInterval loadedAt;
@property(nonatomic, strong) YMAInterstitialAdLoader* interstitialLoader;
@property(nonatomic, strong) YMARewardedAdLoader* rewardedLoader;
@property(nonatomic, strong) YMAAppOpenAdLoader* appOpenLoader;
@property(nonatomic, strong) YMANativeAdLoader* nativeLoader;
@property(nonatomic, strong) YMAInterstitialAd* interstitial;
@property(nonatomic, strong) YMARewardedAd* rewarded;
@property(nonatomic, strong) YMAAppOpenAd* appOpen;
@property(nonatomic, strong) id<YMANativeAd> nativeAd;
@property(nonatomic, strong) YMABannerAdView* banner;
@property(nonatomic, strong) UIView* panel;
@property(nonatomic, copy) NSArray<NSLayoutConstraint*>* panelConstraints;
/// Создаёт место указанного формата и слабую связь с владельцем.
- (instancetype)initWithFormat:(NSString*)format owner:(QBAdsBridge*)owner;
/// Возвращает true для banner и native, которые можно скрывать без освобождения.
- (BOOL)isPanel;
/// Проверяет принадлежность SDK-объекта текущему объявлению места.
- (BOOL)ownsAd:(id)ad;
/// Освобождает представления и делегаты, сохраняя повторно используемые загрузчики.
- (void)clearAds;
/// Отменяет загрузчики, когда SDK предоставляет соответствующий метод.
- (void)cancelLoading;
@end

/// Управляет пятью форматами iOS; состояние SDK изменяется исключительно на главном потоке.
@interface QBAdsBridge : NSObject {
    std::atomic<bool> _closed;
    NSMutableDictionary<NSString*, QBAdsSlot*>* _slots;
    QBAdsSlot* _fullscreen;
    BOOL _initialized;
    BOOL _initializing;
    uint64_t _initializationGeneration;
}
/// Возвращает true после закрытия моста из игрового потока.
- (BOOL)isClosed;
/// Принимает разобранную команду на главном потоке приложения.
- (void)execute:(NSString*)operation args:(NSDictionary*)args request:(uint64_t)requestId;
/// Немедленно блокирует ответы, затем освобождает SDK-объекты в главном потоке.
- (void)stop;
/// Публикует результат команды или текст ошибки, сохраняя UTF-8.
- (void)reply:(uint64_t)requestId code:(const char*)code value:(id)value;
/// Публикует JSON-событие выбранного места с дополнительными полями.
- (void)emit:(QBAdsSlot*)slot name:(NSString*)name fields:(NSDictionary*)fields critical:(BOOL)critical;
/// Завершает загрузку только при совпадении поколения и сохраняет SDK-объект.
- (void)loaded:(QBAdsSlot*)slot token:(uint64_t)token ad:(id)ad error:(NSError*)error;
/// Завершает загрузку отказом, игнорируя поздние ответы отменённого поколения.
- (void)loadFailed:(QBAdsSlot*)slot token:(uint64_t)token code:(const char*)code message:(NSString*)message;
/// Публикует подтверждение показа актуального объявления.
- (void)shown:(QBAdsSlot*)slot ad:(id)ad;
/// Завершает актуальный показ, публикуя dismiss либо ошибку SDK.
- (void)finished:(QBAdsSlot*)slot ad:(id)ad error:(NSError*)error;
/// Передаёт клик актуального показываемого объявления.
- (void)clicked:(QBAdsSlot*)slot ad:(id)ad;
/// Передаёт ILRD актуального показываемого объявления.
- (void)impression:(QBAdsSlot*)slot ad:(id)ad data:(id<YMAImpressionData>)data;
/// Передаёт единственную подтверждённую SDK награду текущего показа.
- (void)rewarded:(QBAdsSlot*)slot ad:(YMARewardedAd*)ad reward:(id<YMAReward>)reward;
/// Скрывает панель и сохраняет её готовность к повторному показу.
- (void)hide:(QBAdsSlot*)slot;
@end

@implementation QBAdsBridge
/// Создаёт пустые места без обращения к UIKit и SDK из игрового потока.
- (instancetype)init {
    self = [super init];
    if (self) {
        _closed.store(false);
        _slots = [NSMutableDictionary dictionary];
        for (NSString* format in @[@"banner", @"interstitial", @"rewarded", @"app_open", @"native"]) {
            _slots[format] = [[QBAdsSlot alloc] initWithFormat:format owner:self];
        }
    }
    return self;
}

- (BOOL)isClosed { return _closed.load(); }

- (void)reply:(uint64_t)requestId code:(const char*)code value:(id)value {
    if (_closed.load()) return;
    if (code) {
        NSString* text = [value isKindOfClass:NSString.class] ? value : @"Ошибка SDK iOS";
        yandexads::Complete(requestId, code, Bytes([text dataUsingEncoding:NSUTF8StringEncoding]));
    } else {
        NSData* data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed error:nil];
        if (data) yandexads::Complete(requestId, "", Bytes(data));
        else yandexads::Complete(requestId, "invalid_response", "Не удалось закодировать ответ iOS");
    }
}

- (void)emit:(QBAdsSlot*)slot name:(NSString*)name fields:(NSDictionary*)fields critical:(BOOL)critical {
    if (_closed.load()) return;
    NSLog(@"[QB ADS] event %@ %@", name, slot.format);
    NSMutableDictionary* event = [@{@"name": name, @"format": slot.format, @"ad_unit_id": slot.unitId ?: @""} mutableCopy];
    if (fields) [event addEntriesFromDictionary:fields];
    NSData* data = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (data) yandexads::Emit(Bytes(data), critical);
}

/// Отменяет загрузку места и освобождает объявления; notify сообщает отмену и закрытие панели.
- (void)releaseSlot:(QBAdsSlot*)slot notify:(BOOL)notify {
    const BOOL wasLoading = slot->state.loading;
    const BOOL wasShowing = slot->state.showing;
    const uint64_t requestId = slot.requestId;
    slot->state.Clear();
    if (_fullscreen == slot) _fullscreen = nil;
    [slot cancelLoading];
    if (notify && wasLoading) [self reply:requestId code:"cancelled" value:@"Загрузка отменена"];
    if (notify && wasShowing) [self emit:slot name:@"dismissed" fields:nil critical:YES];
    [slot clearAds];
}

/// Освобождает app open после истечения срока годности, если показ ещё не начат.
- (void)expireAppOpen:(QBAdsSlot*)slot {
    if ([slot.format isEqualToString:@"app_open"] && slot->state.loaded && CACurrentMediaTime() - slot.loadedAt >= kAppOpenMaxAgeSeconds) {
        [self releaseSlot:slot notify:NO];
    }
}

/// Применяет конфигурацию и запускает SDK с ограниченным временем ожидания.
- (void)initializeSdk:(NSDictionary*)args request:(uint64_t)requestId {
    if (_initializing) { [self reply:requestId code:"busy" value:@"Инициализация уже выполняется"]; return; }
    NSString* message = nil;
    if (!Configure(args, &message)) { [self reply:requestId code:"unsupported_option" value:message]; return; }
    if (_initialized) { [self reply:requestId code:nullptr value:@YES]; return; }
    _initializing = YES;
    const uint64_t generation = ++_initializationGeneration;
    __weak QBAdsBridge* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kTimeoutSeconds * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        QBAdsBridge* owner = weakSelf;
        if (!owner || owner.isClosed || generation != owner->_initializationGeneration || !owner->_initializing) return;
        owner->_initializing = NO;
        ++owner->_initializationGeneration;
        [owner reply:requestId code:"timeout" value:@"Истекло время инициализации iOS SDK"];
    });
    @try {
        [YMAYandexAds initializeSDKWithCompletionHandler:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                QBAdsBridge* owner = weakSelf;
                if (!owner || owner.isClosed || generation != owner->_initializationGeneration || !owner->_initializing) return;
                owner->_initialized = YES;
                owner->_initializing = NO;
                [owner reply:requestId code:nullptr value:@YES];
            });
        }];
    } @catch (NSException* exception) {
        _initializing = NO;
        ++_initializationGeneration;
        [self reply:requestId code:"sdk_error" value:exception.reason ?: exception.name];
    }
}

/// Возвращает доступную ширину панели в points с учётом safe area и запроса игры.
- (CGFloat)widthFor:(NSDictionary*)args parent:(UIView*)parent {
    const CGFloat available = CGRectGetWidth(parent.bounds) - parent.safeAreaInsets.left - parent.safeAreaInsets.right;
    return MAX(1, MIN(available, args[@"width"] ? [args[@"width"] doubleValue] : available));
}

/// Запускает загрузку SDK и связывает ответ с текущим поколением места.
- (void)load:(QBAdsSlot*)slot args:(NSDictionary*)args request:(uint64_t)requestId {
    if (slot->state.loading || slot->state.showing) { [self reply:requestId code:"busy" value:@"Место занято"]; return; }
    [self releaseSlot:slot notify:NO];
    const uint64_t token = slot->state.BeginLoad();
    slot.loadToken = token;
    slot.unitId = args[@"ad_unit_id"];
    slot.options = [args mutableCopy];
    slot.requestId = requestId;
    __weak QBAdsBridge* weakSelf = self;
    __weak QBAdsSlot* weakSlot = slot;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kTimeoutSeconds * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        QBAdsBridge* owner = weakSelf;
        QBAdsSlot* target = weakSlot;
        if (owner && target && !owner.isClosed) [owner loadFailed:target token:token code:"timeout" message:@"Истекло время загрузки"];
    });
    @try {
        YMAAdRequest* request = [[YMAAdRequest alloc] initWithAdUnitID:slot.unitId targeting:nil
            adTheme:YMAAdThemeUnspecified biddingData:nil headerBiddingData:nil parameters:nil];
        if ([slot.format isEqualToString:@"interstitial"]) {
            if (!slot.interstitialLoader) slot.interstitialLoader = [[YMAInterstitialAdLoader alloc] init];
            [slot.interstitialLoader loadAdWith:request completionHandler:^(YMAInterstitialAd* ad, NSError* error) {
                QBAdsBridge* owner = weakSelf;
                QBAdsSlot* target = weakSlot;
                if (owner && target) [owner loaded:target token:token ad:ad error:error];
            }];
        } else if ([slot.format isEqualToString:@"rewarded"]) {
            if (!slot.rewardedLoader) slot.rewardedLoader = [[YMARewardedAdLoader alloc] init];
            [slot.rewardedLoader loadAdWith:request completionHandler:^(YMARewardedAd* ad, NSError* error) {
                QBAdsBridge* owner = weakSelf;
                QBAdsSlot* target = weakSlot;
                if (owner && target) [owner loaded:target token:token ad:ad error:error];
            }];
        } else if ([slot.format isEqualToString:@"app_open"]) {
            if (!slot.appOpenLoader) slot.appOpenLoader = [[YMAAppOpenAdLoader alloc] init];
            [slot.appOpenLoader loadAdWith:request completionHandler:^(YMAAppOpenAd* ad, NSError* error) {
                QBAdsBridge* owner = weakSelf;
                QBAdsSlot* target = weakSlot;
                if (owner && target) [owner loaded:target token:token ad:ad error:error];
            }];
        } else if ([slot.format isEqualToString:@"native"]) {
            slot.nativeLoader = [[YMANativeAdLoader alloc] init];
            YMANativeAdOptions* options = [[YMANativeAdOptions alloc] initWithShouldLoadImagesAutomatically:YES];
            [slot.nativeLoader loadAdWith:request options:options completionHandler:^(id<YMANativeAd> ad, NSError* error) {
                QBAdsBridge* owner = weakSelf;
                QBAdsSlot* target = weakSlot;
                if (owner && target) [owner loaded:target token:token ad:ad error:error];
            }];
        } else {
            UIView* parent = RootController().view;
            if (!parent.window) { [self loadFailed:slot token:token code:"activity_unavailable" message:@"Окно iOS недоступно"]; return; }
            const CGFloat width = [self widthFor:args parent:parent];
            YMABannerAdSize* size = args[@"max_height"]
                ? [YMABannerAdSize inlineWithWidth:width maxHeight:[args[@"max_height"] doubleValue]]
                : [YMABannerAdSize stickyWithContainerWidth:width];
            slot.banner = [[YMABannerAdView alloc] initWithAdSize:size];
            slot.banner.delegate = slot;
            slot.banner.hidden = YES;
            slot.panel = slot.banner;
            [slot.banner loadAdWithRequest:request];
        }
    } @catch (NSException* exception) {
        [self loadFailed:slot token:token code:"sdk_error" message:exception.reason ?: exception.name];
    }
}

- (void)loaded:(QBAdsSlot*)slot token:(uint64_t)token ad:(id)ad error:(NSError*)error {
    if (_closed.load()) return;
    if (error || !ad) { [self loadFailed:slot token:token code:"load_failed" message:error.localizedDescription ?: @"SDK не вернул объявление"]; return; }
    if (!slot->state.FinishLoad(token, true)) return;
    if ([slot.format isEqualToString:@"interstitial"]) slot.interstitial = ad;
    else if ([slot.format isEqualToString:@"rewarded"]) slot.rewarded = ad;
    else if ([slot.format isEqualToString:@"app_open"]) slot.appOpen = ad;
    else if ([slot.format isEqualToString:@"native"]) slot.nativeAd = ad;
    slot.loadedAt = CACurrentMediaTime();
    [self reply:slot.requestId code:nullptr value:@YES];
    [self emit:slot name:@"loaded" fields:nil critical:NO];
}

- (void)loadFailed:(QBAdsSlot*)slot token:(uint64_t)token code:(const char*)code message:(NSString*)message {
    if (_closed.load() || !slot->state.FinishLoad(token, false)) return;
    [self reply:slot.requestId code:code value:message];
    [self emit:slot name:@"load_failed" fields:@{@"message": message} critical:NO];
    [self releaseSlot:slot notify:NO];
}

/// Добавляет панель в safe area; возвращает NO и ошибку, если её нельзя показать целиком.
- (BOOL)attach:(QBAdsSlot*)slot parent:(UIView*)parent error:(NSError**)error {
    if (slot.panelConstraints) [NSLayoutConstraint deactivateConstraints:slot.panelConstraints];
    [slot.panel removeFromSuperview];
    const CGSize size = [slot.format isEqualToString:@"banner"] ? [slot.banner adContentSize] : slot.panel.bounds.size;
    const CGFloat height = CGRectGetHeight(parent.bounds) - parent.safeAreaInsets.top - parent.safeAreaInsets.bottom;
    const CGFloat width = [self widthFor:@{} parent:parent];
    if (size.width <= 0 || size.height <= 0 || size.width > width || size.height > height) {
        if (error) *error = [NSError errorWithDomain:@"QbYandexAds.Panel" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Рекламная панель не помещается в safe area"}];
        return NO;
    }
    [parent addSubview:slot.panel];
    slot.panel.translatesAutoresizingMaskIntoConstraints = NO;
    UILayoutGuide* safe = parent.safeAreaLayoutGuide;
    NSLayoutConstraint* edge = [slot.options[@"position"] isEqualToString:@"top"]
        ? [slot.panel.topAnchor constraintEqualToAnchor:safe.topAnchor]
        : [slot.panel.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor];
    slot.panelConstraints = @[
        [slot.panel.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [slot.panel.widthAnchor constraintEqualToConstant:size.width],
        [slot.panel.heightAnchor constraintEqualToConstant:size.height], edge
    ];
    [NSLayoutConstraint activateConstraints:slot.panelConstraints];
    slot.panel.hidden = NO;
    return YES;
}

/// Показывает готовое объявление, проверяя окно, занятость и параметры панелей.
- (void)show:(QBAdsSlot*)slot args:(NSDictionary*)args request:(uint64_t)requestId {
    [self expireAppOpen:slot];
    if (slot->state.showing || (![slot isPanel] && _fullscreen)) { [self reply:requestId code:"busy" value:@"Реклама уже показывается"]; return; }
    if (!slot->state.loaded) { [self reply:requestId code:"not_loaded" value:@"Сначала загрузите объявление"]; return; }
    UIViewController* presenter = PresentingController();
    UIView* parent = RootController().view;
    if (!presenter.view.window || !parent.window) { [self reply:requestId code:"activity_unavailable" value:@"Контроллер iOS недоступен"]; return; }
    if ([slot isPanel]) {
        if ([slot.format isEqualToString:@"banner"] && (args[@"width"] || args[@"max_height"])) {
            [self reply:requestId code:"invalid_argument" value:@"Размер баннера задаётся при load"]; return;
        }
        if (args[@"position"]) slot.options[@"position"] = args[@"position"];
        if (args[@"width"]) slot.options[@"width"] = args[@"width"];
        NSError* error = nil;
        if ([slot.format isEqualToString:@"native"]) {
            if (!slot.panel || args[@"width"]) {
                if (slot.panelConstraints) [NSLayoutConstraint deactivateConstraints:slot.panelConstraints];
                [slot.panel removeFromSuperview];
                slot.panel = yandexads::CreateNativePanel(slot.nativeAd, [self widthFor:slot.options parent:parent],
                    CGRectGetHeight(parent.bounds) - parent.safeAreaInsets.top - parent.safeAreaInsets.bottom, &error);
            }
            slot.nativeAd.delegate = slot;
        }
        if (!slot.panel || ![self attach:slot parent:parent error:&error]) {
            NSString* message = error.localizedDescription ?: @"Не удалось создать рекламную панель";
            [self reply:requestId code:"show_failed" value:message];
            [self emit:slot name:@"show_failed" fields:@{@"message": message} critical:YES];
            return;
        }
        slot->state.BeginShow(false);
        [self emit:slot name:@"shown" fields:nil critical:NO];
        [self reply:requestId code:nullptr value:@YES];
        return;
    }
    slot->state.BeginShow(true);
    _fullscreen = slot;
    if (slot.interstitial) { slot.interstitial.delegate = slot; [slot.interstitial showFromViewController:presenter]; }
    else if (slot.rewarded) { slot.rewarded.delegate = slot; [slot.rewarded showFromViewController:presenter]; }
    else if (slot.appOpen) { slot.appOpen.delegate = slot; [slot.appOpen showFromViewController:presenter]; }
    [self reply:requestId code:nullptr value:@YES];
}

- (void)hide:(QBAdsSlot*)slot {
    slot.panel.hidden = YES;
    if (slot->state.Dismiss()) [self emit:slot name:@"dismissed" fields:nil critical:YES];
}

- (void)execute:(NSString*)operation args:(NSDictionary*)args request:(uint64_t)requestId {
    if (_closed.load()) return;
    @try {
        if ([operation isEqualToString:@"initialize"]) { [self initializeSdk:args request:requestId]; return; }
        if (!_initialized) { [self reply:requestId code:"not_initialized" value:@"Дождитесь завершения initialize"]; return; }
        if ([operation isEqualToString:@"configure"]) {
            NSString* message = nil;
            if (Configure(args, &message)) [self reply:requestId code:nullptr value:@YES];
            else [self reply:requestId code:"unsupported_option" value:message];
            return;
        }
        QBAdsSlot* slot = _slots[args[@"format"]];
        if (!slot) { [self reply:requestId code:"invalid_argument" value:@"Неизвестный рекламный формат"]; return; }
        if ([operation isEqualToString:@"load"]) [self load:slot args:args request:requestId];
        else if ([operation isEqualToString:@"show"]) [self show:slot args:args request:requestId];
        else if ([operation isEqualToString:@"hide"]) {
            if (![slot isPanel]) { [self reply:requestId code:"invalid_argument" value:@"Формат нельзя скрыть"]; return; }
            [self hide:slot];
            [self reply:requestId code:nullptr value:@YES];
        } else if ([operation isEqualToString:@"destroy"]) {
            if (slot->state.showing && ![slot isPanel]) { [self reply:requestId code:"busy" value:@"Реклама показывается"]; return; }
            [self releaseSlot:slot notify:YES];
            [self reply:requestId code:nullptr value:@YES];
        } else if ([operation isEqualToString:@"state"]) {
            [self expireAppOpen:slot];
            [self reply:requestId code:nullptr value:@{@"loaded": @(slot->state.loaded), @"loading": @(slot->state.loading), @"showing": @(slot->state.showing)}];
        } else [self reply:requestId code:"invalid_argument" value:@"Неизвестная операция"];
    } @catch (NSException* exception) {
        QBAdsSlot* slot = _slots[args[@"format"] ?: @""];
        if (slot && [operation isEqualToString:@"show"] && slot->state.showing) {
            [self emit:slot name:@"show_failed" fields:@{@"message": exception.reason ?: exception.name} critical:YES];
            [self releaseSlot:slot notify:NO];
        }
        [self reply:requestId code:"sdk_error" value:exception.reason ?: exception.name];
    }
}

- (void)shown:(QBAdsSlot*)slot ad:(id)ad {
    if (!_closed.load() && slot->state.showing && [slot ownsAd:ad]) [self emit:slot name:@"shown" fields:nil critical:NO];
}

- (void)finished:(QBAdsSlot*)slot ad:(id)ad error:(NSError*)error {
    if (_closed.load() || ![slot ownsAd:ad] || !slot->state.Dismiss()) return;
    _fullscreen = nil;
    [self emit:slot name:error ? @"show_failed" : @"dismissed"
        fields:error ? @{@"message": error.localizedDescription} : nil critical:YES];
    [slot clearAds];
}

- (void)clicked:(QBAdsSlot*)slot ad:(id)ad {
    if (!_closed.load() && slot->state.showing && [slot ownsAd:ad]) [self emit:slot name:@"clicked" fields:nil critical:NO];
}

- (void)impression:(QBAdsSlot*)slot ad:(id)ad data:(id<YMAImpressionData>)data {
    if (!_closed.load() && slot->state.showing && [slot ownsAd:ad]) {
        [self emit:slot name:@"impression" fields:data ? @{@"impression_data": data.rawData} : nil critical:NO];
    }
}

- (void)rewarded:(QBAdsSlot*)slot ad:(YMARewardedAd*)ad reward:(id<YMAReward>)reward {
    if (!_closed.load() && slot.rewarded == ad && slot->state.Reward()) {
        [self emit:slot name:@"rewarded" fields:@{@"amount": @(reward.amount), @"reward_type": reward.type} critical:YES];
    }
}

- (void)stop {
    _closed.store(true);
    dispatch_async(dispatch_get_main_queue(), ^{
        for (QBAdsSlot* slot in self->_slots.allValues) [self releaseSlot:slot notify:NO];
        self->_fullscreen = nil;
        self->_initializing = NO;
        ++self->_initializationGeneration;
    });
}
@end

@implementation QBAdsSlot
- (instancetype)initWithFormat:(NSString*)format owner:(QBAdsBridge*)owner {
    self = [super init];
    if (self) { _format = [format copy]; _owner = owner; }
    return self;
}
- (BOOL)isPanel { return [self.format isEqualToString:@"banner"] || [self.format isEqualToString:@"native"]; }
- (BOOL)ownsAd:(id)ad { return ad && (ad == self.interstitial || ad == self.rewarded || ad == self.appOpen || ad == self.nativeAd || ad == self.banner); }
- (void)cancelLoading {
    [self.interstitialLoader cancelLoading];
    [self.rewardedLoader cancelLoading];
    [self.appOpenLoader cancelLoading];
    self.nativeLoader = nil;
}
- (void)clearAds {
    self.interstitial.delegate = nil;
    self.rewarded.delegate = nil;
    self.appOpen.delegate = nil;
    self.nativeAd.delegate = nil;
    self.banner.delegate = nil;
    if (self.panelConstraints) [NSLayoutConstraint deactivateConstraints:self.panelConstraints];
    self.panelConstraints = nil;
    [self.panel removeFromSuperview];
    self.interstitial = nil;
    self.rewarded = nil;
    self.appOpen = nil;
    self.nativeAd = nil;
    self.banner = nil;
    self.panel = nil;
}

/// Принимает загрузку только текущего экземпляра баннера.
- (void)bannerAdViewDidLoad:(YMABannerAdView*)ad { if (ad == self.banner) [self.owner loaded:self token:self.loadToken ad:ad error:nil]; }
/// Передаёт отказ текущей загрузки баннера.
- (void)bannerAdViewDidFailLoading:(YMABannerAdView*)ad error:(NSError*)error { if (ad == self.banner) [self.owner loadFailed:self token:self.loadToken code:"load_failed" message:error.localizedDescription]; }
/// Передаёт клик баннера.
- (void)bannerAdViewDidClick:(YMABannerAdView*)ad { [self.owner clicked:self ad:ad]; }
/// Исполняет запрос SDK на закрытие только актуальной панели.
- (void)bannerAdViewDidClose:(YMABannerAdView*)ad { if (ad == self.banner) [self.owner hide:self]; }
/// Передаёт ILRD баннера.
- (void)bannerAdView:(YMABannerAdView*)ad didTrackImpressionWithData:(id<YMAImpressionData>)data { [self.owner impression:self ad:ad data:data]; }

/// Передаёт подтверждение межстраничного показа.
- (void)interstitialAdDidShow:(YMAInterstitialAd*)ad { [self.owner shown:self ad:ad]; }
/// Передаёт закрытие межстраничного показа.
- (void)interstitialAdDidDismiss:(YMAInterstitialAd*)ad { [self.owner finished:self ad:ad error:nil]; }
/// Передаёт отказ межстраничного показа.
- (void)interstitialAd:(YMAInterstitialAd*)ad didFailToShowWithError:(NSError*)error { [self.owner finished:self ad:ad error:error]; }
/// Передаёт клик межстраничного объявления.
- (void)interstitialAdDidClick:(YMAInterstitialAd*)ad { [self.owner clicked:self ad:ad]; }
/// Передаёт ILRD межстраничного объявления.
- (void)interstitialAd:(YMAInterstitialAd*)ad didTrackImpressionWithData:(id<YMAImpressionData>)data { [self.owner impression:self ad:ad data:data]; }

/// Передаёт подтверждение показа с наградой.
- (void)rewardedAdDidShow:(YMARewardedAd*)ad { [self.owner shown:self ad:ad]; }
/// Передаёт закрытие показа с наградой.
- (void)rewardedAdDidDismiss:(YMARewardedAd*)ad { [self.owner finished:self ad:ad error:nil]; }
/// Передаёт отказ показа с наградой.
- (void)rewardedAd:(YMARewardedAd*)ad didFailToShowWithError:(NSError*)error { [self.owner finished:self ad:ad error:error]; }
/// Передаёт клик объявления с наградой.
- (void)rewardedAdDidClick:(YMARewardedAd*)ad { [self.owner clicked:self ad:ad]; }
/// Передаёт ILRD объявления с наградой.
- (void)rewardedAd:(YMARewardedAd*)ad didTrackImpressionWithData:(id<YMAImpressionData>)data { [self.owner impression:self ad:ad data:data]; }
/// Передаёт подтверждённую SDK награду.
- (void)rewardedAd:(YMARewardedAd*)ad didReward:(id<YMAReward>)reward { [self.owner rewarded:self ad:ad reward:reward]; }

/// Передаёт подтверждение app open показа.
- (void)appOpenAdDidShow:(YMAAppOpenAd*)ad { [self.owner shown:self ad:ad]; }
/// Передаёт закрытие app open.
- (void)appOpenAdDidDismiss:(YMAAppOpenAd*)ad { [self.owner finished:self ad:ad error:nil]; }
/// Передаёт отказ app open показа.
- (void)appOpenAd:(YMAAppOpenAd*)ad didFailToShowWithError:(NSError*)error { [self.owner finished:self ad:ad error:error]; }
/// Передаёт клик app open.
- (void)appOpenAdDidClick:(YMAAppOpenAd*)ad { [self.owner clicked:self ad:ad]; }
/// Передаёт ILRD app open.
- (void)appOpenAd:(YMAAppOpenAd*)ad didTrackImpressionWithData:(id<YMAImpressionData>)data { [self.owner impression:self ad:ad data:data]; }

/// Передаёт клик native-объявления.
- (void)nativeAdDidClick:(id<YMANativeAd>)ad { [self.owner clicked:self ad:ad]; }
/// Передаёт ILRD native-объявления.
- (void)nativeAd:(id<YMANativeAd>)ad didTrackImpressionWithData:(id<YMAImpressionData>)data { [self.owner impression:self ad:ad data:data]; }
@end

namespace yandexads {
static QBAdsBridge* bridge = nil;
static dispatch_semaphore_t queueCapacity;

/// Создаёт адаптер и ограничитель UI-очереди без вызовов SDK из игрового потока.
bool InitializePlatform() {
    if (!queueCapacity) queueCapacity = dispatch_semaphore_create(kQueueCapacity);
    bridge = [[QBAdsBridge alloc] init];
    return bridge != nil;
}

/// Копирует JSON и добавляет команду на главный поток без блокировки игры.
bool Submit(uint64_t requestId, const char* operation, const char* json, size_t size) {
    QBAdsBridge* owner = bridge;
    if (!owner || owner.isClosed || dispatch_semaphore_wait(queueCapacity, DISPATCH_TIME_NOW) != 0) return false;
    NSString* name = [NSString stringWithUTF8String:operation];
    NSData* data = [NSData dataWithBytes:json length:size];
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            @try {
                if (!owner.isClosed) {
                    id args = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                    if ([args isKindOfClass:NSDictionary.class]) [owner execute:name args:args request:requestId];
                    else [owner reply:requestId code:"invalid_argument" value:@"Некорректные JSON-параметры"];
                }
            } @catch (NSException* exception) {
                [owner reply:requestId code:"sdk_error" value:exception.reason ?: exception.name];
            } @finally {
                dispatch_semaphore_signal(queueCapacity);
            }
        }
    });
    return true;
}

/// Блокирует поздние ответы старого моста и освобождает его UI-ресурсы без ожидания.
void FinalizePlatform() {
    [bridge stop];
    bridge = nil;
}
}
#endif

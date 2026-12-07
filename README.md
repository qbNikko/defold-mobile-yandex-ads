# Яндекс Реклама для Defold

`qb-yandexads` — библиотека для показа Яндекс Рекламы в играх на Defold под Android и iOS. Поддерживает баннеры, межстраничную рекламу, рекламу с наградой, рекламу при открытии приложения и нативные объявления.

Библиотека подключает Яндекс Mobile Ads SDK и адаптер myTarget. Из Lua можно настроить блоки, загрузить и показать объявление, получить события показа и выдать игроку награду.

## Требования

- Android 5.0 (API 21) или новее.
- iOS 15 или новее.
- Defold 1.13.2 или новее.
- Для сборки нативного расширения — локальный Extender с инструментами целевой платформы. Для iOS нужен Mac с Xcode и CocoaPods.

На Android и iOS используется настоящий SDK. На настольных платформах и HTML5 модуль можно вызывать без проверки `is_supported`: инициализация и очистка работают, а загрузка и показ сообщают о недоступности рекламы через callback. Для проверки игровой логики есть режим имитации.

| Зависимость | Версия в проекте |
| --- | --- |
| `com.yandex.android:mobileads` | `8.7.0` |
| `com.yandex.ads.mediation:mobileads-mytarget` | `5.51.2.3` |
| `YandexMobileAds` (iOS) | `8.7.1` |
| `MyTargetYandexMobileAdsAdapters` (iOS) | `5.46.0.1` |

Зависимости Яндекс Рекламы загружаются из [ads.maven.yandex.net](https://ads.maven.yandex.net/). Остальные зависимости — из Google Maven и Maven Central.

## Подключение

Скопируйте папку `qb-yandexads` в свой проект или добавьте URL ZIP-архива нужного тега либо коммита в **game.project → Project → Dependencies**, затем выполните **Project → Fetch Libraries**.

Подключите модуль:

```lua
local ads = require("qb-yandexads.ads")
```

В `game.project` укажите ID блоков:

```ini
[yandexads]
banner = demo-banner-yandex
interstitial = demo-interstitial-yandex
rewarded = demo-rewarded-yandex
app_open = demo-appopenad-yandex
native = demo-native-content-yandex
```

Это тестовые блоки. Перед выпуском игры замените их своими ID из кабинета РСЯ. Неиспользуемые форматы можно оставить пустыми.

Если ID платформ отличаются, задайте их в секциях `[yandexads_ios]` и `[yandexads_android]` с такими же ключами. Значения платформы имеют приоритет над общей секцией, а параметры `ads.initialize` — над обеими секциями.

## Первый показ

Сначала инициализируйте SDK и загрузите объявление:

```lua
local accepted, err = ads.initialize({
    user_consent = false,
    location_tracking = false,
}, function(result, init_error)
    if init_error then
        print(init_error.code, init_error.message)
        return
    end

    local queued, load_error = ads.load_interstitial(function(loaded, error)
        if error then
            print(error.code, error.message)
            return
        end
        print("Объявление готово")
    end)

    if not queued then
        print(load_error.code, load_error.message)
    end
end)

if not accepted then
    print(err.code, err.message)
end
```

Когда загрузка завершится, вызовите из обработчика игровой кнопки:

```lua
local accepted, err = ads.show_interstitial()
if not accepted then
    print(err.code, err.message)
end
```

События показа, закрытия и награды приходят через `ads.set_listener`. Установите его до загрузки рекламы. Успешный вызов `show_rewarded` сам по себе не даёт права выдать награду — дождитесь события `rewarded`.

## Тестирование на компьютере

Передайте параметр при инициализации:

```lua
ads.initialize({ test_mode = true }, callback)
```

На настольных платформах и HTML5 библиотека имитирует загрузку, показ, закрытие и награду. Сеть и рекламные SDK не используются. Тестовая награда — `amount = 1`, `reward_type = "test"`. На Android и iOS параметр игнорируется: работает настоящий SDK; для проверки рекламы используйте demo-ID блоков.

## Документация

- [Подключение, настройки и примеры](docs/USAGE.md)
- [Все методы и события](docs/qb-yandexads-api.md)
- [Тесты и сборка](docs/TESTING.md)

Чтобы открыть демонстрационный проект, загрузите этот репозиторий и откройте его `game.project` в Defold. В демо включён `test_mode`: на настольных платформах и HTML5 кнопки имитируют рекламу, на Android и iOS используются тестовые блоки настоящего SDK.

## Состояние проекта

Локальные тесты Lua, Java и C++ проходят. Java-адаптер проверен компиляцией с SDK из проекта. Вызовы и делегаты iOS сверены с заголовками SDK 8.7.1. Компиляция Objective-C++, сборка APK/AAB/IPA и реальные показы на устройствах пока не проверены.

## Лицензия

Исходный код библиотеки распространяется по [MIT](LICENSE). Яндекс Mobile Ads SDK, myTarget и другие зависимости распространяются по своим лицензиям.

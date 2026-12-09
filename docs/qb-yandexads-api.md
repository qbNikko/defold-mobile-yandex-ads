# Методы модуля ads

```lua
local ads = require("qb-yandexads.ads")
```

Форматы рекламы: `banner`, `interstitial`, `rewarded`, `app_open`, `native`. Для каждого формата библиотека хранит одно объявление.

## Результаты вызова

Кроме `is_supported`, методы возвращают `true`, если команда принята, либо `nil, err`, если её выполнить нельзя. Ошибка — таблица с полями `code` и `message`.

Callback команды принимает два аргумента:

```lua
local function callback(result, err)
    if err then
        print(err.code, err.message)
        return
    end
    print(result)
end
```

После успешного выполнения `result` равен `true`. У `get_state` вместо `true` приходит таблица состояния. При ошибке `result` равен `nil`.

Возвращаемое `true` означает только приём команды. Callback сообщает результат её выполнения. Если команда сразу вернула `nil, err`, callback не вызывается. При вызове без callback ошибки SDK выводятся в журнал; ожидаемая недоступность рекламы на настольных платформах и HTML5 не логируется.

Callbacks и listener вызываются из игрового потока Defold. Если компонент, установивший обработчик, уже уничтожен, его обработчик не вызывается.

## is_supported

Проверяет, доступен ли мост Android или iOS библиотеки. Возвращает boolean. Готовность SDK к загрузке этот метод не проверяет.

Остальные методы можно вызывать и при false. На настольных платформах и HTML5 они работают без рекламы либо имитируют её при `test_mode = true`. Во время имитации этот метод по-прежнему возвращает false.

```lua
if not ads.is_supported() then
    return
end
```

## initialize

`initialize(options?, callback?)`

Применяет настройки и запускает SDK. Загрузку рекламы начинайте из callback успешной инициализации.

```lua
ads.initialize()
ads.initialize(nil, callback)
ads.initialize({ logs_enabled = true }, callback)
ads.initialize({ rewarded = "R-M-XXXXXX-Y" }, callback)
```

`options` — обычная Lua-таблица. В ней разрешены следующие ключи:

| Ключ | Тип | Назначение |
| --- | --- | --- |
| `banner` | string | ID баннерного блока |
| `interstitial` | string | ID межстраничного блока |
| `rewarded` | string | ID блока с наградой |
| `app_open` | string | ID блока открытия приложения |
| `native` | string | ID нативного блока |
| `user_consent` | boolean | Полученное согласие пользователя |
| `age_restricted` | boolean | Признак детской аудитории |
| `location_tracking` | boolean | Разрешение геолокации в SDK |
| `logs_enabled` | boolean | Диагностические журналы SDK |
| `test_mode` | boolean | Имитация рекламы на настольных платформах и HTML5; по умолчанию false, на Android и iOS игнорируется |

Все ключи необязательны. ID берутся из одноимённых полей секции `[yandexads]` в `game.project`, если не переданы явно. ID должен быть непустой строкой до 512 байт без нулевых байтов. Пустое поле в проекте означает, что блок не настроен. Неизвестные ключи отклоняются.

Платформенные секции `[yandexads_android]` и `[yandexads_ios]` имеют приоритет над общей секцией. Пустое поле платформы пропускается. Параметры initialize имеют приоритет над любыми настройками проекта. На Android и iOS `test_mode` игнорируется. Если ID нигде не задан, для `banner` используется `demo-banner-yandex`, для `interstitial` — `demo-interstitial-yandex`, для `rewarded` — `demo-rewarded-yandex`.

Список ID сохраняется перед пользовательским callback успешной инициализации. При ошибке остаются прежние ID. Повторная успешная инициализация заново читает настройки проекта и применяет переопределения из нового вызова. Уже загруженные объявления сохраняются до новой загрузки или `destroy`.

Если SDK уже запущен, повторный вызов применяет настройки и возвращает успех. Параллельная инициализация получает `busy`. Вызов `initialize(callback)` не поддерживается: для пропуска options передавайте `nil`.

На настольных платформах и HTML5 инициализация завершается успешно на следующем кадре. При `test_mode = true` включается имитация; перед вызовами загрузки дождитесь callback. Повторный initialize без этого параметра выключает имитацию и освобождает её объявления. `configure` параметр test_mode не принимает.

## configure

`configure(options?, callback?)`

Меняет настройки уже запущенного SDK. Принимает `user_consent`, `age_restricted`, `location_tracking`, `logs_enabled` типа boolean. Пропущенные поля сохраняют текущие значения.

```lua
ads.configure({ user_consent = true }, callback)
ads.configure({ logs_enabled = false })
ads.configure(nil, callback)
```

Вызов без настроек ничего не меняет. ID блоков через `configure` не передаются; для них используйте `initialize`.

На iOS SDK позволяет включить логирование, но не выключить его в том же процессе. После `logs_enabled = true` попытка задать false возвращает `unsupported_option`; остальные параметры такого вызова не применяются.

## set_listener

`set_listener(listener?)`

Устанавливает общий обработчик событий для всех форматов. Аргументы listener: `self` — экземпляр Defold-компонента, `event` — таблица события.

```lua
ads.set_listener(function(self, event)
    if event.name == "rewarded" then
        self.coins = (self.coins or 0) + event.amount
    elseif event.name == "load_failed" or event.name == "show_failed" then
        print(event.format, event.message)
    end
end)
```

Listener один на всю библиотеку. Повторный вызов заменяет его со следующего кадра. Устанавливайте обработчик до загрузки рекламы.

На настольных платформах и HTML5 без тестового режима событий нет. В режиме имитации listener получает тестовые события в контексте компонента, который его назначил.

Отключение:

```lua
ads.set_listener(nil)
```

Этот метод не принимает отдельный callback результата. Возвращает `true` при установке или `nil, err` при ошибке.

## Параметры панелей

Методы для баннера и native принимают таблицу `options`:

| Ключ | Тип | Назначение |
| --- | --- | --- |
| `width` | integer | Ширина в dp Android или points iOS, от 1 до 4096 |
| `max_height` | integer | Максимальная высота inline-баннера в dp Android или points iOS, от 1 до 4096 |
| `position` | string | Край окна: `top` или `bottom` |

Без `width` используется доступная ширина окна; переданная ширина ограничивается шириной окна. Без `position` используется `bottom`.

`max_height` применяется только при загрузке баннера. Если его нет, загружается sticky-баннер; если есть — inline-баннер. Размер баннера задаётся при загрузке, а при показе меняется только положение.

Для native ширина задаётся при загрузке или показе. Другие форматы параметры панели не принимают.

## load_banner

`load_banner(options?, callback?)`

Загружает баннер с ID из настроек. Панель остаётся скрытой до команды показа.

```lua
ads.load_banner()
ads.load_banner(callback)
ads.load_banner(nil, callback)
ads.load_banner({ width = 320 }, callback)
ads.load_banner({ width = 320, max_height = 100 })
```

## show_banner

`show_banner(options?, callback?)`

Показывает загруженный или ранее скрытый баннер.

```lua
ads.show_banner()
ads.show_banner(callback)
ads.show_banner(nil, callback)
ads.show_banner({ position = "top" }, callback)
```

В options допускается только `position`. Для изменения размера освободите баннер и загрузите его заново.

## load_interstitial

`load_interstitial(callback?)`

Загружает межстраничную рекламу с ID из настроек.

```lua
ads.load_interstitial()
ads.load_interstitial(callback)
```

## show_interstitial

`show_interstitial(callback?)`

Показывает загруженное межстраничное объявление. После показа нужна новая загрузка.

```lua
ads.show_interstitial()
ads.show_interstitial(callback)
```

## load_rewarded

`load_rewarded(callback?)`

Загружает рекламу с наградой с ID из настроек.

```lua
ads.load_rewarded()
ads.load_rewarded(callback)
```

## show_rewarded

`show_rewarded(callback?)`

Показывает загруженное объявление с наградой. Callback команды подтверждает передачу показа в SDK. Выдавайте награду только по событию `rewarded`.

```lua
ads.show_rewarded()
ads.show_rewarded(callback)
```

Параметры игровой награды в метод не передаются. Для следующего просмотра нужна новая загрузка.

## load_app_open

`load_app_open(callback?)`

Загружает рекламу открытия приложения с ID из настроек.

```lua
ads.load_app_open()
ads.load_app_open(callback)
```

## show_app_open

`show_app_open(callback?)`

Показывает загруженную рекламу открытия приложения по команде игры. Автоматического показа при возврате из фона нет.

```lua
ads.show_app_open()
ads.show_app_open(callback)
```

Объявление старше четырёх часов освобождается при попытке показа или запросе состояния. В таком случае загрузите новое.

## load_native

`load_native(options?, callback?)`

Загружает нативное объявление с ID из настроек. нативная панель создаётся при показе.

```lua
ads.load_native()
ads.load_native(callback)
ads.load_native(nil, callback)
ads.load_native({ width = 360, position = "bottom" }, callback)
```

`max_height` для native не применяется.

## show_native

`show_native(options?, callback?)`

Показывает загруженное нативное объявление в нативной панели над игрой.

```lua
ads.show_native()
ads.show_native(callback)
ads.show_native(nil, callback)
ads.show_native({ width = 320, position = "top" }, callback)
```

После скрытия можно снова показать панель и изменить её ширину. Если карточка не помещается в окно или не удалось привязать обязательный рекламный элемент, возвращается `show_failed`.

## load

`load(format, ad_unit_id?, options?, callback?)`

Общий метод загрузки. Нужен, если формат выбирается во время игры или для одной загрузки требуется другой ID.

```lua
ads.load("rewarded")
ads.load("rewarded", nil, nil, callback)
ads.load("rewarded", "другой-ID", nil, callback)
ads.load("banner", nil, { width = 320 }, callback)
```

Второй аргумент — явный ID блока. `nil` выбирает ID последней успешной инициализации. Переданный явно ID действует только для этой загрузки.

Загрузка заменяет предыдущее готовое объявление того же формата. Во время загрузки или показа новое объявление того же формата загрузить нельзя: вернётся `busy`. Для отмены загрузки вызовите `destroy`.

Для пропуска аргументов используйте `nil`. Общий метод не переносит callback автоматически между позициями.

## show

`show(format, options?, callback?)`

Общий метод показа заранее загруженного объявления.

```lua
ads.show("rewarded")
ads.show("rewarded", nil, callback)
ads.show("banner", { position = "bottom" }, callback)
```

Если объявление не готово, callback команды получит `not_loaded`. Если уже идёт полноэкранный показ — `busy`. Эти ошибки возникают после приёма команды; проверяйте callback, если нужен результат попытки показа.

У баннера и native callback подтверждает отображение панели. У полноэкранных форматов — передачу команды SDK; фактический показ подтверждается событием `shown`.

## hide_banner

`hide_banner(callback?)`

Скрывает баннер, сохраняя его для повторного показа через `show_banner`. Если баннер был видимым, приходит событие `dismissed`.

```lua
ads.hide_banner()
ads.hide_banner(callback)
```

## hide_native

`hide_native(callback?)`

Скрывает нативную панель, сохраняя объявление для повторного показа через `show_native`. Если панель была видимой, приходит событие `dismissed`.

```lua
ads.hide_native()
ads.hide_native(callback)
```

## destroy_banner

`destroy_banner(callback?)`

Отменяет загрузку баннера и освобождает его панель. Для следующего показа нужно снова вызвать `load_banner`.

```lua
ads.destroy_banner()
ads.destroy_banner(callback)
```

## destroy_interstitial

`destroy_interstitial(callback?)`

Отменяет загрузку и освобождает межстраничное объявление. Во время полноэкранного показа callback получит `busy`.

```lua
ads.destroy_interstitial()
ads.destroy_interstitial(callback)
```

## destroy_rewarded

`destroy_rewarded(callback?)`

Отменяет загрузку и освобождает объявление с наградой. Активный просмотр не прерывается: callback получит `busy`.

```lua
ads.destroy_rewarded()
ads.destroy_rewarded(callback)
```

## destroy_app_open

`destroy_app_open(callback?)`

Отменяет загрузку и освобождает рекламу открытия приложения. Во время показа callback получит `busy`.

```lua
ads.destroy_app_open()
ads.destroy_app_open(callback)
```

## destroy_native

`destroy_native(callback?)`

Отменяет загрузку нативного объявления и освобождает его панель. Для следующего показа нужно снова вызвать `load_native`.

```lua
ads.destroy_native()
ads.destroy_native(callback)
```

Эти методы сами передают формат. Callback необязателен; возвращаемые значения такие же, как у общих методов. При отмене загрузки её callback получает `cancelled`. При удалении видимой панели приходит `dismissed`.

## hide

`hide(format, callback?)`

Скрывает баннер или native-панель, сохраняя объявление для повторного показа. Другие форматы скрыть этим методом нельзя.

```lua
ads.hide("banner")
ads.hide("native", callback)
```

Если панель показывалась, приходит событие `dismissed`.

## destroy

`destroy(format, callback?)`

Отменяет загрузку и освобождает объявление выбранного формата.

```lua
ads.destroy("banner")
ads.destroy("rewarded", callback)
```

Если загрузка ещё идёт, её callback получит `cancelled`. Поздний ответ отменённой загрузки игнорируется. При удалении видимой панели приходит `dismissed`.

Активный полноэкранный показ прервать нельзя: метод вернёт ошибку `busy` через callback. После освобождения перед следующим показом нужна новая загрузка.

## get_state

`get_state(format, callback)`

Запрашивает состояние выбранного формата. Callback обязателен.

```lua
ads.get_state("rewarded", function(state, err)
    if err then
        print(err.code, err.message)
        return
    end
    print(state.loaded, state.loading, state.showing)
end)
```

| Поле | Тип | Значение |
| --- | --- | --- |
| `loaded` | boolean | Объявление готово к показу |
| `loading` | boolean | Идёт загрузка |
| `showing` | boolean | Идёт показ |

Состояние проверяется в главном потоке платформы. Оно может измениться к моменту следующей команды, поэтому при показе всё равно нужно учитывать возможную ошибку.

## События listener

На настольных платформах и HTML5 по умолчанию событий нет. При `test_mode = true` имитируются `loaded`, `shown`, `dismissed` и `rewarded`. Тестовая награда содержит `amount = 1`, `reward_type = "test"`. Клики и данные о доходе не создаются. В режиме имитации нативной панели и рекламные экраны не рисуются.

У каждого события есть `name`, `format` и `ad_unit_id`.

| Событие | Когда приходит | Дополнительные поля |
| --- | --- | --- |
| `loaded` | Объявление загружено | — |
| `load_failed` | Загрузка завершилась ошибкой или по тайм-ауту | `message` |
| `shown` | SDK подтвердил показ или библиотека показала панель | — |
| `show_failed` | SDK отказал в показе либо не удалось показать панель | `message` |
| `dismissed` | Полноэкранная реклама закрыта либо панель скрыта или удалена | — |
| `clicked` | SDK зарегистрировал клик | — |
| `impression` | SDK зарегистрировал показ | `impression_data`, если доступны данные о доходе |
| `rewarded` | SDK подтвердил награду | `amount`, `reward_type` |

`amount` — целое число, `reward_type` — строка. `impression_data` содержит исходный JSON SDK в виде строки.

Отказ `not_loaded` или `busy` приходит в callback команды; отдельного события `show_failed` для него нет. Порядок доставки callback и listener не гарантируется. Награда выдаётся только по `rewarded`, а не по callback показа или событию закрытия.

## Ошибки

| Код | Причина |
| --- | --- |
| `unsupported_platform` | Реклама недоступна: на настольных платформах и HTML5 без имитации приходит в callback load/show; при отсутствии мобильного моста возвращается bridge_unavailable |
| `invalid_argument` | Неверный тип, значение или неизвестный параметр |
| `unsupported_option` | SDK платформы не может применить настройку, например выключить уже включённые журналы iOS |
| `missing_ad_unit_id` | Для выбранного формата не задан ID блока |
| `not_initialized` | SDK ещё не инициализирован |
| `initialization_failed` | Предыдущая инициализация не завершилась успешно |
| `busy` | Инициализация, загрузка или показ уже выполняется |
| `not_loaded` | Нет готового объявления |
| `cancelled` | Загрузка отменена через destroy |
| `load_failed` | SDK не смог загрузить объявление |
| `show_failed` | Не удалось показать объявление |
| `timeout` | Истекло время ожидания ответа |
| `activity_unavailable` | Android Activity или контроллер iOS недоступен |
| `sdk_error` | Ошибка вызова SDK |
| `bridge_unavailable` | Нативный мост недоступен |
| `queue_full` | Очередь команд заполнена |
| `payload_too_large` | Параметры превышают допустимый размер |
| `invalid_response` | Не удалось разобрать ответ SDK |

Для диагностики выводите оба поля ошибки: `code` и `message`.

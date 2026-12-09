--- Ошибка проверки параметров, моста или рекламного SDK.
---@class YandexAdsError
---@field code string # Стабильный код ошибки.
---@field message string # Описание причины отказа.

--- Идентификаторы блоков по форматам; незаданные форматы берутся из game.project.
---@class YandexAdsAdUnitIds
---@field banner string? # Идентификатор баннерного блока.
---@field interstitial string? # Идентификатор межстраничного блока.
---@field rewarded string? # Идентификатор блока с наградой.
---@field app_open string? # Идентификатор блока открытия приложения.
---@field native string? # Идентификатор нативного блока.

--- Настройки SDK, применяемые перед инициализацией.
---@class YandexAdsOptions
---@field user_consent boolean? # Полученное приложением согласие пользователя.
---@field age_restricted boolean? # Признак детской аудитории.
---@field location_tracking boolean? # Разрешение геолокации в SDK.
---@field logs_enabled boolean? # Вывод диагностических журналов.

--- Параметры инициализации SDK и переопределения рекламных блоков.
---@class YandexAdsInitializeOptions: YandexAdsOptions, YandexAdsAdUnitIds
---@field test_mode boolean? # Имитирует рекламу на настольных платформах и HTML5; на Android и iOS игнорируется.

--- Параметры загрузки и размещения панели в dp Android или points iOS.
---@class YandexAdsPlacement
---@field width integer? # Ширина баннера или native-панели; по умолчанию доступная ширина окна.
---@field max_height integer? # Максимальная высота inline-баннера; включает выбор inline вместо sticky.
---@field position "top"|"bottom"? # Край окна для баннера или native, по умолчанию bottom.

--- Состояние одного рекламного формата.
---@class YandexAdsState
---@field loaded boolean # Объявление готово к показу.
---@field loading boolean # Ожидается результат загрузки.
---@field showing boolean # Объявление показывается.

--- Событие рекламного SDK.
---@class YandexAdsEvent
---@field name string # loaded, load_failed, shown, show_failed, dismissed, clicked, impression, rewarded.
---@field format YandexAdsFormat # Формат объявления.
---@field ad_unit_id string # Рекламный блок, связанный с событием.
---@field message string? # Сообщение SDK об ошибке.
---@field amount integer? # Размер награды, только для rewarded.
---@field reward_type string? # Тип награды, только для rewarded.
---@field impression_data string? # Исходный JSON данных о доходе показа (ILRD).

---@alias YandexAdsFormat "banner"|"interstitial"|"rewarded"|"app_open"|"native"
---@alias YandexAdsCallback fun(result: boolean|YandexAdsState|nil, err: YandexAdsError|nil)
---@alias YandexAdsListener fun(self: table, event: YandexAdsEvent)

--- Публичный интерфейс Яндекс Рекламы для Android и iOS.
---@class YandexAds
local M = {}
local formats = { banner = true, interstitial = true, rewarded = true, app_open = true, native = true }
local demo_ad_unit_ids = {
    banner = "demo-banner-yandex",
    interstitial = "demo-interstitial-yandex",
    rewarded = "demo-rewarded-yandex",
}
local sdk_options = { user_consent = "boolean", age_restricted = "boolean", location_tracking = "boolean", logs_enabled = "boolean" }
local initialize_options = { test_mode = "boolean" }
for name, option_type in pairs(sdk_options) do initialize_options[name] = option_type end
for format in pairs(formats) do initialize_options[format] = "ad_unit_id" end
---@type YandexAdsAdUnitIds
local configured_ad_unit_ids = {}
local placement_options = { width = "integer", max_height = "integer", position = "position" }
local MAX_PAYLOAD_BYTES = 64 * 1024
local MAX_AD_UNIT_ID_BYTES = 512
local fallback = require("qb-yandexads.fallback")

--- Возвращает секцию настроек поддерживаемой мобильной платформы.
---@return string? # yandexads_android, yandexads_ios либо nil для режима без SDK.
local function platform_section()
    local system = sys.get_sys_info().system_name
    if system == "Android" then return "yandexads_android" end
    if system == "iPhone OS" or system == "iOS" then return "yandexads_ios" end
end

--- Проверяет строку ID рекламного блока, включая длину и нулевые байты.
---@param value any # Проверяемое значение.
---@return boolean # true для непустой строки допустимой длины.
local function is_valid_ad_unit_id(value)
    return type(value) == "string" and #value > 0 and #value <= MAX_AD_UNIT_ID_BYTES and not value:find("%z")
end

--- Создаёт немедленный отказ, возвращая nil и описание ошибки.
---@param code string # Код ошибки.
---@param message string # Причина отказа.
---@return nil, YandexAdsError # Отсутствующий результат и ошибка.
local function failure(code, message)
    print("[QB ADS] rejected", code, message)
    return nil, { code = code, message = message }
end

--- Возвращает готовый мобильный мост либо nil на неподдерживаемой платформе.
---@return table? # Зарегистрированный нативный модуль.
local function bridge()
    local native = rawget(_G, "ya_ads_native")
    if platform_section() and native and native.available then return native end
end

--- Проверяет плоскую таблицу настроек и возвращает её копию или ошибку.
---@param options table? # Входные настройки.
---@param schema table<string, string> # Допустимые поля и их типы.
---@return table?, YandexAdsError? # Копия параметров либо ошибка проверки.
local function validate_options(options, schema)
    if options == nil then return {} end
    if type(options) ~= "table" or getmetatable(options) then return failure("invalid_argument", "Ожидается обычная таблица настроек") end
    local result = {}
    for key, value in pairs(options) do
        local expected = schema[key]
        local valid = expected == "boolean" and type(value) == "boolean"
            or expected == "ad_unit_id" and is_valid_ad_unit_id(value)
            or expected == "integer" and type(value) == "number" and value >= 1 and value <= 4096 and value == math.floor(value)
            or expected == "position" and (value == "top" or value == "bottom")
        if not valid then return failure("invalid_argument", "Недопустимый параметр: " .. tostring(key)) end
        result[key] = value
    end
    return result
end

--- Формирует снимок ID блоков из game.project с частичным переопределением при инициализации.
---@param options YandexAdsInitializeOptions # Проверенные параметры инициализации с ID на верхнем уровне.
---@return YandexAdsAdUnitIds?, YandexAdsError? # Проверенные ID либо ошибка настройки.
local function resolve_ad_unit_ids(options)
    local ids = {}
    for format in pairs(formats) do
        ids[format] = options[format]
        if ids[format] == nil then
            local section = platform_section()
            local value = section and sys.get_config_string(section .. "." .. format, "") or ""
            if value == "" then value = sys.get_config_string("yandexads." .. format, "") end
            if value ~= "" then
                if not is_valid_ad_unit_id(value) then return failure("invalid_argument", "Некорректный ID блока в game.project: " .. format) end
                ids[format] = value
            elseif section then
                ids[format] = demo_ad_unit_ids[format]
            end
        end
    end
    return ids
end

--- Кодирует команду и ставит её в очередь; callback получает результат из Update Defold.
---@param operation string # Операция мобильного моста.
---@param args table # Проверенные параметры.
---@param callback YandexAdsCallback? # Однократный обработчик результата.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка до постановки.
local function submit(operation, args, callback)
    local platform = sys.get_sys_info().system_name
    local native_platform = platform_section()
    local native = bridge()
    local backend = native and "native" or (native_platform and "missing_bridge" or "fallback")
    print("[QB ADS] call", operation, args.format or "-", platform, backend)
    if callback ~= nil and type(callback) ~= "function" then return failure("invalid_argument", "callback должен быть функцией") end
    local user_callback = callback
    --- Записывает результат команды и передаёт его пользовательскому обработчику.
    ---@param result boolean|YandexAdsState|nil # Результат операции.
    ---@param err YandexAdsError? # Ошибка выполнения.
    local function logged_result(result, err)
        if err then
            print("[QB ADS] result", operation, args.format or "-", err.code, err.message)
        else
            print("[QB ADS] result", operation, args.format or "-", "ok")
        end
        if user_callback then user_callback(result, err) end
    end
    if not native_platform then return fallback.submit(operation, args, logged_result) end
    if callback then callback = logged_result end
    if not native then return failure("bridge_unavailable", "Нативный мост Яндекс Рекламы недоступен") end
    local encoded, payload = true, "{}"
    if next(args) then encoded, payload = pcall(json.encode, args) end
    if not encoded then return failure("invalid_argument", "Не удалось закодировать параметры") end
    if #payload > MAX_PAYLOAD_BYTES then return failure("payload_too_large", "Параметры превышают 64 КиБ") end
    --- Преобразует JSON-ответ SDK в результат пользовательского обработчика.
    ---@param _ table # Экземпляр Defold, восстановленный нативным мостом.
    ---@param code string # Код ошибки или пустая строка.
    ---@param response string # JSON результата либо текст ошибки.
    local function complete(_, code, response)
        if code ~= "" then callback(nil, { code = code, message = response }); return end
        local decoded, result = pcall(json.decode, response)
        if not decoded then callback(nil, { code = "invalid_response", message = "SDK вернул некорректный JSON" }); return end
        callback(result, nil)
    end
    local accepted, code = native.enqueue(operation, payload, callback and complete or nil)
    if not accepted then return failure(code or "bridge_unavailable", "Команда не принята нативным мостом") end
    print("[QB ADS] queued", operation, args.format or "-")
    return true
end

--- Проверяет формат и отправляет команду для одного рекламного места.
---@param operation string # Имя операции.
---@param format YandexAdsFormat # Рекламный формат.
---@param options YandexAdsPlacement? # Настройки панели.
---@param callback YandexAdsCallback? # Обработчик результата.
---@param ad_unit_id string? # Идентификатор блока для загрузки.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка.
local function placement(operation, format, options, callback, ad_unit_id)
    if not formats[format] then return failure("invalid_argument", "Неизвестный рекламный формат") end
    local args, err = validate_options(options, placement_options)
    if not args then return nil, err end
    if next(args) and format ~= "banner" and format ~= "native" then return failure("invalid_argument", "Полноэкранный формат не принимает настройки панели") end
    if args.max_height and format ~= "banner" then return failure("invalid_argument", "max_height применяется только к баннеру") end
    args.format, args.ad_unit_id = format, ad_unit_id
    return submit(operation, args, callback)
end

--- Проверяет поддержку платформы и наличие нативного моста.
---@return boolean # true при доступном мосте Android или iOS.
function M.is_supported() return bridge() ~= nil end

--- Применяет настройки и асинхронно инициализирует SDK; загрузку начинайте из callback.
---@param options YandexAdsInitializeOptions? # Настройки SDK и переопределения ID блоков.
---@param callback YandexAdsCallback? # Результат инициализации.
---@return boolean?, YandexAdsError? # Команда принята либо отклонена.
function M.initialize(options, callback)
    local args, err = validate_options(options, initialize_options)
    if not args then return nil, err end
    if callback ~= nil and type(callback) ~= "function" then return failure("invalid_argument", "callback должен быть функцией") end
    local ids, ids_error = resolve_ad_unit_ids(args)
    if not ids then return nil, ids_error end
    for format in pairs(formats) do args[format] = nil end
    if platform_section() then args.test_mode = nil end
    --- Сохраняет снимок ID только после успешной инициализации перед пользовательским callback.
    ---@param result boolean|nil # Результат инициализации SDK.
    ---@param error YandexAdsError? # Ошибка инициализации.
    local function initialized(result, error)
        if result == true and not error then configured_ad_unit_ids = ids end
        if callback then callback(result, error)
        end
    end
    return submit("initialize", args, initialized)
end

--- Меняет согласие и настройки работающего SDK.
---@param options YandexAdsOptions # Новые значения параметров.
---@param callback YandexAdsCallback? # Результат применения.
---@return boolean?, YandexAdsError? # Команда принята либо отклонена.
function M.configure(options, callback)
    local args, err = validate_options(options, sdk_options)
    if not args then return nil, err end
    return submit("configure", args, callback)
end

--- Устанавливает единственный обработчик событий; nil отключает доставку.
---@param listener YandexAdsListener? # Обработчик с экземпляром скрипта Defold.
---@return boolean?, YandexAdsError? # Признак установки либо ошибка.
function M.set_listener(listener)
    print("[QB ADS] call", "set_listener", listener == nil and "clear" or "set", sys.get_sys_info().system_name)
    if listener ~= nil and type(listener) ~= "function" then return failure("invalid_argument", "listener должен быть функцией") end
    if not platform_section() then return fallback.set_listener(listener) end
    local native = bridge()
    if not native then return failure("bridge_unavailable", "Нативный мост Яндекс Рекламы недоступен") end
    --- Преобразует JSON-событие SDK в типизированную таблицу.
    ---@param instance table # Экземпляр Defold.
    ---@param payload string # JSON события.
    local function deliver(instance, payload)
        local valid, event = pcall(json.decode, payload)
        if valid and type(event) == "table" then listener(instance, event) end
    end
    return native.set_listener(listener and deliver or nil)
end

--- Загружает одно объявление выбранного формата, заменяя предыдущее непоказываемое.
---@param format YandexAdsFormat # Рекламный формат.
---@param ad_unit_id string? # Явный ID блока; nil использует настройки успешной инициализации.
---@param options YandexAdsPlacement? # Размеры баннера или native-панели.
---@param callback YandexAdsCallback? # Завершение загрузки либо ошибка.
---@return boolean?, YandexAdsError? # Признак приёма запроса.
function M.load(format, ad_unit_id, options, callback)
    if not formats[format] then return failure("invalid_argument", "Неизвестный рекламный формат") end
    if ad_unit_id == nil then
        ad_unit_id = configured_ad_unit_ids[format]
        if ad_unit_id == nil and platform_section() then return failure("missing_ad_unit_id", "Не задан ID рекламного блока: " .. format) end
    end
    if ad_unit_id ~= nil and not is_valid_ad_unit_id(ad_unit_id) then
        return failure("invalid_argument", "Требуется непустой ad_unit_id длиной до 512 байт")
    end
    return placement("load", format, options, callback, ad_unit_id)
end

--- Показывает заранее загруженное объявление; награда и закрытие приходят через listener.
---@param format YandexAdsFormat # Рекламный формат.
---@param options YandexAdsPlacement? # Положение и ширина native; положение баннера.
---@param callback YandexAdsCallback? # Результат передачи команды SDK, не завершение просмотра.
---@return boolean?, YandexAdsError? # Признак приёма команды.
function M.show(format, options, callback) return placement("show", format, options, callback) end

--- Скрывает баннер или native-панель, сохраняя загруженное объявление.
---@param format "banner"|"native" # Формат панели.
---@param callback YandexAdsCallback? # Результат скрытия.
---@return boolean?, YandexAdsError? # Признак приёма команды.
function M.hide(format, callback)
    if format ~= "banner" and format ~= "native" then return failure("invalid_argument", "Скрывать можно только banner и native") end
    return placement("hide", format, nil, callback)
end

--- Отменяет загрузку и освобождает место; активный полноэкранный показ возвращает busy.
---@param format YandexAdsFormat # Рекламный формат.
---@param callback YandexAdsCallback? # Результат освобождения.
---@return boolean?, YandexAdsError? # Признак приёма команды.
function M.destroy(format, callback) return placement("destroy", format, nil, callback) end

--- Запрашивает текущее состояние формата в главном потоке платформы.
---@param format YandexAdsFormat # Рекламный формат.
---@param callback YandexAdsCallback # Получатель таблицы YandexAdsState.
---@return boolean?, YandexAdsError? # Признак приёма запроса.
function M.get_state(format, callback)
    if type(callback) ~= "function" then return failure("invalid_argument", "Требуется callback состояния") end
    return placement("state", format, nil, callback)
end

--- Подготавливает необязательные параметры панели; функция первым аргументом считается callback.
---@param options YandexAdsPlacement|YandexAdsCallback? # Параметры панели либо единственный обработчик.
---@param callback YandexAdsCallback? # Обработчик при явно переданных параметрах.
---@return YandexAdsPlacement|YandexAdsCallback|nil, YandexAdsCallback? # Параметры и обработчик для общего метода.
local function panel_arguments(options, callback)
    if type(options) == "function" and callback == nil then return nil, options end
    return options, callback
end

--- Загружает banner с ID из настроек.
---@param options YandexAdsPlacement|YandexAdsCallback? # Параметры панели либо callback без параметров.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.load_banner(options, callback)
    options, callback = panel_arguments(options, callback)
    return M.load("banner", nil, options, callback)
end

--- Показывает banner.
---@param options YandexAdsPlacement|YandexAdsCallback? # Параметры панели либо callback без параметров.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.show_banner(options, callback)
    options, callback = panel_arguments(options, callback)
    return M.show("banner", options, callback)
end

--- Загружает interstitial с ID из настроек.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.load_interstitial(callback)
    return M.load("interstitial", nil, nil, callback)
end

--- Показывает interstitial.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.show_interstitial(callback)
    return M.show("interstitial", nil, callback)
end

--- Загружает rewarded с ID из настроек.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.load_rewarded(callback)
    return M.load("rewarded", nil, nil, callback)
end

--- Показывает rewarded.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.show_rewarded(callback)
    return M.show("rewarded", nil, callback)
end

--- Загружает app_open с ID из настроек.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.load_app_open(callback)
    return M.load("app_open", nil, nil, callback)
end

--- Показывает app_open.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.show_app_open(callback)
    return M.show("app_open", nil, callback)
end

--- Загружает native с ID из настроек.
---@param options YandexAdsPlacement|YandexAdsCallback? # Параметры панели либо callback без параметров.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.load_native(options, callback)
    options, callback = panel_arguments(options, callback)
    return M.load("native", nil, options, callback)
end

--- Показывает native.
---@param options YandexAdsPlacement|YandexAdsCallback? # Параметры панели либо callback без параметров.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.show_native(options, callback)
    options, callback = panel_arguments(options, callback)
    return M.show("native", options, callback)
end

--- Скрывает banner, сохраняя объявление для повторного показа.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.hide_banner(callback)
    return M.hide("banner", callback)
end

--- Скрывает native, сохраняя объявление для повторного показа.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.hide_native(callback)
    return M.hide("native", callback)
end

--- Освобождает banner, отменяя незавершённую загрузку.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.destroy_banner(callback)
    return M.destroy("banner", callback)
end

--- Освобождает interstitial, отменяя незавершённую загрузку.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.destroy_interstitial(callback)
    return M.destroy("interstitial", callback)
end

--- Освобождает rewarded, отменяя незавершённую загрузку.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.destroy_rewarded(callback)
    return M.destroy("rewarded", callback)
end

--- Освобождает app_open, отменяя незавершённую загрузку.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.destroy_app_open(callback)
    return M.destroy("app_open", callback)
end

--- Освобождает native, отменяя незавершённую загрузку.
---@param callback YandexAdsCallback? # Обработчик результата команды.
---@return boolean?, YandexAdsError? # Признак приёма либо ошибка команды.
function M.destroy_native(callback)
    return M.destroy("native", callback)
end

return M

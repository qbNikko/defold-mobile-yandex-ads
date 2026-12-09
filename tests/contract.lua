local queued, encoded, event_listener = {}, nil, nil
local platform, rejection = "Android", nil
local settings = {}
local timer_tasks, timer_pending = {}, {}
local next_timer_id = 0
local current_instance = {}
timer = {}
--- Планирует тестовую задачу, сохраняя экземпляр назначившего её компонента.
---@param delay number # Нулевая задержка до следующего кадра.
---@param repeating boolean # Признак повторения по кадрам.
---@param callback function # Обработчик таймера.
---@return integer # Идентификатор таймера.
function timer.delay(delay, repeating, callback)
    assert(delay == 0)
    next_timer_id = next_timer_id + 1
    timer_tasks[next_timer_id] = { callback = callback, repeating = repeating, instance = current_instance }
    timer_pending[#timer_pending + 1] = next_timer_id
    return next_timer_id
end
--- Отменяет задачу тестового таймера.
---@param id integer # Идентификатор задачи.
function timer.cancel(id) timer_tasks[id] = nil end
--- Возвращает сведения только о действующем тестовом таймере.
---@param id integer # Идентификатор задачи.
---@return table? # Сведения задачи либо nil после отмены.
function timer.get_info(id) return timer_tasks[id] end
--- Выполняет заданное число кадров без синхронного выполнения новых таймеров.
---@param count integer # Число кадров.
local function frames(count)
    for _ = 1, count do
        local pending = timer_pending
        timer_pending = {}
        for _, id in ipairs(pending) do
            local task = timer_tasks[id]
            if task then
                local previous_instance = current_instance
                current_instance = task.instance
                task.callback(task.instance, id, 0)
                current_instance = previous_instance
                if task.repeating and timer_tasks[id] then timer_pending[#timer_pending + 1] = id
                else timer_tasks[id] = nil end
            end
        end
    end
end
sys = {}
--- Возвращает выбранную тестовую платформу.
---@return table # Системные сведения теста.
function sys.get_sys_info() return { system_name = platform } end
--- Возвращает настройку проекта либо значение по умолчанию.
---@param key string # Имя настройки game.project.
---@param default string? # Значение при отсутствии настройки.
---@return string? # Значение настройки или переданный default.
function sys.get_config_string(key, default) return settings[key] or default end
json = {}
--- Сохраняет параметры, переданные для кодирования.
---@param args table # Проверяемые параметры.
---@return string # Условный JSON.
function json.encode(args) encoded = args; return "{}" end
--- Декодирует заранее известные ответы теста.
---@param payload string # Условный JSON.
---@return boolean|table # Результат команды или событие.
function json.decode(payload)
    if payload == "true" then return true end
    if payload == "event" then return { name = "rewarded", amount = 10 } end
    if payload == "state" then return { loaded = true, showing = false, loading = false } end
    error("Некорректный JSON")
end
ya_ads_native = { available = true }
--- Сохраняет нативную команду или имитирует отказ очереди.
---@param operation string # Операция моста.
---@param _ string # Условный JSON.
---@param callback function? # Обработчик результата.
---@return boolean?, string? # Приём либо код отказа.
function ya_ads_native.enqueue(operation, _, callback)
    local args = encoded or {}
    encoded = nil
    if rejection then return nil, rejection end
    queued[#queued + 1] = { operation = operation, args = args, callback = callback }
    return true
end
--- Сохраняет обработчик событий тестового моста.
---@param listener function? # Новый обработчик.
---@return boolean # Успех установки.
function ya_ads_native.set_listener(listener) event_listener = listener; return true end
--- Проверяет немедленный отказ и диагностическое сообщение.
---@param code string # Ожидаемый код ошибки.
---@param result any # Возвращённый результат.
---@param err YandexAdsError? # Возвращённая ошибка.
local function fails(code, result, err)
    assert(result == nil and err and err.code == code and type(err.message) == "string")
end
local ads = dofile("qb-yandexads/ads.lua")
assert(ads.is_supported())
fails("invalid_argument", ads.initialize({ user_consent = "yes" }))
fails("invalid_argument", ads.initialize({ unknown = true }))
fails("invalid_argument", ads.initialize({}, false))
fails("invalid_argument", ads.initialize(setmetatable({}, {})))
assert(#queued == 0)
local response, response_error
--- Сохраняет результат асинхронной команды для проверки.
---@param result any # Результат операции.
---@param err YandexAdsError? # Ошибка операции.
local function completed(result, err) response, response_error = result, err end
assert(ads.initialize({ user_consent = false, location_tracking = false, test_mode = true }, completed))
local init = queued[#queued]
assert(init.operation == "initialize" and init.args.user_consent == false and init.args.location_tracking == false)
assert(init.args.test_mode == nil)
fails("invalid_argument", ads.initialize({ test_mode = "yes" }))
fails("invalid_argument", ads.configure({ test_mode = true }))
init.callback({}, "", "true")
assert(response == true and response_error == nil)
init.callback({}, "sdk_error", "Причина SDK")
assert(response == nil and response_error.code == "sdk_error" and response_error.message == "Причина SDK")
init.callback({}, "", "invalid")
assert(response_error.code == "invalid_response")
assert(ads.configure({ age_restricted = true }))
assert(queued[#queued].operation == "configure")
for _, format in ipairs({ "banner", "interstitial", "rewarded", "app_open", "native" }) do
    assert(ads.load(format, "demo-" .. format, nil, completed))
    assert(queued[#queued].operation == "load" and queued[#queued].args.format == format)
    assert(ads.show(format, nil, completed))
    assert(queued[#queued].operation == "show")
    assert(ads.get_state(format, completed))
    queued[#queued].callback({}, "", "state")
    assert(response.loaded and not response.showing)
    assert(ads.destroy(format))
    assert(queued[#queued].operation == "destroy")
end
assert(ads.load("banner", "demo", { width = 320, max_height = 100, position = "top" }))
assert(queued[#queued].args.width == 320 and queued[#queued].args.max_height == 100)
assert(ads.show("native", { width = 320, position = "bottom" }))
assert(ads.hide("banner") and ads.hide("native"))
assert(ads.load("banner") and queued[#queued].args.ad_unit_id == "demo-banner-yandex")

local all_formats = { "banner", "interstitial", "rewarded", "app_open", "native" }
for _, format in ipairs(all_formats) do settings["yandexads." .. format] = "project-" .. format end
assert(ads.initialize(nil, completed))
queued[#queued].callback({}, "", "true")
for _, format in ipairs(all_formats) do
    assert(ads.load(format))
    assert(queued[#queued].args.ad_unit_id == "project-" .. format)
end
local overrides = { rewarded = "override-rewarded", user_consent = false }
assert(ads.initialize(overrides, function(result, err)
    assert(result and not err)
    assert(ads.load("rewarded"))
    assert(queued[#queued].args.ad_unit_id == "override-rewarded")
end))
local overridden_init = queued[#queued]
assert(overridden_init.args.rewarded == nil and overridden_init.args.user_consent == false)
overrides.rewarded = "mutated-by-caller"
assert(ads.load("rewarded"))
assert(queued[#queued].args.ad_unit_id == "project-rewarded")
overridden_init.callback({}, "", "true")
assert(ads.load("banner"))
assert(queued[#queued].args.ad_unit_id == "project-banner")
assert(ads.load("rewarded", "explicit-rewarded"))
assert(queued[#queued].args.ad_unit_id == "explicit-rewarded")
assert(ads.load("rewarded"))
assert(queued[#queued].args.ad_unit_id == "override-rewarded")

assert(ads.initialize({ rewarded = "failed-override" }, completed))
queued[#queued].callback({}, "sdk_error", "Отказ инициализации")
assert(ads.load("rewarded"))
assert(queued[#queued].args.ad_unit_id == "override-rewarded")
rejection = "queue_full"
fails("queue_full", ads.initialize({ rewarded = "rejected-override" }))
rejection = nil
assert(ads.load("rewarded"))
assert(queued[#queued].args.ad_unit_id == "override-rewarded")

for _, id in ipairs({ false, 123, {}, "", "abc\0def", string.rep("a", 513) }) do
    fails("invalid_argument", ads.initialize({ banner = id }))
end
fails("invalid_argument", ads.initialize({ ad_unit_ids = { banner = "demo" } }))
fails("invalid_argument", ads.initialize({ banner_ad_unit_id = "demo" }))
fails("invalid_argument", ads.configure({ banner = "demo" }))
fails("invalid_argument", ads.configure({ ad_unit_ids = { banner = "demo" } }))
settings["yandexads.banner"] = ""
assert(ads.initialize())
queued[#queued].callback({}, "", "true")
assert(ads.load("banner") and queued[#queued].args.ad_unit_id == "demo-banner-yandex")
assert(ads.load("rewarded"))
assert(queued[#queued].args.ad_unit_id == "project-rewarded")
settings["yandexads.banner"] = string.rep("a", 513)
fails("invalid_argument", ads.initialize())
assert(ads.initialize({ banner = "valid-override" }))
queued[#queued].callback({}, "", "true")
assert(ads.load("banner"))
assert(queued[#queued].args.ad_unit_id == "valid-override")
settings["yandexads.banner"] = "project-banner"
local all_overrides = {}
for _, format in ipairs(all_formats) do all_overrides[format] = "override-" .. format end
assert(ads.initialize(all_overrides))
local all_formats_init = queued[#queued]
for _, format in ipairs(all_formats) do assert(all_formats_init.args[format] == nil) end
all_formats_init.callback({}, "", "true")
for _, format in ipairs(all_formats) do
    assert(ads.load(format))
    assert(queued[#queued].args.ad_unit_id == "override-" .. format)
end

for _, format in ipairs(all_formats) do
    local load_method = ads["load_" .. format]
    local show_method = ads["show_" .. format]
    assert(load_method())
    assert(queued[#queued].operation == "load" and queued[#queued].args.format == format)
    assert(queued[#queued].args.ad_unit_id == "override-" .. format)
    assert(load_method(completed))
    queued[#queued].callback({}, "", "true")
    assert(response == true and response_error == nil)
    assert(show_method(completed))
    assert(queued[#queued].operation == "show" and queued[#queued].args.format == format)
    queued[#queued].callback({}, "show_failed", "Показ отклонён")
    assert(response == nil and response_error.code == "show_failed")
    fails("invalid_argument", load_method("unexpected-id"))
    rejection = "queue_full"
    fails("queue_full", load_method())
    fails("queue_full", show_method())
    rejection = nil
end
for _, format in ipairs({ "banner", "native" }) do
    assert(ads["load_" .. format]({ width = 320, position = "top" }, completed))
    assert(queued[#queued].args.width == 320 and queued[#queued].args.position == "top")
    queued[#queued].callback({}, "", "true")
    assert(response == true and response_error == nil)
    assert(ads["show_" .. format]({ position = "bottom" }, completed))
    assert(queued[#queued].args.position == "bottom")
    assert(ads["load_" .. format](nil, completed))
    assert(queued[#queued].callback)
    fails("invalid_argument", ads["load_" .. format]({ width = -1 }))
    fails("invalid_argument", ads["show_" .. format]({ position = "left" }))
end
assert(ads.load_banner({ width = 320, max_height = 100 }, completed))
assert(queued[#queued].args.max_height == 100)
fails("invalid_argument", ads.load_native({ max_height = 100 }))
settings["yandexads.banner"] = ""
assert(ads.initialize())
queued[#queued].callback({}, "", "true")
assert(ads.load_banner() and queued[#queued].args.ad_unit_id == "demo-banner-yandex")

for _, operation in ipairs({ "hide", "destroy" }) do
    local operation_formats = operation == "hide" and { "banner", "native" } or all_formats
    for _, format in ipairs(operation_formats) do
        local method = ads[operation .. "_" .. format]
        assert(method())
        assert(queued[#queued].operation == operation and queued[#queued].args.format == format)
        assert(method(completed))
        queued[#queued].callback({}, "", "true")
        assert(response == true and response_error == nil)
        assert(method(completed))
        queued[#queued].callback({}, "busy", "Место занято")
        assert(response == nil and response_error.code == "busy")
        fails("invalid_argument", method("unexpected-format"))
        rejection = "queue_full"
        fails("queue_full", method(completed))
        rejection = nil
    end
end

fails("invalid_argument", ads.hide("rewarded"))
fails("invalid_argument", ads.load("wrong", "demo"))
fails("invalid_argument", ads.load("banner", ""))
fails("invalid_argument", ads.load("banner", "abc\0def"))
fails("invalid_argument", ads.load("banner", string.rep("a", 513)))
for _, width in ipairs({ 0, -1, 1.5, math.huge, 4097, "320" }) do
    fails("invalid_argument", ads.load("banner", "demo", { width = width }))
end
fails("invalid_argument", ads.show("interstitial", { width = 320 }))
fails("invalid_argument", ads.load("native", "demo", { max_height = 100 }))
fails("invalid_argument", ads.load("banner", "demo", { position = "left" }))
fails("invalid_argument", ads.load("banner", "demo", { unknown = {} }))
fails("invalid_argument", ads.get_state("banner"))
fails("invalid_argument", ads.set_listener(true))
local received, owner
--- Проверяет сохранение экземпляра Defold и данных события награды.
---@param instance table # Экземпляр скрипта.
---@param event YandexAdsEvent # Событие награды.
local function listener(instance, event) owner, received = instance, event end
local instance = {}
assert(ads.set_listener(listener))
event_listener(instance, "event")
assert(owner == instance and received.name == "rewarded" and received.amount == 10)
assert(ads.set_listener(nil) and event_listener == nil)
rejection = "queue_full"
fails("queue_full", ads.load("banner", "demo"))
rejection = nil
local native_request_count = #queued
settings = {}
local simulated_events = {}
local listener_owner = {}
current_instance = listener_owner
--- Собирает события и проверяет контекст компонента listener.
---@param instance table # Владелец listener.
---@param event YandexAdsEvent # Доставленное событие.
local function simulated_listener(instance, event)
    assert(instance == listener_owner and current_instance == listener_owner)
    simulated_events[#simulated_events + 1] = event
end
for _, system in ipairs({ "Linux", "Windows", "Darwin", "HTML5", "Other" }) do
    platform = system
    assert(not ads.is_supported())
    assert(ads.set_listener(simulated_listener))
    response = "pending"
    assert(ads.initialize(nil, completed))
    assert(response == "pending")
    frames(2)
    assert(response == true and response_error == nil)
    assert(ads.configure({ user_consent = false }, completed))
    for _, format in ipairs(all_formats) do
        response = "pending"
        assert(ads["load_" .. format](completed))
        assert(response == "pending")
        frames(1)
        assert(response == nil and response_error.code == "unsupported_platform")
        assert(ads["show_" .. format](completed))
        frames(1)
        assert(response == nil and response_error.code == "unsupported_platform")
        assert(ads["destroy_" .. format](completed))
        frames(1)
        assert(response == true and response_error == nil)
        assert(ads.get_state(format, completed))
        frames(1)
        assert(not response.loaded and not response.loading and not response.showing and response_error == nil)
    end
    assert(ads.hide_banner(completed) and ads.hide_native(completed))
    assert(ads.load_rewarded() and ads.show_rewarded())
    frames(2)
    assert(#simulated_events == 0 and #queued == native_request_count)
    assert(ads.set_listener(nil))
end

platform = "Linux"
current_instance = listener_owner
assert(ads.set_listener(simulated_listener))
current_instance = {}
assert(ads.initialize({ test_mode = true, rewarded = "configured-test-rewarded" }, completed))
frames(1)
assert(response == true and response_error == nil and not ads.is_supported())
for _, format in ipairs(all_formats) do
    simulated_events = {}
    local load_result = "pending"
    assert(ads["load_" .. format](function(result, err) assert(not err); load_result = result end))
    assert(ads.get_state(format, completed))
    frames(1)
    assert(response.loading and not response.loaded and load_result == "pending")
    frames(2)
    assert(load_result == true and simulated_events[1].name == "loaded")
    assert(simulated_events[1].format == format)
    assert(simulated_events[1].ad_unit_id == (format == "rewarded" and "configured-test-rewarded" or "test-" .. format))
    assert(ads["show_" .. format](completed))
    assert(ads.get_state(format, completed))
    frames(1)
    assert(response.showing)
    frames(3)
    assert(simulated_events[2].name == "shown")
    if format == "banner" or format == "native" then
        assert(#simulated_events == 2)
        assert(ads["hide_" .. format](completed))
        frames(2)
        assert(simulated_events[3].name == "dismissed")
        assert(ads["show_" .. format](completed))
        frames(2)
        assert(response == true and response_error == nil)
    elseif format == "rewarded" then
        assert(#simulated_events == 4 and simulated_events[3].name == "rewarded" and simulated_events[4].name == "dismissed")
        assert(simulated_events[3].amount == 1 and simulated_events[3].reward_type == "test")
    else assert(#simulated_events == 3 and simulated_events[3].name == "dismissed") end
    assert(ads["destroy_" .. format](completed))
    frames(2)
    assert(response == true and response_error == nil)
end

local cancelled_result
assert(ads.load_rewarded(function(result, err) assert(result == nil); cancelled_result = err.code end))
assert(ads.destroy_rewarded(completed))
frames(3)
assert(cancelled_result == "cancelled")
assert(ads.get_state("rewarded", completed))
frames(1)
assert(not response.loaded and not response.loading)
assert(ads.load_rewarded(completed) and ads.load_interstitial(completed))
frames(3)
assert(ads.show_rewarded(completed))
local busy_count = 0
--- Проверяет отказ операции во время полноэкранного показа.
---@param result any # Отсутствующий результат.
---@param err YandexAdsError # Ошибка занятости.
local function busy(result, err) assert(result == nil and err.code == "busy"); busy_count = busy_count + 1 end
assert(ads.show_interstitial(busy))
assert(ads.destroy_rewarded(busy))
frames(3)
assert(busy_count == 2)
local removed_instance = {}
current_instance = removed_instance
local removed_callback_called = false
assert(ads.load_rewarded(function() removed_callback_called = true end))
frames(1)
for id, task in pairs(timer_tasks) do
    if task.instance == removed_instance then timer.cancel(id) end
end
current_instance = {}
assert(ads.load_rewarded(completed))
frames(3)
assert(response == true and not response_error and not removed_callback_called)
assert(ads.set_listener(nil))
local event_count = #simulated_events
assert(ads.load_rewarded(completed))
frames(3)
assert(ads.show_rewarded(completed))
frames(3)
assert(#simulated_events == event_count)
assert(ads.initialize({ test_mode = false }, completed))
frames(2)
assert(ads.load_rewarded(completed))
frames(2)
assert(response == nil and response_error.code == "unsupported_platform")
assert(#queued == native_request_count)
for _, system in ipairs({ "Android", "iPhone OS", "iOS" }) do
    platform = system
    settings = {}
    assert(ads.is_supported())
    local section = system == "Android" and "yandexads_android" or "yandexads_ios"
    for _, format in ipairs(all_formats) do
        settings["yandexads." .. format] = "common-" .. format
        settings[section .. "." .. format] = "platform-" .. format
    end
    local timer_count = next_timer_id
    assert(ads.initialize({ test_mode = true }, completed))
    assert(queued[#queued].operation == "initialize" and queued[#queued].args.test_mode == nil)
    queued[#queued].callback({}, "", "true")
    for _, format in ipairs(all_formats) do
        assert(ads["load_" .. format](completed))
        assert(queued[#queued].operation == "load" and queued[#queued].args.ad_unit_id == "platform-" .. format)
        assert(ads["show_" .. format](completed))
        assert(queued[#queued].operation == "show" and queued[#queued].args.format == format)
        assert(ads["destroy_" .. format](completed))
        assert(queued[#queued].operation == "destroy" and queued[#queued].args.format == format)
    end
    assert(ads.hide_banner(completed) and ads.hide_native(completed))
    assert(ads.set_listener(listener))
    event_listener(instance, "event")
    assert(owner == instance and received.name == "rewarded")
    assert(ads.set_listener(nil))
    settings[section .. ".banner"] = ""
    assert(ads.initialize({ rewarded = "initialize-rewarded" }, completed))
    queued[#queued].callback({}, "", "true")
    assert(ads.load_banner() and queued[#queued].args.ad_unit_id == "common-banner")
    assert(ads.load_rewarded() and queued[#queued].args.ad_unit_id == "initialize-rewarded")
    assert(ads.load("rewarded", "explicit-rewarded") and queued[#queued].args.ad_unit_id == "explicit-rewarded")
    local expected_demo_ids = {
        banner = "demo-banner-yandex",
        interstitial = "demo-interstitial-yandex",
        rewarded = "demo-rewarded-yandex",
    }
    for format in pairs(expected_demo_ids) do
        settings[section .. "." .. format] = ""
        settings["yandexads." .. format] = ""
    end
    settings[section .. ".native"] = ""
    settings["yandexads.native"] = ""
    assert(ads.initialize())
    queued[#queued].callback({}, "", "true")
    for format, demo_id in pairs(expected_demo_ids) do
        assert(ads["load_" .. format]() and queued[#queued].args.ad_unit_id == demo_id)
    end
    fails("missing_ad_unit_id", ads.load_native())
    assert(next_timer_id == timer_count)
end
platform = "Android"
ya_ads_native.available = false
assert(not ads.is_supported())
fails("bridge_unavailable", ads.load("banner", "demo"))
for _, format in ipairs(all_formats) do
    fails("bridge_unavailable", ads["destroy_" .. format]())
end
fails("bridge_unavailable", ads.hide_banner())
fails("bridge_unavailable", ads.hide_native())
platform = "iPhone OS"
assert(not ads.is_supported())
fails("bridge_unavailable", ads.initialize())
fails("bridge_unavailable", ads.set_listener(listener))
print("Lua contract: OK")

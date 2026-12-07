--- Выполняет безопасные вызовы без рекламы и необязательную имитацию на настольных платформах и HTML5.
---@class YandexAdsFallback
local M = {}
local test_mode = false
local slots = {}
local fullscreen = nil
local listener_timer = nil
local events = {}
local MAX_EVENTS_PER_FRAME = 16
local MAX_PENDING_EVENTS = 256
local TEST_REWARD_AMOUNT = 1
local TEST_REWARD_TYPE = "test"

--- Планирует работу на следующий кадр в контексте вызвавшего компонента Defold.
---@param work function # Работа без аргументов и возвращаемого результата.
---@return timer_handle # Таймер запланированной работы.
local function defer(work)
    return timer.delay(0, false, work)
end

--- Передаёт результат команды, если пользователь указал callback.
---@param callback YandexAdsCallback? # Обработчик результата.
---@param result boolean|YandexAdsState|nil # Результат команды.
---@param code string? # Код ошибки либо nil при успехе.
---@param message string? # Текст ошибки.
local function complete(callback, result, code, message)
    if callback then callback(result, code and { code = code, message = message } or nil) end
end

--- Добавляет событие имитации с ID связанного объявления.
---@param slot table # Состояние рекламного места.
---@param name string # Название события.
local function emit(slot, name)
    print("[QB ADS] event", name, slot.format, "test")
    if not listener_timer then return end
    if #events >= MAX_PENDING_EVENTS then
        local optional_event = nil
        for index, queued in ipairs(events) do
            if queued.name ~= "rewarded" and queued.name ~= "dismissed" then optional_event = index; break end
        end
        if not optional_event then return end
        table.remove(events, optional_event)
    end
    local event = { name = name, format = slot.format, ad_unit_id = slot.ad_unit_id }
    if name == "rewarded" then
        event.amount = TEST_REWARD_AMOUNT
        event.reward_type = TEST_REWARD_TYPE
    end
    events[#events + 1] = event
end

--- Возвращает существующее место либо создаёт пустое состояние формата.
---@param format YandexAdsFormat # Формат рекламы.
---@return table # Изменяемое состояние имитации.
local function get_slot(format)
    for _, slot in pairs(slots) do
        if slot.completion_timer and not timer.get_info(slot.completion_timer) then
            slot.completion_timer = nil
            slot.load_callback = nil
            slot.generation = slot.generation + 1
            if slot.showing then emit(slot, "dismissed") end
            slot.loaded, slot.loading, slot.showing = false, false, false
            if fullscreen == slot then fullscreen = nil end
        end
    end
    if not slots[format] then
        slots[format] = { format = format, loaded = false, loading = false, showing = false, generation = 0 }
    end
    return slots[format]
end

--- Определяет, является ли рекламное место панелью, которую можно скрывать.
---@param slot table # Состояние места.
---@return boolean # true для banner и native.
local function is_panel(slot)
    return slot.format == "banner" or slot.format == "native"
end

--- Отменяет текущую загрузку и сбрасывает состояние места без выдачи награды.
---@param slot table # Сбрасываемое место.
local function release(slot)
    slot.generation = slot.generation + 1
    if slot.completion_timer then timer.cancel(slot.completion_timer); slot.completion_timer = nil end
    local callback = slot.load_callback
    slot.load_callback = nil
    local was_showing = slot.showing
    slot.loaded, slot.loading, slot.showing = false, false, false
    if fullscreen == slot then fullscreen = nil end
    if was_showing then emit(slot, "dismissed") end
    complete(callback, nil, "cancelled", "Тестовая загрузка отменена")
end

--- Запускает двухкадровую загрузку с защитой от ответа после отмены.
---@param slot table # Состояние формата.
---@param args table # Проверенные параметры загрузки.
---@param callback YandexAdsCallback? # Результат загрузки.
local function load(slot, args, callback)
    if slot.loading or slot.showing then complete(callback, nil, "busy", "Место занято"); return end
    slot.generation = slot.generation + 1
    local generation = slot.generation
    slot.ad_unit_id = args.ad_unit_id or "test-" .. slot.format
    slot.loaded, slot.loading = false, true
    slot.load_callback = callback
    --- Завершает актуальную тестовую загрузку на следующем кадре.
    slot.completion_timer = defer(function()
        if slots[slot.format] ~= slot or slot.generation ~= generation or not slot.loading then return end
        slot.completion_timer = nil
        slot.loading, slot.loaded = false, true
        local loaded_callback = slot.load_callback
        slot.load_callback = nil
        emit(slot, "loaded")
        complete(loaded_callback, true)
    end)
end

--- Имитирует показ панели либо просмотр полноэкранного объявления до конца.
---@param slot table # Состояние формата.
---@param args table # Проверенные параметры показа.
---@param callback YandexAdsCallback? # Результат команды показа.
local function show(slot, args, callback)
    local panel = is_panel(slot)
    if slot.showing or not panel and fullscreen then complete(callback, nil, "busy", "Реклама уже показывается"); return end
    if not slot.loaded then complete(callback, nil, "not_loaded", "Сначала загрузите объявление"); return end
    if slot.format == "banner" and (args.width or args.max_height) then
        complete(callback, nil, "invalid_argument", "Размер баннера задаётся при load"); return
    end
    slot.showing = true
    emit(slot, "shown")
    if not panel then
        slot.loaded = false
        fullscreen = slot
        local generation = slot.generation
        --- Заканчивает только актуальный показ; награда выдаётся единожды.
        slot.completion_timer = defer(function()
            if slots[slot.format] ~= slot or slot.generation ~= generation or not slot.showing then return end
            slot.completion_timer = nil
            slot.showing = false
            fullscreen = nil
            if slot.format == "rewarded" then emit(slot, "rewarded") end
            emit(slot, "dismissed")
        end)
    end
    complete(callback, true)
end

--- Обрабатывает команду в режиме имитации, сохраняя контракт Android-методов.
---@param operation string # Имя операции.
---@param args table # Проверенные параметры команды.
---@param callback YandexAdsCallback? # Обработчик результата.
local function execute_test(operation, args, callback)
    local slot = get_slot(args.format)
    if operation == "load" then load(slot, args, callback)
    elseif operation == "show" then show(slot, args, callback)
    elseif operation == "state" then
        complete(callback, { loaded = slot.loaded, loading = slot.loading, showing = slot.showing })
    elseif operation == "hide" then
        if slot.showing then slot.showing = false; emit(slot, "dismissed") end
        complete(callback, true)
    elseif operation == "destroy" then
        if slot.showing and not is_panel(slot) then complete(callback, nil, "busy", "Реклама показывается"); return end
        release(slot)
        complete(callback, true)
    end
end

--- Принимает команду на настольных платформах и HTML5; callback доставляется на следующем кадре или позже.
---@param operation string # Имя операции.
---@param args table # Проверенные параметры; initialize может содержать test_mode.
---@param callback YandexAdsCallback? # Обработчик результата.
---@return boolean # Команда принята.
function M.submit(operation, args, callback)
    --- Выбирает безопасное поведение либо имитацию после применения инициализации.
    defer(function()
        if operation == "initialize" then
            local next_mode = args.test_mode == true
            if test_mode ~= next_mode then
                for _, slot in pairs(slots) do release(slot) end
                slots = {}
                fullscreen = nil
            end
            test_mode = next_mode
            complete(callback, true)
        elseif operation == "configure" then complete(callback, true)
        elseif test_mode then execute_test(operation, args, callback)
        elseif operation == "state" then complete(callback, { loaded = false, loading = false, showing = false })
        elseif operation == "load" or operation == "show" then
            complete(callback, nil, "unsupported_platform", "Реклама недоступна на этой платформе")
        else complete(callback, true) end
    end)
    return true
end

--- Устанавливает listener с доставкой событий в контексте компонента, который его назначил.
---@param listener YandexAdsListener? # Обработчик либо nil для отключения.
---@return boolean # Обработчик установлен или отключён.
function M.set_listener(listener)
    if listener_timer then timer.cancel(listener_timer); listener_timer = nil end
    events = {}
    if listener then
        --- Доставляет события за кадр, сохраняя self и контекст компонента listener.
        listener_timer = timer.delay(0, true, function(instance)
            local current_timer = listener_timer
            for _ = 1, MAX_EVENTS_PER_FRAME do
                if current_timer ~= listener_timer or #events == 0 then break end
                local event = table.remove(events, 1)
                listener(instance, event)
            end
        end)
    end
    return true
end

return M

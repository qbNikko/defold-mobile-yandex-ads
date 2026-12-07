#include <dmsdk/sdk.h>
#include "inbox.h"
#include "events.h"
#include <cstring>
#include <map>
#include <atomic>

namespace yandexads {

#if defined(DM_PLATFORM_ANDROID) || defined(DM_PLATFORM_IOS)

// Очередь доступна SDK до завершения процесса, в том числе после закрытия Lua.
static Inbox* const inbox = new Inbox();
static Events* const events = new Events();
static dmScript::LuaCallbackInfo* listener = 0;
static dmScript::LuaCallbackInfo* pendingListener = 0;
static bool replaceListener = false;
static std::map<uint64_t, dmScript::LuaCallbackInfo*> callbacks;
static uint64_t nextId = 0;
static bool available = false;
static std::atomic<bool> acceptEvents(false);
static const size_t kMaxPayload = 64 * 1024;
static const unsigned kMaxCompletionsPerFrame = 16;
static const unsigned kCommandTimeoutSeconds = 150;

/// Кладёт событие в очередь, сохраняя ограничение размера JSON.
void Emit(std::string payload, bool critical) {
    if (acceptEvents.load() && payload.size() <= kMaxPayload) events->Publish(std::move(payload), critical);
}

/// Назначает единственный обработчик событий (функция или nil), возвращает true.
static int SetListener(lua_State* state) {
    if (!lua_isnoneornil(state, 1)) luaL_checktype(state, 1, LUA_TFUNCTION);
    if (pendingListener) dmScript::DestroyCallback(pendingListener);
    pendingListener = lua_isnoneornil(state, 1) ? 0 : dmScript::CreateCallback(state, 1);
    replaceListener = true;
    lua_pushboolean(state, 1);
    return 1;
}

/// Публикует ограниченный по размеру ответ без обращения к Lua.
void Complete(uint64_t id, std::string code, std::string payload) {
    if (payload.size() > kMaxPayload) {
        code = "sdk_error";
        payload = "Ответ SDK превышает допустимый размер";
    }
    inbox->Publish(id, {std::move(code), std::move(payload)});
}

/// Принимает Lua-команду (имя, JSON, обработчик или nil), возвращает true или nil и код ошибки.
static int Enqueue(lua_State* state) {
    const char* operation = luaL_checkstring(state, 1);
    size_t length = 0;
    const char* payload = luaL_checklstring(state, 2, &length);
    const bool hasCallback = !lua_isnoneornil(state, 3);
    if (hasCallback) {
        luaL_checktype(state, 3, LUA_TFUNCTION);
    }
    const char* error = !available ? "bridge_unavailable" : length > kMaxPayload ? "payload_too_large" : 0;
    if (!error) {
        const uint64_t id = ++nextId;
        const bool isActivation = std::strcmp(operation, "initialize") == 0;
        const auto deadline = Inbox::Clock::now() + std::chrono::seconds(kCommandTimeoutSeconds);
        error = inbox->Reserve(id, deadline, isActivation);
        if (!error) {
            if (hasCallback) {
                callbacks.emplace(id, dmScript::CreateCallback(state, 3));
            }
            if (Submit(id, operation, payload, length)) {
                dmLogInfo("[QB ADS] queued request=%llu %s", static_cast<unsigned long long>(id), operation);
                lua_pushboolean(state, 1);
                return 1;
            }
            const auto callback = callbacks.find(id);
            if (callback != callbacks.end()) {
                dmScript::DestroyCallback(callback->second);
                callbacks.erase(callback);
            }
            inbox->Remove(id);
            error = "queue_full";
        }
    }
    lua_pushnil(state);
    lua_pushstring(state, error);
    return 2;
}

/// Доставляет один ответ Lua с восстановлением контекста скрипта Defold.
static void Deliver(uint64_t id, const Inbox::Result& result) {
    const auto entry = callbacks.find(id);
    if (entry == callbacks.end()) {
        if (!result.code.empty()) {
            dmLogWarning("[QB ADS] result request=%llu %s: %s",
                static_cast<unsigned long long>(id), result.code.c_str(), result.payload.c_str());
        } else dmLogInfo("[QB ADS] result request=%llu ok", static_cast<unsigned long long>(id));
        return;
    }
    auto* callback = entry->second;
    callbacks.erase(entry);
    if (dmScript::IsCallbackValid(callback) && dmScript::SetupCallback(callback)) {
        lua_State* state = dmScript::GetCallbackLuaContext(callback);
        lua_pushstring(state, result.code.c_str());
        lua_pushlstring(state, result.payload.data(), result.payload.size());
        dmScript::PCall(state, 3, 0);
        dmScript::TeardownCallback(callback);
    }
    dmScript::DestroyCallback(callback);
}

/// Подключает платформенный мост и регистрирует внутренний Lua-модуль.
static dmExtension::Result Initialize(dmExtension::Params* params) {
    available = InitializePlatform();
    acceptEvents.store(available);
    const luaL_reg functions[] = {{"enqueue", Enqueue}, {"set_listener", SetListener}, {0, 0}};
    luaL_register(params->m_L, "ya_ads_native", functions);
    lua_pushboolean(params->m_L, available);
    lua_setfield(params->m_L, -2, "available");
    lua_pop(params->m_L, 1);
    return dmExtension::RESULT_OK;
}

/// Забирает ограниченное число ответов за кадр в игровом потоке.
static dmExtension::Result Update(dmExtension::Params*) {
    if (replaceListener) {
        if (listener) dmScript::DestroyCallback(listener);
        listener = pendingListener;
        pendingListener = 0;
        replaceListener = false;
    }
    for (unsigned count = 0; count < kMaxCompletionsPerFrame; ++count) {
        uint64_t id = 0;
        Inbox::Result result;
        if (!inbox->Take(Inbox::Clock::now(), id, result)) {
            break;
        }
        Deliver(id, result);
    }
    for (unsigned count = 0; count < kMaxCompletionsPerFrame; ++count) {
        std::string payload;
        if (!events->Take(payload)) break;
        if (listener && dmScript::IsCallbackValid(listener) && dmScript::SetupCallback(listener)) {
            lua_State* state = dmScript::GetCallbackLuaContext(listener);
            lua_pushlstring(state, payload.data(), payload.size());
            dmScript::PCall(state, 2, 0);
            dmScript::TeardownCallback(listener);
        }
    }
    return dmExtension::RESULT_OK;
}

/// Отменяет доставку старых ответов и освобождает Lua-ссылки.
static dmExtension::Result Finalize(dmExtension::Params*) {
    available = false;
    acceptEvents.store(false);
    inbox->Clear();
    events->Clear();
    if (listener) dmScript::DestroyCallback(listener);
    if (pendingListener) dmScript::DestroyCallback(pendingListener);
    listener = pendingListener = 0;
    replaceListener = false;
    for (const auto& entry : callbacks) {
        dmScript::DestroyCallback(entry.second);
    }
    callbacks.clear();
    FinalizePlatform();
    return dmExtension::RESULT_OK;
}

#else

/// На остальных платформах Lua-модуль сам выполняет безопасные вызовы или имитацию.
static dmExtension::Result Initialize(dmExtension::Params*) {
    return dmExtension::RESULT_OK;
}

/// Сохраняет одинаковый контракт расширения на настольных платформах и HTML5.
static dmExtension::Result Update(dmExtension::Params*) {
    return dmExtension::RESULT_OK;
}

/// Завершает пустой адаптер неподдерживаемой платформы.
static dmExtension::Result Finalize(dmExtension::Params*) {
    return dmExtension::RESULT_OK;
}

#endif

}

DM_DECLARE_EXTENSION(QbYandexAds, "QbYandexAds", 0, 0,
                     yandexads::Initialize, yandexads::Update, 0, yandexads::Finalize)


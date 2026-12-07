#include "../qb-yandexads/src/inbox.h"
#include "../qb-yandexads/src/events.h"
#include "../qb-yandexads/src/ad_state.h"
#include <cassert>
#include <cstring>
#include <thread>

/// Проверяет допуск команд, тайм-ауты, очистку и сохранение награды при потоке статистики.
int main() {
    using namespace yandexads;
    AdState ad;
    assert(!ad.BeginShow(true) && !ad.Reward());
    const uint64_t cancelled = ad.BeginLoad();
    assert(cancelled && ad.loading && ad.BeginLoad() == 0);
    ad.Clear();
    const uint64_t current = ad.BeginLoad();
    assert(!ad.FinishLoad(cancelled, true));
    assert(ad.FinishLoad(current, true) && !ad.FinishLoad(current, false));
    assert(ad.BeginShow(true) && !ad.loaded && ad.BeginLoad() == 0);
    assert(ad.Reward() && !ad.Reward());
    assert(ad.Dismiss() && !ad.Dismiss() && !ad.Reward());
    assert(!ad.BeginShow(true));
    const uint64_t panel = ad.BeginLoad();
    assert(ad.FinishLoad(panel, true) && ad.BeginShow(false));
    assert(ad.Dismiss() && ad.loaded && ad.BeginShow(false));
    ad.Clear();
    const uint64_t failed = ad.BeginLoad();
    assert(ad.FinishLoad(failed, false) && !ad.loaded && !ad.loading);
    assert(!ad.FinishLoad(failed, true));
    ad.Clear();
    assert(!ad.loaded && !ad.loading && !ad.showing);
    Inbox inbox;
    Inbox::Result result;
    uint64_t id = 0;
    auto deadline = Inbox::Clock::now() + std::chrono::seconds(10);
    assert(std::strcmp(inbox.Reserve(1, deadline), "not_initialized") == 0);
    assert(!inbox.Reserve(1, deadline, true));
    inbox.Publish(1, {"sdk_error", "init failed"});
    assert(inbox.Take(Inbox::Clock::now(), id, result) && id == 1);
    assert(std::strcmp(inbox.Reserve(2, deadline), "initialization_failed") == 0);
    assert(!inbox.Reserve(2, deadline, true));
    inbox.Publish(2, {"", "true"});
    assert(inbox.Take(Inbox::Clock::now(), id, result));
    assert(!inbox.Reserve(3, deadline));
    std::thread worker([&inbox]() { inbox.Publish(3, {"", "first"}); inbox.Publish(3, {"sdk_error", "duplicate"}); });
    worker.join();
    assert(inbox.Take(Inbox::Clock::now(), id, result) && result.payload == "first");
    assert(!inbox.Take(Inbox::Clock::now(), id, result));
    auto expired = Inbox::Clock::now() - std::chrono::seconds(1);
    assert(!inbox.Reserve(4, expired));
    inbox.Publish(4, {"", "late"});
    assert(inbox.Take(Inbox::Clock::now(), id, result) && result.code == "timeout");
    for (uint64_t request = 10; request < 266; ++request) assert(!inbox.Reserve(request, deadline));
    assert(std::strcmp(inbox.Reserve(300, deadline), "queue_full") == 0);
    inbox.Remove(10);
    assert(!inbox.Reserve(300, deadline));
    inbox.Clear();
    assert(std::strcmp(inbox.Reserve(301, deadline), "not_initialized") == 0);
    Events events;
    events.Publish("rewarded", true);
    for (int count = 0; count < 1000; ++count) events.Publish("impression", false);
    events.Publish("dismissed", true);
    std::string event;
    assert(events.Take(event) && event == "rewarded");
    int count = 1;
    bool dismissed = false;
    while (events.Take(event)) { ++count; dismissed = dismissed || event == "dismissed"; }
    assert(count == 256 && dismissed);
    events.Publish("old", false);
    events.Clear();
    assert(!events.Take(event));
}

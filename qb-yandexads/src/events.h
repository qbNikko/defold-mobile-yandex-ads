#pragma once
#include <deque>
#include <mutex>
#include <string>
#include <utility>

namespace yandexads {
/// Передаёт события SDK в игровой поток; важные события не вытесняются статистикой.
class Events {
public:
    /// Добавляет JSON-событие; critical защищает награду и завершение показа от вытеснения.
    void Publish(std::string json, bool critical) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (entries_.size() >= kCapacity) {
            auto entry = entries_.begin();
            while (entry != entries_.end() && entry->critical) ++entry;
            if (entry != entries_.end()) entries_.erase(entry);
            else return;
        }
        entries_.push_back({std::move(json), critical});
    }
    /// Забирает JSON в порядке поступления, возвращает false при пустой или занятой очереди.
    bool Take(std::string& json) {
        std::unique_lock<std::mutex> lock(mutex_, std::try_to_lock);
        if (!lock.owns_lock() || entries_.empty()) return false;
        json = std::move(entries_.front().json);
        entries_.pop_front();
        return true;
    }
    /// Удаляет события завершённого Lua-контекста.
    void Clear() {
        std::lock_guard<std::mutex> lock(mutex_);
        entries_.clear();
    }
private:
    /// JSON-событие с признаком защиты от вытеснения.
    struct Entry { std::string json; bool critical; };
    static const size_t kCapacity = 256;
    std::mutex mutex_;
    std::deque<Entry> entries_;
};
}

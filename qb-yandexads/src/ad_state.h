#pragma once
#include <cstdint>

namespace yandexads {
/// Состояние места iOS; меняется только в главном потоке приложения.
class AdState {
public:
    bool loading = false;
    bool loaded = false;
    bool showing = false;

    /// Начинает загрузку и возвращает ненулевое поколение; 0 означает занятость места.
    uint64_t BeginLoad() {
        if (loading || showing) return 0;
        loading = true;
        loaded = false;
        rewarded_ = false;
        return ++generation_;
    }

    /// Принимает ответ загрузки указанного поколения; возвращает false для старого ответа.
    bool FinishLoad(uint64_t token, bool success) {
        if (!loading || token != generation_) return false;
        loading = false;
        loaded = success;
        return true;
    }

    /// Начинает показ; consume удаляет готовность одноразового объявления.
    bool BeginShow(bool consume) {
        if (!loaded || showing) return false;
        showing = true;
        if (consume) loaded = false;
        return true;
    }

    /// Завершает показ ровно один раз и возвращает признак перехода.
    bool Dismiss() {
        if (!showing) return false;
        showing = false;
        return true;
    }

    /// Разрешает награду только один раз в рамках текущего показа.
    bool Reward() {
        if (!showing || rewarded_) return false;
        rewarded_ = true;
        return true;
    }

    /// Сбрасывает место и делает запоздалые ответы предыдущих загрузок недействительными.
    void Clear() {
        ++generation_;
        loading = loaded = showing = rewarded_ = false;
    }
private:
    uint64_t generation_ = 0;
    bool rewarded_ = false;
};
}

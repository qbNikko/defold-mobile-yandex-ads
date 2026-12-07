package com.defold.extension.qb.ads;

/** Проверяет отмену загрузки, одноразовые показы, скрытие панелей и единственность награды. */
public final class AdStateTest {
    /** Выбрасывает ошибку с пояснением при нарушении проверяемого условия. */
    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    /** Запускает автономные проверки без Android; args не используются. */
    public static void main(String[] args) {
        AdState state = new AdState();
        check(!state.beginShow(true), "Показ без загрузки запрещён");
        check(!state.reward(), "Награда без показа запрещена");
        long first = state.beginLoad();
        check(first > 0 && state.loading, "Загрузка началась");
        check(state.beginLoad() == -1, "Параллельная загрузка запрещена");
        state.clear();
        long second = state.beginLoad();
        check(!state.finishLoad(first, true), "Ответ отменённой загрузки игнорируется");
        check(state.finishLoad(second, true), "Актуальное объявление принято");
        check(!state.finishLoad(second, true), "Повторный ответ игнорируется");
        check(state.beginShow(true) && !state.loaded, "Полноэкранное объявление потреблено");
        check(state.beginLoad() == -1, "Загрузка во время показа запрещена");
        check(!state.beginShow(true), "Повторный показ запрещён");
        check(state.reward() && !state.reward(), "Награда выдаётся единожды");
        check(state.dismiss() && !state.dismiss(), "Закрытие однократное");
        check(!state.reward() && !state.beginShow(true), "Закрытое объявление не используется повторно");
        long panel = state.beginLoad();
        check(state.finishLoad(panel, true) && state.beginShow(false), "Панель показана");
        check(state.dismiss() && state.loaded && state.beginShow(false), "Скрытую панель можно показать повторно");
        state.clear();
        check(!state.loaded && !state.showing && !state.loading, "Очистка сбрасывает состояние");
        long failed = state.beginLoad();
        check(state.finishLoad(failed, false) && !state.loaded, "Ошибка снимает состояние загрузки");
        check(!state.finishLoad(failed, true), "Поздний успех после тайм-аута игнорируется");
        check(state.beginLoad() > failed, "После отказа можно загрузить заново");
        System.out.println("AdStateTest: OK");
    }
}

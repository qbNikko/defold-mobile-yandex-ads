package com.defold.extension.qb.ads;

/** Хранит состояние рекламного места; все методы вызываются в одном потоке. */
final class AdState {
    boolean loading;
    boolean loaded;
    boolean showing;
    private boolean rewarded;
    private long generation;

    /** Начинает загрузку и возвращает её поколение; при занятости возвращает -1. */
    long beginLoad() {
        if (loading || showing) return -1;
        loading = true;
        loaded = false;
        rewarded = false;
        return ++generation;
    }

    /** Принимает ответ указанного поколения, возвращает false для отменённого запроса. */
    boolean finishLoad(long token, boolean success) {
        if (!loading || token != generation) return false;
        loading = false;
        loaded = success;
        return true;
    }

    /** Начинает показ готового объявления; consume удаляет готовность одноразового формата. */
    boolean beginShow(boolean consume) {
        if (!loaded || showing) return false;
        showing = true;
        if (consume) loaded = false;
        return true;
    }

    /** Завершает показ и возвращает true только для первого события завершения. */
    boolean dismiss() {
        if (!showing) return false;
        showing = false;
        return true;
    }

    /** Разрешает единственное событие награды во время текущего показа. */
    boolean reward() {
        if (!showing || rewarded) return false;
        rewarded = true;
        return true;
    }

    /** Отменяет загрузку, показ и готовность; старые ответы перестают приниматься. */
    void clear() {
        ++generation;
        loading = loaded = showing = rewarded = false;
    }
}

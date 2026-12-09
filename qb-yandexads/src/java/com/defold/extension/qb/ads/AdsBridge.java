package com.defold.extension.qb.ads;

import android.app.Activity;
import android.app.Application;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import com.yandex.mobile.ads.common.AdError;
import com.yandex.mobile.ads.common.AdRequest;
import com.yandex.mobile.ads.common.AdRequestError;
import com.yandex.mobile.ads.common.ImpressionData;
import com.yandex.mobile.ads.common.YandexAds;
import com.yandex.mobile.ads.banner.BannerAdView;
import com.yandex.mobile.ads.banner.BannerAdSize;
import com.yandex.mobile.ads.banner.BannerAdEventListener;
import com.yandex.mobile.ads.interstitial.*;
import com.yandex.mobile.ads.rewarded.*;
import com.yandex.mobile.ads.appopenad.*;
import com.yandex.mobile.ads.nativeads.*;
import java.lang.ref.WeakReference;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import org.json.JSONException;
import org.json.JSONObject;

/** Выполняет команды рекламы в UI-потоке Android и передаёт результаты в очередь Defold. */
public final class AdsBridge implements Application.ActivityLifecycleCallbacks {
    private static final long LOAD_TIMEOUT_MS = 120_000;
    private static final long APP_OPEN_MAX_AGE_MS = 4 * 60 * 60 * 1000L;
    private static final int MAX_QUEUED_COMMANDS = 256;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final WeakReference<Activity> activity;
    private final Application application;
    private final Map<String, Slot> slots = new HashMap<>();
    private volatile boolean closed;
    private int queuedCommands;
    private boolean initialized;
    private boolean initializing;
    private long initializationGeneration;
    private Slot fullscreen;

    /** Хранит SDK-объекты одного формата и состояние его текущей загрузки. */
    private static final class Slot {
        final String format;
        final AdState state = new AdState();
        String unitId;
        JSONObject options;
        long requestId;
        long loadedAt;
        Runnable timeout;
        InterstitialAdLoader interstitialLoader;
        RewardedAdLoader rewardedLoader;
        AppOpenAdLoader appOpenLoader;
        NativeAdLoader nativeLoader;
        InterstitialAd interstitial;
        RewardedAd rewarded;
        AppOpenAd appOpen;
        NativeAd nativeAd;
        NativePanel nativePanel;
        FullscreenEvents fullscreenEvents;
        BannerAdView banner;
        int stickyWidthPx;
        StickyBannerLayout stickyLayout;
        View panel;

        /** Создаёт место указанного формата без загруженного объявления. */
        Slot(String format) { this.format = format; }

        /** Возвращает true для форматов, отображаемых поверх игрового окна. */
        boolean isPanel() { return "banner".equals(format) || "native".equals(format); }
    }

    /** Сохраняет Activity и регистрирует освобождение ресурсов при её уничтожении. */
    public AdsBridge(Activity activity) {
        this.activity = new WeakReference<>(activity);
        application = activity.getApplication();
        for (String format : new String[]{"banner", "interstitial", "rewarded", "app_open", "native"}) {
            slots.put(format, new Slot(format));
        }
        application.registerActivityLifecycleCallbacks(this);
    }

    /** Принимает ID, операцию и UTF-8 JSON; возвращает false при закрытии или переполнении. */
    public synchronized boolean submit(long id, String operation, byte[] data) {
        if (closed || queuedCommands >= MAX_QUEUED_COMMANDS) return false;
        ++queuedCommands;
        boolean accepted = ui.post(() -> {
            synchronized (AdsBridge.this) { --queuedCommands; }
            execute(id, operation, data);
        });
        if (!accepted) --queuedCommands;
        return accepted;
    }

    /** Разбирает команду и возвращает ошибку вместо исключения на границе JNI. */
    private void execute(long id, String operation, byte[] data) {
        if (closed) return;
        try {
            Activity host = activity.get();
            if (host == null || host.isFinishing() || host.isDestroyed()) {
                reply(id, "activity_unavailable", "Activity недоступна");
                return;
            }
            JSONObject args = new JSONObject(new String(data, StandardCharsets.UTF_8));
            if ("initialize".equals(operation)) { initialize(id, args); return; }
            if (!initialized) { reply(id, "not_initialized", "Дождитесь завершения initialize"); return; }
            if ("configure".equals(operation)) { configure(args); reply(id, null, "true"); return; }
            Slot slot = slots.get(args.getString("format"));
            if (slot == null) { reply(id, "invalid_argument", "Неизвестный формат"); return; }
            switch (operation) {
                case "load": load(id, slot, args, host); break;
                case "show": show(id, slot, args, host); break;
                case "hide": hide(id, slot); break;
                case "destroy":
                    if (slot.state.showing && !slot.isPanel()) { reply(id, "busy", "Реклама показывается"); break; }
                    release(slot, true);
                    reply(id, null, "true");
                    break;
                case "state":
                    expireAppOpen(slot);
                    reply(id, null, new JSONObject().put("loaded", slot.state.loaded)
                        .put("loading", slot.state.loading).put("showing", slot.state.showing).toString());
                    break;
                default: reply(id, "invalid_argument", "Неизвестная операция");
            }
        } catch (Exception | LinkageError error) {
            reply(id, "sdk_error", error.toString());
        }
    }

    /** Применяет переданные логические настройки; отсутствующие поля не меняются. */
    private void configure(JSONObject args) throws JSONException {
        if (args.has("user_consent")) YandexAds.setUserConsent(args.getBoolean("user_consent"));
        if (args.has("age_restricted")) YandexAds.setAgeRestricted(args.getBoolean("age_restricted"));
        if (args.has("location_tracking")) YandexAds.setLocationTracking(args.getBoolean("location_tracking"));
        if (args.has("logs_enabled")) YandexAds.enableLogging(args.getBoolean("logs_enabled"));
    }

    /** Инициализирует SDK после настроек; повторный параллельный запрос получает busy. */
    private void initialize(long id, JSONObject args) throws JSONException {
        if (initializing) { reply(id, "busy", "Инициализация уже выполняется"); return; }
        configure(args);
        if (initialized) { reply(id, null, "true"); return; }
        initializing = true;
        final long generation = ++initializationGeneration;
        final Runnable timeout = () -> {
            if (closed || generation != initializationGeneration || !initializing) return;
            initializing = false;
            ++initializationGeneration;
            reply(id, "timeout", "Истекло время инициализации");
        };
        ui.postDelayed(timeout, LOAD_TIMEOUT_MS);
        try {
            YandexAds.initialize(application, () -> ui.post(() -> {
                if (closed || generation != initializationGeneration || !initializing) return;
                ui.removeCallbacks(timeout);
                initialized = true;
                initializing = false;
                reply(id, null, "true");
            }));
        } catch (Exception | LinkageError error) {
            ui.removeCallbacks(timeout);
            initializing = false;
            throw error;
        }
    }

    /** Начинает загрузку выбранного формата; её callback завершается ровно один раз. */
    private void load(long id, Slot slot, JSONObject args, Activity host) throws JSONException {
        if (slot.state.loading || slot.state.showing) { reply(id, "busy", "Место занято"); return; }
        release(slot, false);
        long token = slot.state.beginLoad();
        slot.unitId = args.getString("ad_unit_id");
        slot.options = args;
        slot.requestId = id;
        slot.timeout = () -> loadFailed(slot, token, "timeout", "Истекло время загрузки");
        ui.postDelayed(slot.timeout, LOAD_TIMEOUT_MS);
        try {
            AdRequest request = new AdRequest.Builder(slot.unitId).build();
            switch (slot.format) {
                case "interstitial":
                    if (slot.interstitialLoader == null) slot.interstitialLoader = new InterstitialAdLoader(application);
                    slot.interstitialLoader.loadAd(request, new InterstitialAdLoadListener() {
                        /** Сохраняет актуальное объявление и завершает загрузку. */
                        public void onAdLoaded(InterstitialAd ad) { if (loaded(slot, token)) slot.interstitial = ad; }
                        /** Передаёт отказ SDK для текущего поколения загрузки. */
                        public void onAdFailedToLoad(AdRequestError error) { sdkLoadFailed(slot, token, error); }
                    });
                    break;
                case "rewarded":
                    if (slot.rewardedLoader == null) slot.rewardedLoader = new RewardedAdLoader(application);
                    slot.rewardedLoader.loadAd(request, new RewardedAdLoadListener() {
                        /** Сохраняет актуальное объявление с наградой. */
                        public void onAdLoaded(RewardedAd ad) { if (loaded(slot, token)) slot.rewarded = ad; }
                        /** Передаёт отказ SDK для текущего поколения загрузки. */
                        public void onAdFailedToLoad(AdRequestError error) { sdkLoadFailed(slot, token, error); }
                    });
                    break;
                case "app_open":
                    if (slot.appOpenLoader == null) slot.appOpenLoader = new AppOpenAdLoader(application);
                    slot.appOpenLoader.loadAd(request, new AppOpenAdLoadListener() {
                        /** Сохраняет актуальную рекламу открытия приложения. */
                        public void onAdLoaded(AppOpenAd ad) { if (loaded(slot, token)) slot.appOpen = ad; }
                        /** Передаёт отказ SDK для текущего поколения загрузки. */
                        public void onAdFailedToLoad(AdRequestError error) { sdkLoadFailed(slot, token, error); }
                    });
                    break;
                case "native":
                    if (slot.nativeLoader == null) slot.nativeLoader = new NativeAdLoader(application);
                    slot.nativeLoader.loadAd(request, new NativeAdLoadListener() {
                        /** Сохраняет актуальную native-рекламу. */
                        public void onAdLoaded(NativeAd ad) { if (loaded(slot, token)) slot.nativeAd = ad; }
                        /** Передаёт отказ SDK для текущего поколения загрузки. */
                        public void onAdFailedToLoad(AdRequestError error) { sdkLoadFailed(slot, token, error); }
                    });
                    break;
                case "banner": loadBanner(slot, token, request, host); break;
                default: loadFailed(slot, token, "invalid_argument", "Неизвестный формат");
            }
        } catch (Exception | LinkageError error) {
            loadFailed(slot, token, "sdk_error", error.toString());
        }
    }

    /** Завершает актуальную загрузку, возвращая true, если SDK-объект можно сохранить. */
    private boolean loaded(Slot slot, long token) {
        if (closed || !slot.state.finishLoad(token, true)) return false;
        ui.removeCallbacks(slot.timeout);
        slot.loadedAt = SystemClock.elapsedRealtime();
        reply(slot.requestId, null, "true");
        emit(slot, "loaded", null, null, false);
        return true;
    }

    /** Преобразует код и текст ошибки SDK в общий отказ загрузки. */
    private void sdkLoadFailed(Slot slot, long token, AdRequestError error) {
        loadFailed(slot, token, "load_failed", error.getCode() + ": " + error.getDescription());
    }

    /** Завершает актуальную загрузку ошибкой, отменяя таймер и ресурсы запроса. */
    private void loadFailed(Slot slot, long token, String code, String message) {
        if (closed || !slot.state.finishLoad(token, false)) return;
        ui.removeCallbacks(slot.timeout);
        reply(slot.requestId, code, message);
        emit(slot, "load_failed", "message", message, false);
        release(slot, false);
    }

    /** Создаёт адаптивный баннер; он остаётся скрытым до команды show. */
    private void loadBanner(Slot slot, long token, AdRequest request, Activity host) throws JSONException {
        BannerAdView banner = new BannerAdView(host);
        slot.banner = banner;
        int width = panelWidth(host, slot.options);
        boolean sticky = !slot.options.has("max_height");
        BannerAdSize size = sticky ? BannerAdSize.sticky(host, width)
            : BannerAdSize.inline(host, width, slot.options.getInt("max_height"));
        if (sticky) {
            slot.stickyWidthPx = size.getWidthInPixels(host);
            android.util.Log.i("QbYandexAds", "[QB ADS] sticky size requestedWidthDp=" + width
                + " sdkWidthPx=" + slot.stickyWidthPx);
        }
        banner.setAdSize(size);
        banner.setVisibility(View.GONE);
        slot.panel = banner;
        banner.setBannerAdEventListener(new BannerAdEventListener() {
            /** Подтверждает единственную загрузку текущего поколения баннера. */
            public void onAdLoaded() { loaded(slot, token); }
            /** Передаёт отказ загрузки баннера. */
            public void onAdFailedToLoad(AdRequestError error) { sdkLoadFailed(slot, token, error); }
            /** Передаёт клик текущего баннера. */
            public void onAdClicked() { if (slot.banner == banner) emit(slot, "clicked", null, null, false); }
            /** Передаёт доход текущего баннера. */
            public void onImpression(ImpressionData data) { if (slot.banner == banner) impression(slot, data); }
        });
        banner.loadAd(request);
    }

    /** Показывает готовое объявление, предотвращая одновременные полноэкранные показы. */
    private void show(long id, Slot slot, JSONObject args, Activity host) throws JSONException {
        expireAppOpen(slot);
        if (slot.state.showing || (!slot.isPanel() && fullscreen != null)) { reply(id, "busy", "Реклама уже показывается"); return; }
        if (!slot.state.loaded) { reply(id, "not_loaded", "Сначала загрузите объявление"); return; }
        if (slot.isPanel()) {
            if (args.has("position")) slot.options.put("position", args.getString("position"));
            if ("native".equals(slot.format) && args.has("width")) slot.options.put("width", args.getInt("width"));
            if ("banner".equals(slot.format) && (args.has("width") || args.has("max_height"))) {
                reply(id, "invalid_argument", "Размер баннера задаётся при load"); return;
            }
            try {
                if (slot.nativePanel != null && args.has("width")) {
                    detach(slot.panel);
                    slot.nativePanel.dispose();
                    slot.nativePanel = null;
                    slot.panel = null;
                }
                if (slot.panel == null) {
                    slot.nativePanel = NativePanel.create(host, slot.nativeAd, panelWidth(host, slot.options));
                    slot.panel = slot.nativePanel.view;
                }
                if (slot.banner != null && !slot.options.has("max_height")) {
                    FrameLayout content = host.findViewById(android.R.id.content);
                    detach(slot.banner);
                    slot.stickyLayout = new StickyBannerLayout(content, slot.banner, slot.stickyWidthPx,
                        "top".equals(slot.options.optString("position", "bottom")));
                } else {
                    attach(host, slot.panel, slot.options);
                }
                slot.state.beginShow(false);
                NativeAd displayedNative = slot.nativeAd;
                if (displayedNative != null) displayedNative.setNativeAdEventListener(new NativeAdEventListener() {
                    /** Передаёт клик по native-панели. */
                    public void onAdClicked() { if (slot.nativeAd == displayedNative && slot.state.showing) emit(slot, "clicked", null, null, false); }
                    /** Передаёт доход native-показа. */
                    public void onImpression(ImpressionData data) { if (slot.nativeAd == displayedNative && slot.state.showing) impression(slot, data); }
                });
                emit(slot, "shown", null, null, false);
                reply(id, null, "true");
            } catch (Exception | LinkageError error) {
                releaseStickyLayout(slot);
                detach(slot.panel);
                slot.state.dismiss();
                emit(slot, "show_failed", "message", error.toString(), true);
                reply(id, "show_failed", error.toString());
            }
            return;
        }
        slot.state.beginShow(true);
        fullscreen = slot;
        FullscreenEvents listener = new FullscreenEvents(slot);
        slot.fullscreenEvents = listener;
        try {
            if (slot.interstitial != null) { slot.interstitial.setAdEventListener(listener); slot.interstitial.show(host); }
            else if (slot.rewarded != null) { slot.rewarded.setAdEventListener(listener); slot.rewarded.show(host); }
            else if (slot.appOpen != null) { slot.appOpen.setAdEventListener(listener); slot.appOpen.show(host); }
            reply(id, null, "true");
        } catch (Exception | LinkageError error) {
            listener.finish("show_failed", error.toString());
            reply(id, "show_failed", error.toString());
        }
    }

    /** Объединяет одинаковые callbacks трёх полноэкранных форматов. */
    private final class FullscreenEvents implements InterstitialAdEventListener, RewardedAdEventListener, AppOpenAdEventListener {
        private final Slot slot;
        private boolean finished;
        /** Сохраняет место текущего показа. */
        FullscreenEvents(Slot slot) { this.slot = slot; }
        /** Передаёт подтверждение показа SDK. */
        public void onAdShown() { if (isCurrent()) emit(slot, "shown", null, null, false); }
        /** Завершает показ ошибкой без награды. */
        public void onAdFailedToShow(AdError error) { finish("show_failed", error.getDescription()); }
        /** Завершает показ без автоматического начисления награды. */
        public void onAdDismissed() { finish("dismissed", null); }
        /** Передаёт клик объявления. */
        public void onAdClicked() { if (isCurrent()) emit(slot, "clicked", null, null, false); }
        /** Передаёт данные о доходе показа. */
        public void onAdImpression(ImpressionData data) { if (isCurrent()) impression(slot, data); }
        /** Передаёт единственную подтверждённую SDK награду текущего показа. */
        public void onRewarded(Reward reward) {
            if (!isCurrent() || !slot.state.reward()) return;
            try {
                JSONObject data = eventData(slot, "rewarded").put("amount", reward.getAmount()).put("reward_type", reward.getType());
                event(data.toString().getBytes(StandardCharsets.UTF_8), true);
            } catch (JSONException error) { android.util.Log.e("QbYandexAds", "Ошибка события награды", error); }
        }
        /** Отсеивает повторные и запоздалые callbacks терминального события. */
        private void finish(String name, String message) {
            if (!isCurrent()) return;
            finished = true;
            finishShow(slot, name, message);
        }
        /** Проверяет принадлежность callback текущему незавершённому показу. */
        private boolean isCurrent() { return !closed && !finished && slot.fullscreenEvents == this; }
    }

    /** Завершает полноэкранный показ, убирает слушатели и публикует терминальное событие. */
    private void finishShow(Slot slot, String name, String message) {
        if (closed || !slot.state.dismiss()) return;
        fullscreen = null;
        emit(slot, name, message == null ? null : "message", message, true);
        clearAds(slot);
    }

    /** Скрывает панель; полноэкранный формат отклоняется как недопустимый. */
    private void hide(long id, Slot slot) {
        if (!slot.isPanel()) { reply(id, "invalid_argument", "Формат нельзя скрыть"); return; }
        if (slot.panel != null) slot.panel.setVisibility(View.GONE);
        releaseStickyLayout(slot);
        if (slot.state.dismiss()) emit(slot, "dismissed", null, null, true);
        reply(id, null, "true");
    }

    /** Сбрасывает просроченную рекламу открытия приложения, сохраняя объект загрузчика. */
    private void expireAppOpen(Slot slot) {
        if ("app_open".equals(slot.format) && slot.state.loaded && SystemClock.elapsedRealtime() - slot.loadedAt >= APP_OPEN_MAX_AGE_MS) release(slot, false);
    }

    /** Отменяет текущую загрузку и удаляет SDK-объекты; notify сообщает отмену и скрытие панели. */
    private void release(Slot slot, boolean notify) {
        if (slot.timeout != null) ui.removeCallbacks(slot.timeout);
        if (notify && slot.state.loading) reply(slot.requestId, "cancelled", "Загрузка отменена");
        if (notify && slot.state.showing) emit(slot, "dismissed", null, null, true);
        slot.state.clear();
        if (slot.interstitialLoader != null) slot.interstitialLoader.cancelLoading();
        if (slot.rewardedLoader != null) slot.rewardedLoader.cancelLoading();
        if (slot.appOpenLoader != null) slot.appOpenLoader.cancelLoading();
        if (slot.nativeLoader != null) slot.nativeLoader.cancelLoading();
        clearAds(slot);
    }

    /** Удаляет обработчики и визуальные элементы без отмены самого загрузчика. */
    private void clearAds(Slot slot) {
        releaseStickyLayout(slot);
        slot.fullscreenEvents = null;
        if (slot.interstitial != null) slot.interstitial.setAdEventListener(null);
        if (slot.rewarded != null) slot.rewarded.setAdEventListener(null);
        if (slot.appOpen != null) slot.appOpen.setAdEventListener(null);
        if (slot.nativeAd != null) slot.nativeAd.setNativeAdEventListener(null);
        if (slot.nativePanel != null) slot.nativePanel.dispose();
        detach(slot.panel);
        if (slot.banner != null) { slot.banner.setBannerAdEventListener(null); slot.banner.destroy(); }
        slot.interstitial = null;
        slot.rewarded = null;
        slot.appOpen = null;
        slot.nativeAd = null;
        slot.nativePanel = null;
        slot.banner = null;
        slot.stickyWidthPx = 0;
        slot.panel = null;
    }

    /** Освобождает полосу sticky-баннера и восстанавливает размер игры. */
    private static void releaseStickyLayout(Slot slot) {
        if (slot.stickyLayout == null) return;
        slot.stickyLayout.close();
        slot.stickyLayout = null;
    }

    /** Вычисляет ширину панели в dp по доступной области Activity и пользовательскому ограничению. */
    private static int panelWidth(Activity host, JSONObject args) {
        FrameLayout content = host.findViewById(android.R.id.content);
        float density = host.getResources().getDisplayMetrics().density;
        int pixels = content.getWidth() - content.getPaddingLeft() - content.getPaddingRight();
        if (pixels <= 0) pixels = host.getResources().getDisplayMetrics().widthPixels;
        if ("banner".equals(args.optString("format")) && !args.has("max_height")) {
            android.graphics.Rect safe = StickyBannerLayout.safeInsets(content);
            pixels -= safe.left + safe.right;
        }
        return Math.max(1, Math.min((int) (pixels / density), args.optInt("width", 4096)));
    }

    /** Добавляет панель над игрой у выбранного края; размеры ограничиваются областью Activity. */
    private static void attach(Activity host, View panel, JSONObject args) {
        FrameLayout content = host.findViewById(android.R.id.content);
        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        params.gravity = Gravity.CENTER_HORIZONTAL | ("top".equals(args.optString("position", "bottom")) ? Gravity.TOP : Gravity.BOTTOM);
        if (panel.getParent() == content) panel.setLayoutParams(params);
        else { detach(panel); content.addView(panel, params); }
        panel.setVisibility(View.VISIBLE);
    }

    /** Снимает панель с родителя, если она была добавлена. */
    private static void detach(View panel) {
        if (panel != null && panel.getParent() instanceof ViewGroup) ((ViewGroup) panel.getParent()).removeView(panel);
    }

    /** Создаёт обязательные поля события с идентификатором рекламного блока. */
    private JSONObject eventData(Slot slot, String name) throws JSONException {
        android.util.Log.i("QbYandexAds", "[QB ADS] event " + name + " " + slot.format);
        return new JSONObject().put("name", name).put("format", slot.format).put("ad_unit_id", slot.unitId);
    }

    /** Передаёт событие с дополнительным строковым полем либо без него. */
    private void emit(Slot slot, String name, String key, String value, boolean critical) {
        if (closed) return;
        try {
            JSONObject data = eventData(slot, name);
            if (key != null) data.put(key, value);
            event(data.toString().getBytes(StandardCharsets.UTF_8), critical);
        } catch (JSONException error) { android.util.Log.e("QbYandexAds", "Ошибка события", error); }
    }

    /** Сохраняет исходный ILRD JSON в событии impression. */
    private void impression(Slot slot, ImpressionData data) { emit(slot, "impression", "impression_data", data == null ? null : data.getRawData(), false); }

    /** Возвращает UTF-8 JSON результата либо текст ошибки для ID команды. */
    private void reply(long id, String code, String payload) {
        if (!closed) complete(id, code, payload.getBytes(StandardCharsets.UTF_8));
    }

    /** Немедленно прекращает JNI-ответы и ставит освобождение UI-ресурсов в главный поток. */
    public void dispose() {
        if (closed) return;
        closed = true;
        ui.post(() -> {
            for (Slot slot : slots.values()) release(slot, false);
            fullscreen = null;
            application.unregisterActivityLifecycleCallbacks(this);
        });
    }

    /** Освобождает рекламу при уничтожении Activity Defold. */
    public void onActivityDestroyed(Activity host) { if (activity.get() == host) dispose(); }
    /** Получает создание Activity; дополнительных действий нет. */
    public void onActivityCreated(Activity host, Bundle state) { }
    /** Получает запуск Activity; показ контролируется Lua-кодом игры. */
    public void onActivityStarted(Activity host) { }
    /** Получает возврат Activity; app open не показывается автоматически. */
    public void onActivityResumed(Activity host) { }
    /** Получает приостановку Activity; ресурсы рекламы сохраняются. */
    public void onActivityPaused(Activity host) { }
    /** Получает остановку Activity; ресурсы рекламы сохраняются. */
    public void onActivityStopped(Activity host) { }
    /** Получает сохранение Activity; реклама не сериализуется. */
    public void onActivitySaveInstanceState(Activity host, Bundle state) { }
    /** Публикует однократный результат команды в нативную очередь по ID. */
    private static native void complete(long id, String code, byte[] payload);
    /** Публикует JSON-событие; critical защищает награды и завершения от статистики. */
    private static native void event(byte[] payload, boolean critical);
}

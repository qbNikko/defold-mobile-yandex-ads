package com.defold.extension.qb.ads;

import android.graphics.Rect;
import android.os.Build;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewTreeObserver;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.widget.FrameLayout;
import java.util.IdentityHashMap;
import java.util.Map;

/** Резервирует полосу под баннер через поля существующих представлений игры. */
final class StickyBannerLayout implements ViewTreeObserver.OnGlobalLayoutListener {
    private final FrameLayout content;
    private final View banner;
    private final WindowManager windows;
    private final WindowManager.LayoutParams bannerParams;
    private final boolean top;
    private final Map<View, Integer> originalMargins = new IdentityHashMap<>();
    private String lastGeometry;

    /** Открывает баннер в дочернем окне Activity с шириной widthPx, рассчитанной SDK в пикселях. */
    StickyBannerLayout(FrameLayout content, View banner, int widthPx, boolean top) {
        this.content = content;
        this.banner = banner;
        this.top = top;
        windows = (WindowManager) content.getContext().getSystemService(android.content.Context.WINDOW_SERVICE);
        bannerParams = new WindowManager.LayoutParams(
            widthPx, ViewGroup.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_PANEL,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            android.graphics.PixelFormat.TRANSLUCENT);
        bannerParams.gravity = Gravity.TOP | Gravity.LEFT;
        bannerParams.token = content.getWindowToken();
        if (Build.VERSION.SDK_INT >= 30) bannerParams.setFitInsetsTypes(0);
        Rect origin = new Rect();
        content.getGlobalVisibleRect(origin);
        bannerParams.x = origin.left;
        bannerParams.y = origin.top;
        banner.setVisibility(View.VISIBLE);
        windows.addView(banner, bannerParams);
        banner.getViewTreeObserver().addOnGlobalLayoutListener(this);
        content.getViewTreeObserver().addOnGlobalLayoutListener(this);
    }

    /** Вычисляет безопасные отступы внутри области контента в пикселях. */
    static Rect safeInsets(FrameLayout content) {
        Rect result = new Rect();
        if (Build.VERSION.SDK_INT < 23) return result;
        WindowInsets insets = content.getRootWindowInsets();
        if (insets == null) return result;
        if (Build.VERSION.SDK_INT >= 30) {
            android.graphics.Insets safe = insets.getInsets(
                WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            result.set(safe.left, safe.top, safe.right, safe.bottom);
        } else {
            result.set(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            if (Build.VERSION.SDK_INT >= 28 && insets.getDisplayCutout() != null) {
                android.view.DisplayCutout cutout = insets.getDisplayCutout();
                result.set(Math.max(result.left, cutout.getSafeInsetLeft()),
                    Math.max(result.top, cutout.getSafeInsetTop()),
                    Math.max(result.right, cutout.getSafeInsetRight()),
                    Math.max(result.bottom, cutout.getSafeInsetBottom()));
            }
        }
        View root = content.getRootView();
        int[] origin = new int[2];
        int[] rootOrigin = new int[2];
        content.getLocationInWindow(origin);
        root.getLocationInWindow(rootOrigin);
        int x = origin[0] - rootOrigin[0], y = origin[1] - rootOrigin[1];
        result.left = Math.max(0, result.left - x - content.getPaddingLeft());
        result.top = Math.max(0, result.top - y - content.getPaddingTop());
        result.right = Math.max(0, result.right - (root.getWidth() - x - content.getWidth()) - content.getPaddingRight());
        result.bottom = Math.max(0, result.bottom - (root.getHeight() - y - content.getHeight()) - content.getPaddingBottom());
        return result;
    }

    /** Применяет фактическую высоту баннера и пишет геометрию после раскладки. */
    @Override public void onGlobalLayout() {
        if (banner.getParent() == null || content.getWidth() <= 0 || content.getHeight() <= 0) return;
        Rect safe = safeInsets(content);
        int[] contentPosition = new int[2];
        content.getLocationOnScreen(contentPosition);
        int topInset = top ? safe.top : 0;
        int bottomInset = top ? 0 : safe.bottom;
        int left = contentPosition[0] + content.getPaddingLeft() + safe.left;
        int right = contentPosition[0] + content.getWidth() - content.getPaddingRight() - safe.right;
        int x = Math.max(left, left + (right - left - banner.getMeasuredWidth()) / 2);
        int y = top ? contentPosition[1] + content.getPaddingTop() + topInset
            : contentPosition[1] + content.getHeight() - content.getPaddingBottom()
                - bottomInset - banner.getMeasuredHeight();
        boolean changed = bannerParams.x != x || bannerParams.y != y;
        if (changed) {
            bannerParams.x = x;
            bannerParams.y = y;
            windows.updateViewLayout(banner, bannerParams);
        }
        int reserved = banner.getMeasuredHeight() + topInset + bottomInset;
        for (int index = 0; index < content.getChildCount(); index++) {
            View child = content.getChildAt(index);
            if (child == banner || !(child.getLayoutParams() instanceof FrameLayout.LayoutParams)) continue;
            FrameLayout.LayoutParams childParams = (FrameLayout.LayoutParams) child.getLayoutParams();
            int margin = top ? childParams.topMargin : childParams.bottomMargin;
            if (!originalMargins.containsKey(child)) originalMargins.put(child, margin);
            int target = originalMargins.get(child) + reserved;
            if (margin != target) {
                if (top) childParams.topMargin = target;
                else childParams.bottomMargin = target;
                child.setLayoutParams(childParams);
                changed = true;
            }
        }
        if (!changed) {
            Rect visible = new Rect();
            boolean visibleOnScreen = banner.getGlobalVisibleRect(visible);
            int[] position = new int[2];
            banner.getLocationOnScreen(position);
            String geometry = "banner=" + banner.getWidth() + "x" + banner.getHeight()
                + " windowWidthPx=" + bannerParams.width + " availableWidthPx=" + (right - left)
                + " at=" + position[0] + "," + position[1] + " visible=" + visibleOnScreen
                + " rect=" + visible + " content=" + content.getWidth() + "x" + content.getHeight()
                + " reserved=" + reserved + " safe=" + safe + " views=" + originalMargins.size();
            if (!geometry.equals(lastGeometry)) {
                lastGeometry = geometry;
                Log.i("QbYandexAds", "[QB ADS] sticky layout window=application_panel " + geometry);
            }
        }
    }

    /** Восстанавливает размеры игровых представлений и отсоединяет баннер. */
    void close() {
        content.getViewTreeObserver().removeOnGlobalLayoutListener(this);
        banner.getViewTreeObserver().removeOnGlobalLayoutListener(this);
        for (Map.Entry<View, Integer> entry : originalMargins.entrySet()) {
            View child = entry.getKey();
            if (child.getParent() != content) continue;
            if (!(child.getLayoutParams() instanceof FrameLayout.LayoutParams)) continue;
            FrameLayout.LayoutParams params = (FrameLayout.LayoutParams) child.getLayoutParams();
            if (top) params.topMargin = entry.getValue();
            else params.bottomMargin = entry.getValue();
            child.setLayoutParams(params);
        }
        if (banner.getParent() != null) windows.removeViewImmediate(banner);
        Log.i("QbYandexAds", "[QB ADS] sticky layout restored");
    }
}

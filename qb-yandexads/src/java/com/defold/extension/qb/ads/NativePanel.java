package com.defold.extension.qb.ads;

import android.app.Activity;
import android.graphics.Color;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.RatingBar;
import android.widget.TextView;
import com.yandex.mobile.ads.common.AdBindingResult;
import com.yandex.mobile.ads.nativeads.*;

/** Собирает native-панель с обязательными ассетами и привязкой кликов через SDK. */
final class NativePanel implements NativeAdImageLoadingListener {
    private static final int PADDING_DP = 8;
    private static final int ICON_SIZE_DP = 60;
    private static final int FEEDBACK_SIZE_DP = 32;
    private static final int MEDIA_MAX_HEIGHT_DP = 120;
    private static final int BODY_TEXT_SP = 14;
    private static final int TITLE_TEXT_SP = 18;
    private static final double MIN_WARNING_FRACTION = 0.10;
    final NativeAdView view;
    private final NativeAd ad;
    private final ImageView icon;
    private final ImageView favicon;
    private boolean disposed;

    /** Отображает рейтинг SDK стандартным индикатором Android. */
    private static final class AdRating extends RatingBar implements Rating {
        /** Создаёт неизменяемый пятизвёздочный рейтинг. */
        AdRating(Activity host) {
            super(host, null, android.R.attr.ratingBarStyleSmall);
            setIsIndicator(true);
            setNumStars(5);
            setStepSize(0.5f);
        }
    }

    /** Создаёт панель шириной widthDp; выбрасывает ошибку при неполной привязке или нехватке места. */
    static NativePanel create(Activity host, NativeAd ad, int widthDp) {
        return new NativePanel(host, ad, widthDp);
    }

    /** Заполняет все ассеты без обрезания текста и проверяет результат bindNativeAd SDK 8. */
    private NativePanel(Activity host, NativeAd ad, int widthDp) {
        this.ad = ad;
        NativeAdAssets assets = ad.getAdAssets();
        view = new NativeAdView(host);
        view.setBackgroundColor(Color.WHITE);
        int widthPx = dp(host, widthDp);
        int padding = dp(host, PADDING_DP);
        view.setLayoutParams(new ViewGroup.LayoutParams(widthPx, ViewGroup.LayoutParams.WRAP_CONTENT));
        LinearLayout body = new LinearLayout(host);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(padding, padding, padding, padding);
        view.addView(body, new ViewGroup.LayoutParams(widthPx, ViewGroup.LayoutParams.WRAP_CONTENT));

        LinearLayout header = new LinearLayout(host);
        header.setGravity(Gravity.CENTER_VERTICAL);
        body.addView(header);
        icon = image(host, header, assets.getIcon() != null, ICON_SIZE_DP);
        LinearLayout heading = new LinearLayout(host);
        heading.setOrientation(LinearLayout.VERTICAL);
        header.addView(heading, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        TextView title = text(host, heading, assets.getTitle(), TITLE_TEXT_SP);
        TextView sponsored = text(host, heading, assets.getSponsored(), BODY_TEXT_SP);
        TextView age = text(host, heading, assets.getAge(), BODY_TEXT_SP);
        ImageView feedback = image(host, header, assets.isFeedbackAvailable(), FEEDBACK_SIZE_DP);

        TextView description = text(host, body, assets.getBody(), BODY_TEXT_SP);
        favicon = image(host, body, assets.getFavicon() != null, FEEDBACK_SIZE_DP);
        TextView domain = text(host, body, assets.getDomain(), BODY_TEXT_SP);
        MediaView media = new MediaView(host);
        media.setVisibility(assets.getMedia() == null ? View.GONE : View.VISIBLE);
        body.addView(media, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(host, MEDIA_MAX_HEIGHT_DP)));
        AdRating rating = new AdRating(host);
        rating.setVisibility(assets.getRating() == null ? View.GONE : View.VISIBLE);
        if (assets.getRating() != null) rating.setRating(assets.getRating());
        body.addView(rating);
        TextView reviewCount = text(host, body, assets.getReviewCount(), BODY_TEXT_SP);
        TextView price = text(host, body, assets.getPrice(), BODY_TEXT_SP);
        TextView cta = text(host, body, assets.getCallToAction(), TITLE_TEXT_SP);
        cta.setGravity(Gravity.CENTER);
        cta.setMinHeight(dp(host, 48));
        NativeAdWarning warningAsset = assets.getWarning();
        TextView warning = text(host, body, warningAsset == null ? null : warningAsset.getValue(), BODY_TEXT_SP);
        warning.setGravity(Gravity.CENTER);
        applyWarningArea(view, warning, warningAsset, widthPx);

        View content = host.findViewById(android.R.id.content);
        int availableHeight = content.getHeight() - content.getPaddingTop() - content.getPaddingBottom();
        if (availableHeight <= 0) availableHeight = host.getResources().getDisplayMetrics().heightPixels;
        view.measure(View.MeasureSpec.makeMeasureSpec(widthPx, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        if (view.getMeasuredHeight() > availableHeight) throw new IllegalStateException("Native-панель не помещается в окне; увеличьте ширину или освободите место");

        NativeAdViewBinder binder = new NativeAdViewBinder.Builder(view)
            .setTitleView(title).setSponsoredView(sponsored).setAgeView(age)
            .setBodyView(description).setDomainView(domain).setIconView(icon).setFaviconView(favicon)
            .setFeedbackView(feedback).setMediaView(media).setRatingView(rating)
            .setReviewCountView(reviewCount).setPriceView(price).setCallToActionView(cta).setWarningView(warning).build();
        AdBindingResult result = ad.bindNativeAd(binder);
        if (result instanceof AdBindingResult.Failure) {
            AdBindingResult.Failure failure = (AdBindingResult.Failure) result;
            throw new IllegalStateException("Не привязан native-ассет: " + failure.getMissingAssetName(), failure.getException());
        }
        onFinishLoadingImages();
        ad.addImageLoadingListener(this);
        ad.loadImages();
    }

    /** Резервирует долю площади объявления под предупреждение, включая внутренние отступы. */
    private static void applyWarningArea(NativeAdView root, TextView warning, NativeAdWarning asset, int widthPx) {
        if (asset == null) return;
        double requiredArea = asset.getMinimumRequiredArea();
        if (requiredArea > 1) requiredArea /= 100;
        double fraction = Math.max(MIN_WARNING_FRACTION, requiredArea);
        if (fraction >= 1 || Double.isNaN(fraction)) throw new IllegalArgumentException("Некорректная минимальная площадь предупреждения");
        root.measure(View.MeasureSpec.makeMeasureSpec(widthPx, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        int otherHeight = root.getMeasuredHeight() - warning.getMeasuredHeight();
        int warningWidth = Math.max(1, warning.getMeasuredWidth());
        // Учитываем ширину предупреждения: его площадь должна занимать заданную долю всей карточки.
        double denominator = warningWidth - fraction * widthPx;
        if (denominator <= 0) throw new IllegalArgumentException("Недостаточно ширины для предупреждения");
        warning.setMinHeight((int) Math.ceil(fraction * widthPx * otherHeight / denominator));
    }

    /** Создаёт текстовый ассет без ограничения строк; отсутствующее значение скрывает элемент. */
    private static TextView text(Activity host, LinearLayout parent, String value, int sizeSp) {
        TextView text = new TextView(host);
        text.setTextColor(Color.BLACK);
        text.setTextSize(sizeSp);
        text.setText(value);
        text.setVisibility(value == null || value.isEmpty() ? View.GONE : View.VISIBLE);
        parent.addView(text, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        return text;
    }

    /** Создаёт область изображения заданного размера в dp, сохраняя пропорции картинки. */
    private static ImageView image(Activity host, LinearLayout parent, boolean visible, int sizeDp) {
        ImageView image = new ImageView(host);
        image.setScaleType(ImageView.ScaleType.FIT_CENTER);
        image.setVisibility(visible ? View.VISIBLE : View.GONE);
        parent.addView(image, new LinearLayout.LayoutParams(dp(host, sizeDp), dp(host, sizeDp)));
        return image;
    }

    /** Преобразует логические пиксели Android в физические пиксели дисплея. */
    private static int dp(Activity host, int value) { return Math.round(value * host.getResources().getDisplayMetrics().density); }

    /** Заполняет icon и favicon после загрузки изображений SDK. */
    public void onFinishLoadingImages() {
        if (disposed) return;
        NativeAdAssets assets = ad.getAdAssets();
        if (assets.getIcon() != null) icon.setImageDrawable(assets.getIcon().getDrawable());
        if (assets.getFavicon() != null) favicon.setImageDrawable(assets.getFavicon().getDrawable());
    }

    /** Отключает callback изображений при освобождении панели. */
    void dispose() { disposed = true; ad.removeImageLoadingListener(this); }
}

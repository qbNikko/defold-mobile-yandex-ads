#if defined(DM_PLATFORM_IOS)
#import "native_panel_ios.h"
#include <cmath>

namespace {
static const CGFloat kPanelPadding = 8;
static const CGFloat kIconSize = 60;
static const CGFloat kFeedbackSize = 32;
static const CGFloat kMediaHeight = 120;
static const CGFloat kActionHeight = 48;
static const CGFloat kBodyFontSize = 14;
static const CGFloat kTitleFontSize = 18;
static const double kMinimumWarningArea = 0.10;

/// Разрешает UIStackView схлопнуть скрытый ассет, не создавая конфликта его размера.
static void AssetConstraint(NSLayoutConstraint* constraint) {
    constraint.priority = UILayoutPriorityRequired - 1;
    constraint.active = YES;
}

/// Возвращает ошибку построения native-панели с русским описанием.
static NSError* PanelError(NSString* message) {
    return [NSError errorWithDomain:@"QbYandexAds.NativePanel" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

/// Создаёт многострочный UILabel и скрывает его при отсутствии текста.
static UILabel* Label(NSString* text, CGFloat fontSize) {
    UILabel* label = [[UILabel alloc] init];
    label.numberOfLines = 0;
    label.text = text;
    label.font = [UIFont systemFontOfSize:fontSize];
    label.textColor = UIColor.blackColor;
    label.hidden = text.length == 0;
    return label;
}

/// Создаёт область изображения с сохранением пропорций и фиксированным размером в points.
static UIImageView* Image(YMANativeAdImage* asset, CGFloat size) {
    UIImageView* view = [[UIImageView alloc] initWithImage:asset.imageValue];
    view.contentMode = UIViewContentModeScaleAspectFit;
    view.hidden = asset == nil;
    AssetConstraint([view.widthAnchor constraintEqualToConstant:size]);
    AssetConstraint([view.heightAnchor constraintEqualToConstant:size]);
    return view;
}

/// Измеряет всю карточку при заданной ширине, сохраняя полный текст ассетов.
static CGFloat PanelHeight(UIView* view, CGFloat width) {
    return [view systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
        withHorizontalFittingPriority:UILayoutPriorityRequired
        verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
}
}

/// Отображает числовой рейтинг через UILabel, реализуя протокол ассета SDK.
@interface QBAdsRatingLabel : UILabel <YMARating>
@property(nonatomic, strong) NSNumber* rating;
@end

@implementation QBAdsRatingLabel
/// Устанавливает NSNumber-оценку и отображает её локализованной строкой без округления приложением.
- (void)setRating:(NSNumber*)rating {
    _rating = rating;
    self.text = rating ? [NSNumberFormatter localizedStringFromNumber:rating numberStyle:NSNumberFormatterDecimalStyle] : nil;
    self.hidden = rating == nil;
}
@end

namespace yandexads {
YMANativeAdView* CreateNativePanel(id<YMANativeAd> ad, CGFloat width, CGFloat availableHeight, NSError** error) {
    YMANativeAdAssets* assets = [ad adAssets];
    YMANativeAdView* panel = [[YMANativeAdView alloc] init];
    panel.backgroundColor = UIColor.whiteColor;
    UIStackView* body = [[UIStackView alloc] init];
    body.axis = UILayoutConstraintAxisVertical;
    body.spacing = kPanelPadding;
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:body];
    [NSLayoutConstraint activateConstraints:@[
        [body.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:kPanelPadding],
        [body.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-kPanelPadding],
        [body.topAnchor constraintEqualToAnchor:panel.topAnchor constant:kPanelPadding],
        [body.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-kPanelPadding]
    ]];

    panel.titleLabel = Label(assets.title, kTitleFontSize);
    panel.sponsoredLabel = Label(assets.sponsored, kBodyFontSize);
    panel.ageLabel = Label(assets.age, kBodyFontSize);
    panel.iconImageView = Image(assets.icon, kIconSize);
    panel.faviconImageView = Image(assets.favicon, kFeedbackSize);
    panel.feedbackButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [panel.feedbackButton setImage:[UIImage systemImageNamed:@"ellipsis.circle"] forState:UIControlStateNormal];
    panel.feedbackButton.hidden = !assets.feedbackAvailable;
    AssetConstraint([panel.feedbackButton.widthAnchor constraintEqualToConstant:kFeedbackSize]);
    AssetConstraint([panel.feedbackButton.heightAnchor constraintEqualToConstant:kFeedbackSize]);
    UIStackView* heading = [[UIStackView alloc] initWithArrangedSubviews:@[panel.titleLabel, panel.sponsoredLabel, panel.ageLabel]];
    heading.axis = UILayoutConstraintAxisVertical;
    [heading setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView* header = [[UIStackView alloc] initWithArrangedSubviews:@[panel.iconImageView, heading, panel.feedbackButton]];
    header.axis = UILayoutConstraintAxisHorizontal;
    header.alignment = UIStackViewAlignmentTop;
    header.spacing = kPanelPadding;
    [body addArrangedSubview:header];

    panel.bodyLabel = Label(assets.body, kBodyFontSize);
    panel.domainLabel = Label(assets.domain, kBodyFontSize);
    panel.priceLabel = Label(assets.price, kBodyFontSize);
    panel.reviewCountLabel = Label(assets.reviewCount, kBodyFontSize);
    panel.warningLabel = Label(assets.warning.value, kBodyFontSize);
    panel.warningLabel.textAlignment = NSTextAlignmentCenter;
    panel.mediaView = [[YMANativeMediaView alloc] init];
    panel.mediaView.contentMode = UIViewContentModeScaleAspectFit;
    panel.mediaView.hidden = assets.media == nil;
    AssetConstraint([panel.mediaView.heightAnchor constraintEqualToConstant:kMediaHeight]);
    QBAdsRatingLabel* rating = [[QBAdsRatingLabel alloc] init];
    rating.font = [UIFont systemFontOfSize:kBodyFontSize];
    rating.textColor = UIColor.blackColor;
    rating.rating = assets.rating;
    panel.ratingView = rating;
    panel.callToActionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [panel.callToActionButton setTitle:assets.callToAction forState:UIControlStateNormal];
    panel.callToActionButton.titleLabel.numberOfLines = 0;
    panel.callToActionButton.hidden = assets.callToAction.length == 0;
    AssetConstraint([panel.callToActionButton.heightAnchor constraintGreaterThanOrEqualToConstant:kActionHeight]);
    for (UIView* assetView in @[panel.bodyLabel, panel.faviconImageView, panel.domainLabel, panel.mediaView,
         rating, panel.reviewCountLabel, panel.priceLabel, panel.callToActionButton, panel.warningLabel]) {
        [body addArrangedSubview:assetView];
    }

    if (assets.warning) {
        double fraction = assets.warning.minimumRequiredArea.doubleValue;
        if (fraction > 1) fraction /= 100;
        fraction = std::fmax(kMinimumWarningArea, fraction);
        const CGFloat innerWidth = width - 2 * kPanelPadding;
        const double denominator = innerWidth - fraction * width;
        if (!std::isfinite(fraction) || fraction >= 1 || denominator <= 0) {
            if (error) *error = PanelError(@"Недостаточно места для предупреждения native-рекламы");
            return nil;
        }
        const CGFloat warningHeight = [panel.warningLabel sizeThatFits:CGSizeMake(innerWidth, CGFLOAT_MAX)].height;
        const CGFloat otherHeight = PanelHeight(panel, width) - warningHeight;
        const CGFloat minimumHeight = std::ceil(fraction * width * otherHeight / denominator);
        [panel.warningLabel.heightAnchor constraintGreaterThanOrEqualToConstant:minimumHeight].active = YES;
    }
    const CGFloat height = std::ceil(PanelHeight(panel, width));
    if (!std::isfinite(height) || height > availableHeight || height <= 0) {
        if (error) *error = PanelError(@"Native-панель не помещается в окне; увеличьте ширину или освободите место");
        return nil;
    }
    panel.frame = CGRectMake(0, 0, width, height);
    NSError* bindingError = nil;
    if (![ad bindWithAdView:panel error:&bindingError]) {
        if (error) *error = bindingError ?: PanelError(@"Не удалось привязать обязательные native-ассеты");
        return nil;
    }
    return panel;
}
}
#endif

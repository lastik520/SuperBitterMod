#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// Ключи настроек
static NSString *const kAccentColorHexKey      = @"CustomTikTokAccentHex";
static NSString *const kAccent2EnabledKey      = @"CustomAccent2Enabled";   // перекраска второго акцента (бирюзовый цвет TikTok)
static NSString *const kAccent2HexKey          = @"CustomTikTokAccent2Hex";
static NSString *const kStoryRingEnabledKey    = @"CustomStoryRingEnabled"; // свои цвета колец историй
static NSString *const kStoryRing1Key          = @"CustomStoryRing1Hex";
static NSString *const kStoryRing2Key          = @"CustomStoryRing2Hex";
static NSString *const kOLEDEnabledKey         = @"CustomOLEDTheme";       // OLED-тема: серые фоны больших панелей → чёрный
static NSString *const kPlusCustomEnabledKey   = @"CustomPlusEnabled";
static NSString *const kPlusCenterColorKey     = @"CustomPlusCenterHex";
static NSString *const kPlusIconColorKey       = @"CustomPlusIconHex";
static NSString *const kPlusGradEnabledKey     = @"CustomPlusGradEnabled";
static NSString *const kPlusGradColor1Key      = @"CustomPlusGrad3First";
static NSString *const kPlusGradColor2Key      = @"CustomPlusGrad3Middle";
static NSString *const kPlusGradColor3Key      = @"CustomPlusGrad3Last";
static NSString *const kPlusGradAngleKey       = @"CustomPlusGradAngle"; // 0: Горизонталь, 1: Вертикаль, 2: Диагональ
static NSString *const kPlusGradBlurKey        = @"CustomPlusGradBlur";  // 0.0 ... 1.0

static NSString *const kPlusStyle2Key          = @"CustomPlusStyle2";
static NSString *const kPlusStyle3Key          = @"CustomPlusStyle3";      // третий дизайн (plus-design2_build8_smooth.svg)
static NSString *const kPlusGradThirdOffKey    = @"CustomPlusGradThirdOff"; // YES: градиент из 2 цветов, 3-й выключен
static NSString *const kPlusLeftColorKey       = @"CustomPlusLeftHex";
static NSString *const kPlusRightColorKey      = @"CustomPlusRightHex";

static NSString *const kAccentUserPresetsKey  = @"CustomTikTokAccentPresets";

static UIColor *cachedAccentColor = nil;
static BOOL pickerIsOpen = NO;
static BOOL gOLEDEnabled = NO; // кэш настройки OLED-темы
static BOOL gAccent2Active = NO;      // кэш: перекрашивать второй акцент
static BOOL gStoryRingEnabled = NO;   // кэш: свои цвета колец историй
static UIColor *cachedAccent2Color = nil;
static NSString *const kPlusChangedNotification = @"CustomPlusChanged";
static NSCache *recoloredImageCache = nil;
// метка слоёв мода: внутрь них перекраска акцентом не заходит
static NSString *const kModLayerName = @"SuperBitterModLayer";

// вызывается из функций ниже, сама реализация — в категории UIView (CustomAccent)
@interface UIView (CustomAccent)
- (void)cc_setBackgroundColor:(UIColor *)color;
@end

@interface CAGradientLayer (CustomAccent)
- (void)cc_setColors:(NSArray *)colors;
@end

// определена ниже, после AccentColorController
static void CCRefreshAllWindowsNow(void);

#pragma mark - Утилиты цвета и HEX

// ключ настройки для того дизайна, который сейчас включён
// номер включённого дизайна: 1 — оригинальный, 2 — второй, 3 — третий
static NSInteger PlusDesign(void) {
    // Второй и третий дизайны убраны по просьбе: остался только оригинальный.
    // Код их геометрии пока лежит в файле, но не используется.
    return 1;
}

static NSString *PlusKey(NSString *key) {
    NSInteger design = PlusDesign();
    if (design == 3) return [key stringByAppendingString:@"_3"];
    if (design == 2) return [key stringByAppendingString:@"_2"];
    return key;
}

static UIColor *ColorFromHex(NSString *hexString) {
    if (!hexString || hexString.length == 0) return nil;
    NSString *clean = [[hexString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    if ([clean hasPrefix:@"#"]) {
        clean = [clean substringFromIndex:1];
    }
    if (clean.length != 6) return nil;
    unsigned rgbValue = 0;
    NSScanner *scanner = [NSScanner scannerWithString:clean];
    if (![scanner scanHexInt:&rgbValue]) return nil;
    // через CGColor, чтобы перехват акцентного цвета не подменял розовый и красный
    CGFloat comps[4] = { ((rgbValue & 0xFF0000) >> 16) / 255.0, ((rgbValue & 0xFF00) >> 8) / 255.0, (rgbValue & 0xFF) / 255.0, 1.0 };
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGColorRef cg = CGColorCreate(space, comps);
    UIColor *color = [UIColor colorWithCGColor:cg];
    CGColorRelease(cg);
    CGColorSpaceRelease(space);
    return color;
}

static NSString *HexFromColor(UIColor *color) {
    if (!color) return @"#FFFFFF";
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        const CGFloat *comps = CGColorGetComponents(color.CGColor);
        size_t count = CGColorGetNumberOfComponents(color.CGColor);
        if (count >= 3) {
            r = comps[0]; g = comps[1]; b = comps[2];
        } else if (count >= 1) {
            r = g = b = comps[0];
        }
    }
    return [NSString stringWithFormat:@"#%02lX%02lX%02lX",
            lroundf(MAX(0, MIN(1, r)) * 255),
            lroundf(MAX(0, MIN(1, g)) * 255),
            lroundf(MAX(0, MIN(1, b)) * 255)];
}

static NSString *GetSavedHex(NSString *key, NSString *fallback) {
    NSString *val = [[NSUserDefaults standardUserDefaults] stringForKey:key];
    if (!val || val.length < 6) {
        [[NSUserDefaults standardUserDefaults] setObject:fallback forKey:key];
        return fallback;
    }
    return val;
}

static UIColor *GetCustomAccentColor(void) {
    if (!cachedAccentColor) {
        NSString *savedHex = GetSavedHex(kAccentColorHexKey, @"#00B0FF");
        cachedAccentColor = ColorFromHex(savedHex) ?: ColorFromHex(@"#00B0FF");
    }
    return cachedAccentColor;
}

static BOOL IsInsideCustomSheet(UIView *view) {
    UIView *curr = view;
    while (curr) {
        if (curr.tag == 778899) return YES;
        curr = curr.superview;
    }
    return NO;
}

// на цвете-замене лежит исходный цвет, а на вью — её фон до перекраски.
// По ним заглушки-аватарки с буквой возвращаются к своему родному цвету.
static const void *kCCOrigColorKey = &kCCOrigColorKey;
static const void *kCCOrigBgKey    = &kCCOrigBgKey;

// слой самого мода (кнопка «+», шторка настроек, палитра): не перекрашиваем
static BOOL CCIsModLayer(CALayer *layer) {
    for (CALayer *l = layer; l; l = l.superlayer) {
        if ([l.name isEqualToString:kModLayerName]) return YES;
        id d = l.delegate;
        if ([d isKindOfClass:[UIView class]] && IsInsideCustomSheet((UIView *)d)) return YES;
    }
    return NO;
}

static UIColor *CCAccentReplacement(UIColor *orig, CGFloat alpha) {
    UIColor *accent = [GetCustomAccentColor() colorWithAlphaComponent:alpha];
    UIColor *rep = [UIColor colorWithCGColor:accent.CGColor]; // отдельный объект, чтобы не метить общий акцент
    if (!rep) return accent;
    if (orig) objc_setAssociatedObject(rep, kCCOrigColorKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return rep;
}

static BOOL IsTikTokBrandPinkRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    if (a < 0.03) return NO; // в светлой теме много розовых подложек с очень малой непрозрачностью
    BOOL isRedDominant = (r >= 0.76 && r <= 1.0);
    BOOL isGreenLow = (g >= 0.0 && g <= 0.38); // красный светлой темы бывает с нулевым зелёным (#E8004C)
    BOOL isBluePinkish = (b >= 0.15 && b <= 0.52);
    BOOL isPinkRatio = (r - g >= 0.48) && (b >= g * 0.82);
    return isRedDominant && isGreenLow && isBluePinkish && isPinkRatio;
}

static BOOL IsTikTokBrandCGColor(CGColorRef cg) {
    if (!cg) return NO;
    size_t count = CGColorGetNumberOfComponents(cg);
    const CGFloat *comps = CGColorGetComponents(cg);
    if (!comps || count < 3) return NO;
    CGFloat r = comps[0];
    CGFloat g = comps[1];
    CGFloat b = comps[2];
    CGFloat a = (count >= 4) ? comps[3] : 1.0;
    return IsTikTokBrandPinkRGBA(r, g, b, a);
}

static BOOL CCIsDynamicColor(UIColor *color) {
    static Class providerCls, catalogCls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        providerCls = NSClassFromString(@"UIDynamicProviderColor");
        catalogCls  = NSClassFromString(@"UIDynamicCatalogColor");
    });
    return (providerCls && [color isKindOfClass:providerCls]) || (catalogCls && [color isKindOfClass:catalogCls]);
}

static BOOL IsTikTokBrandPink(UIColor *color) {
    if (!color) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    BOOL ok = [color getRed:&r green:&g blue:&b alpha:&a];
    if (ok ? IsTikTokBrandPinkRGBA(r, g, b, a) : IsTikTokBrandCGColor(color.CGColor)) return YES;
    // динамический цвет: getRed отдаёт только текущую тему, поэтому смотрим обе
    if (CCIsDynamicColor(color)) {
        if (@available(iOS 13.0, *)) {
            UIUserInterfaceStyle styles[] = {UIUserInterfaceStyleLight, UIUserInterfaceStyleDark};
            for (int i = 0; i < 2; i++) {
                UIColor *resolved = [color resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:styles[i]]];
                if ([resolved getRed:&r green:&g blue:&b alpha:&a] && IsTikTokBrandPinkRGBA(r, g, b, a)) return YES;
            }
        }
    }
    return NO;
}

static BOOL IsStreakCountView(UIView *view) {
    UIView *curr = view;
    for (int depth = 0; depth < 7 && curr != nil; depth++) {
        NSString *clsName = NSStringFromClass([curr class]);
        if ([clsName containsString:@"Streak"] ||
            [clsName containsString:@"Flame"] ||
            [clsName containsString:@"Spark"] ||
            [clsName containsString:@"Fire"] ||
            [clsName containsString:@"Consecutive"]) {
            return YES;
        }
        curr = curr.superview;
    }
    return NO;
}

// Заглушка-аватарка: квадрат/круг, внутри одна-две буквы никнейма.
// Цифры (бейдж непрочитанных) и «+» (кнопка подписки) сюда не попадают.
static BOOL IsInitialAvatarView(UIView *v) {
    if (!v) return NO;
    CGFloat w = v.bounds.size.width, h = v.bounds.size.height;
    if (w < 22.0 || h < 22.0 || w > 160.0 || fabs(w - h) > 2.0) return NO;

    UILabel *label = nil;
    if ([v isKindOfClass:[UILabel class]]) {
        label = (UILabel *)v;
    } else {
        for (UIView *s in v.subviews) {
            if ([s isKindOfClass:[UILabel class]]) { label = (UILabel *)s; break; }
            for (UIView *ss in s.subviews) {
                if ([ss isKindOfClass:[UILabel class]]) { label = (UILabel *)ss; break; }
            }
            if (label) break;
        }
    }
    if (!label) return NO;

    NSString *t = label.text.length ? label.text : label.attributedText.string;
    t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length == 0) return NO;
    NSRange first = [t rangeOfComposedCharacterSequenceAtIndex:0];
    if (NSMaxRange(first) != t.length) {
        NSRange second = [t rangeOfComposedCharacterSequenceAtIndex:NSMaxRange(first)];
        if (NSMaxRange(second) != t.length) return NO; // длиннее двух символов — это не инициалы
    }
    return [[NSCharacterSet letterCharacterSet] characterIsMember:[t characterAtIndex:0]];
}

static BOOL CCColorsClose(UIColor *x, UIColor *y) {
    CGFloat r1 = 0, g1 = 0, b1 = 0, a1 = 0, r2 = 0, g2 = 0, b2 = 0, a2 = 0;
    if (![x getRed:&r1 green:&g1 blue:&b1 alpha:&a1] || ![y getRed:&r2 green:&g2 blue:&b2 alpha:&a2]) return NO;
    return fabs(r1 - r2) < 0.02 && fabs(g1 - g2) < 0.02 && fabs(b1 - b2) < 0.02;
}

// Перекраска фона вью с запоминанием оригинала (напрямую, мимо подмены в сеттере)
static void CCRecolorBackground(UIView *v) {
    UIColor *bg = v.backgroundColor;
    if (!bg) return;
    objc_setAssociatedObject(v, kCCOrigBgKey, bg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [v cc_setBackgroundColor:[GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(bg.CGColor)]];
}

// Если вью оказалась заглушкой-аватаркой и была перекрашена в акцент, возвращаем ей родной цвет
static void CCFixAvatarPlaceholder(UIView *v) {
    UIColor *bg = v.backgroundColor;
    if (!bg) return;
    UIColor *orig = objc_getAssociatedObject(v, kCCOrigBgKey);
    if (!orig && !CCColorsClose(bg, GetCustomAccentColor())) return; // перекраски не было
    if (!IsInitialAvatarView(v)) return;

    if (orig) {
        objc_setAssociatedObject(v, kCCOrigBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [v cc_setBackgroundColor:orig];
        return;
    }
    // оригинал неизвестен: ставим спокойный цвет, зависящий от буквы, чтобы аватарки не были одинаковыми
    UILabel *label = [v isKindOfClass:[UILabel class]] ? (UILabel *)v : nil;
    for (UIView *s in v.subviews) { if (!label && [s isKindOfClass:[UILabel class]]) label = (UILabel *)s; }
    NSString *t = label.text ?: @"?";
    NSArray *palette = @[@"#5B8DEF", @"#34A56F", @"#E59A3A", @"#8E6BD8", @"#2FA8B8", @"#C4617A"];
    NSUInteger idx = t.length ? ([t characterAtIndex:0] % palette.count) : 0;
    [v cc_setBackgroundColor:ColorFromHex(palette[idx])];
}

#pragma mark - Второй акцент и кольца историй

static UIColor *GetSecondAccentColor(void) {
    if (!cachedAccent2Color) {
        cachedAccent2Color = ColorFromHex(GetSavedHex(kAccent2HexKey, @"#25F4EE")) ?: ColorFromHex(@"#25F4EE");
    }
    return cachedAccent2Color;
}

// Бирюзовый второй цвет бренда: #25F4EE, #20D5EC, #00F2EA и близкие к ним
static BOOL IsTikTokSecondaryCyanRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    if (a < 0.03) return NO;
    if (r > 0.28 || g < 0.75 || b < 0.75 || fabs(g - b) > 0.2) return NO;
    // собственный акцент пользователя (например, тоже бирюзовый) не трогаем
    CGFloat ar = 0, ag = 0, ab = 0, aa = 0;
    if ([GetCustomAccentColor() getRed:&ar green:&ag blue:&ab alpha:&aa] &&
        fabs(r - ar) < 0.03 && fabs(g - ag) < 0.03 && fabs(b - ab) < 0.03) return NO;
    return YES;
}

static BOOL IsTikTokSecondaryCyan(UIColor *color) {
    if (!gAccent2Active || !color) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a] && IsTikTokSecondaryCyanRGBA(r, g, b, a)) return YES;
    if (CCIsDynamicColor(color)) {
        if (@available(iOS 13.0, *)) {
            UIUserInterfaceStyle styles[] = {UIUserInterfaceStyleLight, UIUserInterfaceStyleDark};
            for (int i = 0; i < 2; i++) {
                UIColor *res = [color resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:styles[i]]];
                if ([res getRed:&r green:&g blue:&b alpha:&a] && IsTikTokSecondaryCyanRGBA(r, g, b, a)) return YES;
            }
        }
    }
    return NO;
}

static BOOL IsTikTokSecondaryCyanCG(CGColorRef c) {
    if (!gAccent2Active || !c) return NO;
    return IsTikTokSecondaryCyan([UIColor colorWithCGColor:c]);
}

// nil, если цвет не бирюзовый или перекраска выключена
static UIColor *CCSecondaryReplacement(UIColor *c) {
    if (!IsTikTokSecondaryCyan(c)) return nil;
    return [GetSecondAccentColor() colorWithAlphaComponent:CGColorGetAlpha(c.CGColor)];
}

// --- кольца историй: градиентный слой с маской-кольцом вокруг аватарки ---
static const void *kCCRingOrigKey = &kCCRingOrigKey; // исходные цвета градиента, пока кольцо перекрашено модом

static BOOL CCColorsHaveHue(NSArray *cols) {
    for (id o in cols) {
        if (CFGetTypeID((__bridge CFTypeRef)o) != CGColorGetTypeID()) continue;
        UIColor *c = [UIColor colorWithCGColor:(__bridge CGColorRef)o];
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (![c getRed:&r green:&g blue:&b alpha:&a]) continue;
        if (a >= 0.5 && (MAX(r, MAX(g, b)) - MIN(r, MIN(g, b))) >= 0.25) return YES; // у просмотренной истории кольцо серое
    }
    return NO;
}

static BOOL CCShapeMaskLooksLikeRing(CALayer *m) {
    if (![m isKindOfClass:[CAShapeLayer class]]) return NO;
    CAShapeLayer *sh = (CAShapeLayer *)m;
    BOOL stroked = (sh.strokeColor != NULL && sh.lineWidth > 0.5 &&
                    (sh.fillColor == NULL || CGColorGetAlpha(sh.fillColor) < 0.01));
    BOOL hole = [sh.fillRule isEqualToString:kCAFillRuleEvenOdd];
    return stroked || hole;
}

// Кольцо: градиент примерно квадратный, а маска-кольцо стоит на нём самом или на слое-родителе
static BOOL CCLooksLikeStoryRing(CAGradientLayer *g) {
    CGSize s = g.bounds.size;
    if (s.width < 20.0 || s.width > 160.0 || fabs(s.width - s.height) > 3.0) return NO;
    if (CCShapeMaskLooksLikeRing(g.mask)) return YES;
    CALayer *sup = g.superlayer;
    return sup && CCShapeMaskLooksLikeRing(sup.mask);
}

// n цветов от «цвет 1» к «цвет 2»; по умолчанию это акцент и второй акцент
static NSArray *CCRingColors(NSUInteger n) {
    UIColor *c1 = ColorFromHex(GetSavedHex(kStoryRing1Key, HexFromColor(GetCustomAccentColor()))) ?: GetCustomAccentColor();
    UIColor *c2 = ColorFromHex(GetSavedHex(kStoryRing2Key, HexFromColor(GetSecondAccentColor()))) ?: GetSecondAccentColor();
    CGFloat r1 = 0, g1 = 0, b1 = 0, a1 = 0, r2 = 0, g2 = 0, b2 = 0, a2 = 0;
    [c1 getRed:&r1 green:&g1 blue:&b1 alpha:&a1];
    [c2 getRed:&r2 green:&g2 blue:&b2 alpha:&a2];
    NSMutableArray *out = [NSMutableArray array];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    for (NSUInteger i = 0; i < n; i++) {
        CGFloat t = (n > 1) ? (CGFloat)i / (CGFloat)(n - 1) : 0.0;
        CGFloat comps[4] = { r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t, 1.0 };
        CGColorRef cg = CGColorCreate(cs, comps);
        if (cg) [out addObject:(__bridge_transfer id)cg];
    }
    CGColorSpaceRelease(cs);
    return out;
}

static void CCApplyStoryRingsInLayer(CALayer *layer, int depth) {
    for (CALayer *l in layer.sublayers) {
        if (![l isKindOfClass:[CAGradientLayer class]]) {
            // слои без своей вью (контейнеры колец) тоже обходим, но неглубоко
            if (depth < 3 && ![l.delegate isKindOfClass:[UIView class]]) CCApplyStoryRingsInLayer(l, depth + 1);
            continue;
        }
        CAGradientLayer *g = (CAGradientLayer *)l;
        NSArray *orig = objc_getAssociatedObject(g, kCCRingOrigKey);
        if (!gStoryRingEnabled) {
            if (orig) {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                [g cc_setColors:orig]; // исходная реализация: без перехвата
                [CATransaction commit];
                objc_setAssociatedObject(g, kCCRingOrigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            continue;
        }
        if (!orig) {
            if (!CCLooksLikeStoryRing(g) || !CCColorsHaveHue(g.colors) || CCIsModLayer(g)) continue;
            orig = g.colors;
            objc_setAssociatedObject(g, kCCRingOrigKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSArray *ours = CCRingColors(orig.count);
        if (ours.count && ![g.colors isEqual:ours]) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [g cc_setColors:ours];
            [CATransaction commit];
        }
    }
}

static void CCApplyStoryRings(UIView *v) {
    if (v.layer.sublayers.count == 0) return;
    CCApplyStoryRingsInLayer(v.layer, 0);
}

static void CCRefreshRingsHierarchy(UIView *v) {
    if (!v || IsInsideCustomSheet(v)) return;
    CCApplyStoryRings(v);
    NSArray *subs = [v.subviews copy];
    for (UIView *s in subs) CCRefreshRingsHierarchy(s);
}

static void CCRefreshRingsAllWindows(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) CCRefreshRingsHierarchy(w);
    }
}

#pragma mark - OLED-тема

static const void *kCCOLEDOrigKey  = &kCCOLEDOrigKey;  // исходный фон вью до затемнения
static const void *kCCOLEDLayerKey = &kCCOLEDLayerKey; // то же для фона, заданного прямо на слое

// Тёмно-серый нейтральный непрозрачный цвет (примерно до #333333): фон тёмной темы TikTok.
// Динамические цвета считаем в теме самой вью, чтобы светлая тема не пострадала.
static BOOL CCIsDarkNeutralBackground(UIColor *color, UITraitCollection *traits) {
    if (!color) return NO;
    UIColor *res = color;
    if (CCIsDynamicColor(color) && traits) {
        if (@available(iOS 13.0, *)) res = [color resolvedColorWithTraitCollection:traits];
    }
    CGFloat r = 0, g = 0, b = 0, a = 0, w = 0;
    if (![res getRed:&r green:&g blue:&b alpha:&a]) {
        if (![res getWhite:&w alpha:&a]) return NO;
        r = g = b = w;
    }
    if (a < 0.9) return NO; // полупрозрачные затемнения не трогаем
    CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
    if (mx > 0.20 || mx < 0.004) return NO; // светлые не трогаем, чёрный уже чёрный
    return (mx - mn) <= 0.08;               // только нейтральные серые (допускаем лёгкий синеватый оттенок)
}

// Узкая серая «затухалка» у края поля (например, между полем поиска и кнопкой микрофона): тёмно-серый
// горизонтальный градиент. В OLED-теме скрываем такие слои, они дают видимую серую полосу.
static const void *kCCHiddenFadeKey = &kCCHiddenFadeKey;

static BOOL CCIsDarkFadeGradient(CAGradientLayer *g) {
    NSArray *cols = g.colors;
    if (cols.count < 2 || cols.count > 3) return NO;
    CGSize sz = g.bounds.size;
    if (sz.width <= 0 || sz.height <= 0 || sz.width > 120.0 || sz.height > 90.0) return NO;
    CGPoint sp = g.startPoint, ep = g.endPoint;
    if (fabs(ep.x - sp.x) < 0.5 || fabs(ep.y - sp.y) > 0.25) return NO; // только горизонтальные
    BOOL anyDark = NO;
    for (id obj in cols) {
        if (CFGetTypeID((__bridge CFTypeRef)obj) != CGColorGetTypeID()) return NO;
        UIColor *c = [UIColor colorWithCGColor:(__bridge CGColorRef)obj];
        CGFloat r = 0, gg = 0, b = 0, a = 0, w = 0;
        if (![c getRed:&r green:&gg blue:&b alpha:&a]) {
            if (![c getWhite:&w alpha:&a]) return NO;
            r = gg = b = w;
        }
        if (a < 0.05) continue; // прозрачный конец градиента
        CGFloat mx = MAX(r, MAX(gg, b)), mn = MIN(r, MIN(gg, b));
        if (mx > 0.20 || (mx - mn) > 0.08) return NO; // не тёмно-серый
        anyDark = YES;
    }
    return anyDark;
}

static void CCApplyOLEDGradients(UIView *v) {
    NSArray *subs = v.layer.sublayers;
    if (subs.count == 0) return;
    for (CALayer *l in subs) {
        if (![l isKindOfClass:[CAGradientLayer class]]) continue;
        BOOL marked = (objc_getAssociatedObject(l, kCCHiddenFadeKey) != nil);
        if (!gOLEDEnabled) {
            if (marked) { l.hidden = NO; objc_setAssociatedObject(l, kCCHiddenFadeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            continue;
        }
        if (!marked && !l.hidden && !CCIsModLayer(l) && CCIsDarkFadeGradient((CAGradientLayer *)l)) {
            l.hidden = YES;
            objc_setAssociatedObject(l, kCCHiddenFadeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

// Большие панели: экраны, комментарии, ячейки, нижние шторки. Поля ввода, кнопки и карточки со скруглением
// остаются серыми. Заголовки секций, толстые разделители и прочее оформление настроек не трогаем.
static BOOL CCOLEDGateOK(UIView *v) {
    if ([v isKindOfClass:[UIControl class]]) return NO;
    CGSize s = v.bounds.size;
    CGFloat sw = [UIScreen mainScreen].bounds.size.width;
    if (s.width < sw * 0.55) return NO;
    // низкие вью берём только если это полоса на всю ширину (нижняя безопасная зона под строкой ввода ~34 pt)
    BOOL fullWidthStrip = (s.width >= sw * 0.9 && s.height >= 16.0);
    if (s.height < 44.0 && !fullWidthStrip) return NO;
    CALayer *l = v.layer;
    CACornerMask all = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    BOOL roundedAll = (l.cornerRadius >= 4.0 && l.maskedCorners == all);
    // скруглённая карточка/поле не на всю ширину пропускается; шторка на всю ширину проходит
    if (roundedAll && s.width < sw * 0.9) return NO;
    return YES;
}

static UIColor *CCOLEDReplacement(UIColor *orig) {
    if (CCIsDynamicColor(orig)) {
        if (@available(iOS 13.0, *)) {
            return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                UIColor *res = [orig resolvedColorWithTraitCollection:tc];
                return CCIsDarkNeutralBackground(res, tc) ? [UIColor blackColor] : res;
            }];
        }
    }
    return [UIColor blackColor];
}

static UIColor *CCOLEDReplacementIfNeeded(UIView *v, UIColor *bg) {
    if (!gOLEDEnabled || !bg || !CCOLEDGateOK(v)) return nil;
    if (!CCIsDarkNeutralBackground(bg, v.traitCollection)) return nil;
    return CCOLEDReplacement(bg);
}

static void CCApplyOLEDToView(UIView *v) {
    if (!gOLEDEnabled || !CCOLEDGateOK(v)) return;
    UIColor *bg = v.backgroundColor;
    if (bg) {
        if (CCIsDarkNeutralBackground(bg, v.traitCollection) && !IsInsideCustomSheet(v)) {
            objc_setAssociatedObject(v, kCCOLEDOrigKey, bg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [v cc_setBackgroundColor:CCOLEDReplacement(bg)];
        }
    } else if (v.layer.backgroundColor) {
        UIColor *lc = [UIColor colorWithCGColor:v.layer.backgroundColor];
        if (CCIsDarkNeutralBackground(lc, v.traitCollection) && !IsInsideCustomSheet(v)) {
            objc_setAssociatedObject(v, kCCOLEDLayerKey, lc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            v.layer.backgroundColor = [UIColor blackColor].CGColor;
        }
    }
}

static void CCRestoreOLEDView(UIView *v) {
    UIColor *o = objc_getAssociatedObject(v, kCCOLEDOrigKey);
    if (o) {
        objc_setAssociatedObject(v, kCCOLEDOrigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [v cc_setBackgroundColor:o];
    }
    UIColor *lo = objc_getAssociatedObject(v, kCCOLEDLayerKey);
    if (lo) {
        objc_setAssociatedObject(v, kCCOLEDLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        v.layer.backgroundColor = lo.CGColor;
    }
}

static void CCRefreshOLEDHierarchy(UIView *v) {
    if (!v || IsInsideCustomSheet(v)) return;
    CCApplyOLEDGradients(v);
    if (gOLEDEnabled) CCApplyOLEDToView(v); else CCRestoreOLEDView(v);
    NSArray *subs = [v.subviews copy];
    for (UIView *s in subs) CCRefreshOLEDHierarchy(s);
}

static void CCRefreshOLEDAllWindows(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) CCRefreshOLEDHierarchy(w);
    }
}

#pragma mark - Инспектор (отладка)

static NSString *const kDebugInspectorKey = @"CustomDebugInspector";
static BOOL gInspectorEnabled = NO;
static const void *kCCInspectorGestureKey = &kCCInspectorGestureKey;

static NSString *CCPlainColorDesc(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0, w = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) {
        if (![c getWhite:&w alpha:&a]) return @"?";
        r = g = b = w;
    }
    return [NSString stringWithFormat:@"#%02X%02X%02X/%.2f", (int)lround(r * 255), (int)lround(g * 255), (int)lround(b * 255), a];
}

static NSString *CCColorDesc(UIColor *c) {
    if (!c) return @"nil";
    if (CCIsDynamicColor(c)) {
        if (@available(iOS 13.0, *)) {
            UIColor *l = [c resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight]];
            UIColor *d = [c resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]];
            return [NSString stringWithFormat:@"dyn(light=%@ dark=%@)", CCPlainColorDesc(l), CCPlainColorDesc(d)];
        }
    }
    return CCPlainColorDesc(c);
}

static NSString *CCMaskDesc(CALayer *m) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@(%.0fx%.0f)", NSStringFromClass([m class]), m.bounds.size.width, m.bounds.size.height];
    if ([m isKindOfClass:[CAShapeLayer class]]) {
        CAShapeLayer *sh = (CAShapeLayer *)m;
        CGRect bb = sh.path ? CGPathGetBoundingBox(sh.path) : CGRectZero;
        [s appendFormat:@" fillRule=%@ path=%.0fx%.0f", sh.fillRule, bb.size.width, bb.size.height];
    }
    if (m.sublayers.count) [s appendFormat:@" sublayers=%lu", (unsigned long)m.sublayers.count];
    return s;
}

// маска и режим наложения слоя: так обычно делают «вырез» вокруг значка на аватарке
static void CCAppendLayerCompositing(NSMutableString *line, CALayer *l) {
    if (l.mask) [line appendFormat:@" MASK=%@", CCMaskDesc(l.mask)];
    id cf = l.compositingFilter;
    if (cf) [line appendFormat:@" compositingFilter=%@", cf];
    if (l.masksToBounds) [line appendString:@" clips"];
}

// Слои без своей вью (градиенты, фигуры, контейнеры), в том числе вложенные
static void CCDumpLayerTree(CALayer *parent, CGPoint pt, UIWindow *win, int depth, NSMutableString *out, int *count) {
    if (depth > 12) return;
    for (CALayer *l in parent.sublayers) {
        if (*count >= 70) return;
        if ([l.delegate isKindOfClass:[UIView class]]) continue;
        CGRect lf = [l convertRect:l.bounds toLayer:win.layer];
        if (!CGRectContainsPoint(lf, pt)) continue;
        NSMutableString *ll = [NSMutableString string];
        for (int i = 0; i < depth && i < 30; i++) [ll appendString:@" "];
        [ll appendFormat:@"• %@ (%.0f,%.0f %.0fx%.0f)", NSStringFromClass([l class]), lf.origin.x, lf.origin.y, lf.size.width, lf.size.height];
        if (l.hidden) [ll appendString:@" HIDDEN"];
        CCAppendLayerCompositing(ll, l);
        if (objc_getAssociatedObject(l, kCCHiddenFadeKey)) [ll appendString:@" (скрыт модом)"];
        if (objc_getAssociatedObject(l, kCCRingOrigKey)) [ll appendString:@" (кольцо перекрашено модом)"];
        if (l.backgroundColor) [ll appendFormat:@" bg=%@", CCPlainColorDesc([UIColor colorWithCGColor:l.backgroundColor])];
        if ([l isKindOfClass:[CAGradientLayer class]]) {
            CAGradientLayer *gl = (CAGradientLayer *)l;
            NSMutableArray *cs = [NSMutableArray array];
            for (id o in gl.colors) {
                if (CFGetTypeID((__bridge CFTypeRef)o) == CGColorGetTypeID()) [cs addObject:CCPlainColorDesc([UIColor colorWithCGColor:(__bridge CGColorRef)o])];
            }
            [ll appendFormat:@" colors=[%@] from(%.1f,%.1f) to(%.1f,%.1f) type=%@", [cs componentsJoinedByString:@" "], gl.startPoint.x, gl.startPoint.y, gl.endPoint.x, gl.endPoint.y, gl.type];
            if (gl.locations.count) [ll appendFormat:@" locations=%@", [gl.locations componentsJoinedByString:@","]];
        } else if ([l isKindOfClass:[CAShapeLayer class]]) {
            CAShapeLayer *sl = (CAShapeLayer *)l;
            if (sl.fillColor) [ll appendFormat:@" fill=%@", CCPlainColorDesc([UIColor colorWithCGColor:sl.fillColor])];
            if (sl.strokeColor) [ll appendFormat:@" stroke=%@ width=%.1f", CCPlainColorDesc([UIColor colorWithCGColor:sl.strokeColor]), sl.lineWidth];
        }
        [out appendFormat:@"%@\n", ll];
        (*count)++;
        CCDumpLayerTree(l, pt, win, depth + 1, out, count);
    }
}

static void CCDumpWalk(UIView *v, CGPoint pt, UIWindow *win, int depth, NSMutableString *out, int *count) {
    if (*count >= 70 || v.hidden || v.alpha < 0.01 || IsInsideCustomSheet(v)) return;
    CGRect fr = [v convertRect:v.bounds toView:win];
    if (!CGRectContainsPoint(fr, pt)) return;

    NSMutableString *line = [NSMutableString string];
    for (int i = 0; i < depth && i < 30; i++) [line appendString:@" "];
    [line appendFormat:@"%@ (%.0f,%.0f %.0fx%.0f)", NSStringFromClass([v class]), fr.origin.x, fr.origin.y, fr.size.width, fr.size.height];
    if (v.backgroundColor) [line appendFormat:@" bg=%@", CCColorDesc(v.backgroundColor)];
    else if (v.layer.backgroundColor) [line appendFormat:@" layerBg=%@", CCPlainColorDesc([UIColor colorWithCGColor:v.layer.backgroundColor])];
    if (v.alpha < 1.0) [line appendFormat:@" alpha=%.2f", v.alpha];
    if (v.layer.cornerRadius > 0) [line appendFormat:@" radius=%.0f", v.layer.cornerRadius];
    CCAppendLayerCompositing(line, v.layer);
    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *lb = (UILabel *)v;
        NSString *t = lb.text ?: lb.attributedText.string ?: @"";
        if (t.length > 18) t = [[t substringToIndex:18] stringByAppendingString:@"…"];
        [line appendFormat:@" text=\"%@\" color=%@", t, CCColorDesc(lb.textColor)];
    } else if ([v isKindOfClass:[UIImageView class]]) {
        UIImageView *iv = (UIImageView *)v;
        [line appendFormat:@" image=%.0fx%.0f renderingMode=%ld tint=%@", iv.image.size.width, iv.image.size.height, (long)iv.image.renderingMode, CCColorDesc(iv.tintColor)];
    } else if ([v isKindOfClass:[UIVisualEffectView class]]) {
        [line appendString:@" blur"];
    }
    [out appendFormat:@"%@\n", line];
    (*count)++;

    CCDumpLayerTree(v.layer, pt, win, depth + 1, out, count);
    for (UIView *s in v.subviews) CCDumpWalk(s, pt, win, depth + 1, out, count);
}

@interface CCInspectorTarget : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)handle:(UILongPressGestureRecognizer *)g;
@end

@implementation CCInspectorTarget
+ (instancetype)shared {
    static CCInspectorTarget *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [CCInspectorTarget new]; });
    return inst;
}

- (void)handle:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIWindow *win = (UIWindow *)g.view;
    if (![win isKindOfClass:[UIWindow class]]) return;
    CGPoint p = [g locationInView:win];
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"Инспектор: точка (%.0f,%.0f), окно %.0fx%.0f, тема=%ld (1 светлая, 2 тёмная), oled=%d\n",
        p.x, p.y, win.bounds.size.width, win.bounds.size.height, (long)win.traitCollection.userInterfaceStyle, gOLEDEnabled];
    int count = 0;
    CCDumpWalk(win, p, win, 0, out, &count);
    [UIPasteboard generalPasteboard].string = out;

    UILabel *toast = [[UILabel alloc] init];
    toast.tag = 778899; // метка мода, чтобы твик не перекрашивал и не разбирал сам тост
    toast.text = @"  Иерархия скопирована  ";
    toast.textColor = [UIColor whiteColor];
    toast.font = [UIFont boldSystemFontOfSize:14];
    toast.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.85];
    toast.layer.cornerRadius = 14;
    toast.clipsToBounds = YES;
    [toast sizeToFit];
    toast.frame = CGRectMake((win.bounds.size.width - toast.bounds.size.width) / 2.0, 70, toast.bounds.size.width, 30);
    [win addSubview:toast];
    [UIView animateWithDuration:0.3 delay:1.3 options:0 animations:^{ toast.alpha = 0; } completion:^(BOOL f) { [toast removeFromSuperview]; }];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
    return YES;
}
@end

// ---------- Сканеры экрана: список нужных вью и слоёв одним нажатием ----------
static NSArray<UIWindow *> *CCAllWindows(void) {
    NSMutableArray *r = [NSMutableArray array];
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) [r addObject:w];
    }
    return r;
}

static BOOL CCClassNameInteresting(NSString *name) {
    static NSArray *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[@"like", @"digg", @"heart", @"dislike", @"reply", @"comment", @"avatar", @"story", @"ring", @"halo", @"follow"];
    });
    NSString *l = name.lowercaseString;
    for (NSString *k in keys) if ([l containsString:k]) return YES;
    return NO;
}

static void CCScanViews(UIView *v, UIWindow *win, NSMutableString *out, int *count) {
    if (*count >= 160 || IsInsideCustomSheet(v)) return;
    NSString *cn = NSStringFromClass([v class]);
    if (!v.hidden && v.alpha > 0.01 && CCClassNameInteresting(cn)) {
        CGRect fr = [v convertRect:v.bounds toView:win];
        if (CGRectIntersectsRect(fr, win.bounds) && fr.size.width > 1 && fr.size.height > 1) {
            NSMutableString *line = [NSMutableString stringWithFormat:@"%@ (%.0f,%.0f %.0fx%.0f)", cn, fr.origin.x, fr.origin.y, fr.size.width, fr.size.height];
            if (v.backgroundColor) [line appendFormat:@" bg=%@", CCColorDesc(v.backgroundColor)];
            if ([v isKindOfClass:[UILabel class]]) {
                NSString *t = ((UILabel *)v).text ?: @"";
                if (t.length > 16) t = [[t substringToIndex:16] stringByAppendingString:@"…"];
                [line appendFormat:@" text=\"%@\"", t];
            } else if ([v isKindOfClass:[UIImageView class]]) {
                UIImageView *iv = (UIImageView *)v;
                [line appendFormat:@" image=%.0fx%.0f tint=%@", iv.image.size.width, iv.image.size.height, CCColorDesc(iv.tintColor)];
            }
            NSMutableArray *kids = [NSMutableArray array];
            for (UIView *s in v.subviews) { if (kids.count >= 6) break; [kids addObject:NSStringFromClass([s class])]; }
            if (kids.count) [line appendFormat:@" subviews=[%@]", [kids componentsJoinedByString:@", "]];
            NSMutableString *chain = [NSMutableString string];
            UIView *p = v.superview;
            for (int d = 0; p && d < 4; d++, p = p.superview) [chain appendFormat:@" < %@", NSStringFromClass([p class])];
            [line appendString:chain];
            [out appendFormat:@"%@\n", line];
            (*count)++;
        }
    }
    NSArray *subs = [v.subviews copy];
    for (UIView *s in subs) CCScanViews(s, win, out, count);
}

static NSString *CCBuildViewScan(void) {
    UIWindow *first = CCAllWindows().firstObject;
    NSMutableString *out = [NSMutableString stringWithFormat:@"Скан вью (лайки, комментарии, аватарки, истории): экран %.0fx%.0f, тема=%ld\n",
        first.bounds.size.width, first.bounds.size.height, (long)first.traitCollection.userInterfaceStyle];
    int count = 0;
    for (UIWindow *w in CCAllWindows()) CCScanViews(w, w, out, &count);
    if (count == 0) [out appendString:@"(ничего не найдено)\n"];
    return out;
}

static NSString *CCLayerDetails(CALayer *l) {
    NSMutableString *s = [NSMutableString string];
    if (l.hidden) [s appendString:@" HIDDEN"];
    CCAppendLayerCompositing(s, l);
    if ([l isKindOfClass:[CAGradientLayer class]]) {
        CAGradientLayer *gl = (CAGradientLayer *)l;
        NSMutableArray *cs = [NSMutableArray array];
        for (id o in gl.colors) {
            if (CFGetTypeID((__bridge CFTypeRef)o) == CGColorGetTypeID()) [cs addObject:CCPlainColorDesc([UIColor colorWithCGColor:(__bridge CGColorRef)o])];
        }
        [s appendFormat:@" colors=[%@] from(%.1f,%.1f) to(%.1f,%.1f) type=%@", [cs componentsJoinedByString:@" "], gl.startPoint.x, gl.startPoint.y, gl.endPoint.x, gl.endPoint.y, gl.type];
        if (gl.locations.count) [s appendFormat:@" locations=%@", [gl.locations componentsJoinedByString:@","]];
    } else if ([l isKindOfClass:[CAShapeLayer class]]) {
        CAShapeLayer *sl = (CAShapeLayer *)l;
        if (sl.fillColor) [s appendFormat:@" fill=%@", CCPlainColorDesc([UIColor colorWithCGColor:sl.fillColor])];
        if (sl.strokeColor) [s appendFormat:@" stroke=%@ width=%.1f", CCPlainColorDesc([UIColor colorWithCGColor:sl.strokeColor]), sl.lineWidth];
        [s appendFormat:@" fillRule=%@", sl.fillRule];
    }
    return s;
}

static NSString *CCOwnerChain(UIView *owner) {
    NSMutableString *chain = [NSMutableString string];
    int d = 0;
    for (UIView *p = owner; p && d < 5; p = p.superview, d++) [chain appendFormat:@"%@%@", d ? @" < " : @"", NSStringFromClass([p class])];
    return chain;
}

static BOOL CCIsRingLikeShape(CALayer *l) {
    if (![l isKindOfClass:[CAShapeLayer class]]) return NO;
    CGSize s = l.bounds.size;
    if (s.width < 20 || s.width > 160 || fabs(s.width - s.height) > 4) return NO;
    return CCShapeMaskLooksLikeRing(l);
}

static void CCScanLayerTree(CALayer *layer, UIView *owner, UIWindow *win, int depth, NSMutableString *out, int *count) {
    if (depth > 8) return;
    for (CALayer *l in layer.sublayers) {
        if (*count >= 80) return;
        if ([l.delegate isKindOfClass:[UIView class]]) continue; // слои вложенных вью обойдём вместе с ними
        BOOL interesting = [l isKindOfClass:[CAGradientLayer class]] || CCIsRingLikeShape(l);
        if (interesting && !l.hidden) {
            CGRect lf = [l convertRect:l.bounds toLayer:win.layer];
            if (CGRectIntersectsRect(lf, win.bounds)) {
                [out appendFormat:@"%@ (%.0f,%.0f %.0fx%.0f)%@  вью: %@\n", NSStringFromClass([l class]), lf.origin.x, lf.origin.y, lf.size.width, lf.size.height, CCLayerDetails(l), CCOwnerChain(owner)];
                (*count)++;
            }
        }
        CCScanLayerTree(l, owner, win, depth + 1, out, count);
    }
}

static void CCScanLayers(UIView *v, UIWindow *win, NSMutableString *out, int *count) {
    if (*count >= 80 || IsInsideCustomSheet(v) || v.hidden) return;
    if ([v.layer isKindOfClass:[CAGradientLayer class]]) {
        CGRect lf = [v convertRect:v.bounds toView:win];
        if (CGRectIntersectsRect(lf, win.bounds)) {
            [out appendFormat:@"[слой самой вью] %@ (%.0f,%.0f %.0fx%.0f)%@  вью: %@\n", NSStringFromClass([v.layer class]), lf.origin.x, lf.origin.y, lf.size.width, lf.size.height, CCLayerDetails(v.layer), CCOwnerChain(v)];
            (*count)++;
        }
    }
    CCScanLayerTree(v.layer, v, win, 0, out, count);
    NSArray *subs = [v.subviews copy];
    for (UIView *s in subs) CCScanLayers(s, win, out, count);
}

static NSString *CCBuildLayerScan(void) {
    UIWindow *first = CCAllWindows().firstObject;
    NSMutableString *out = [NSMutableString stringWithFormat:@"Скан градиентов и колец: экран %.0fx%.0f, тема=%ld, кольца=%d\n",
        first.bounds.size.width, first.bounds.size.height, (long)first.traitCollection.userInterfaceStyle, gStoryRingEnabled];
    int count = 0;
    for (UIWindow *w in CCAllWindows()) CCScanLayers(w, w, out, &count);
    if (count == 0) [out appendString:@"(ничего не найдено)\n"];
    return out;
}

static void CCInstallInspectorOnWindow(UIWindow *w) {
    if (!w || objc_getAssociatedObject(w, kCCInspectorGestureKey)) return;
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:[CCInspectorTarget shared] action:@selector(handle:)];
    g.numberOfTouchesRequired = 3;
    g.minimumPressDuration = 0.7;
    g.cancelsTouchesInView = NO;
    g.delegate = [CCInspectorTarget shared];
    [w addGestureRecognizer:g];
    objc_setAssociatedObject(w, kCCInspectorGestureKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void CCRefreshInspectorAllWindows(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (gInspectorEnabled) {
                CCInstallInspectorOnWindow(w);
            } else {
                UIGestureRecognizer *g = objc_getAssociatedObject(w, kCCInspectorGestureKey);
                if (g) {
                    [w removeGestureRecognizer:g];
                    objc_setAssociatedObject(w, kCCInspectorGestureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
        }
    }
}

// Включает маленькие сердечки лайка автора в комментариях
static BOOL IsLikelyLikeHeartView(UIView *view) {
    UIView *curr = view;
    for (int depth = 0; depth < 7 && curr != nil; depth++) {
        NSString *clsName = NSStringFromClass([curr class]);
        if ([clsName containsString:@"Digg"] ||
            [clsName containsString:@"Like"] ||
            [clsName containsString:@"Heart"] ||
            [clsName containsString:@"Author"] ||
            [clsName containsString:@"Comment"]) {
            return YES;
        }
        curr = curr.superview;
    }
    return NO;
}

// Поддержка иконок от 6x6 px (лайк автора в комментах) до 64x64 px
static UIImage *CCRecolorHeartCore(UIImage *image) {
    if (!image || image.size.width < 6 || image.size.height < 6 || image.size.width > 64 || image.size.height > 64) {
        return image;
    }
    CGImageRef cgImg = image.CGImage;
    if (!cgImg) return image;

    if (!recoloredImageCache) {
        recoloredImageCache = [[NSCache alloc] init];
        recoloredImageCache.countLimit = 80;
    }

    NSString *cacheKey = [NSString stringWithFormat:@"%p_%@", cgImg, HexFromColor(GetCustomAccentColor())];
    UIImage *cachedImg = [recoloredImageCache objectForKey:cacheKey];
    if (cachedImg) return cachedImg;

    size_t width = CGImageGetWidth(cgImg);
    size_t height = CGImageGetHeight(cgImg);
    if (width == 0 || height == 0 || width > 220 || height > 220) return image;

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    unsigned char *rawData = (unsigned char *)calloc(height * width * 4, sizeof(unsigned char));
    if (!rawData) {
        CGColorSpaceRelease(colorSpace);
        return image;
    }

    CGContextRef context = CGBitmapContextCreate(rawData, width, height, 8, width * 4, colorSpace,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        free(rawData);
        return image;
    }

    CGContextDrawImage(context, CGRectMake(0, 0, width, height), cgImg);
    CGContextRelease(context);

    NSUInteger brandPinkPixels = 0;
    NSUInteger otherColoredPixels = 0;
    NSUInteger opaqueNonPinkPixels = 0; // у заглушки-аватарки это белая буква, у сердечка таких пикселей нет
    NSUInteger visiblePixels = 0;
    size_t totalPixels = width * height;

    for (size_t i = 0; i < totalPixels; i++) {
        size_t idx = i * 4;
        CGFloat a = rawData[idx + 3] / 255.0;
        if (a > 0.25) {
            visiblePixels++;
            CGFloat r = (rawData[idx] / 255.0) / a;
            CGFloat g = (rawData[idx + 1] / 255.0) / a;
            CGFloat b = (rawData[idx + 2] / 255.0) / a;

            if (IsTikTokBrandPinkRGBA(r, g, b, a)) {
                brandPinkPixels++;
            } else {
                if (a > 0.9) opaqueNonPinkPixels++;
                CGFloat maxC = MAX(r, MAX(g, b));
                CGFloat minC = MIN(r, MIN(g, b));
                if ((maxC - minC) > 0.22) {
                    otherColoredPixels++;
                }
            }
        }
    }
    BOOL qualifies = (visiblePixels > 0 &&
        ((double)brandPinkPixels / (double)visiblePixels) >= 0.40 &&
        otherColoredPixels <= (visiblePixels * 0.04) &&
        opaqueNonPinkPixels <= (visiblePixels * 0.02));

    if (qualifies) {
        // Красим только розовые пиксели. Тёмная полупрозрачная обводка, блики и прочее остаются как есть.
        CGFloat ar = 0, ag = 0, ab = 0, aa = 0;
        [GetCustomAccentColor() getRed:&ar green:&ag blue:&ab alpha:&aa];
        for (size_t i = 0; i < totalPixels; i++) {
            size_t idx = i * 4;
            CGFloat a = rawData[idx + 3] / 255.0;
            if (a <= 0.0) continue;
            CGFloat r = (rawData[idx] / 255.0) / a;
            CGFloat g = (rawData[idx + 1] / 255.0) / a;
            CGFloat b = (rawData[idx + 2] / 255.0) / a;
            if (r < 0.2) continue; // тёмные пиксели (обводка) не трогаем
            // Оттенок проверяем независимо от яркости: смесь красного с чёрной обводкой тоже красная, только темнее.
            // Берём любой насыщенный красный/розовый, а не только точный цвет бренда: сердечко может быть с градиентом.
            if ((r - MAX(g, b)) / r < 0.40) continue;
            if (g > r * 0.70 || b > r * 0.80) continue;
            CGFloat f = MIN(1.0, r / 0.90); // затемнённые краевые пиксели остаются затемнёнными
            rawData[idx]     = (unsigned char)lround(MIN(1.0, ar * f) * a * 255.0);
            rawData[idx + 1] = (unsigned char)lround(MIN(1.0, ag * f) * a * 255.0);
            rawData[idx + 2] = (unsigned char)lround(MIN(1.0, ab * f) * a * 255.0);
        }
        CGColorSpaceRef outSpace = CGColorSpaceCreateDeviceRGB();
        CGContextRef outCtx = CGBitmapContextCreate(rawData, width, height, 8, width * 4, outSpace,
                                                    kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(outSpace);
        UIImage *tinted = nil;
        if (outCtx) {
            CGImageRef outImg = CGBitmapContextCreateImage(outCtx);
            CGContextRelease(outCtx);
            if (outImg) {
                tinted = [UIImage imageWithCGImage:outImg scale:image.scale orientation:image.imageOrientation];
                CGImageRelease(outImg);
            }
        }
        free(rawData);
        if (tinted) {
            [recoloredImageCache setObject:tinted forKey:cacheKey];
            return tinted;
        }
        return image;
    }

    free(rawData);
    return image;
}

// Картинка сердечка у TikTok двухвариантная (светлая/тёмная, цвет обводки зависит от темы).
// Красим обе версии и собираем новый ассет, чтобы обводка по-прежнему подстраивалась под тему.
static const void *kCCHeartAssetKey = &kCCHeartAssetKey;

static UIImage *RecolorLikeHeartOnly(UIImage *image) {
    if (!image) return image;
    UIImageAsset *asset = image.imageAsset;
    if (asset) {
        UITraitCollection *lt = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
        UITraitCollection *dt = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
        UIImage *l = [asset imageWithTraitCollection:lt];
        UIImage *d = [asset imageWithTraitCollection:dt];
        if (l.CGImage && d.CGImage && l.CGImage != d.CGImage) {
            if (!recoloredImageCache) {
                recoloredImageCache = [[NSCache alloc] init];
                recoloredImageCache.countLimit = 80;
            }
            NSString *key = [NSString stringWithFormat:@"dyn_%p_%p_%@", l.CGImage, d.CGImage, HexFromColor(GetCustomAccentColor())];
            UIImage *cached = [recoloredImageCache objectForKey:key];
            if (cached) return cached;

            UIImage *rl = CCRecolorHeartCore(l);
            UIImage *rd = CCRecolorHeartCore(d);
            if (rl == l && rd == d) return image; // ничего розового, не трогаем
            UIImageAsset *newAsset = [[UIImageAsset alloc] init];
            [newAsset registerImage:rl withTraitCollection:lt];
            [newAsset registerImage:rd withTraitCollection:dt];
            UIImage *res = [newAsset imageWithTraitCollection:image.traitCollection];
            if (res) {
                objc_setAssociatedObject(res, kCCHeartAssetKey, newAsset, OBJC_ASSOCIATION_RETAIN_NONATOMIC); // ассет должен жить, пока жива картинка
                [recoloredImageCache setObject:res forKey:key];
                return res;
            }
            return image;
        }
    }
    return CCRecolorHeartCore(image);
}

#pragma mark - Кастомная векторная кнопка Плюс (точная копия без полосок сверху)

// Контуры взяты из icon_no_edge_cropped.svg (viewBox: 52 25.495 129 84.019)
static UIBezierPath *PlusCenterPath(void) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(88.678, 25.495)];
    [p addLineToPoint:CGPointMake(144.332, 25.495)];
    [p addCurveToPoint:CGPointMake(170.492, 51.837) controlPoint1:CGPointMake(160.499, 25.495) controlPoint2:CGPointMake(170.492, 35.558)];
    [p addLineToPoint:CGPointMake(170.492, 83.172)];
    [p addCurveToPoint:CGPointMake(144.332, 109.514) controlPoint1:CGPointMake(170.492, 99.451) controlPoint2:CGPointMake(160.499, 109.514)];
    [p addLineToPoint:CGPointMake(88.678, 109.514)];
    [p addCurveToPoint:CGPointMake(62.518, 83.172) controlPoint1:CGPointMake(72.511, 109.514) controlPoint2:CGPointMake(62.518, 99.451)];
    [p addLineToPoint:CGPointMake(62.518, 51.837)];
    [p addCurveToPoint:CGPointMake(88.678, 25.495) controlPoint1:CGPointMake(62.518, 35.558) controlPoint2:CGPointMake(72.511, 25.495)];
    [p closePath];
    return p;
}

static BOOL IsTikTokPlusButton(UIView *view);
static void SetupCustomPlusOnButton(UIView *btnView);

// Второй дизайн: векторная копия присланной кнопки (рамка: 70 63 773 497)
static UIBezierPath *Plus2Path(CGFloat l, CGFloat r, CGFloat t, CGFloat flatL, CGFloat flatR) {
    CGFloat mid = l + r;  // контур симметричен по горизонтали
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(flatL, t)];
    [p addLineToPoint:CGPointMake(flatR, t)];
    CGFloat d = flatL - l;
    [p addCurveToPoint:CGPointMake(r, 270) controlPoint1:CGPointMake(flatR + d * 0.61, t) controlPoint2:CGPointMake(r, 150)];
    [p addLineToPoint:CGPointMake(r, 355)];
    [p addCurveToPoint:CGPointMake(flatR, 560) controlPoint1:CGPointMake(r, 475) controlPoint2:CGPointMake(flatR + d * 0.61, 560)];
    [p addLineToPoint:CGPointMake(flatL, 560)];
    [p addCurveToPoint:CGPointMake(mid - r, 355) controlPoint1:CGPointMake(flatL - d * 0.61, 560) controlPoint2:CGPointMake(l, 475)];
    [p addLineToPoint:CGPointMake(l, 270)];
    [p addCurveToPoint:CGPointMake(flatL, t) controlPoint1:CGPointMake(l, 150) controlPoint2:CGPointMake(flatL - d * 0.61, t)];
    [p closePath];
    return p;
}

// скобки — ровно видимая часть кнопки, под середину не заходят
static UIBezierPath *PlusLeftPath(void) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(88.678, 25.495)];
    [p addLineToPoint:CGPointMake(76.305, 25.495)];
    [p addCurveToPoint:CGPointMake(52, 49.803) controlPoint1:CGPointMake(62.864, 25.495) controlPoint2:CGPointMake(52, 36.361)];
    [p addLineToPoint:CGPointMake(52, 85.206)];
    [p addCurveToPoint:CGPointMake(76.305, 109.514) controlPoint1:CGPointMake(52, 98.648) controlPoint2:CGPointMake(62.864, 109.514)];
    [p addLineToPoint:CGPointMake(88.678, 109.514)];
    [p addCurveToPoint:CGPointMake(62.518, 83.172) controlPoint1:CGPointMake(72.511, 109.514) controlPoint2:CGPointMake(62.518, 99.451)];
    [p addLineToPoint:CGPointMake(62.518, 51.837)];
    [p addCurveToPoint:CGPointMake(88.678, 25.495) controlPoint1:CGPointMake(62.518, 35.558) controlPoint2:CGPointMake(72.511, 25.495)];
    [p closePath];
    return p;
}

static UIBezierPath *PlusRightPath(void) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(144.322, 25.495)];
    [p addLineToPoint:CGPointMake(156.695, 25.495)];
    [p addCurveToPoint:CGPointMake(181.0, 49.803) controlPoint1:CGPointMake(170.136, 25.495) controlPoint2:CGPointMake(181.0, 36.361)];
    [p addLineToPoint:CGPointMake(181.0, 85.206)];
    [p addCurveToPoint:CGPointMake(156.695, 109.514) controlPoint1:CGPointMake(181.0, 98.648) controlPoint2:CGPointMake(170.136, 109.514)];
    [p addLineToPoint:CGPointMake(144.322, 109.514)];
    [p addCurveToPoint:CGPointMake(170.482, 83.172) controlPoint1:CGPointMake(160.489, 109.514) controlPoint2:CGPointMake(170.482, 99.451)];
    [p addLineToPoint:CGPointMake(170.482, 51.837)];
    [p addCurveToPoint:CGPointMake(144.322, 25.495) controlPoint1:CGPointMake(170.482, 35.558) controlPoint2:CGPointMake(160.489, 25.495)];
    [p closePath];
    return p;
}

static UIBezierPath *Plus2LeftPath(void) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(340, 63)];
    [p addLineToPoint:CGPointMake(285, 65)];
    [p addCurveToPoint:CGPointMake(70, 270) controlPoint1:CGPointMake(153.8, 65) controlPoint2:CGPointMake(70, 150)];
    [p addLineToPoint:CGPointMake(70, 355)];
    [p addCurveToPoint:CGPointMake(285, 560) controlPoint1:CGPointMake(70, 475) controlPoint2:CGPointMake(153.8, 560)];
    [p addLineToPoint:CGPointMake(340, 560)];
    [p addCurveToPoint:CGPointMake(142, 355) controlPoint1:CGPointMake(219.2, 560) controlPoint2:CGPointMake(142, 475)];
    [p addLineToPoint:CGPointMake(142, 270)];
    [p addCurveToPoint:CGPointMake(340, 63) controlPoint1:CGPointMake(142, 150) controlPoint2:CGPointMake(219.2, 63)];
    [p closePath];
    return p;
}

static UIBezierPath *Plus2RightPath(void) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(572, 63)];
    [p addLineToPoint:CGPointMake(627, 65)];
    [p addCurveToPoint:CGPointMake(842, 270) controlPoint1:CGPointMake(758.2, 65) controlPoint2:CGPointMake(842, 150)];
    [p addLineToPoint:CGPointMake(842, 355)];
    [p addCurveToPoint:CGPointMake(627, 560) controlPoint1:CGPointMake(842, 475) controlPoint2:CGPointMake(758.2, 560)];
    [p addLineToPoint:CGPointMake(572, 560)];
    [p addCurveToPoint:CGPointMake(770, 355) controlPoint1:CGPointMake(692.8, 560) controlPoint2:CGPointMake(770, 475)];
    [p addLineToPoint:CGPointMake(770, 270)];
    [p addCurveToPoint:CGPointMake(572, 63) controlPoint1:CGPointMake(770, 150) controlPoint2:CGPointMake(692.8, 63)];
    [p closePath];
    return p;
}

// Третий дизайн: векторная копия plus-design2_build8_smooth.svg (viewBox: 135 51 254 167)
// Формат данных: код операции и её координаты. 0 — move, 1 — line, 2 — curve (6 чисел), 3 — close
static const CGFloat kPlus3LeftOps[] = {
    0,198.85,55.45, 1,193.08,56.06, 1,188.49,56.67, 1,184.22,57.37, 1,179.46,58.31, 1,175.77,59.19, 1,171.64,60.35, 1,167.8,61.64, 1,164.23,63.06, 1,161.45,64.34,
    1,158.33,66, 1,155.44,67.79, 1,152.77,69.73, 1,150.31,71.82, 1,148.41,73.68, 1,146.32,76.07, 1,144.73,78.2, 1,143.28,80.46, 1,141.95,82.87, 1,140.76,85.45,
    1,139.69,88.21, 1,138.75,91.19, 1,138.09,93.74, 1,137.38,97.21, 1,136.9,100.24, 1,136.51,103.58, 1,136.19,107.32, 1,135.95,111.63, 1,135.82,115.47, 1,135.71,124.52,
    1,135.71,144.48, 1,135.86,154.89, 1,136,158.52, 1,136.26,162.66, 1,136.6,166.29, 1,137.02,169.54, 1,137.51,172.51, 1,138.25,175.91, 1,138.93,178.43, 1,139.89,181.36,
    1,140.98,184.08, 1,142.21,186.62, 1,143.28,188.54, 1,144.73,190.8, 1,146.32,192.93, 1,148.05,194.93, 1,149.92,196.82, 1,151.92,198.59, 1,154.08,200.26, 1,156.85,202.12,
    1,159.34,203.57, 1,161.99,204.92, 1,164.81,206.18, 1,167.8,207.36, 1,170.98,208.44, 1,174.36,209.44, 1,177.96,210.35, 1,181.79,211.18, 1,185.89,211.92, 1,190.28,212.58,
    1,194.04,213.06, 1,198.85,213.55, 1,196.09,212.79, 1,193.47,211.96, 1,190.97,211.08, 1,188,209.89, 1,185.74,208.86, 1,183.06,207.49, 1,181.02,206.33, 1,178.6,204.77,
    1,176.76,203.46, 1,174.6,201.72, 1,172.56,199.87, 1,171.02,198.31, 1,169.22,196.25, 1,167.87,194.52, 1,166.6,192.71, 1,165.4,190.81, 1,164.02,188.32, 1,163.01,186.22,
    1,162.06,184.02, 1,161.2,181.7, 1,160.41,179.27, 1,159.7,176.71, 1,159.07,174, 1,158.5,171.12, 1,158.02,168.03, 1,157.7,165.56, 1,157.35,162, 1,157.13,159.09,
    1,156.82,152.28, 1,156.68,142.45, 1,156.68,126.55, 1,156.79,118.04, 1,157.07,110.94, 1,157.27,107.94, 1,157.61,104.3, 1,158.02,100.97, 1,158.5,97.88, 1,159.07,95,
    1,159.7,92.29, 1,160.41,89.73, 1,161.2,87.3, 1,162.06,84.98, 1,163.25,82.25, 1,164.29,80.17, 1,165.69,77.71, 1,167.22,75.38, 1,168.88,73.18, 1,170.29,71.5,
    1,172.17,69.52, 1,174.18,67.64, 1,176.32,65.88, 1,178.6,64.23, 1,181.02,62.67, 1,183.58,61.22, 1,185.74,60.14, 1,189.17,58.62, 1,192.21,57.47, 1,195.42,56.41,
    3,
};

static const CGFloat kPlus3RightOps[] = {
    0,325.15,213.55, 1,330.92,212.94, 1,335.51,212.33, 1,339.78,211.63, 1,344.54,210.69, 1,348.23,209.81, 1,352.36,208.65, 1,356.2,207.36, 1,359.77,205.94, 1,362.55,204.66,
    1,365.67,203, 1,368.56,201.21, 1,371.23,199.27, 1,373.69,197.18, 1,375.59,195.32, 1,377.68,192.93, 1,379.27,190.8, 1,380.72,188.54, 1,382.05,186.13, 1,383.24,183.55,
    1,384.31,180.79, 1,385.25,177.81, 1,385.91,175.26, 1,386.62,171.79, 1,387.1,168.76, 1,387.49,165.42, 1,387.81,161.68, 1,388.05,157.37, 1,388.18,153.53, 1,388.29,144.48,
    1,388.29,124.52, 1,388.14,114.11, 1,388,110.48, 1,387.74,106.34, 1,387.4,102.71, 1,386.98,99.46, 1,386.49,96.49, 1,385.75,93.09, 1,385.07,90.57, 1,384.11,87.64,
    1,383.02,84.92, 1,381.79,82.38, 1,380.72,80.46, 1,379.27,78.2, 1,377.68,76.07, 1,375.95,74.07, 1,374.08,72.18, 1,372.08,70.41, 1,369.92,68.74, 1,367.15,66.88,
    1,364.66,65.43, 1,362.01,64.08, 1,359.19,62.82, 1,356.2,61.64, 1,353.02,60.56, 1,349.64,59.56, 1,346.04,58.65, 1,342.21,57.82, 1,338.11,57.08, 1,333.72,56.42,
    1,329.96,55.94, 1,325.15,55.45, 1,327.91,56.21, 1,330.53,57.04, 1,333.03,57.92, 1,336,59.11, 1,338.26,60.14, 1,340.94,61.51, 1,342.98,62.67, 1,345.4,64.23,
    1,347.24,65.54, 1,349.4,67.28, 1,351.44,69.13, 1,352.98,70.69, 1,354.78,72.75, 1,356.13,74.48, 1,357.4,76.29, 1,358.6,78.19, 1,359.98,80.68, 1,360.99,82.78,
    1,361.94,84.98, 1,362.8,87.3, 1,363.59,89.73, 1,364.3,92.29, 1,364.93,95, 1,365.5,97.88, 1,365.98,100.97, 1,366.3,103.44, 1,366.65,107, 1,366.87,109.91,
    1,367.18,116.72, 1,367.32,126.55, 1,367.32,142.45, 1,367.21,150.96, 1,366.93,158.06, 1,366.73,161.06, 1,366.39,164.7, 1,365.98,168.03, 1,365.5,171.12, 1,364.93,174,
    1,364.3,176.71, 1,363.59,179.27, 1,362.8,181.7, 1,361.94,184.02, 1,360.75,186.75, 1,359.71,188.83, 1,358.31,191.29, 1,356.78,193.62, 1,355.12,195.82, 1,353.71,197.5,
    1,351.83,199.48, 1,349.82,201.36, 1,347.68,203.12, 1,345.4,204.77, 1,342.98,206.33, 1,340.42,207.78, 1,338.26,208.86, 1,334.83,210.38, 1,331.79,211.53, 1,328.58,212.59,
    3,
};

static const CGFloat kPlus3CenterOps[] = {
    0,367.3,124.44, 1,367.27,148.04, 1,367.04,155.88, 1,366.8,160.09, 1,366.48,163.82, 1,366.09,167.22, 1,365.62,170.37, 1,365.08,173.3, 1,364.3,176.71, 1,363.59,179.27,
    1,362.59,182.29, 1,361.71,184.58, 1,360.5,187.28, 1,359.44,189.33, 1,358.01,191.77, 1,356.46,194.07, 1,354.78,196.25, 1,352.98,198.31, 1,351.04,200.25, 1,348.98,202.07,
    1,346.78,203.79, 1,344.45,205.41, 1,341.98,206.92, 1,339.35,208.33, 1,336.58,209.64, 1,333.64,210.85, 1,330.53,211.96, 1,327.24,212.98, 1,325.15,213.55, 2,273.15,219.01,250.85,219.01,198.85,213.55,
    1,197.45,213.17, 1,193.47,211.96, 1,189.76,210.61, 1,186.29,209.13, 1,182.54,207.21, 1,179.55,205.41, 1,176.32,203.12, 1,174.6,201.72, 1,173.36,200.62, 1,171.02,198.31,
    1,169.57,196.67, 1,168.53,195.39, 1,166.6,192.71, 1,165.4,190.81, 1,164.56,189.33, 1,163.01,186.22, 1,161.62,182.87, 1,160.41,179.27, 1,159.37,175.38, 1,158.5,171.12,
    1,157.91,167.22, 1,157.43,162.92, 1,157.07,158.06, 1,156.82,152.28, 1,156.68,142.45, 1,156.68,126.55, 1,156.76,119.45, 1,156.96,113.12, 1,157.2,108.91, 1,157.61,104.3,
    1,158.02,100.97, 1,158.64,97.15, 1,159.37,93.62, 1,160.23,90.35, 1,161.2,87.3, 1,162.29,84.42, 1,163.5,81.72, 1,165.12,78.68, 1,166.91,75.83, 1,168.88,73.18,
    1,171.02,70.69, 1,173.36,68.38, 1,175.88,66.23, 1,178.6,64.23, 1,181.52,62.38, 1,184.65,60.67, 1,188,59.11, 1,190.97,57.92, 1,194.77,56.62, 1,198.85,55.45,
    2,250.85,49.99,273.15,49.99,325.15,55.45, 1,325.86,55.64, 1,330.53,57.04, 1,334.83,58.62, 1,337.14,59.62, 1,339.35,60.67, 1,342.98,62.67, 1,344.93,63.91, 1,346.78,65.21, 1,348.55,66.57,
    1,350.23,68.01, 1,351.83,69.52, 1,353.35,71.1, 1,354.78,72.75, 1,356.13,74.48, 1,357.4,76.29, 1,358.6,78.19, 1,359.71,80.17, 1,360.75,82.25, 1,361.71,84.42,
    1,362.38,86.13, 1,363.2,88.49, 1,363.77,90.35, 1,364.46,92.95, 1,364.93,95, 1,365.5,97.88, 1,365.87,100.18, 1,366.48,105.18, 1,366.93,110.94, 1,367.18,116.72,
    3,
};

static UIBezierPath *PlusPathFromOps(const CGFloat *ops, size_t count) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    size_t i = 0;
    while (i < count) {
        int op = (int)ops[i++];
        if (op == 0) {
            [p moveToPoint:CGPointMake(ops[i], ops[i + 1])]; i += 2;
        } else if (op == 1) {
            [p addLineToPoint:CGPointMake(ops[i], ops[i + 1])]; i += 2;
        } else if (op == 2) {
            [p addCurveToPoint:CGPointMake(ops[i + 4], ops[i + 5])
                 controlPoint1:CGPointMake(ops[i], ops[i + 1])
                 controlPoint2:CGPointMake(ops[i + 2], ops[i + 3])]; i += 6;
        } else {
            [p closePath];
        }
    }
    return p;
}

static UIBezierPath *Plus3LeftPath(void)   { return PlusPathFromOps(kPlus3LeftOps,   sizeof(kPlus3LeftOps)   / sizeof(CGFloat)); }
static UIBezierPath *Plus3RightPath(void)  { return PlusPathFromOps(kPlus3RightOps,  sizeof(kPlus3RightOps)  / sizeof(CGFloat)); }
static UIBezierPath *Plus3CenterPath(void) { return PlusPathFromOps(kPlus3CenterOps, sizeof(kPlus3CenterOps) / sizeof(CGFloat)); }

// после swizzle этот метод вызывает оригинальный setFillColor:, без подмены цвета
@interface CAShapeLayer (CustomAccent)
- (void)cc_setFillColor:(CGColorRef)color;
- (void)cc_setStrokeColor:(CGColorRef)color;
@end

@interface CustomTikTokPlusOverlay : UIView
@property (nonatomic, strong) CALayer *artLayer;
@property (nonatomic, strong) CAShapeLayer *leftLayer;
@property (nonatomic, strong) CAShapeLayer *rightLayer;
@property (nonatomic, strong) CAShapeLayer *centerLayer;
@property (nonatomic, strong) CAGradientLayer *iconLayer;
@property (nonatomic, assign) NSInteger design; // 1, 2 или 3
- (void)applyCurrentStyling;
@end

@implementation CustomTikTokPlusOverlay

// Слой-заливка, обрезанный по контуру. Всё в координатах SVG.
- (void)setupLayer:(CALayer *)layer path:(UIBezierPath *)path clip:(CGRect)clip {
    CGRect box = self.artLayer.bounds;
    layer.frame = CGRectIsNull(clip) ? box : CGRectIntersection(box, clip);
    layer.bounds = (CGRect){layer.frame.origin, layer.frame.size};
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.path = path.CGPath;
    layer.mask = mask;
    [self.artLayer addSublayer:layer];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.layer.name = kModLayerName;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(settingsChanged) name:kPlusChangedNotification object:nil];
        self.artLayer = [CALayer layer];
        self.artLayer.anchorPoint = CGPointZero;
        [self.layer addSublayer:self.artLayer];
        [self buildArt];
    }
    return self;
}

- (void)buildArt {
    self.design = PlusDesign();
    [self.artLayer.sublayers.copy makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
    if (self.design == 3) {
        self.artLayer.bounds = CGRectMake(135, 51, 254, 167);
    } else if (self.design == 2) {
        self.artLayer.bounds = CGRectMake(70, 63, 773, 497);
    } else {
        self.artLayer.bounds = CGRectMake(52, 25.495, 129, 84.019);
    }

    self.leftLayer = [CAShapeLayer layer];
    self.rightLayer = [CAShapeLayer layer];
    self.centerLayer = [CAShapeLayer layer];
    self.iconLayer = [CAGradientLayer layer];

    UIBezierPath *plus;
    CGRect plusBox;
    if (self.design == 3) {
        self.leftLayer.path = Plus3LeftPath().CGPath;
        self.rightLayer.path = Plus3RightPath().CGPath;
        self.centerLayer.path = Plus3CenterPath().CGPath;
        // плюсик из SVG: две «таблетки» толщиной 13 с полным скруглением
        plus = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(221, 127.5, 81, 13) cornerRadius:6.5];
        [plus appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(255, 94, 13, 80) cornerRadius:6.5]];
        plusBox = CGRectMake(221, 94, 81, 80);
    } else if (self.design == 2) {
        self.leftLayer.path = Plus2LeftPath().CGPath;
        self.rightLayer.path = Plus2RightPath().CGPath;
        self.centerLayer.path = Plus2Path(142, 770, 63, 340, 570).CGPath;
        plus = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(329.5, 294, 252, 40) cornerRadius:20];
        [plus appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(435.5, 188, 40, 252) cornerRadius:20]];
        plusBox = CGRectMake(329.5, 188, 252, 252);
    } else {
        self.leftLayer.path = PlusLeftPath().CGPath;
        self.rightLayer.path = PlusRightPath().CGPath;
        self.centerLayer.path = PlusCenterPath().CGPath;
        plus = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(96.25, 64.519, 38.996, 7.471) cornerRadius:1.453];
        [plus appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(111.997, 48.76, 7.498, 38.997) cornerRadius:1.474]];
        plusBox = CGRectMake(96.25, 48.76, 38.996, 38.997);
    }
    // shape-слои не обрезаются по рамке, поэтому края остаются гладкими
    [self.artLayer addSublayer:self.leftLayer];
    [self.artLayer addSublayer:self.rightLayer];
    [self.artLayer addSublayer:self.centerLayer];
    // рамка плюсика с запасом, чтобы его края тоже не срезались
    [self setupLayer:self.iconLayer path:plus clip:CGRectInset(plusBox, -2, -2)];
}

- (void)settingsChanged {
    // в таббаре переустанавливаем кнопку целиком, в меню просто перекрашиваем
    if (self.superview && IsTikTokPlusButton(self.superview)) {
        SetupCustomPlusOnButton(self.superview);
    } else {
        [self applyCurrentStyling];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 0 || h <= 0) return;

    CGSize art = self.artLayer.bounds.size;
    CGFloat maxWidth = (self.design >= 2) ? 47.0 : 43.0;
    CGFloat scale = MIN(maxWidth / art.width, MAX(h, 31.0) / art.height);
    self.artLayer.transform = CATransform3DMakeScale(scale, scale, 1.0);
    self.artLayer.position = CGPointMake((w - art.width * scale) / 2.0, (h - art.height * scale) / 2.0);

    [self applyCurrentStyling];
}

- (void)applyCurrentStyling {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL enabled = ([ud objectForKey:kPlusCustomEnabledKey] == nil) ? YES : [ud boolForKey:kPlusCustomEnabledKey];
    self.hidden = !enabled;
    if (!enabled) return;

    if (self.design != PlusDesign()) {
        [self buildArt];
        [self setNeedsLayout];
    }
    UIColor *centerColor = ColorFromHex(GetSavedHex(PlusKey(kPlusCenterColorKey), @"#FFFFFF")) ?: [UIColor whiteColor];
    UIColor *leftColor   = ColorFromHex(GetSavedHex(PlusKey(kPlusLeftColorKey), @"#20D5EC")) ?: ColorFromHex(@"#20D5EC");
    UIColor *rightColor  = ColorFromHex(GetSavedHex(PlusKey(kPlusRightColorKey), @"#FA2D6C")) ?: ColorFromHex(@"#FA2D6C");
    UIColor *iconColor   = ColorFromHex(GetSavedHex(PlusKey(kPlusIconColorKey), @"#161823")) ?: [UIColor blackColor];

    [self.leftLayer cc_setFillColor:leftColor.CGColor];
    [self.rightLayer cc_setFillColor:rightColor.CGColor];
    [self.centerLayer cc_setFillColor:centerColor.CGColor];

    // Тонкая обводка центра его же цветом: перекрывает полупиксельный зазор на стыке со скобками,
    // через который просвечивает чёрный фон. Плюсик на отдельном слое и не меняется.
    CGFloat artScale = self.artLayer.transform.m11;
    if (artScale <= 0.0) artScale = 0.2;
    self.centerLayer.lineWidth = (self.design >= 2) ? (0.4 / artScale) : 0.0; // около 0,4 pt на экране; у оригинала без обводки
    self.centerLayer.lineJoin = kCALineJoinRound;
    [self.centerLayer cc_setStrokeColor:centerColor.CGColor];

    // градиент только на самом плюсике
    if (![ud boolForKey:PlusKey(kPlusGradEnabledKey)]) {
        self.iconLayer.colors = nil;
        self.iconLayer.backgroundColor = iconColor.CGColor;
        return;
    }

    UIColor *c1 = ColorFromHex(GetSavedHex(PlusKey(kPlusGradColor1Key), @"#8BE9FF")) ?: [UIColor cyanColor];
    UIColor *c2 = ColorFromHex(GetSavedHex(PlusKey(kPlusGradColor2Key), @"#FFFFFF")) ?: [UIColor systemPinkColor];
    UIColor *c3 = ColorFromHex(GetSavedHex(PlusKey(kPlusGradColor3Key), @"#FFA3C4")) ?: [UIColor systemPinkColor];
    NSInteger angle = [ud integerForKey:PlusKey(kPlusGradAngleKey)];
    CGFloat blur = ([ud objectForKey:PlusKey(kPlusGradBlurKey)] == nil) ? 0.5 : [ud floatForKey:PlusKey(kPlusGradBlurKey)];
    CGFloat halfSpread = 0.06 + (blur * 0.44);

    self.iconLayer.backgroundColor = c1.CGColor;
    if ([ud boolForKey:PlusKey(kPlusGradThirdOffKey)]) {
        // третий цвет выключен: плавный переход только между цветом 1 и цветом 2
        self.iconLayer.colors = @[(__bridge id)c1.CGColor, (__bridge id)c2.CGColor];
        self.iconLayer.locations = @[@(0.5 - halfSpread), @(0.5 + halfSpread)];
    } else {
        self.iconLayer.colors = @[(__bridge id)c1.CGColor, (__bridge id)c2.CGColor, (__bridge id)c3.CGColor];
        self.iconLayer.locations = @[@(0.5 - halfSpread), @0.5, @(0.5 + halfSpread)];
    }
    self.iconLayer.startPoint = (angle == 0) ? CGPointMake(0.0, 0.5) : (angle == 1) ? CGPointMake(0.5, 0.0) : CGPointMake(0.0, 0.0);
    self.iconLayer.endPoint   = (angle == 0) ? CGPointMake(1.0, 0.5) : (angle == 1) ? CGPointMake(0.5, 1.0) : CGPointMake(1.0, 1.0);
}

@end

static BOOL IsTikTokPlusButton(UIView *view) {
    if (!view || IsInsideCustomSheet(view)) return NO;
    NSString *clsName = NSStringFromClass([view class]);
    if ([clsName containsString:@"TabBarPlusButton"] ||
        [clsName containsString:@"FeedTabBarPlus"] ||
        [clsName isEqualToString:@"AWETabBarPlusButton"]) {
        return YES;
    }
    return NO;
}

static void SetupCustomPlusOnButton(UIView *btnView) {
    if (!btnView) return;
    // если кнопка вложена в другую такую же, рисуем только на внешней, иначе они прячут друг друга
    for (UIView *parent = btnView.superview; parent; parent = parent.superview) {
        if (IsTikTokPlusButton(parent)) return;
    }

    CustomTikTokPlusOverlay *overlay = nil;
    for (UIView *sub in btnView.subviews) {
        if ([sub isKindOfClass:[CustomTikTokPlusOverlay class]]) overlay = (CustomTikTokPlusOverlay *)sub;
    }
    BOOL enabled = ([[NSUserDefaults standardUserDefaults] objectForKey:kPlusCustomEnabledKey] == nil)
        ? YES
        : [[NSUserDefaults standardUserDefaults] boolForKey:kPlusCustomEnabledKey];

    if ([btnView isKindOfClass:[UIButton class]]) {
        ((UIButton *)btnView).imageView.alpha = enabled ? 0.0 : 1.0;
    }
    if (!overlay) {
        overlay = [[CustomTikTokPlusOverlay alloc] initWithFrame:btnView.bounds];
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [btnView addSubview:overlay];
    }
    for (UIView *sub in btnView.subviews) {
        if (sub != overlay) sub.alpha = enabled ? 0.0 : 1.0;
    }
    if (btnView.subviews.lastObject != overlay) [btnView bringSubviewToFront:overlay];
    overlay.alpha = 1.0;
    overlay.frame = btnView.bounds;
    [overlay applyCurrentStyling];

    if ([btnView isKindOfClass:[UIControl class]] && !objc_getAssociatedObject(btnView, "PlusAnimAttached")) {
        UIControl *ctrl = (UIControl *)btnView;
        [ctrl addTarget:ctrl action:@selector(cc_plusTouchDown) forControlEvents:UIControlEventTouchDown];
        [ctrl addTarget:ctrl action:@selector(cc_plusTouchUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        objc_setAssociatedObject(btnView, "PlusAnimAttached", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - Обновление всей иерархии окон

static void RefreshLayerHierarchy(CALayer *layer) {
    if (!layer || [layer.name isEqualToString:kModLayerName]) return;
    // слой заглушки-аватарки не трогаем
    id owner = layer.delegate;
    if ([owner isKindOfClass:[UIView class]] && IsInitialAvatarView((UIView *)owner)) return;
    if (IsTikTokBrandCGColor(layer.backgroundColor)) {
        CGFloat a = CGColorGetAlpha(layer.backgroundColor);
        layer.backgroundColor = [GetCustomAccentColor() colorWithAlphaComponent:a].CGColor;
    }
    if (IsTikTokBrandCGColor(layer.borderColor)) {
        CGFloat a = CGColorGetAlpha(layer.borderColor);
        layer.borderColor = [GetCustomAccentColor() colorWithAlphaComponent:a].CGColor;
    }
    if ([layer isKindOfClass:[CAShapeLayer class]]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        if (IsTikTokBrandCGColor(shape.fillColor)) {
            CGFloat a = CGColorGetAlpha(shape.fillColor);
            shape.fillColor = [GetCustomAccentColor() colorWithAlphaComponent:a].CGColor;
        }
        if (IsTikTokBrandCGColor(shape.strokeColor)) {
            CGFloat a = CGColorGetAlpha(shape.strokeColor);
            shape.strokeColor = [GetCustomAccentColor() colorWithAlphaComponent:a].CGColor;
        }
    }
    NSArray *sublayers = [layer.sublayers copy];
    for (CALayer *sublayer in sublayers) {
        RefreshLayerHierarchy(sublayer);
    }
}

static void RefreshViewHierarchy(UIView *view) {
    if (!view || IsInsideCustomSheet(view) || IsStreakCountView(view)) return;

    if (IsTikTokPlusButton(view)) {
        SetupCustomPlusOnButton(view);
        return;
    }

    CCFixAvatarPlaceholder(view);
    if (IsInitialAvatarView(view)) return; // заглушка-аватарка с буквой: ничего не перекрашиваем

    if (IsTikTokBrandPink(view.backgroundColor)) {
        CCRecolorBackground(view);
    }
    if (IsTikTokBrandPink(view.tintColor)) {
        CGFloat a = CGColorGetAlpha(view.tintColor.CGColor);
        view.tintColor = [GetCustomAccentColor() colorWithAlphaComponent:a];
    }
    if (gAccent2Active) {
        UIColor *secBg = CCSecondaryReplacement(view.backgroundColor);
        if (secBg) [view cc_setBackgroundColor:secBg];
        UIColor *secTint = CCSecondaryReplacement(view.tintColor);
        if (secTint) view.tintColor = secTint;
    }
    if ([view isKindOfClass:[UIImageView class]] && IsLikelyLikeHeartView(view)) {
        UIImageView *iv = (UIImageView *)view;
        if (iv.image) {
            UIImage *recolored = RecolorLikeHeartOnly(iv.image);
            if (recolored != iv.image) {
                iv.image = recolored;
            }
        }
    }
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *lbl = (UILabel *)view;
        if (IsTikTokBrandPink(lbl.textColor)) {
            lbl.textColor = GetCustomAccentColor();
        }
    }
    if ([view isKindOfClass:[UIButton class]]) {
        UIButton *btn = (UIButton *)view;
        UIControlState states[] = {UIControlStateNormal, UIControlStateHighlighted, UIControlStateSelected, UIControlStateDisabled};
        for (int i = 0; i < 4; i++) {
            UIColor *titleColor = [btn titleColorForState:states[i]];
            if (IsTikTokBrandPink(titleColor)) {
                [btn setTitleColor:GetCustomAccentColor() forState:states[i]];
            }
            if (IsLikelyLikeHeartView(btn)) {
                UIImage *btnImg = [btn imageForState:states[i]];
                if (btnImg) {
                    UIImage *recoloredBtnImg = RecolorLikeHeartOnly(btnImg);
                    if (recoloredBtnImg != btnImg) {
                        [btn setImage:recoloredBtnImg forState:states[i]];
                    }
                }
            }
        }
    }
    if ([view isKindOfClass:[UIProgressView class]]) {
        UIProgressView *pv = (UIProgressView *)view;
        if (IsTikTokBrandPink(pv.progressTintColor)) {
            pv.progressTintColor = GetCustomAccentColor();
        }
    }
    if ([view isKindOfClass:[UISwitch class]]) {
        UISwitch *sw = (UISwitch *)view;
        if (IsTikTokBrandPink(sw.onTintColor)) {
            sw.onTintColor = GetCustomAccentColor();
        }
    }
    RefreshLayerHierarchy(view.layer);
    NSArray *subviews = [view.subviews copy];
    for (UIView *subview in subviews) {
        RefreshViewHierarchy(subview);
    }
}

#pragma mark - Единое меню настроек в стиле TikTokModCloud (вертикальный список + живой предпросмотр)

typedef NS_ENUM(NSInteger, ColorTargetType) {
    ColorTargetAccent = 0,
    ColorTargetPlusCenter,
    ColorTargetPlusBrackets,
    ColorTargetPlusIcon,
    ColorTargetGrad1,
    ColorTargetGrad2,
    ColorTargetPlusRight,
    ColorTargetGrad3,
    ColorTargetAccent2,
    ColorTargetRing1,
    ColorTargetRing2
};

// ---------- Пресеты кнопки «+» ----------
static NSString *const kPlusPresetsKey = @"CustomPlusPresets";

static NSArray<NSString *> *CCPlusPresetKeys(void) {
    return @[kPlusCenterColorKey, kPlusLeftColorKey, kPlusRightColorKey, kPlusIconColorKey,
             kPlusGradEnabledKey, kPlusGradAngleKey, kPlusGradBlurKey,
             kPlusGradColor1Key, kPlusGradColor2Key, kPlusGradColor3Key, kPlusGradThirdOffKey];
}

static NSArray<NSDictionary *> *CCLoadPlusPresets(void) {
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:kPlusPresetsKey];
    return a ?: @[];
}

// Снимок настроек текущего дизайна кнопки
static NSDictionary *CCCapturePlusPreset(NSString *name) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *vals = [NSMutableDictionary dictionary];
    for (NSString *key in CCPlusPresetKeys()) {
        id v = [ud objectForKey:PlusKey(key)];
        if (v) vals[key] = v;
    }
    return @{@"name": name, @"design": @(PlusDesign()), @"values": vals};
}

static void CCSavePlusPreset(NSDictionary *preset) {
    NSMutableArray *list = [CCLoadPlusPresets() mutableCopy];
    for (NSUInteger i = 0; i < list.count; i++) {
        if ([list[i][@"name"] isEqualToString:preset[@"name"]]) { [list removeObjectAtIndex:i]; break; } // то же имя заменяет
    }
    [list addObject:preset];
    while (list.count > 20) [list removeObjectAtIndex:0];
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:kPlusPresetsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

static void CCDeletePlusPreset(NSUInteger idx) {
    NSMutableArray *list = [CCLoadPlusPresets() mutableCopy];
    if (idx >= list.count) return;
    [list removeObjectAtIndex:idx];
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:kPlusPresetsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

static void CCApplyPlusPreset(NSDictionary *preset) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSInteger design = [preset[@"design"] integerValue];
    (void)design;
    [ud setBool:NO forKey:kPlusStyle2Key];
    [ud setBool:NO forKey:kPlusStyle3Key];
    NSDictionary *vals = preset[@"values"];
    for (NSString *key in CCPlusPresetKeys()) {
        id v = vals[key];
        if (v) [ud setObject:v forKey:PlusKey(key)]; else [ud removeObjectForKey:PlusKey(key)];
    }
    [ud synchronize];
}

// «Оригинал»: первый дизайн со значениями по умолчанию
static void CCApplyOriginalPlusPreset(void) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:NO forKey:kPlusStyle2Key];
    [ud setBool:NO forKey:kPlusStyle3Key];
    for (NSString *key in CCPlusPresetKeys()) [ud removeObjectForKey:key];
    [ud synchronize];
}

static BOOL CCPlusOriginalSelected(void) {
    if (PlusDesign() != 1) return NO;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    for (NSString *key in CCPlusPresetKeys()) if ([ud objectForKey:key]) return NO;
    return YES;
}

static BOOL CCPlusPresetMatchesCurrent(NSDictionary *preset) {
    if ([preset[@"design"] integerValue] != PlusDesign()) return NO;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *vals = preset[@"values"];
    for (NSString *key in CCPlusPresetKeys()) {
        id a = vals[key], b = [ud objectForKey:PlusKey(key)];
        if (a != b && ![a isEqual:b]) return NO;
    }
    return YES;
}

@interface AccentColorSheetViewController : UIViewController <UIColorPickerViewControllerDelegate>
@property (nonatomic, strong) UIScrollView *mainScroll;
@property (nonatomic, assign) ColorTargetType activeColorTarget;

@property (nonatomic, strong) CustomTikTokPlusOverlay *livePlusPreview;
@property (nonatomic, strong) UISwitch *plusEnableSwitch;
@property (nonatomic, strong) UISwitch *gradEnableSwitch;
@property (nonatomic, strong) UISwitch *style2Switch;
@property (nonatomic, strong) UISwitch *style3Switch;
@property (nonatomic, strong) UISwitch *thirdOffSwitch;
@property (nonatomic, strong) UISegmentedControl *angleSegment;
@property (nonatomic, strong) UISlider *blurSlider;
@property (nonatomic, strong) UILabel *blurValueLabel;

@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UILabel *> *rowHexLabels;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UIView *> *rowColorDots;
@property (nonatomic, strong) NSMutableArray<UIButton *> *presetButtons;
@property (nonatomic, strong) UIScrollView *accentRow;
@property (nonatomic, strong) UIScrollView *plusPresetRow;
@property (nonatomic, strong) NSArray<NSArray<UIView *> *> *tabViews; // вью каждой вкладки
@property (nonatomic, strong) NSArray<NSNumber *> *tabStartY;
@property (nonatomic, strong) NSArray<NSNumber *> *tabEndY;
@property (nonatomic, assign) BOOL addingAccentPreset;
@property (nonatomic, strong) UILabel *previewSubscribe;
@property (nonatomic, strong) UIImageView *previewHeart;
@property (nonatomic, copy) void (^onSettingsChanged)(void);
@end

@implementation AccentColorSheetViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.tag = 778899;
    self.view.layer.name = kModLayerName;
    self.view.backgroundColor = [UIColor colorWithWhite:0.11 alpha:1.0];
    self.rowHexLabels = [NSMutableDictionary dictionary];
    self.rowColorDots = [NSMutableDictionary dictionary];

    CGFloat width = self.view.bounds.size.width;
    if (width <= 0) width = [UIScreen mainScreen].bounds.size.width;
    CGFloat pad = 16.0;

    UIView *grabber = [[UIView alloc] initWithFrame:CGRectMake((width - 36) / 2.0, 10, 36, 4)];
    grabber.backgroundColor = [UIColor colorWithWhite:0.30 alpha:1.0];
    grabber.layer.cornerRadius = 2.0;
    [self.view addSubview:grabber];

    // закреплённая шапка: название, «Готово» и вкладки
    CGFloat headerCardW = width - pad * 2;
    UILabel *modName = [[UILabel alloc] initWithFrame:CGRectMake(pad, 22, headerCardW - 80, 36)];
    modName.text = @"SuperBitterMod";
    modName.textColor = [UIColor whiteColor];
    modName.font = [UIFont systemFontOfSize:30 weight:UIFontWeightHeavy];
    modName.adjustsFontSizeToFitWidth = YES;
    [self.view addSubview:modName];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(width - pad - 70, 26, 70, 30);
    [closeBtn setTitle:@"Готово" forState:UIControlStateNormal];
    [closeBtn setTitleColor:ColorFromHex(@"#00B0FF") forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [closeBtn addTarget:self action:@selector(dismissSelf) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:closeBtn];

    UISegmentedControl *tabs = [[UISegmentedControl alloc] initWithItems:@[@"Акцент", @"Кнопка +", @"Цвета", @"Ещё"]];
    tabs.frame = CGRectMake(pad, 66, headerCardW, 34);
    tabs.selectedSegmentIndex = 0;
    tabs.selectedSegmentTintColor = ColorFromHex(@"#00B0FF");
    [tabs setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor],
                                   NSFontAttributeName: [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]} forState:UIControlStateNormal];
    // убираем тонкие вертикальные разделители между вкладками
    UIImage *noDivider = [UIImage new];
    UIControlState dividerStates[] = {UIControlStateNormal, UIControlStateSelected, UIControlStateHighlighted};
    for (int a = 0; a < 3; a++) {
        for (int b = 0; b < 3; b++) {
            [tabs setDividerImage:noDivider forLeftSegmentState:dividerStates[a] rightSegmentState:dividerStates[b] barMetrics:UIBarMetricsDefault];
        }
    }
    [tabs addTarget:self action:@selector(tabChanged:) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:tabs];

    CGFloat scrollTop = 110.0;
    self.mainScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, scrollTop, width, self.view.bounds.size.height - scrollTop)];
    self.mainScroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.mainScroll.showsVerticalScrollIndicator = YES;
    [self.view addSubview:self.mainScroll];

    CGFloat y = 10.0;
    CGFloat cardW = width - pad * 2;

    NSArray *tabSnap0 = [self.mainScroll.subviews copy];
    CGFloat tabStart0 = y;

    UILabel *header = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW - 100, 32)];
    header.text = @"Акцентный цвет";
    header.textColor = [UIColor whiteColor];
    header.font = [UIFont boldSystemFontOfSize:22];
    header.adjustsFontSizeToFitWidth = YES;
    [self.mainScroll addSubview:header];

    y += 42.0;

    self.presetButtons = [NSMutableArray array];
    // HEX акцентного цвета стоит справа в строке заголовка
    [self addHexButtonWithFrame:CGRectMake(width - pad - 84, y - 40, 84, 28) target:ColorTargetAccent];
    self.accentRow = [[UIScrollView alloc] initWithFrame:CGRectMake(0, y, width, 64)];
    self.accentRow.showsHorizontalScrollIndicator = NO;
    [self.mainScroll addSubview:self.accentRow];
    [self reloadAccentRow];
    y += 76.0;

    UILabel *desc = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW, 42)];
    desc.text = @"Заменяет розовый акцент TikTok в лайках, кнопках и вкладках. Обычные иконки и огоньки остаются без изменений.";
    desc.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    desc.font = [UIFont systemFontOfSize:13.5];
    desc.numberOfLines = 0;
    [self.mainScroll addSubview:desc];
    y += 48.0;

    UIView *accPreview = [self createCardAtY:y width:cardW height:86];
    [self.mainScroll addSubview:accPreview];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, 200, 18)];
    hint.text = @"Предпросмотр в интерфейсе";
    hint.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    hint.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    [accPreview addSubview:hint];

    self.previewSubscribe = [[UILabel alloc] initWithFrame:CGRectMake(16, 36, 134, 36)];
    self.previewSubscribe.text = @"Подписаться";
    self.previewSubscribe.textColor = [UIColor whiteColor];
    self.previewSubscribe.font = [UIFont boldSystemFontOfSize:14];
    self.previewSubscribe.textAlignment = NSTextAlignmentCenter;
    self.previewSubscribe.layer.cornerRadius = 8.0;
    self.previewSubscribe.clipsToBounds = YES;
    [accPreview addSubview:self.previewSubscribe];

    self.previewHeart = [[UIImageView alloc] initWithFrame:CGRectMake(cardW - 54, 34, 38, 38)];
    self.previewHeart.contentMode = UIViewContentModeScaleAspectFit;
    self.previewHeart.image = [UIImage systemImageNamed:@"heart.fill"];
    [accPreview addSubview:self.previewHeart];
    y += 100.0;

    NSArray *tabViews0 = [self viewsAddedSince:tabSnap0];
    CGFloat tabEnd0 = y;
    NSArray *tabSnap2 = [self.mainScroll.subviews copy];
    CGFloat tabStart2 = y;

    // --- ДОПОЛНИТЕЛЬНЫЕ ЦВЕТА ---
    UILabel *extraTitle = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW, 28)];
    extraTitle.text = @"Цвета";
    extraTitle.textColor = [UIColor whiteColor];
    extraTitle.font = [UIFont boldSystemFontOfSize:26];
    [self.mainScroll addSubview:extraTitle];
    y += 38.0;

    [self addSwitchRowToCard:self.mainScroll atY:y title:@"Перекрасить второй акцент" isOn:gAccent2Active action:@selector(toggleAccent2:)];
    y += 46.0;
    y = [self addColorRowAtY:y title:@"Второй акцентный цвет" target:ColorTargetAccent2];

    UILabel *acc2Desc = [[UILabel alloc] initWithFrame:CGRectMake(pad, y - 6, cardW, 40)];
    acc2Desc.text = @"Бирюзовый цвет TikTok (#25F4EE) встречается редко. На уже открытых экранах может понадобиться перезайти.";
    acc2Desc.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    acc2Desc.font = [UIFont systemFontOfSize:13.5];
    acc2Desc.numberOfLines = 0;
    [self.mainScroll addSubview:acc2Desc];
    y += 44.0;

    [self addSwitchRowToCard:self.mainScroll atY:y title:@"Свои цвета колец историй" isOn:gStoryRingEnabled action:@selector(toggleStoryRing:)];
    y += 46.0;
    y = [self addColorRowAtY:y title:@"Кольцо истории: цвет 1" target:ColorTargetRing1];
    y = [self addColorRowAtY:y title:@"Кольцо истории: цвет 2" target:ColorTargetRing2];

    UILabel *ringDesc = [[UILabel alloc] initWithFrame:CGRectMake(pad, y - 6, cardW, 40)];
    ringDesc.text = @"Градиентное кольцо вокруг аватарки с историей. Если кольцо не поменялось, пришлите дамп инспектора.";
    ringDesc.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    ringDesc.font = [UIFont systemFontOfSize:13.5];
    ringDesc.numberOfLines = 0;
    [self.mainScroll addSubview:ringDesc];
    y += 52.0;

    NSArray *tabViews2 = [self viewsAddedSince:tabSnap2];
    CGFloat tabEnd2 = y;
    NSArray *tabSnap3 = [self.mainScroll.subviews copy];
    CGFloat tabStart3 = y;

    // --- ТЕМА ---
    UILabel *themeTitle = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW, 28)];
    themeTitle.text = @"Отладка";
    themeTitle.textColor = [UIColor whiteColor];
    themeTitle.font = [UIFont boldSystemFontOfSize:26];
    [self.mainScroll addSubview:themeTitle];
    y += 38.0;

    [self addSwitchRowToCard:self.mainScroll atY:y title:@"Инспектор (отладка)" isOn:gInspectorEnabled action:@selector(toggleInspector:)];
    y += 46.0;

    UILabel *inspDesc = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW, 56)];
    inspDesc.text = @"Удерживайте три пальца 0,7 с на проблемном месте: список вью и слоёв под пальцем скопируется в буфер. Вставьте его в чат, и я точно увижу, что там.";
    inspDesc.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    inspDesc.font = [UIFont systemFontOfSize:13.5];
    inspDesc.numberOfLines = 0;
    [self.mainScroll addSubview:inspDesc];
    y += 66.0;

    [self addActionButtonWithTitle:@"Скопировать список вью: лайки, комментарии, аватарки" atY:y action:@selector(copyViewScan:)];
    y += 58.0;
    [self addActionButtonWithTitle:@"Скопировать градиенты и кольца на экране" atY:y action:@selector(copyLayerScan:)];
    y += 58.0;
    UILabel *scanDesc = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW, 56)];
    scanDesc.text = @"Откройте нужный экран (комментарии или профиль с кольцом истории), вызовите настройки мода и нажмите кнопку. Затем вставьте текст в чат.";
    scanDesc.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    scanDesc.font = [UIFont systemFontOfSize:13.5];
    scanDesc.numberOfLines = 0;
    [self.mainScroll addSubview:scanDesc];
    y += 66.0;

    NSArray *tabViews3 = [self viewsAddedSince:tabSnap3];
    CGFloat tabEnd3 = y;
    NSArray *tabSnap1 = [self.mainScroll.subviews copy];
    CGFloat tabStart1 = y;

    // --- КНОПКА ПЛЮС, в том же стиле ---
    UILabel *plusTitle = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW, 28)];
    plusTitle.text = @"Кнопка Плюс";
    plusTitle.textColor = [UIColor whiteColor];
    plusTitle.font = [UIFont boldSystemFontOfSize:26];
    [self.mainScroll addSubview:plusTitle];
    y += 38.0;

    BOOL plusOn = ([[NSUserDefaults standardUserDefaults] objectForKey:kPlusCustomEnabledKey] == nil) ? YES : [[NSUserDefaults standardUserDefaults] boolForKey:kPlusCustomEnabledKey];
    self.plusEnableSwitch = [self addSwitchRowToCard:self.mainScroll atY:y title:@"Кастомная кнопка" isOn:plusOn action:@selector(togglePlusEnabled:)];
    y += 46.0;
    y += 10.0;

    UILabel *presetsLbl = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW, 22)];
    presetsLbl.text = @"Пресеты кнопки";
    presetsLbl.textColor = [UIColor whiteColor];
    presetsLbl.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    [self.mainScroll addSubview:presetsLbl];
    y += 30.0;
    self.plusPresetRow = [[UIScrollView alloc] initWithFrame:CGRectMake(0, y, width, 44)];
    self.plusPresetRow.showsHorizontalScrollIndicator = NO;
    [self.mainScroll addSubview:self.plusPresetRow];
    y += 50.0;
    UILabel *presetsHint = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW, 18)];
    presetsHint.text = @"Нажмите на пресет, чтобы применить. Долгое нажатие удаляет свой пресет.";
    presetsHint.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    presetsHint.font = [UIFont systemFontOfSize:12.5];
    [self.mainScroll addSubview:presetsHint];
    y += 38.0;

    UIView *previewCard = [self createCardAtY:y width:cardW height:86];
    [self.mainScroll addSubview:previewCard];
    UILabel *prevHint = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, 220, 18)];
    prevHint.text = @"Предпросмотр кнопки";
    prevHint.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    prevHint.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    [previewCard addSubview:prevHint];

    UIButton *tap = [UIButton buttonWithType:UIButtonTypeCustom];
    tap.frame = CGRectMake((cardW - 46) / 2.0, 40, 46, 30);
    [tap addTarget:self action:@selector(animatePreviewPressDown:) forControlEvents:UIControlEventTouchDown];
    [tap addTarget:self action:@selector(animatePreviewPressUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [previewCard addSubview:tap];
    self.livePlusPreview = [[CustomTikTokPlusOverlay alloc] initWithFrame:tap.bounds];
    [tap addSubview:self.livePlusPreview];
    y += 102.0;

    y = [self addColorRowAtY:y title:@"Центр кнопки" target:ColorTargetPlusCenter];
    y = [self addColorRowAtY:y title:@"Левая скобка" target:ColorTargetPlusBrackets];
    y = [self addColorRowAtY:y title:@"Правая скобка" target:ColorTargetPlusRight];
    y = [self addColorRowAtY:y title:@"Цвет плюсика" target:ColorTargetPlusIcon];

    BOOL gradOn = [[NSUserDefaults standardUserDefaults] boolForKey:PlusKey(kPlusGradEnabledKey)];
    self.gradEnableSwitch = [self addSwitchRowToCard:self.mainScroll atY:y title:@"Градиент на плюсике" isOn:gradOn action:@selector(toggleGradEnabled:)];
    y += 50.0;

    BOOL thirdOff = [[NSUserDefaults standardUserDefaults] boolForKey:PlusKey(kPlusGradThirdOffKey)];
    self.thirdOffSwitch = [self addSwitchRowToCard:self.mainScroll atY:y title:@"Выключить 3-й цвет градиента" isOn:thirdOff action:@selector(toggleGradThirdOff:)];
    y += 50.0;

    y = [self addColorRowAtY:y title:@"Градиент: цвет 1" target:ColorTargetGrad1];
    y = [self addColorRowAtY:y title:@"Градиент: цвет 2" target:ColorTargetGrad2];
    y = [self addColorRowAtY:y title:@"Градиент: цвет 3" target:ColorTargetGrad3];
    y += 4.0;

    self.angleSegment = [[UISegmentedControl alloc] initWithItems:@[@"Горизонталь", @"Вертикаль", @"Диагональ"]];
    self.angleSegment.frame = CGRectMake(pad, y, cardW, 32);
    self.angleSegment.selectedSegmentIndex = [[NSUserDefaults standardUserDefaults] integerForKey:PlusKey(kPlusGradAngleKey)];
    self.angleSegment.selectedSegmentTintColor = ColorFromHex(@"#00B0FF");
    [self.angleSegment setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor]} forState:UIControlStateNormal];
    [self.angleSegment addTarget:self action:@selector(angleChanged:) forControlEvents:UIControlEventValueChanged];
    [self.mainScroll addSubview:self.angleSegment];
    y += 48.0;

    CGFloat savedBlur = ([[NSUserDefaults standardUserDefaults] objectForKey:PlusKey(kPlusGradBlurKey)] == nil) ? 0.5 : [[NSUserDefaults standardUserDefaults] floatForKey:PlusKey(kPlusGradBlurKey)];
    UILabel *blurTitle = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cardW - 70, 20)];
    blurTitle.text = @"Размытие стыка градиента";
    blurTitle.textColor = [UIColor whiteColor];
    blurTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [self.mainScroll addSubview:blurTitle];
    self.blurValueLabel = [[UILabel alloc] initWithFrame:CGRectMake(width - pad - 60, y, 60, 20)];
    self.blurValueLabel.text = [NSString stringWithFormat:@"%ld%%", lroundf(savedBlur * 100)];
    self.blurValueLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    self.blurValueLabel.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightMedium];
    self.blurValueLabel.textAlignment = NSTextAlignmentRight;
    [self.mainScroll addSubview:self.blurValueLabel];
    y += 26.0;

    self.blurSlider = [[UISlider alloc] initWithFrame:CGRectMake(pad, y, cardW, 30)];
    self.blurSlider.value = savedBlur;
    self.blurSlider.minimumTrackTintColor = ColorFromHex(@"#00B0FF");
    [self.blurSlider addTarget:self action:@selector(blurChanged:) forControlEvents:UIControlEventValueChanged];
    [self.mainScroll addSubview:self.blurSlider];
    y += 40.0;

    NSArray *tabViews1 = [self viewsAddedSince:tabSnap1];
    CGFloat tabEnd1 = y;
    // порядок вкладок: Акцент, Кнопка +, Цвета, Ещё
    self.tabViews = @[tabViews0, tabViews1, tabViews2, tabViews3];
    self.tabStartY = @[@(tabStart0), @(tabStart1), @(tabStart2), @(tabStart3)];
    self.tabEndY = @[@(tabEnd0), @(tabEnd1), @(tabEnd2), @(tabEnd3)];
    [self applyTab:0];
    [self refreshAllUIValues];
}

- (UIButton *)addActionButtonWithTitle:(NSString *)title atY:(CGFloat)y action:(SEL)action {
    CGFloat width = self.mainScroll.bounds.size.width;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(16, y, width - 32, 48);
    b.backgroundColor = [UIColor colorWithWhite:0.165 alpha:1.0];
    b.layer.cornerRadius = 12.0;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.mainScroll addSubview:b];
    return b;
}

- (void)flashCopied:(UIButton *)b {
    NSString *old = [b titleForState:UIControlStateNormal];
    [b setTitle:@"Скопировано ✓" forState:UIControlStateNormal];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [b setTitle:old forState:UIControlStateNormal];
    });
}

- (void)copyViewScan:(UIButton *)sender {
    [UIPasteboard generalPasteboard].string = CCBuildViewScan();
    [self flashCopied:sender];
}

- (void)copyLayerScan:(UIButton *)sender {
    [UIPasteboard generalPasteboard].string = CCBuildLayerScan();
    [self flashCopied:sender];
}

// Вью, добавленные в прокрутку после снимка
- (NSArray<UIView *> *)viewsAddedSince:(NSArray *)snapshot {
    NSMutableArray *added = [NSMutableArray array];
    for (UIView *v in self.mainScroll.subviews) {
        if (![snapshot containsObject:v]) [added addObject:v];
    }
    return added;
}

// Показывает вкладку: остальные прячем, выбранную сдвигаем к верху прокрутки
- (void)applyTab:(NSInteger)sel {
    if (sel < 0 || sel >= (NSInteger)self.tabViews.count) return;
    CGFloat baseY = 10.0;
    for (NSInteger t = 0; t < (NSInteger)self.tabViews.count; t++) {
        BOOL on = (t == sel);
        CGFloat dy = baseY - [self.tabStartY[t] doubleValue];
        for (UIView *v in self.tabViews[t]) {
            v.hidden = !on;
            v.transform = on ? CGAffineTransformMakeTranslation(0, dy) : CGAffineTransformIdentity;
        }
    }
    CGFloat h = [self.tabEndY[sel] doubleValue] - [self.tabStartY[sel] doubleValue];
    self.mainScroll.contentSize = CGSizeMake(self.mainScroll.bounds.size.width, baseY + h + 40.0);
    [self.mainScroll setContentOffset:CGPointZero animated:NO];
}

- (void)tabChanged:(UISegmentedControl *)sender {
    [self applyTab:sender.selectedSegmentIndex];
}

// Кнопка с HEX-кодом, по нажатию — ручной ввод
- (void)addHexButtonWithFrame:(CGRect)frame target:(ColorTargetType)target {
    UIButton *hexBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    hexBtn.frame = frame;
    hexBtn.tag = target;
    [hexBtn addTarget:self action:@selector(promptHexForTarget:) forControlEvents:UIControlEventTouchUpInside];
    [self.mainScroll addSubview:hexBtn];

    UILabel *hexLbl = [[UILabel alloc] initWithFrame:hexBtn.bounds];
    hexLbl.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    hexLbl.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightSemibold];
    hexLbl.textAlignment = NSTextAlignmentRight;
    [hexBtn addSubview:hexLbl];
    self.rowHexLabels[@(target)] = hexLbl;
}

// Строка: слева название, справа HEX и кружок, открывающий палитру
- (CGFloat)addColorRowAtY:(CGFloat)y title:(NSString *)title target:(ColorTargetType)target {
    CGFloat width = self.mainScroll.bounds.size.width;
    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y, width - 184, 52)];
    lbl.text = title;
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont boldSystemFontOfSize:16];
    lbl.adjustsFontSizeToFitWidth = YES;
    [self.mainScroll addSubview:lbl];

    [self addHexButtonWithFrame:CGRectMake(width - 164, y, 84, 52) target:target];

    UIButton *circle = [UIButton buttonWithType:UIButtonTypeCustom];
    circle.frame = CGRectMake(width - 68, y, 52, 52);
    circle.layer.cornerRadius = 26.0;
    circle.tag = target;
    [circle addTarget:self action:@selector(openPaletteForTarget:) forControlEvents:UIControlEventTouchUpInside];
    [self.mainScroll addSubview:circle];
    self.rowColorDots[@(target)] = circle;
    return y + 64.0;
}

// Готовые цвета, затем #FE2C55, затем добавленные пользователем и кольцо «+»
- (void)reloadAccentRow {
    [self.accentRow.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    [self.presetButtons removeAllObjects];

    NSMutableArray *hexes = [@[@"#33B5E5", @"#00D5FF", @"#866BF2", @"#E98BFF", @"#00C407", @"#FE2C55"] mutableCopy];
    [hexes addObjectsFromArray:[[NSUserDefaults standardUserDefaults] stringArrayForKey:kAccentUserPresetsKey] ?: @[]];

    UIButton *palette = [UIButton buttonWithType:UIButtonTypeSystem];
    palette.frame = CGRectMake(16, 6, 52, 52);
    palette.layer.cornerRadius = 15.0;
    palette.tag = ColorTargetAccent;
    [palette setImage:[UIImage systemImageNamed:@"paintpalette"] forState:UIControlStateNormal];
    [palette addTarget:self action:@selector(openPaletteForTarget:) forControlEvents:UIControlEventTouchUpInside];
    [self.accentRow addSubview:palette];
    self.rowColorDots[@(ColorTargetAccent)] = palette;

    CGFloat x = 82.0;
    for (NSString *hex in hexes) {
        UIButton *circle = [UIButton buttonWithType:UIButtonTypeCustom];
        circle.frame = CGRectMake(x, 6, 52, 52);
        circle.layer.cornerRadius = 26.0;
        circle.tag = ColorTargetAccent;
        circle.accessibilityIdentifier = hex;
        [circle addTarget:self action:@selector(selectPreset:) forControlEvents:UIControlEventTouchUpInside];
        [self.accentRow addSubview:circle];
        circle.layer.backgroundColor = ColorFromHex(hex).CGColor;
        [self.presetButtons addObject:circle];
        x += 66.0;
    }

    UIButton *add = [UIButton buttonWithType:UIButtonTypeCustom];
    add.frame = CGRectMake(x, 6, 52, 52);
    [add addTarget:self action:@selector(addAccentPreset) forControlEvents:UIControlEventTouchUpInside];
    [self.accentRow addSubview:add];

    CAGradientLayer *rainbow = [CAGradientLayer layer];
    rainbow.frame = add.bounds;
    rainbow.type = kCAGradientLayerConic;
    rainbow.startPoint = CGPointMake(0.5, 0.5);
    rainbow.endPoint = CGPointMake(0.5, 0.0);
    NSMutableArray *colors = [NSMutableArray array];
    for (NSString *hex in @[@"#FF3B30", @"#FFCC00", @"#34C759", @"#00C7FF", @"#3A5BFF", @"#B03CFF", @"#FF3B30"]) {
        [colors addObject:(__bridge id)ColorFromHex(hex).CGColor];
    }
    rainbow.colors = colors;
    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(add.bounds, 2, 2)].CGPath;
    ring.fillColor = [UIColor clearColor].CGColor;
    ring.strokeColor = [UIColor blackColor].CGColor;
    ring.lineWidth = 3.5;
    rainbow.mask = ring;
    [add.layer addSublayer:rainbow];

    CAShapeLayer *plus = [CAShapeLayer layer];
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(17, 26)];
    [p addLineToPoint:CGPointMake(35, 26)];
    [p moveToPoint:CGPointMake(26, 17)];
    [p addLineToPoint:CGPointMake(26, 35)];
    plus.path = p.CGPath;
    plus.strokeColor = [UIColor colorWithWhite:0.65 alpha:1.0].CGColor;
    plus.lineWidth = 2.5;
    plus.lineCap = kCALineCapRound;
    [add.layer addSublayer:plus];

    self.accentRow.contentSize = CGSizeMake(x + 52.0 + 16.0, 64);
}

- (void)addAccentPreset {
    self.activeColorTarget = ColorTargetAccent;
    self.addingAccentPreset = YES;
    pickerIsOpen = YES;
    UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
    picker.selectedColor = GetCustomAccentColor();
    picker.supportsAlpha = NO;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

// Новый цвет попадает в ряд, когда палитру закрыли
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController API_AVAILABLE(ios(14.0)) {
    pickerIsOpen = NO;
    if (!self.addingAccentPreset) return;
    self.addingAccentPreset = NO;

    NSString *hex = HexFromColor(viewController.selectedColor);
    for (UIButton *b in self.presetButtons) {
        if ([b.accessibilityIdentifier isEqualToString:hex]) return;
    }
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSArray *saved = [ud stringArrayForKey:kAccentUserPresetsKey] ?: @[];
    [ud setObject:[saved arrayByAddingObject:hex] forKey:kAccentUserPresetsKey];
    [self reloadAccentRow];
    [self refreshAllUIValues];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (!self.presentedViewController) pickerIsOpen = NO;
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Построители элементов вертикального списка

- (UIView *)createCardAtY:(CGFloat)y width:(CGFloat)w height:(CGFloat)h {
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, y, w, h)];
    card.backgroundColor = [UIColor colorWithWhite:0.165 alpha:1.0];
    card.layer.cornerRadius = 16.0;
    return card;
}

- (void)addDividerToCard:(UIView *)card atY:(CGFloat)y {
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(16, y, card.bounds.size.width - 32, 0.5)];
    line.backgroundColor = [UIColor colorWithWhite:0.20 alpha:1.0];
    [card addSubview:line];
}

- (UISwitch *)addSwitchRowToCard:(UIView *)card atY:(CGFloat)y title:(NSString *)title isOn:(BOOL)isOn action:(SEL)action {
    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y + 6, card.bounds.size.width - 90, 24)];
    lbl.text = title;
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont boldSystemFontOfSize:16];
    [card addSubview:lbl];

    UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(card.bounds.size.width - 67, y + 3, 51, 31)];
    sw.on = isOn;
    sw.onTintColor = ColorFromHex(@"#00B0FF");
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [card addSubview:sw];
    return sw;
}

- (void)addColorRowToCard:(UIView *)card atY:(CGFloat)y title:(NSString *)title subtitle:(NSString *)subtitle target:(ColorTargetType)target {
    CGFloat w = card.bounds.size.width;

    UIView *row = [[UIView alloc] initWithFrame:CGRectMake(0, y, w, 58)];
    [card addSubview:row];

    UIButton *paletteBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    paletteBtn.frame = CGRectMake(16, 11, 36, 36);
    paletteBtn.layer.cornerRadius = 18.0;
    paletteBtn.layer.borderWidth = 2.0;
    paletteBtn.layer.borderColor = [UIColor colorWithWhite:0.35 alpha:1.0].CGColor;
    paletteBtn.tag = target;
    [paletteBtn addTarget:self action:@selector(openPaletteForTarget:) forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:paletteBtn];
    self.rowColorDots[@(target)] = paletteBtn;

    UILabel *tLbl = [[UILabel alloc] initWithFrame:CGRectMake(62, 10, w - 165, 20)];
    tLbl.text = title;
    tLbl.textColor = [UIColor whiteColor];
    tLbl.font = [UIFont boldSystemFontOfSize:15.5];
    [row addSubview:tLbl];

    UILabel *sLbl = [[UILabel alloc] initWithFrame:CGRectMake(62, 31, w - 165, 16)];
    sLbl.text = subtitle;
    sLbl.textColor = [UIColor colorWithWhite:0.50 alpha:1.0];
    sLbl.font = [UIFont systemFontOfSize:12];
    [row addSubview:sLbl];

    UIButton *hexBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    hexBtn.frame = CGRectMake(w - 98, 14, 82, 30);
    hexBtn.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
    hexBtn.layer.cornerRadius = 8.0;
    hexBtn.tag = target;
    [hexBtn addTarget:self action:@selector(promptHexForTarget:) forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:hexBtn];

    UILabel *hexLbl = [[UILabel alloc] initWithFrame:hexBtn.bounds];
    hexLbl.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    hexLbl.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightSemibold];
    hexLbl.textAlignment = NSTextAlignmentCenter;
    [hexBtn addSubview:hexLbl];
    self.rowHexLabels[@(target)] = hexLbl;
}

#pragma mark - Логика обновления значений и предпросмотра

- (NSString *)hexForTarget:(ColorTargetType)target {
    switch (target) {
        case ColorTargetAccent:       return GetSavedHex(kAccentColorHexKey, @"#00B0FF");
        case ColorTargetPlusCenter:   return GetSavedHex(PlusKey(kPlusCenterColorKey), @"#FFFFFF");
        case ColorTargetPlusBrackets: return GetSavedHex(PlusKey(kPlusLeftColorKey), @"#20D5EC");
        case ColorTargetPlusRight:    return GetSavedHex(PlusKey(kPlusRightColorKey), @"#FA2D6C");
        case ColorTargetPlusIcon:     return GetSavedHex(PlusKey(kPlusIconColorKey), @"#161823");
        case ColorTargetGrad1:        return GetSavedHex(PlusKey(kPlusGradColor1Key), @"#8BE9FF");
        case ColorTargetGrad2:        return GetSavedHex(PlusKey(kPlusGradColor2Key), @"#FFFFFF");
        case ColorTargetGrad3:        return GetSavedHex(PlusKey(kPlusGradColor3Key), @"#FFA3C4");
        case ColorTargetAccent2:      return GetSavedHex(kAccent2HexKey, @"#25F4EE");
        case ColorTargetRing1:        return GetSavedHex(kStoryRing1Key, HexFromColor(GetCustomAccentColor()));
        case ColorTargetRing2:        return GetSavedHex(kStoryRing2Key, HexFromColor(GetSecondAccentColor()));
    }
}

- (void)saveColor:(UIColor *)color forTarget:(ColorTargetType)target {
    NSString *hex = HexFromColor(color);
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    switch (target) {
        case ColorTargetAccent:
            cachedAccentColor = color;
            [recoloredImageCache removeAllObjects];
            [ud setObject:hex forKey:kAccentColorHexKey];
            break;
        case ColorTargetPlusCenter:
            [ud setObject:hex forKey:PlusKey(kPlusCenterColorKey)];
            break;
        case ColorTargetPlusBrackets:
            [ud setObject:hex forKey:PlusKey(kPlusLeftColorKey)];
            break;
        case ColorTargetPlusRight:
            [ud setObject:hex forKey:PlusKey(kPlusRightColorKey)];
            break;
        case ColorTargetPlusIcon:
            [ud setObject:hex forKey:PlusKey(kPlusIconColorKey)];
            break;
        case ColorTargetGrad1:
            [ud setObject:hex forKey:PlusKey(kPlusGradColor1Key)];
            break;
        case ColorTargetGrad2:
            [ud setObject:hex forKey:PlusKey(kPlusGradColor2Key)];
            break;
        case ColorTargetGrad3:
            [ud setObject:hex forKey:PlusKey(kPlusGradColor3Key)];
            break;
        case ColorTargetAccent2:
            cachedAccent2Color = color;
            [ud setObject:hex forKey:kAccent2HexKey];
            break;
        case ColorTargetRing1:
            [ud setObject:hex forKey:kStoryRing1Key];
            break;
        case ColorTargetRing2:
            [ud setObject:hex forKey:kStoryRing2Key];
            break;
    }
    [ud synchronize];
    if (target == ColorTargetRing1 || target == ColorTargetRing2) CCRefreshRingsAllWindows();
    if (target == ColorTargetAccent2) CCRefreshAllWindowsNow();
    [self refreshAllUIValues];
    if (self.onSettingsChanged) self.onSettingsChanged();
}

- (void)refreshAllUIValues {
    NSArray *targets = @[@(ColorTargetAccent), @(ColorTargetPlusCenter), @(ColorTargetPlusBrackets), @(ColorTargetPlusIcon), @(ColorTargetGrad1), @(ColorTargetGrad2), @(ColorTargetPlusRight), @(ColorTargetGrad3), @(ColorTargetAccent2), @(ColorTargetRing1), @(ColorTargetRing2)];
    for (NSNumber *tNum in targets) {
        ColorTargetType t = [tNum integerValue];
        NSString *hex = [self hexForTarget:t];
        UIColor *col = ColorFromHex(hex) ?: [UIColor whiteColor];
        self.rowHexLabels[tNum].text = hex;
        self.rowColorDots[tNum].layer.backgroundColor = col.CGColor;
        CGFloat r = 0, g = 0, bl = 0, al = 0;
        [col getRed:&r green:&g blue:&bl alpha:&al];
        // на светлом фоне значок палитры тёмный
        self.rowColorDots[tNum].tintColor = (0.3 * r + 0.6 * g + 0.1 * bl > 0.7) ? [UIColor blackColor] : [UIColor whiteColor];
    }
    UIColor *accent = GetCustomAccentColor();
    self.previewSubscribe.backgroundColor = accent;
    self.previewHeart.tintColor = accent;
    for (UIButton *b in self.presetButtons) {
        BOOL selected = [b.accessibilityIdentifier caseInsensitiveCompare:[self hexForTarget:(ColorTargetType)b.tag]] == NSOrderedSame;
        // тонкая обводка, чтобы тёмные кружки было видно на чёрном
        b.layer.borderWidth = selected ? 3.0 : 1.0;
        b.layer.borderColor = (selected ? [UIColor whiteColor] : [UIColor colorWithWhite:0.25 alpha:1.0]).CGColor;
    }
    [self updateThirdColorRowState];
    [self.livePlusPreview applyCurrentStyling];
    [self reloadPlusPresetRow];
}

// Ряд пресетов: «Оригинал», свои пресеты и кнопка сохранения текущих настроек
- (void)reloadPlusPresetRow {
    if (!self.plusPresetRow) return;
    CGPoint offset = self.plusPresetRow.contentOffset;
    [self.plusPresetRow.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    NSArray *presets = CCLoadPlusPresets();
    NSInteger count = (NSInteger)presets.count;
    CGFloat x = 16.0;
    for (NSInteger i = -1; i <= count; i++) {
        NSString *title;
        BOOL selected = NO;
        if (i == -1) { title = @"Оригинал"; selected = CCPlusOriginalSelected(); }
        else if (i == count) { title = @"＋ Сохранить текущий"; }
        else { title = presets[i][@"name"]; selected = CCPlusPresetMatchesCurrent(presets[i]); }

        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
        [b setTitle:title forState:UIControlStateNormal];
        CGFloat w = ceil([title sizeWithAttributes:@{NSFontAttributeName: b.titleLabel.font}].width) + 30.0;
        b.frame = CGRectMake(x, 4, w, 36);
        b.layer.cornerRadius = 18.0;
        b.tag = i;
        if (i == count) {
            b.backgroundColor = [UIColor clearColor];
            b.layer.borderWidth = 1.5;
            b.layer.borderColor = ColorFromHex(@"#00B0FF").CGColor;
            [b setTitleColor:ColorFromHex(@"#00B0FF") forState:UIControlStateNormal];
            [b addTarget:self action:@selector(savePlusPreset) forControlEvents:UIControlEventTouchUpInside];
        } else {
            b.backgroundColor = selected ? ColorFromHex(@"#00B0FF") : [UIColor colorWithWhite:0.20 alpha:1.0];
            [b setTitleColor:(selected ? [UIColor whiteColor] : [UIColor colorWithWhite:0.85 alpha:1.0]) forState:UIControlStateNormal];
            [b addTarget:self action:@selector(selectPlusPreset:) forControlEvents:UIControlEventTouchUpInside];
            if (i >= 0) {
                UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(deletePlusPreset:)];
                [b addGestureRecognizer:lp];
            }
        }
        [self.plusPresetRow addSubview:b];
        x += w + 8.0;
    }
    self.plusPresetRow.contentSize = CGSizeMake(x + 8.0, 44);
    self.plusPresetRow.contentOffset = offset;
}

- (void)selectPlusPreset:(UIButton *)sender {
    NSInteger idx = sender.tag;
    if (idx < 0) {
        CCApplyOriginalPlusPreset();
    } else {
        NSArray *list = CCLoadPlusPresets();
        if (idx >= (NSInteger)list.count) return;
        CCApplyPlusPreset(list[idx]);
    }
    [self reloadControlsForCurrentDesign];
}

- (void)savePlusPreset {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Новый пресет"
                                                                   message:@"Сохранить текущие настройки кнопки «+». Пресет с таким же названием будет заменён."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    NSUInteger next = CCLoadPlusPresets().count + 1;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Название";
        tf.text = [NSString stringWithFormat:@"Мой пресет %lu", (unsigned long)next];
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Сохранить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0) name = @"Пресет";
        if ([name isEqualToString:@"Оригинал"]) name = @"Оригинал 2"; // имя занято встроенным пресетом
        CCSavePlusPreset(CCCapturePlusPreset(name));
        [weakSelf reloadPlusPresetRow];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)deletePlusPreset:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSInteger idx = g.view.tag;
    NSArray *list = CCLoadPlusPresets();
    if (idx < 0 || idx >= (NSInteger)list.count) return;
    NSString *name = list[idx][@"name"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Удалить «%@»?", name]
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Удалить" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        CCDeletePlusPreset((NSUInteger)idx);
        [weakSelf reloadPlusPresetRow];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

// когда 3-й цвет выключен, его строка гаснет и не нажимается
- (void)updateThirdColorRowState {
    BOOL off = [[NSUserDefaults standardUserDefaults] boolForKey:PlusKey(kPlusGradThirdOffKey)];
    UIView *dot = self.rowColorDots[@(ColorTargetGrad3)];
    UILabel *hex = self.rowHexLabels[@(ColorTargetGrad3)];
    CGFloat alpha = off ? 0.3 : 1.0;
    dot.alpha = alpha;
    dot.userInteractionEnabled = !off;
    hex.superview.alpha = alpha;
    hex.superview.userInteractionEnabled = !off;
    for (UIView *sib in self.mainScroll.subviews) {
        // подпись строки стоит на той же высоте слева от HEX-кнопки
        if ([sib isKindOfClass:[UILabel class]] && CGRectGetMinY(sib.frame) == CGRectGetMinY(dot.frame) && CGRectGetMinX(sib.frame) == 16) {
            sib.alpha = alpha;
        }
    }
}

- (void)selectPreset:(UIButton *)sender {
    [self saveColor:ColorFromHex(sender.accessibilityIdentifier) forTarget:(ColorTargetType)sender.tag];
}

- (void)togglePlusEnabled:(UISwitch *)sender {
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:kPlusCustomEnabledKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.livePlusPreview applyCurrentStyling];
    if (self.onSettingsChanged) self.onSettingsChanged();
}

// подтягивает в интерфейс настройки того дизайна, который сейчас включён
- (void)reloadControlsForCurrentDesign {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    self.style2Switch.on = (PlusDesign() == 2);
    self.style3Switch.on = (PlusDesign() == 3);
    self.gradEnableSwitch.on = [ud boolForKey:PlusKey(kPlusGradEnabledKey)];
    self.thirdOffSwitch.on = [ud boolForKey:PlusKey(kPlusGradThirdOffKey)];
    self.angleSegment.selectedSegmentIndex = [ud integerForKey:PlusKey(kPlusGradAngleKey)];
    CGFloat blur = ([ud objectForKey:PlusKey(kPlusGradBlurKey)] == nil) ? 0.5 : [ud floatForKey:PlusKey(kPlusGradBlurKey)];
    self.blurSlider.value = blur;
    self.blurValueLabel.text = [NSString stringWithFormat:@"%ld%%", lroundf(blur * 100)];
    [self refreshAllUIValues];
    if (self.onSettingsChanged) self.onSettingsChanged();
}

- (void)toggleStyle2:(UISwitch *)sender {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:sender.isOn forKey:kPlusStyle2Key];
    if (sender.isOn) [ud setBool:NO forKey:kPlusStyle3Key]; // дизайны взаимоисключающие
    [ud synchronize];
    [self reloadControlsForCurrentDesign];
}

- (void)toggleStyle3:(UISwitch *)sender {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:sender.isOn forKey:kPlusStyle3Key];
    if (sender.isOn) [ud setBool:NO forKey:kPlusStyle2Key];
    [ud synchronize];
    [self reloadControlsForCurrentDesign];
}

- (void)toggleAccent2:(UISwitch *)sender {
    gAccent2Active = sender.isOn;
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:kAccent2EnabledKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    CCRefreshAllWindowsNow();
}

- (void)toggleStoryRing:(UISwitch *)sender {
    gStoryRingEnabled = sender.isOn;
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:kStoryRingEnabledKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    CCRefreshRingsAllWindows();
}

- (void)toggleInspector:(UISwitch *)sender {
    gInspectorEnabled = sender.isOn;
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:kDebugInspectorKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    CCRefreshInspectorAllWindows();
}

- (void)toggleOLED:(UISwitch *)sender {
    gOLEDEnabled = sender.isOn;
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:kOLEDEnabledKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    CCRefreshOLEDAllWindows();
}

- (void)toggleGradThirdOff:(UISwitch *)sender {
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:PlusKey(kPlusGradThirdOffKey)];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self updateThirdColorRowState];
    [self.livePlusPreview applyCurrentStyling];
    if (self.onSettingsChanged) self.onSettingsChanged();
}

- (void)toggleGradEnabled:(UISwitch *)sender {
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:PlusKey(kPlusGradEnabledKey)];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.livePlusPreview applyCurrentStyling];
    if (self.onSettingsChanged) self.onSettingsChanged();
}

- (void)angleChanged:(UISegmentedControl *)sender {
    [[NSUserDefaults standardUserDefaults] setInteger:sender.selectedSegmentIndex forKey:PlusKey(kPlusGradAngleKey)];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.livePlusPreview applyCurrentStyling];
    if (self.onSettingsChanged) self.onSettingsChanged();
}

- (void)blurChanged:(UISlider *)sender {
    self.blurValueLabel.text = [NSString stringWithFormat:@"%ld%%", lroundf(sender.value * 100)];
    [[NSUserDefaults standardUserDefaults] setFloat:sender.value forKey:PlusKey(kPlusGradBlurKey)];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.livePlusPreview applyCurrentStyling];
    if (self.onSettingsChanged) self.onSettingsChanged();
}

- (void)animatePreviewPressDown:(UIButton *)sender {
    [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        sender.transform = CGAffineTransformMakeScale(1.16, 1.16);
    } completion:nil];
}

- (void)animatePreviewPressUp:(UIButton *)sender {
    [UIView animateWithDuration:0.20 delay:0 usingSpringWithDamping:0.65 initialSpringVelocity:0.8 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        sender.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)openPaletteForTarget:(UIButton *)sender {
    self.activeColorTarget = (ColorTargetType)sender.tag;
    self.addingAccentPreset = NO;
    if (@available(iOS 14.0, *)) {
        UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
        picker.selectedColor = ColorFromHex([self hexForTarget:self.activeColorTarget]) ?: [UIColor whiteColor];
        picker.supportsAlpha = NO;
        picker.delegate = self;
        pickerIsOpen = YES;
        [self presentViewController:picker animated:YES completion:nil];
    }
}

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)viewController API_AVAILABLE(ios(14.0)) {
    [self saveColor:viewController.selectedColor forTarget:self.activeColorTarget];
}

- (void)promptHexForTarget:(UIButton *)sender {
    ColorTargetType target = (ColorTargetType)sender.tag;
    NSString *currentHex = [self hexForTarget:target];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Ввод HEX-кода"
                                                                   message:@"Введите 6-значный код цвета (например, #00B0FF)"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.text = currentHex;
        textField.placeholder = @"#00B0FF";
        textField.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    }];

    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Применить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *input = alert.textFields.firstObject.text;
        UIColor *parsed = ColorFromHex(input);
        if (parsed) {
            [self saveColor:parsed forTarget:target];
        }
    }]];

    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - Контроллер жеста и шторки

@interface AccentColorController : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)sharedInstance;
- (UIWindow *)getActiveWindow;
- (void)attachGestureToWindow:(UIWindow *)window;
- (void)presentCustomSheet;
- (void)refreshAllWindows;
@end

@implementation AccentColorController

+ (instancetype)sharedInstance {
    static AccentColorController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AccentColorController alloc] init];
    });
    return instance;
}

- (UIWindow *)getActiveWindow {
    UIWindow *fallbackWindow = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            for (UIWindow *w in windowScene.windows) {
                if (w.isKeyWindow) return w;
                if (!fallbackWindow) fallbackWindow = w;
            }
        }
    }
    return fallbackWindow;
}

- (void)refreshAllWindows {
    [[NSNotificationCenter defaultCenter] postNotificationName:kPlusChangedNotification object:nil];
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            for (UIWindow *w in windowScene.windows) {
                RefreshViewHierarchy(w);
            }
        }
    }
}

- (void)attachGestureToWindow:(UIWindow *)window {
    if (!window) return;
    for (UIGestureRecognizer *gr in window.gestureRecognizers) {
        if ([gr.name isEqualToString:@"TikTokAccentTwoFingerFiveTaps"]) return;
    }

    UITapGestureRecognizer *fiveTapTwoFingers = [[UITapGestureRecognizer alloc]
        initWithTarget:self
                action:@selector(handleTwoFingerFiveTaps:)];
    fiveTapTwoFingers.name = @"TikTokAccentTwoFingerFiveTaps";
    fiveTapTwoFingers.numberOfTouchesRequired = 2;
    fiveTapTwoFingers.numberOfTapsRequired = 5;
    fiveTapTwoFingers.cancelsTouchesInView = NO;
    fiveTapTwoFingers.delaysTouchesBegan = NO;
    fiveTapTwoFingers.delaysTouchesEnded = NO;
    fiveTapTwoFingers.delegate = self;
    [window addGestureRecognizer:fiveTapTwoFingers];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return YES;
}

- (void)handleTwoFingerFiveTaps:(UITapGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateRecognized) {
        [self presentCustomSheet];
    }
}

- (void)presentCustomSheet {
    UIWindow *keyWindow = [self getActiveWindow];
    UIViewController *rootVC = keyWindow.rootViewController;
    while (rootVC.presentedViewController) {
        rootVC = rootVC.presentedViewController;
    }
    if (!rootVC || [rootVC isKindOfClass:[AccentColorSheetViewController class]]) return;

    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy];
    [haptic impactOccurred];

    AccentColorSheetViewController *sheetVC = [[AccentColorSheetViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    sheetVC.onSettingsChanged = ^{
        [weakSelf refreshAllWindows];
    };

    if (@available(iOS 13.0, *)) {
        sheetVC.modalPresentationStyle = UIModalPresentationPageSheet;
    }

    [rootVC presentViewController:sheetVC animated:YES completion:nil];
}

@end

static void CCRefreshAllWindowsNow(void) {
    [[AccentColorController sharedInstance] refreshAllWindows];
}

#pragma mark - Swizzling

static void SwizzleInstanceMethod(Class cls, SEL origSel, SEL swizSel) {
    Method origMethod = class_getInstanceMethod(cls, origSel);
    Method swizMethod = class_getInstanceMethod(cls, swizSel);
    if (origMethod && swizMethod) {
        method_exchangeImplementations(origMethod, swizMethod);
    }
}

static void SwizzleClassMethod(Class cls, SEL origSel, SEL swizSel) {
    Method origMethod = class_getClassMethod(cls, origSel);
    Method swizMethod = class_getClassMethod(cls, swizSel);
    if (origMethod && swizMethod) {
        method_exchangeImplementations(origMethod, swizMethod);
    }
}

@implementation UIColor (CustomAccent)
+ (UIColor *)cc_colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    UIColor *orig = [self cc_colorWithRed:red green:green blue:blue alpha:alpha];
    if (!pickerIsOpen && IsTikTokBrandPinkRGBA(red, green, blue, alpha)) {
        return CCAccentReplacement(orig, alpha);
    }
    if (!pickerIsOpen && gAccent2Active && IsTikTokSecondaryCyanRGBA(red, green, blue, alpha)) {
        return [GetSecondAccentColor() colorWithAlphaComponent:alpha];
    }
    return orig;
}

+ (UIColor *)cc_colorWithDisplayP3Red:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
    UIColor *orig = [self cc_colorWithDisplayP3Red:red green:green blue:blue alpha:alpha];
    if (!pickerIsOpen && IsTikTokBrandPinkRGBA(red, green, blue, alpha)) {
        return CCAccentReplacement(orig, alpha);
    }
    if (!pickerIsOpen && gAccent2Active && IsTikTokSecondaryCyanRGBA(red, green, blue, alpha)) {
        return [GetSecondAccentColor() colorWithAlphaComponent:alpha];
    }
    return orig;
}

+ (UIColor *)cc_colorNamed:(NSString *)name {
    if (name && ([name rangeOfString:@"Streak" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                 [name rangeOfString:@"Flame" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                 [name rangeOfString:@"Spark" options:NSCaseInsensitiveSearch].location != NSNotFound)) {
        return [self cc_colorNamed:name];
    }
    UIColor *orig = [self cc_colorNamed:name];
    if (IsTikTokBrandPink(orig)) {
        return CCAccentReplacement(orig, 1.0);
    }
    UIColor *sec = CCSecondaryReplacement(orig);
    if (sec) return sec;
    return orig;
}
@end

@implementation UIImageView (CustomAccent)
- (void)cc_setImage:(UIImage *)image {
    if (IsLikelyLikeHeartView(self)) {
        [self cc_setImage:RecolorLikeHeartOnly(image)];
        return;
    }
    [self cc_setImage:image];
}
@end

@implementation CAGradientLayer (CustomAccent)
// Градиенты из цветов бренда (розовые подложки карточек в поиске) красим в акцент, сохраняя прозрачность
- (void)cc_setColors:(NSArray *)colors {
    // TikTok задал цвета сам: наша подмена кольца истории устарела, при следующей раскладке решим заново
    if (objc_getAssociatedObject(self, kCCRingOrigKey)) {
        objc_setAssociatedObject(self, kCCRingOrigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (colors.count > 0 && !pickerIsOpen && !CCIsModLayer(self)) {
        NSMutableArray *fixed = nil;
        for (NSUInteger i = 0; i < colors.count; i++) {
            id obj = colors[i];
            if (CFGetTypeID((__bridge CFTypeRef)obj) != CGColorGetTypeID()) continue;
            CGColorRef c = (__bridge CGColorRef)obj;
            if (IsTikTokBrandCGColor(c)) {
                if (!fixed) fixed = [colors mutableCopy];
                CGColorRef rep = CGColorCreateCopyWithAlpha(GetCustomAccentColor().CGColor, CGColorGetAlpha(c));
                if (rep) fixed[i] = (__bridge_transfer id)rep;
            } else if (IsTikTokSecondaryCyanCG(c)) {
                if (!fixed) fixed = [colors mutableCopy];
                CGColorRef rep2 = CGColorCreateCopyWithAlpha(GetSecondAccentColor().CGColor, CGColorGetAlpha(c));
                if (rep2) fixed[i] = (__bridge_transfer id)rep2;
            }
        }
        if (fixed) colors = fixed;
    }
    [self cc_setColors:colors];
}
@end

@implementation CAShapeLayer (CustomAccent)
- (void)cc_setFillColor:(CGColorRef)color {
    if (IsTikTokBrandCGColor(color)) {
        CGFloat a = CGColorGetAlpha(color);
        [self cc_setFillColor:[GetCustomAccentColor() colorWithAlphaComponent:a].CGColor];
        return;
    }
    if (IsTikTokSecondaryCyanCG(color) && !CCIsModLayer(self)) {
        [self cc_setFillColor:[GetSecondAccentColor() colorWithAlphaComponent:CGColorGetAlpha(color)].CGColor];
        return;
    }
    [self cc_setFillColor:color];
}

- (void)cc_setStrokeColor:(CGColorRef)color {
    if (IsTikTokBrandCGColor(color)) {
        CGFloat a = CGColorGetAlpha(color);
        [self cc_setStrokeColor:[GetCustomAccentColor() colorWithAlphaComponent:a].CGColor];
        return;
    }
    if (IsTikTokSecondaryCyanCG(color) && !CCIsModLayer(self)) {
        [self cc_setStrokeColor:[GetSecondAccentColor() colorWithAlphaComponent:CGColorGetAlpha(color)].CGColor];
        return;
    }
    [self cc_setStrokeColor:color];
}
@end

@implementation UIControl (CustomPlusAnimation)
- (void)cc_plusTouchDown {
    [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.transform = CGAffineTransformMakeScale(1.16, 1.16);
    } completion:nil];
}

- (void)cc_plusTouchUp {
    [UIView animateWithDuration:0.20 delay:0 usingSpringWithDamping:0.65 initialSpringVelocity:0.8 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}
@end

@implementation UIView (CustomAccent)
- (void)cc_setBackgroundColor:(UIColor *)color {
    if (!IsInsideCustomSheet(self) && !IsStreakCountView(self)) {
        UIColor *sec = CCSecondaryReplacement(color);
        if (sec) color = sec; // бирюзовый → второй акцент
        UIColor *tracked = color ? objc_getAssociatedObject(color, kCCOrigColorKey) : nil;
        if (tracked) {
            // цвет уже заменён при создании: запоминаем настоящий
            objc_setAssociatedObject(self, kCCOrigBgKey, tracked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (IsTikTokBrandPink(color)) {
            objc_setAssociatedObject(self, kCCOrigBgKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [self cc_setBackgroundColor:[GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(color.CGColor)]];
            return;
        } else if (objc_getAssociatedObject(self, kCCOrigBgKey)) {
            objc_setAssociatedObject(self, kCCOrigBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (gOLEDEnabled) {
        UIColor *oled = CCOLEDReplacementIfNeeded(self, color);
        if (oled && !IsInsideCustomSheet(self)) {
            objc_setAssociatedObject(self, kCCOLEDOrigKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            color = oled;
        } else if (objc_getAssociatedObject(self, kCCOLEDOrigKey)) {
            objc_setAssociatedObject(self, kCCOLEDOrigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [self cc_setBackgroundColor:color];
}

- (void)cc_setTintColor:(UIColor *)color {
    if (!IsInsideCustomSheet(self) && !IsStreakCountView(self) && IsTikTokBrandPink(color)) {
        [self cc_setTintColor:[GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(color.CGColor)]];
        return;
    }
    UIColor *sec = CCSecondaryReplacement(color);
    if (sec && !IsInsideCustomSheet(self)) {
        [self cc_setTintColor:sec];
        return;
    }
    [self cc_setTintColor:color];
}

- (void)cc_layoutSubviews {
    [self cc_layoutSubviews];
    if (IsTikTokPlusButton(self)) {
        SetupCustomPlusOnButton(self);
    } else if (!IsInsideCustomSheet(self)) {
        CCFixAvatarPlaceholder(self); // размеры и буква уже известны — возвращаем заглушке родной цвет
    }
    if (gOLEDEnabled) {
        CCApplyOLEDToView(self); // размеры уже известны — решаем, большая ли это панель
        CCApplyOLEDGradients(self);
    }
    if (gStoryRingEnabled) CCApplyStoryRings(self);
}

- (void)cc_didMoveToWindow {
    [self cc_didMoveToWindow];
    if (gInspectorEnabled && self.window) CCInstallInspectorOnWindow(self.window);
    if (self.window && !IsInsideCustomSheet(self) && !IsStreakCountView(self)) {
        if (IsTikTokPlusButton(self)) {
            SetupCustomPlusOnButton(self);
            return;
        }
        if (gOLEDEnabled) {
            CCApplyOLEDToView(self);
            CCApplyOLEDGradients(self);
        }
        if (gStoryRingEnabled) CCApplyStoryRings(self);
        CCFixAvatarPlaceholder(self);
        if (IsInitialAvatarView(self)) return;
        if (IsTikTokBrandPink(self.backgroundColor)) {
            CCRecolorBackground(self);
        }
        if (IsTikTokBrandPink(self.tintColor)) {
            self.tintColor = [GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(self.tintColor.CGColor)];
        }
        if ([self isKindOfClass:[UIImageView class]] && IsLikelyLikeHeartView(self)) {
            UIImageView *iv = (UIImageView *)self;
            if (iv.image) {
                UIImage *recolored = RecolorLikeHeartOnly(iv.image);
                if (recolored != iv.image) {
                    iv.image = recolored;
                }
            }
        }
    }
}
@end

@implementation UILabel (CustomAccent)
- (void)cc_setTextColor:(UIColor *)color {
    if (!IsInsideCustomSheet(self) && !IsStreakCountView(self) && IsTikTokBrandPink(color)) {
        [self cc_setTextColor:[GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(color.CGColor)]];
        return;
    }
    UIColor *sec = CCSecondaryReplacement(color);
    if (sec && !IsInsideCustomSheet(self)) {
        [self cc_setTextColor:sec];
        return;
    }
    [self cc_setTextColor:color];
}

// Текст с атрибутами (ссылки, подсветка в поиске) красится мимо textColor
- (void)cc_setAttributedText:(NSAttributedString *)text {
    if (text.length > 0 && !IsInsideCustomSheet(self) && !IsStreakCountView(self)) {
        NSRange full = NSMakeRange(0, text.length);
        __block BOOL hasBrand = NO;
        [text enumerateAttribute:NSForegroundColorAttributeName inRange:full options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
            if ([value isKindOfClass:[UIColor class]] && IsTikTokBrandPink((UIColor *)value)) { hasBrand = YES; *stop = YES; }
        }];
        if (hasBrand) {
            NSMutableAttributedString *fixed = [text mutableCopy];
            [text enumerateAttribute:NSForegroundColorAttributeName inRange:full options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
                if ([value isKindOfClass:[UIColor class]] && IsTikTokBrandPink((UIColor *)value)) {
                    [fixed addAttribute:NSForegroundColorAttributeName
                                  value:[GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(((UIColor *)value).CGColor)]
                                  range:range];
                }
            }];
            text = fixed;
        }
    }
    [self cc_setAttributedText:text];
}
@end

@implementation UIButton (CustomAccent)
- (void)cc_setTitleColor:(UIColor *)color forState:(UIControlState)state {
    if (!IsInsideCustomSheet(self) && !IsStreakCountView(self) && IsTikTokBrandPink(color)) {
        [self cc_setTitleColor:[GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(color.CGColor)] forState:state];
        return;
    }
    [self cc_setTitleColor:color forState:state];
}

- (void)cc_setImage:(UIImage *)image forState:(UIControlState)state {
    if (IsLikelyLikeHeartView(self)) {
        [self cc_setImage:RecolorLikeHeartOnly(image) forState:state];
        return;
    }
    [self cc_setImage:image forState:state];
}
@end

@implementation UIProgressView (CustomAccent)
- (void)cc_setProgressTintColor:(UIColor *)color {
    if (IsTikTokBrandPink(color)) {
        [self cc_setProgressTintColor:[GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(color.CGColor)]];
        return;
    }
    [self cc_setProgressTintColor:color];
}
@end

@implementation UISwitch (CustomAccent)
- (void)cc_setOnTintColor:(UIColor *)color {
    if (IsTikTokBrandPink(color)) {
        [self cc_setOnTintColor:[GetCustomAccentColor() colorWithAlphaComponent:CGColorGetAlpha(color.CGColor)]];
        return;
    }
    [self cc_setOnTintColor:color];
}
@end

@implementation UIWindow (CustomAccent)
- (void)cc_makeKeyAndVisible {
    [self cc_makeKeyAndVisible];
    [[AccentColorController sharedInstance] attachGestureToWindow:self];
}
@end

__attribute__((constructor))
static void InitCustomAccentTweak(void) {
    NSDictionary *design2 = @{
        kPlusCenterColorKey: @"#000000", kPlusLeftColorKey: @"#0BD5E8", kPlusRightColorKey: @"#FD2467",
        kPlusIconColorKey: @"#FFFFFF", kPlusGradEnabledKey: @YES, kPlusGradAngleKey: @2, kPlusGradBlurKey: @0.5,
        kPlusGradColor1Key: @"#A0E4F8", kPlusGradColor2Key: @"#D0B8F8", kPlusGradColor3Key: @"#E8A8E0"
    };
    // третий дизайн: цвета и градиент (диагональ, стопы .22/.5/.78) прямо из SVG
    NSDictionary *design3 = @{
        kPlusCenterColorKey: @"#000000", kPlusLeftColorKey: @"#01DDF1", kPlusRightColorKey: @"#EF216E",
        kPlusIconColorKey: @"#BCBCFA", kPlusGradEnabledKey: @YES, kPlusGradAngleKey: @2, kPlusGradBlurKey: @0.5,
        kPlusGradColor1Key: @"#9FE2FA", kPlusGradColor2Key: @"#BCBCFA", kPlusGradColor3Key: @"#E6A6EE"
    };
    NSMutableDictionary *defaults = [NSMutableDictionary dictionary];
    for (NSString *key in design2) defaults[[key stringByAppendingString:@"_2"]] = design2[key];
    for (NSString *key in design3) defaults[[key stringByAppendingString:@"_3"]] = design3[key];
    [[NSUserDefaults standardUserDefaults] registerDefaults:defaults];
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kPlusStyle2Key];
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kPlusStyle3Key];
    gOLEDEnabled = [[NSUserDefaults standardUserDefaults] boolForKey:kOLEDEnabledKey];
    gInspectorEnabled = [[NSUserDefaults standardUserDefaults] boolForKey:kDebugInspectorKey];
    gAccent2Active = [[NSUserDefaults standardUserDefaults] boolForKey:kAccent2EnabledKey];
    gStoryRingEnabled = [[NSUserDefaults standardUserDefaults] boolForKey:kStoryRingEnabledKey];

    SwizzleClassMethod([UIColor class], @selector(colorWithRed:green:blue:alpha:), @selector(cc_colorWithRed:green:blue:alpha:));
    SwizzleClassMethod([UIColor class], @selector(colorWithDisplayP3Red:green:blue:alpha:), @selector(cc_colorWithDisplayP3Red:green:blue:alpha:));
    SwizzleClassMethod([UIColor class], @selector(colorNamed:), @selector(cc_colorNamed:));

    SwizzleInstanceMethod([UIImageView class], @selector(setImage:), @selector(cc_setImage:));
    SwizzleInstanceMethod([CAGradientLayer class], @selector(setColors:), @selector(cc_setColors:));
    SwizzleInstanceMethod([CAShapeLayer class], @selector(setFillColor:), @selector(cc_setFillColor:));
    SwizzleInstanceMethod([CAShapeLayer class], @selector(setStrokeColor:), @selector(cc_setStrokeColor:));

    SwizzleInstanceMethod([UIView class], @selector(setBackgroundColor:), @selector(cc_setBackgroundColor:));
    SwizzleInstanceMethod([UIView class], @selector(setTintColor:), @selector(cc_setTintColor:));
    SwizzleInstanceMethod([UIView class], @selector(layoutSubviews), @selector(cc_layoutSubviews));
    SwizzleInstanceMethod([UIView class], @selector(didMoveToWindow), @selector(cc_didMoveToWindow));
    SwizzleInstanceMethod([UILabel class], @selector(setTextColor:), @selector(cc_setTextColor:));
    SwizzleInstanceMethod([UILabel class], @selector(setAttributedText:), @selector(cc_setAttributedText:));
    SwizzleInstanceMethod([UIButton class], @selector(setTitleColor:forState:), @selector(cc_setTitleColor:forState:));
    SwizzleInstanceMethod([UIButton class], @selector(setImage:forState:), @selector(cc_setImage:forState:));
    SwizzleInstanceMethod([UIProgressView class], @selector(setProgressTintColor:), @selector(cc_setProgressTintColor:));
    SwizzleInstanceMethod([UISwitch class], @selector(setOnTintColor:), @selector(cc_setOnTintColor:));
    SwizzleInstanceMethod([UIWindow class], @selector(makeKeyAndVisible), @selector(cc_makeKeyAndVisible));

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *win = [[AccentColorController sharedInstance] getActiveWindow];
        [[AccentColorController sharedInstance] attachGestureToWindow:win];
        [[AccentColorController sharedInstance] refreshAllWindows];
        if (gOLEDEnabled) CCRefreshOLEDAllWindows();
        if (gInspectorEnabled) CCRefreshInspectorAllWindows();
        if (gStoryRingEnabled) CCRefreshRingsAllWindows();
    });
}

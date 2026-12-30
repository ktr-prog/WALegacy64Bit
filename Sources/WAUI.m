#import <sys/sysctl.h>
#import "WAUI.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>

// The supplied handset artwork (alpha mask), drawn in the current fill colour into a square of the given size.
static BOOL WADrawHandsetArt(CGFloat sz, UIColor *col) {
  static UIImage *g = nil;
  if (!g) { NSString *pp = [[NSBundle mainBundle] pathForResource:@"tab_calls" ofType:@"png"]; g = pp ? [UIImage imageWithContentsOfFile:pp] : nil; }
  if (!g) return NO;
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  CGContextBeginTransparencyLayer(c, NULL);
  [g drawInRect:CGRectMake(0, 0, sz, sz)];
  CGContextSetBlendMode(c, kCGBlendModeSourceIn); [col setFill]; CGContextFillRect(c, CGRectMake(0, 0, sz, sz));
  CGContextEndTransparencyLayer(c);
  CGContextRestoreGState(c);
  return YES;
}

// Phone handset glyph, designed on a 28x28 grid (fill colour must already be set).
static void WADrawHandset(void) {
  UIBezierPath *bridge = [UIBezierPath bezierPathWithArcCenter:CGPointMake(21.5, 6.5) radius:15 startAngle:M_PI endAngle:M_PI_2 clockwise:NO];
  bridge.lineWidth = 6; bridge.lineCapStyle = kCGLineCapButt;
  [bridge stroke];
  [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 2, 13.5, 9) cornerRadius:3.6] fill];     // earpiece
  [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(17, 12.5, 9, 13.5) cornerRadius:3.6] fill]; // mouthpiece
}

// Top-half gloss of the classic glossy buttons: a gradient layer that scales with the button and fades to 0 (no seam).
@interface WAGlossView : UIView
@end
@implementation WAGlossView
+ (Class)layerClass { return [CAGradientLayer class]; }
- (id)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f];
  if (self) {
    CAGradientLayer *g = (CAGradientLayer *)self.layer;
    g.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithRed:1 green:1 blue:1 alpha:0.32] CGColor], (id)[[UIColor colorWithRed:1 green:1 blue:1 alpha:0.0] CGColor], nil];
    g.startPoint = CGPointMake(0.5, 0); g.endPoint = CGPointMake(0.5, 1);
    g.cornerRadius = 8; g.masksToBounds = YES;
    self.backgroundColor = [UIColor clearColor];
  }
  return self;
}
@end

// ---- Localization -------------------------------------------------------------------------------------------
// The source texts in the code are English or Italian. lang_xx.plist (xx = the iPhone language, English if unsupported)
// maps each source text to its translation; a text with no entry is shown as written.
NSString *WAT(NSString *s) {
  static NSDictionary *tbl = nil; static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSArray *supported = [NSArray arrayWithObjects:@"en", @"it", @"es", @"fr", @"de", @"pt", @"ru", @"tr", nil];
    NSString *lang = @"en";
    for (NSString *p in [NSLocale preferredLanguages]) {
      NSString *c = [[[p stringByReplacingOccurrencesOfString:@"_" withString:@"-"] componentsSeparatedByString:@"-"] objectAtIndex:0];
      if ([supported containsObject:c]) { lang = c; break; }
    }
    NSString *path = [[NSBundle mainBundle] pathForResource:[@"lang_" stringByAppendingString:lang] ofType:@"plist"];
    tbl = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
  });
  if (!s || !tbl) return s;
  NSString *t = [tbl objectForKey:s];
  return t ? t : s;
}

@implementation WAUI

+ (NSArray *)navColorNames { return [NSArray arrayWithObjects:WAT(@"Nero"), WAT(@"Blu classico"), WAT(@"Verde"), WAT(@"Viola"), WAT(@"Rosso"), WAT(@"Grigio"), nil]; }
+ (void)darkOverscrollFor:(UITableView *)tv {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, -1200, tv.bounds.size.width, 1200)];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth; v.backgroundColor = [UIColor blackColor]; v.userInteractionEnabled = NO;
  [tv insertSubview:v atIndex:0];
}
+ (UIColor *)navTint {
  if (1) return WAGreen();
  static const int rgb[6][3] = {{22, 22, 24}, {109, 132, 162}, {44, 120, 70}, {104, 78, 140}, {160, 48, 48}, {92, 96, 104}};
  NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:@"wa_navcolor"];
  int i = n ? [n intValue] : 0; if (i < 0 || i > 5) i = 0;
  return WA_RGB(rgb[i][0], rgb[i][1], rgb[i][2]);
}

static void ThemeWalk(UIViewController *vc, UIColor *tint, int depth) {
  if (!vc || depth > 8) return;
  if ([vc isKindOfClass:[UINavigationController class]]) { UINavigationController *n = (UINavigationController *)vc; n.navigationBar.tintColor = tint; for (UIViewController *c in n.viewControllers) ThemeWalk(c, tint, depth + 1); }
  if ([vc isKindOfClass:[UITabBarController class]]) for (UIViewController *c in ((UITabBarController *)vc).viewControllers) ThemeWalk(c, tint, depth + 1);
  if ([vc isKindOfClass:[UISplitViewController class]]) for (UIViewController *c in ((UISplitViewController *)vc).viewControllers) ThemeWalk(c, tint, depth + 1);
  if (vc.presentedViewController) ThemeWalk(vc.presentedViewController, tint, depth + 1);
}
+ (void)applyThemeEverywhere {
  { UIColor *g = WAGreen();                                                          // controls made from now on: the new accent colour
    [[UIToolbar appearance] setTintColor:g]; [[UISearchBar appearance] setTintColor:g]; [[UISegmentedControl appearance] setTintColor:g];
    [[UISwitch appearance] setOnTintColor:g]; [[UIProgressView appearance] setProgressTintColor:g];
    for (UIView *v in [WAAccentViews() allObjects]) v.layer.backgroundColor = [WABrandGreen() CGColor]; }   // and the ones on screen
  UIColor *tint = [self navTint];
  [[UINavigationBar appearance] setTintColor:tint];
  for (UIWindow *w in [UIApplication sharedApplication].windows) ThemeWalk(w.rootViewController, tint, 0);
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WAThemeChanged" object:nil];
}

+ (UIColor *)patternBase:(UIColor *)base stripeAlpha:(CGFloat)a stripeWhite:(BOOL)white {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(4, 4), YES, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  [base setFill];
  CGContextFillRect(c, CGRectMake(0, 0, 4, 4));
  [[UIColor colorWithRed:white ? 1 : 0 green:white ? 1 : 0 blue:white ? 1 : 0 alpha:a] setFill];
  CGContextFillRect(c, CGRectMake(0, 0, 4, 1));
  CGContextFillRect(c, CGRectMake(0, 0, 1, 4));
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return [UIColor colorWithPatternImage:img];
}

+ (UIColor *)linen {
  static UIColor *c = nil; static dispatch_once_t once;
  dispatch_once(&once, ^{ c = [self patternBase:WA_RGB(217, 213, 205) stripeAlpha:0.07 stripeWhite:NO]; });
  return c;
}
+ (UIColor *)darkLinen {
  static UIColor *c = nil; static dispatch_once_t once;
  dispatch_once(&once, ^{ c = [self patternBase:WA_RGB(35, 38, 43) stripeAlpha:0.08 stripeWhite:YES]; });
  return c;
}

+ (void)fillRect:(CGRect)r top:(UIColor *)t bottom:(UIColor *)b {
  CGFloat a[4] = {0, 0, 0, 1}, z[4] = {0, 0, 0, 1};
  [t getRed:&a[0] green:&a[1] blue:&a[2] alpha:&a[3]];
  [b getRed:&z[0] green:&z[1] blue:&z[2] alpha:&z[3]];
  CGFloat comps[8] = {a[0], a[1], a[2], a[3], z[0], z[1], z[2], z[3]};
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
  CGContextDrawLinearGradient(UIGraphicsGetCurrentContext(), g,
    CGPointMake(CGRectGetMinX(r), CGRectGetMinY(r)), CGPointMake(CGRectGetMinX(r), CGRectGetMaxY(r)), 0);
  CGGradientRelease(g);
  CGColorSpaceRelease(cs);
}

+ (CGFloat)tailWidth { return 6; }

// 50x40 point bubble with a pointer tail at the bottom corner. Tail side: right = outgoing, left = incoming.
// Cap insets keep the rounded corners and the tail in the fixed (unstretched) regions.
+ (UIImage *)bubbleTop:(UIColor *)top bottom:(UIColor *)bot border:(UIColor *)border tailRight:(BOOL)right round:(BOOL)rnd {
  CGFloat W = 50, H = 40, tw = [self tailWidth], r = rnd ? 15 : 4;   // classic iOS 6 look: almost square corners (or round)
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(W, H), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (!right) { CGContextTranslateCTM(c, W, 0); CGContextScaleCTM(c, -1, 1); }
  CGFloat x0 = 1, x1 = W - 1 - tw, y0 = 1, y1 = H - 1;
  UIBezierPath *p = [UIBezierPath bezierPath];
  [p moveToPoint:CGPointMake(x0 + r, y0)];
  [p addLineToPoint:CGPointMake(x1 - r, y0)];
  [p addArcWithCenter:CGPointMake(x1 - r, y0 + r) radius:r startAngle:-M_PI_2 endAngle:0 clockwise:YES];
  [p addLineToPoint:CGPointMake(x1, y1 - (rnd ? 16 : 14))];
  [p addCurveToPoint:CGPointMake(W - 1, y1) controlPoint1:CGPointMake(x1, y1 - 5) controlPoint2:CGPointMake(x1 + 1.5, y1 - 1.5)];
  [p addLineToPoint:CGPointMake(x0 + r, y1)];
  [p addArcWithCenter:CGPointMake(x0 + r, y1 - r) radius:r startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
  [p addLineToPoint:CGPointMake(x0, y0 + r)];
  [p addArcWithCenter:CGPointMake(x0 + r, y0 + r) radius:r startAngle:M_PI endAngle:M_PI * 1.5 clockwise:YES];
  [p closePath];
  CGContextSaveGState(c);
  [p addClip];
  [self fillRect:CGRectMake(0, 0, W, H) top:top bottom:bot];
  CGContextRestoreGState(c);
  [border setStroke];
  p.lineWidth = 1;
  [p stroke];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  UIEdgeInsets ins = rnd ? (right ? UIEdgeInsetsMake(16, 16, 17, 22) : UIEdgeInsetsMake(16, 22, 17, 16)) : (right ? UIEdgeInsetsMake(12, 10, 14, 18) : UIEdgeInsetsMake(12, 18, 14, 10));
  return [img resizableImageWithCapInsets:ins resizingMode:UIImageResizingModeStretch];
}

// Aero bubble colours: {top, bottom, border} RGB. The gloss is a separate layer in the cell (a gloss baked into a stretchable image shows up as a white line).
static const int kBub[10][9] = {
  {228,250,200, 198,238,152, 139,181,99}, {214,236,255, 150,198,246, 96,146,200}, {208,248,244, 130,224,214, 76,170,162},
  {234,220,255, 194,164,240, 140,112,190}, {255,222,238, 244,164,204, 196,110,152}, {255,232,200, 250,190,120, 200,140,70},
  {255,250,200, 246,226,120, 196,176,70}, {255,212,208, 240,140,132, 190,88,80}, {240,242,245, 200,205,212, 150,156,166},
  {255,255,255, 229,229,229, 184,184,184}};
+ (NSArray *)bubbleColorNames { return [NSArray arrayWithObjects:WAT(@"Verde"), WAT(@"Azzurro"), WAT(@"Turchese"), WAT(@"Viola"), WAT(@"Rosa"), WAT(@"Arancio"), WAT(@"Giallo"), WAT(@"Rosso"), WAT(@"Grigio"), WAT(@"Bianco"), nil]; }
static int BubIdx(BOOL out) {
  NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:out ? @"wa_bubout" : @"wa_bubin"];
  int i = n ? [n intValue] : (out ? 0 : 9); return i < 0 || i > 9 ? (out ? 0 : 9) : i;
}
+ (int)bubbleColorIndexOutgoing:(BOOL)out { return BubIdx(out); }
+ (void)setBubbleColorIndex:(int)i outgoing:(BOOL)out {
  [[NSUserDefaults standardUserDefaults] setInteger:i forKey:out ? @"wa_bubout" : @"wa_bubin"]; [[NSUserDefaults standardUserDefaults] synchronize];
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WABubbleColorChanged" object:nil];
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WAThemeChanged" object:nil];       // open chats redraw their bubbles right away
}
static NSString *sCurChat = nil;
+ (void)setCurrentChat:(NSString *)cid { sCurChat = [cid copy]; }
+ (int)chatBubbleIndex:(NSString *)cid outgoing:(BOOL)out {
  if (![cid length]) return -1;
  NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:[NSString stringWithFormat:@"wa_cb%@_%@", out ? @"o" : @"i", cid]];
  int i = n ? [n intValue] : -1; return i < 0 || i > 9 ? -1 : i;
}
+ (void)setChatBubbleIndex:(int)i outgoing:(BOOL)out forChat:(NSString *)cid {
  if (![cid length]) return;
  NSString *k = [NSString stringWithFormat:@"wa_cb%@_%@", out ? @"o" : @"i", cid];
  if (i < 0) [[NSUserDefaults standardUserDefaults] removeObjectForKey:k]; else [[NSUserDefaults standardUserDefaults] setInteger:i forKey:k];
  [[NSUserDefaults standardUserDefaults] synchronize];
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WABubbleColorChanged" object:nil];
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WAThemeChanged" object:nil];
}
+ (UIImage *)bubbleForOutgoing:(BOOL)out { int o = [self chatBubbleIndex:sCurChat outgoing:out]; return [self bubbleIndex:(o >= 0 ? o : BubIdx(out)) outgoing:out]; }
+ (UIImage *)trashIcon:(CGFloat)s color:(UIColor *)col {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(s, s), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  [col setFill]; [col setStroke];
  CGFloat u = s / 20.0;
  CGContextFillRect(c, CGRectMake(3 * u, 4 * u, 14 * u, 2 * u));                      // lid
  UIBezierPath *h = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(7.5 * u, 1.5 * u, 5 * u, 3 * u) cornerRadius:u]; h.lineWidth = 1.6 * u; [h stroke];   // handle
  UIBezierPath *b = [UIBezierPath bezierPath];                                         // body
  [b moveToPoint:CGPointMake(4.5 * u, 7.5 * u)]; [b addLineToPoint:CGPointMake(15.5 * u, 7.5 * u)];
  [b addLineToPoint:CGPointMake(14.5 * u, 18 * u)]; [b addLineToPoint:CGPointMake(5.5 * u, 18 * u)]; [b closePath]; [b fill];
  CGContextSetBlendMode(c, kCGBlendModeClear);
  CGFloat xs[3] = {7.6 * u, 10 * u, 12.4 * u}; int i;
  for (i = 0; i < 3; i++) CGContextFillRect(c, CGRectMake(xs[i] - 0.5 * u, 9.5 * u, 1.1 * u, 6.5 * u));
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return img;
}
+ (UIImage *)bubbleIndex:(int)i outgoing:(BOOL)out {
  return [self bubbleIndex:i outgoing:out round:[[NSUserDefaults standardUserDefaults] boolForKey:@"wa_bubround"]];
}
+ (UIImage *)bubbleIndex:(int)i outgoing:(BOOL)out round:(BOOL)round {
  {                                                                  // iMessage: green out, dark grey in, whatever preset was chosen
    static UIImage *im[2]; static uint32_t madeFor = 0xFFFFFFFF;                     // my bubbles in the accent colour (redrawn once when it changes)
    if (out && madeFor != WAAccentRGB()) { im[1] = nil; madeFor = WAAccentRGB(); }
    if (!im[out ? 1 : 0]) im[out ? 1 : 0] = WAMessageBubble(out ? WAGreen() : WAIncomingGray(), out);
    if (1) return im[out ? 1 : 0];
  }
  static UIImage *cache[2][2][10];
  int rs = round ? 1 : 0;
  if (i < 0 || i > 9) i = out ? 0 : 9;
  if (!cache[rs][out ? 1 : 0][i]) {
    const int *q = kBub[i];
    cache[rs][out ? 1 : 0][i] = [self bubbleTop:WA_RGB(q[0], q[1], q[2]) bottom:WA_RGB(q[3], q[4], q[5]) border:WA_RGB(q[6], q[7], q[8]) tailRight:out round:round];
  }
  return cache[rs][out ? 1 : 0][i];
}
+ (UIImage *)bubbleOutgoing { return [self bubbleForOutgoing:YES]; }
+ (UIImage *)bubbleIncoming { return [self bubbleForOutgoing:NO]; }

+ (UIImage *)sendButtonImage {
  CGSize sz = CGSizeMake(44, 30);
  UIGraphicsBeginImageContextWithOptions(sz, NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, 43, 29) cornerRadius:8];
  CGContextSaveGState(c);
  [p addClip];
  [self fillRect:CGRectMake(0, 0, 44, 30) top:WA_RGB(140, 195, 245) bottom:WA_RGB(31, 111, 208)];
  CGContextClipToRect(c, CGRectMake(0, 0, 44, 15));
  [self fillRect:CGRectMake(0, 0, 44, 15) top:[UIColor colorWithRed:1 green:1 blue:1 alpha:0.45] bottom:[UIColor colorWithRed:1 green:1 blue:1 alpha:0.05]];
  CGContextRestoreGState(c);
  [WA_RGB(27, 79, 147) setStroke];
  [p stroke];
  [[UIColor whiteColor] setFill];
  UIBezierPath *a = [UIBezierPath bezierPath];       // paper airplane
  [a moveToPoint:CGPointMake(11, 15)]; [a addLineToPoint:CGPointMake(34, 6)];
  [a addLineToPoint:CGPointMake(27, 24)]; [a addLineToPoint:CGPointMake(20, 18)]; [a closePath];
  [a fill];
  [WA_RGB(150, 190, 235) setFill];
  UIBezierPath *f = [UIBezierPath bezierPath];       // fold shading
  [f moveToPoint:CGPointMake(20, 18)]; [f addLineToPoint:CGPointMake(34, 6)]; [f addLineToPoint:CGPointMake(22, 24)]; [f closePath];
  [f fill];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return img;
}

+ (UIImage *)micImageActive:(BOOL)active {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(28, 28), NO, 0);
  UIColor *col = active ? WA_RGB(220, 40, 30) : WA_RGB(70, 86, 110);
  [col setFill]; [col setStroke];
  [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(10, 2, 8, 15) cornerRadius:4] fill];
  UIBezierPath *u = [UIBezierPath bezierPathWithArcCenter:CGPointMake(14, 12) radius:7.5 startAngle:0 endAngle:M_PI clockwise:YES];
  u.lineWidth = 2; [u stroke];
  [[UIBezierPath bezierPathWithRect:CGRectMake(13, 19.5, 2, 4)] fill];
  [[UIBezierPath bezierPathWithRect:CGRectMake(9, 23.5, 10, 2)] fill];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return img;
}

+ (UIView *)titleViewWithText:(NSString *)text {
  UIFont *f = [UIFont boldSystemFontOfSize:19];
  CGFloat tw = ceilf([text sizeWithFont:f].width);
  if (tw > 150) tw = 150;                       // stays clear of the back button and the right-hand buttons
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tw + 4, 30)];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, tw + 4, 30)];
  l.textAlignment = NSTextAlignmentCenter; l.lineBreakMode = NSLineBreakByTruncatingTail;
  l.text = text; l.font = f; l.textColor = [UIColor whiteColor]; l.backgroundColor = [UIColor clearColor];
  l.shadowColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.5]; l.shadowOffset = CGSizeMake(0, -1);
  [v addSubview:l];
  return v;
}

+ (UIImage *)avatarForName:(NSString *)name size:(CGFloat)s {
  static NSCache *cache = nil;
  if (!cache) { cache = [[NSCache alloc] init]; cache.countLimit = 120; }
  NSString *key = [NSString stringWithFormat:@"%@|%.0f", name ? name : @"", s];
  UIImage *hit = [cache objectForKey:key];
  if (hit) return hit;
  // Messages monogram: grey gradient filling the whole square (the views clip it round), white initials
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(s, s), YES, 0);
  [self fillRect:CGRectMake(0, 0, s, s) top:WA_RGB(166, 171, 184) bottom:WA_RGB(132, 137, 150)];
  NSMutableString *ini = [NSMutableString string];
  for (NSString *w in [[name ? name : @"" stringByReplacingOccurrencesOfString:@"~" withString:@""] componentsSeparatedByString:@" "]) {
    if (![w length] || [ini length] >= 2) continue;
    unichar ch = [w characterAtIndex:0];
    if ([[NSCharacterSet letterCharacterSet] characterIsMember:ch]) [ini appendString:[[w substringToIndex:1] uppercaseString]];
  }
  UIFont *f = [UIFont systemFontOfSize:s * 0.42f weight:UIFontWeightSemibold];
  if (![ini length]) {                                                          // no letters (a number): the person silhouette
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(s * 0.34f, s * 0.2f, s * 0.32f, s * 0.32f)] fill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(s * 0.17f, s * 0.58f, s * 0.66f, s * 0.6f)] fill];
  } else {
    NSDictionary *at = [NSDictionary dictionaryWithObjectsAndKeys:f, NSFontAttributeName, [UIColor whiteColor], NSForegroundColorAttributeName, nil];
    CGSize ts = [ini sizeWithAttributes:at];
    [ini drawAtPoint:CGPointMake((s - ts.width) / 2, (s - ts.height) / 2) withAttributes:at];
  }
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  if (img) [cache setObject:img forKey:key];
  return img;
}

+ (UIImage *)tabIcon:(int)w {
  if (w == 4) {                                                       // the supplied handset artwork (alpha mask)
    static UIImage *ci = nil;
    if (!ci) { NSString *pp = [[NSBundle mainBundle] pathForResource:@"tab_calls" ofType:@"png"]; UIImage *raw = pp ? [UIImage imageWithContentsOfFile:pp] : nil; if (raw) ci = [UIImage imageWithCGImage:raw.CGImage scale:2 orientation:UIImageOrientationUp]; }
    if (ci) return ci;
  }
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  [[UIColor blackColor] setFill];
  [[UIColor blackColor] setStroke];
  if (w == 0) {          // chat bubble
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3, 5, 24, 17) cornerRadius:6] fill];
    UIBezierPath *t = [UIBezierPath bezierPath];
    [t moveToPoint:CGPointMake(9, 20)]; [t addLineToPoint:CGPointMake(8, 27)]; [t addLineToPoint:CGPointMake(16, 20)];
    [t fill];
  } else if (w == 1) {   // contacts
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(10, 3, 10, 10)] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(5, 15, 20, 11) cornerRadius:5] fill];
  } else if (w == 2) {   // gear: eight trapezoid teeth around a body with a centre hole
    UIBezierPath *g = [UIBezierPath bezierPath]; int i;
    for (i = 0; i < 8; i++) {
      CGFloat a0 = i * M_PI / 4, tw = 0.20, bw = 0.31, ro = 14, ri = 10.2;
      CGPoint p1 = CGPointMake(15 + ri * cos(a0 - bw), 15 + ri * sin(a0 - bw)), p2 = CGPointMake(15 + ro * cos(a0 - tw), 15 + ro * sin(a0 - tw));
      CGPoint p3 = CGPointMake(15 + ro * cos(a0 + tw), 15 + ro * sin(a0 + tw)), p4 = CGPointMake(15 + ri * cos(a0 + bw), 15 + ri * sin(a0 + bw));
      if (i == 0) [g moveToPoint:p1]; else [g addLineToPoint:p1];
      [g addLineToPoint:p2]; [g addLineToPoint:p3]; [g addLineToPoint:p4];
      [g addArcWithCenter:CGPointMake(15, 15) radius:ri startAngle:a0 + bw endAngle:a0 + M_PI / 4 - bw clockwise:YES];
    }
    [g closePath];
    [g appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(10.2, 10.2, 9.6, 9.6)]];
    g.usesEvenOddFillRule = YES; [g fill];
  } else if (w == 4) {   // calls: phone handset
    CGContextTranslateCTM(c, 1, 1);
    WADrawHandset();
  } else if (w == 5) {   // status: ring made of three arcs around a solid dot
    int i; for (i = 0; i < 3; i++) {
      CGFloat a0 = -M_PI / 2 + i * 2 * M_PI / 3 + 0.22;
      UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:CGPointMake(15, 15) radius:11.5 startAngle:a0 endAngle:a0 + 2 * M_PI / 3 - 0.44 clockwise:YES];
      arc.lineWidth = 3; arc.lineCapStyle = kCGLineCapRound; [arc stroke];
    }
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(9.5, 9.5, 11, 11)] fill];
  } else {               // profile: person inside a ring
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 24, 24)];
    ring.lineWidth = 2.2; [ring stroke];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(10.5, 7.5, 9, 9)] fill];
    CGContextSaveGState(c); [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(5, 5, 20, 20)] addClip];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(6.5, 18, 17, 14)] fill];
    CGContextRestoreGState(c);
  }
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return img;
}

+ (UIImage *)scaled:(UIImage *)img max:(CGFloat)m {
  CGSize s = img.size;
  CGFloat sc = MIN(1.0, m / MAX(s.width, s.height));
  if (sc >= 1.0) return img;
  CGSize n = CGSizeMake(floorf(s.width * sc), floorf(s.height * sc));
  UIGraphicsBeginImageContextWithOptions(n, NO, 1.0);
  [img drawInRect:CGRectMake(0, 0, n.width, n.height)];
  UIImage *o = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return o;
}

+ (NSString *)clock:(NSDate *)d {
  static NSDateFormatter *f = nil; static dispatch_once_t once;
  dispatch_once(&once, ^{ f = [[NSDateFormatter alloc] init]; [f setDateStyle:NSDateFormatterNoStyle]; [f setTimeStyle:NSDateFormatterShortStyle]; });
  return [f stringFromDate:d ? d : [NSDate date]];
}

+ (void)alert:(NSString *)msg {
  UIAlertView *a = [[UIAlertView alloc] initWithTitle:nil message:msg delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
  [a show];
}

#pragma mark - Chat chrome (wallpaper, ticks, input bar, header icons)

// Text follows the system text size (Settings > Display & Brightness > Text Size), as in Messages.
+ (CGFloat)fs:(CGFloat)size {
  static CGFloat k = 0; static NSString *lastCat = nil;
  NSString *cat = [UIApplication sharedApplication].preferredContentSizeCategory;
  if (!k || ![cat isEqualToString:lastCat]) {
    lastCat = cat;
    k = [UIFont preferredFontForTextStyle:UIFontTextStyleBody].pointSize / 17.0f;
    k = MAX(0.82f, MIN(1.4f, k));
  }
  return roundf(size * k * ((UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 1.1f : 1));
}

// Original tiled doodle wallpaper (drawn in code, no third-party artwork): faint line icons on warm beige.
+ (UIColor *)chatWallpaper {
  if (1) return [UIColor blackColor];                              // true black behind the bubbles, like Messages
  static UIColor *col = nil; static dispatch_once_t once;
  dispatch_once(&once, ^{
    const CGFloat T = 150;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(T, T), YES, 0);
    CGContextRef g = UIGraphicsGetCurrentContext();
    [WA_RGB(226, 219, 205) setFill];
    CGContextFillRect(g, CGRectMake(0, 0, T, T));
    UIColor *ink = [UIColor colorWithRed:0.42 green:0.37 blue:0.29 alpha:0.17];
    [ink setStroke]; [ink setFill];
    CGContextSetLineWidth(g, 1.4);
    CGContextSetLineCap(g, kCGLineCapRound);
    CGContextSetLineJoin(g, kCGLineJoinRound);
    // type, x, y, size, rotation
    static const CGFloat it[][5] = {
      {1, 24, 26, 18, 0.3}, {0, 76, 20, 13, 0}, {2, 124, 30, 18, -0.3},
      {4, 28, 76, 14, 0.4}, {3, 80, 72, 26, 0}, {5, 126, 88, 28, 0},
      {7, 22, 126, 18, -0.5}, {6, 72, 126, 18, 0.4}, {8, 120, 128, 16, 0}, {0, 50, 104, 7, 0}
    };
    for (int i = 0; i < 10; i++) {
      int type = (int)it[i][0]; CGFloat x = it[i][1], y = it[i][2], sz = it[i][3], rot = it[i][4];
      CGContextSaveGState(g);
      CGContextTranslateCTM(g, x, y);
      CGContextRotateCTM(g, rot);
      UIBezierPath *p = [UIBezierPath bezierPath];
      p.lineWidth = 1.4; p.lineCapStyle = kCGLineCapRound; p.lineJoinStyle = kCGLineJoinRound;
      CGFloat r = sz / 2;
      switch (type) {
        case 0: p = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r, -r, sz, sz)]; p.lineWidth = 1.4; [p stroke]; break;
        case 1:
          for (int k = 0; k < 5; k++) {
            CGFloat a = -M_PI_2 + k * 4 * M_PI / 5;
            CGPoint pt = CGPointMake(cosf(a) * r, sinf(a) * r);
            if (k == 0) [p moveToPoint:pt]; else [p addLineToPoint:pt];
          }
          [p closePath]; [p stroke]; break;
        case 2:
          [p moveToPoint:CGPointMake(0, r * 0.9)];
          [p addCurveToPoint:CGPointMake(0, -r * 0.35) controlPoint1:CGPointMake(-r * 1.5, r * 0.1) controlPoint2:CGPointMake(-r * 0.9, -r * 1.0)];
          [p addCurveToPoint:CGPointMake(0, r * 0.9) controlPoint1:CGPointMake(r * 0.9, -r * 1.0) controlPoint2:CGPointMake(r * 1.5, r * 0.1)];
          [p stroke]; break;
        case 3:
          p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(-r, -r * 0.7, sz, sz * 0.62) cornerRadius:5];
          [p moveToPoint:CGPointMake(-r * 0.5, r * -0.08)]; [p addLineToPoint:CGPointMake(-r * 0.6, r * 0.5)]; [p addLineToPoint:CGPointMake(-r * 0.1, r * -0.08)];
          p.lineWidth = 1.4; [p stroke]; break;
        case 4:
          [p moveToPoint:CGPointMake(-r, 0)]; [p addLineToPoint:CGPointMake(r, 0)];
          [p moveToPoint:CGPointMake(0, -r)]; [p addLineToPoint:CGPointMake(0, r)]; [p stroke]; break;
        case 5:
          for (int k = 0; k <= 20; k++) {
            CGPoint pt = CGPointMake(-r + sz * k / 20.0, sinf(k * 0.7) * 4);
            if (k == 0) [p moveToPoint:pt]; else [p addLineToPoint:pt];
          }
          [p stroke]; break;
        case 6:
          [p moveToPoint:CGPointMake(0, -r)]; [p addLineToPoint:CGPointMake(r, r * 0.8)]; [p addLineToPoint:CGPointMake(-r, r * 0.8)];
          [p closePath]; [p stroke]; break;
        case 7:
          [p addArcWithCenter:CGPointZero radius:r startAngle:M_PI * 0.25 endAngle:M_PI * 1.75 clockwise:YES];
          [p addArcWithCenter:CGPointMake(r * 0.45, 0) radius:r * 0.78 startAngle:M_PI * 1.65 endAngle:M_PI * 0.35 clockwise:NO];
          [p closePath]; [p stroke]; break;
        default:
          for (int k = 0; k < 3; k++) [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r + k * (r * 0.95), -2, 4, 4)] fill];
      }
      CGContextRestoreGState(g);
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    col = [UIColor colorWithPatternImage:img];
  });
  return col;
}

+ (UIImage *)ticksForState:(WAMsgState)st {
  static UIImage *cache[4];
  if (cache[st]) return cache[st];
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(20, 12), NO, 0);
  UIColor *col = (st == WAMsgRead) ? WA_RGB(40, 150, 240) : WA_RGB(128, 134, 140);
  [col setStroke];
  if (st == WAMsgSending) {
    UIBezierPath *c = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(10.5, 1.5, 9, 9)];
    c.lineWidth = 1.2; [c stroke];
    UIBezierPath *h = [UIBezierPath bezierPath];
    [h moveToPoint:CGPointMake(15, 3.5)]; [h addLineToPoint:CGPointMake(15, 6)]; [h addLineToPoint:CGPointMake(17, 7)];
    h.lineWidth = 1.2; [h stroke];
  } else {
    for (int k = (st == WAMsgSent ? 1 : 0); k < 2; k++) {
      CGFloat ox = k * 4.5;
      UIBezierPath *t = [UIBezierPath bezierPath];
      [t moveToPoint:CGPointMake(1 + ox, 6.5)]; [t addLineToPoint:CGPointMake(4.4 + ox, 10)]; [t addLineToPoint:CGPointMake(10.8 + ox, 1.8)];
      t.lineWidth = 1.8; t.lineCapStyle = kCGLineCapRound; t.lineJoinStyle = kCGLineJoinRound;
      [t stroke];
    }
  }
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  cache[st] = img;
  return img;
}

// Messages play button: a dark see-through disc with a white rounded triangle, no rim.
+ (UIImage *)playBadge {
  static UIImage *i = nil;
  if (i) return i;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(52, 52), NO, 0);
  [[UIColor colorWithWhite:0.12f alpha:0.62f] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 52, 52)] fill];
  UIBezierPath *t = [UIBezierPath bezierPath];
  [t moveToPoint:CGPointMake(21, 16)]; [t addLineToPoint:CGPointMake(21, 36)]; [t addLineToPoint:CGPointMake(37, 26)]; [t closePath];
  t.lineJoinStyle = kCGLineJoinRound; t.lineWidth = 3.5f;
  [[UIColor whiteColor] setFill]; [[UIColor whiteColor] setStroke]; [t fill]; [t stroke];
  i = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return i;
}

// While a photo or video is not here yet: a dark grey tile with a faint picture outline (instead of the map tile).
+ (UIImage *)mediaPlaceholderSize:(CGSize)sz {
  UIGraphicsBeginImageContextWithOptions(sz, YES, 0);
  [WA_RGB(38, 38, 41) setFill]; UIRectFill(CGRectMake(0, 0, sz.width, sz.height));
  CGFloat w = 46, h = 36, x = (sz.width - w) / 2, y = (sz.height - h) / 2;
  UIColor *ink = [UIColor colorWithWhite:1 alpha:0.28f];
  [ink setStroke]; [ink setFill];
  UIBezierPath *fr = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, w, h) cornerRadius:6]; fr.lineWidth = 2; [fr stroke];
  UIBezierPath *mt = [UIBezierPath bezierPath];
  [mt moveToPoint:CGPointMake(x + 5, y + h - 6)]; [mt addLineToPoint:CGPointMake(x + 17, y + 16)]; [mt addLineToPoint:CGPointMake(x + 26, y + 25)];
  [mt addLineToPoint:CGPointMake(x + 32, y + 19)]; [mt addLineToPoint:CGPointMake(x + w - 5, y + h - 6)]; [mt closePath]; [mt fill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x + w - 16, y + 7, 7, 7)] fill];
  UIImage *im = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return im;
}

+ (UIImage *)pillImage {
  static UIImage *i = nil;
  if (i) return i;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
  UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, 29, 29) cornerRadius:6];
  [[UIColor whiteColor] setFill]; [p fill];
  [WA_RGB(176, 180, 186) setStroke]; p.lineWidth = 1; [p stroke];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  i = [img resizableImageWithCapInsets:UIEdgeInsetsMake(8, 8, 8, 8) resizingMode:UIImageResizingModeStretch];
  return i;
}

+ (UIImage *)stickerButtonImage {
  static UIImage *i = nil;
  if (i) return i;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(32, 32), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 1, 30, 30) cornerRadius:7];
  CGContextSaveGState(c); [p addClip];
  [self fillRect:CGRectMake(0, 0, 32, 32) top:WA_RGB(172, 190, 214) bottom:WA_RGB(88, 112, 150)];
  CGContextRestoreGState(c);
  [WA_RGB(70, 90, 124) setStroke]; p.lineWidth = 1; [p stroke];
  // white sticker with a peeled bottom-right corner
  CGContextSaveGState(c);
  CGContextSetShadowWithColor(c, CGSizeMake(0, 1), 1.5, [UIColor colorWithWhite:0 alpha:0.35].CGColor);
  [[UIColor whiteColor] setFill];
  UIBezierPath *s = [UIBezierPath bezierPath];
  [s moveToPoint:CGPointMake(10, 6)]; [s addLineToPoint:CGPointMake(22, 6)]; [s addQuadCurveToPoint:CGPointMake(26, 10) controlPoint:CGPointMake(26, 6)];
  [s addLineToPoint:CGPointMake(26, 18)]; [s addLineToPoint:CGPointMake(18, 26)]; [s addLineToPoint:CGPointMake(10, 26)];
  [s addQuadCurveToPoint:CGPointMake(6, 22) controlPoint:CGPointMake(6, 26)]; [s addLineToPoint:CGPointMake(6, 10)]; [s addQuadCurveToPoint:CGPointMake(10, 6) controlPoint:CGPointMake(6, 6)];
  [s closePath]; [s fill];
  CGContextRestoreGState(c);
  // folded corner
  UIBezierPath *f = [UIBezierPath bezierPath];
  [f moveToPoint:CGPointMake(26, 18)]; [f addLineToPoint:CGPointMake(18, 26)]; [f addLineToPoint:CGPointMake(18, 20.5)]; [f addQuadCurveToPoint:CGPointMake(20.5, 18) controlPoint:CGPointMake(18, 18)]; [f closePath];
  [WA_RGB(196, 206, 222) setFill]; [f fill];
  // face
  [WA_RGB(70, 90, 124) setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(11, 11.5, 3, 3.4)] fill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(18, 11.5, 3, 3.4)] fill];
  UIBezierPath *m = [UIBezierPath bezierPath]; m.lineWidth = 1.6; m.lineCapStyle = kCGLineCapRound;
  [m moveToPoint:CGPointMake(11, 17.5)]; [m addQuadCurveToPoint:CGPointMake(21, 17.5) controlPoint:CGPointMake(16, 23)];
  [WA_RGB(70, 90, 124) setStroke]; [m stroke];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  i = img;
  return i;
}

+ (UIImage *)attachButtonImage {
  static UIImage *i = nil;
  if (i) return i;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(32, 32), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 1, 30, 30) cornerRadius:7];
  CGContextSaveGState(c);
  [p addClip];
  [self fillRect:CGRectMake(0, 0, 32, 32) top:WA_RGB(172, 190, 214) bottom:WA_RGB(88, 112, 150)];
  CGContextRestoreGState(c);
  [WA_RGB(70, 90, 124) setStroke]; p.lineWidth = 1; [p stroke];
  [[UIColor whiteColor] setFill];
  UIBezierPath *a = [UIBezierPath bezierPath];
  [a moveToPoint:CGPointMake(16, 7)]; [a addLineToPoint:CGPointMake(24, 16)]; [a addLineToPoint:CGPointMake(19, 16)];
  [a addLineToPoint:CGPointMake(19, 25)]; [a addLineToPoint:CGPointMake(13, 25)]; [a addLineToPoint:CGPointMake(13, 16)];
  [a addLineToPoint:CGPointMake(8, 16)]; [a closePath];
  [a fill];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  i = img;
  return i;
}

+ (UIImage *)navIcon:(int)which {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(28, 28), NO, 0);
  [[UIColor whiteColor] setFill]; [[UIColor whiteColor] setStroke];
  if (which == 0) {            // handset
    if (!WADrawHandsetArt(28, [UIColor whiteColor])) WADrawHandset();
  } else if (which == 1) {     // video camera
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 8, 16, 13) cornerRadius:3] fill];
    UIBezierPath *t = [UIBezierPath bezierPath];
    [t moveToPoint:CGPointMake(19.5, 12)]; [t addLineToPoint:CGPointMake(26, 8)]; [t addLineToPoint:CGPointMake(26, 21)]; [t addLineToPoint:CGPointMake(19.5, 17)];
    [t closePath]; [t fill];
  } else {                     // info
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 22, 22)];
    ring.lineWidth = 2; [ring stroke];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(12.4, 7.2, 3.4, 3.4)] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(12.5, 12, 3, 9) cornerRadius:1] fill];
  }
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return img;
}

+ (NSInteger)daysAgo:(NSDate *)d {
  NSCalendar *cal = [NSCalendar currentCalendar];
  unsigned u = NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit;
  NSDate *a = [cal dateFromComponents:[cal components:u fromDate:d]];
  NSDate *b = [cal dateFromComponents:[cal components:u fromDate:[NSDate date]]];
  if (!a || !b) return 99;
  return (NSInteger)floor([b timeIntervalSinceDate:a] / 86400.0 + 0.5);
}

+ (NSString *)listDate:(NSDate *)d {
  if (!d) return @"";
  NSInteger n = [self daysAgo:d];
  static NSDateFormatter *wd = nil, *full = nil;
  if (!wd) {
    wd = [[NSDateFormatter alloc] init]; [wd setDateFormat:@"EEEE"];
    full = [[NSDateFormatter alloc] init]; [full setDateFormat:@"dd/MM/yyyy"];
  }
  if (n <= 0) return [self clock:d];
  if (n == 1) return WAT(@"Yesterday");
  if (n < 7) return [wd stringFromDate:d];
  return [full stringFromDate:d];
}

+ (NSString *)lastSeen:(NSDate *)d {
  if (!d) return @"";
  NSInteger n = [self daysAgo:d];
  static NSDateFormatter *f = nil;
  if (!f) { f = [[NSDateFormatter alloc] init]; [f setDateFormat:@"dd/MM/yy"]; }
  if (n <= 0) return [NSString stringWithFormat:WAT(@"visto alle %@"), [self clock:d]];
  if (n == 1) return [NSString stringWithFormat:WAT(@"visto ieri %@"), [self clock:d]];
  return [NSString stringWithFormat:WAT(@"visto %@ %@"), [f stringFromDate:d], [self clock:d]];
}

#pragma mark - Skeuomorphic helpers

// Speech bubble with a white X, used for "message not compatible" bubbles.
+ (UIImage *)unsupportedIcon {
  static UIImage *i = nil;
  if (i) return i;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(34, 32), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 1, 32, 24) cornerRadius:4];
  [p moveToPoint:CGPointMake(7, 25)]; [p addLineToPoint:CGPointMake(6, 31)]; [p addLineToPoint:CGPointMake(15, 25)];
  CGContextSaveGState(c);
  [p addClip];
  [self fillRect:CGRectMake(0, 0, 34, 32) top:WA_RGB(104, 148, 204) bottom:WA_RGB(52, 100, 170)];
  CGContextRestoreGState(c);
  [WA_RGB(40, 80, 140) setStroke]; p.lineWidth = 1; [p stroke];
  [[UIColor whiteColor] setStroke];
  UIBezierPath *x = [UIBezierPath bezierPath];
  [x moveToPoint:CGPointMake(11, 7)]; [x addLineToPoint:CGPointMake(23, 19)];
  [x moveToPoint:CGPointMake(23, 7)]; [x addLineToPoint:CGPointMake(11, 19)];
  x.lineWidth = 3.4; x.lineCapStyle = kCGLineCapRound; [x stroke];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  i = img;
  return i;
}

// Glossy, stretchable rounded button background (green / red / blue / grey).
+ (UIImage *)glossyButtonTop:(UIColor *)top bottom:(UIColor *)bottom border:(UIColor *)border {
  CGFloat W = 30, H = 44;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(W, H), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, W - 1, H - 1) cornerRadius:9];
  CGContextSaveGState(c);
  [p addClip];
  [self fillRect:CGRectMake(0, 0, W, H) top:top bottom:bottom];
  // No gloss baked into the stretchable image: a stretched gloss edge showed up as a white line. The gloss is a separate gradient layer (see glossyButton:).
  CGContextRestoreGState(c);
  [border setStroke]; p.lineWidth = 1; [p stroke];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return [img resizableImageWithCapInsets:UIEdgeInsetsMake(12, 12, 12, 12) resizingMode:UIImageResizingModeStretch];
}

+ (UIButton *)glossyButton:(NSString *)title top:(UIColor *)top bottom:(UIColor *)bottom border:(UIColor *)border frame:(CGRect)f {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
  b.frame = f;
  [b setBackgroundImage:[self glossyButtonTop:top bottom:bottom border:border] forState:UIControlStateNormal];
  [b setTitle:title forState:UIControlStateNormal];
  b.titleLabel.font = [UIFont boldSystemFontOfSize:[self fs:17]];
  b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  b.titleLabel.shadowOffset = CGSizeMake(0, -1);
  [b setTitleShadowColor:[UIColor colorWithRed:0 green:0 blue:0 alpha:0.45] forState:UIControlStateNormal];
  [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  b.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
  WAGlossView *g = [[WAGlossView alloc] initWithFrame:CGRectMake(1, 1, f.size.width - 2, floorf((f.size.height - 2) / 2))];
  g.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  g.userInteractionEnabled = NO;
  [b insertSubview:g atIndex:0];
  return b;
}

// Embossed "leather" panel used on the welcome / pairing screens.
+ (UIImage *)panelImage {
  static UIImage *i = nil;
  if (i) return i;
  CGFloat W = 40, H = 40;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(W, H), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 1, W - 2, H - 2) cornerRadius:12];
  CGContextSaveGState(c);
  CGContextSetShadowWithColor(c, CGSizeMake(0, 2), 4, [[UIColor colorWithRed:0 green:0 blue:0 alpha:0.55] CGColor]);
  [WA_RGB(244, 241, 232) setFill];
  [p fill];
  CGContextRestoreGState(c);
  CGContextSaveGState(c);
  [p addClip];
  [self fillRect:CGRectMake(0, 0, W, H) top:WA_RGB(252, 250, 244) bottom:WA_RGB(226, 222, 210)];
  CGContextRestoreGState(c);
  [WA_RGB(120, 114, 100) setStroke]; p.lineWidth = 1; [p stroke];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  i = [img resizableImageWithCapInsets:UIEdgeInsetsMake(16, 16, 16, 16) resizingMode:UIImageResizingModeStretch];
  return i;
}

// Placeholder map tile (grid + roads + pin) while the real MapKit preview loads or when it cannot.
+ (UIImage *)mapPlaceholderSize:(CGSize)sz {
  UIGraphicsBeginImageContextWithOptions(sz, YES, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  [WA_RGB(232, 228, 216) setFill]; CGContextFillRect(c, CGRectMake(0, 0, sz.width, sz.height));
  [WA_RGB(250, 248, 240) setStroke]; CGContextSetLineWidth(c, 6);
  for (CGFloat x = 20; x < sz.width; x += 58) { CGContextMoveToPoint(c, x, 0); CGContextAddLineToPoint(c, x + 18, sz.height); }
  for (CGFloat y = 24; y < sz.height; y += 44) { CGContextMoveToPoint(c, 0, y); CGContextAddLineToPoint(c, sz.width, y - 10); }
  CGContextStrokePath(c);
  CGFloat px = sz.width / 2, py = sz.height / 2;
  [WA_RGB(210, 56, 48) setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(px - 8, py - 26, 16, 16)] fill];
  UIBezierPath *t = [UIBezierPath bezierPath];
  [t moveToPoint:CGPointMake(px - 7, py - 14)]; [t addLineToPoint:CGPointMake(px, py)]; [t addLineToPoint:CGPointMake(px + 7, py - 14)];
  [t fill];
  [[UIColor whiteColor] setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(px - 3, py - 21, 6, 6)] fill];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return img;
}
@end

#pragma mark - Emoji newer than iOS 6

BOOL gWARecording = NO;
static BOOL EmojiOK(UTF32Char cp) {
  if (cp >= 0x1F1E6 && cp <= 0x1F1FF) return YES;
  static CTFontRef f = NULL; static NSMutableDictionary *seen = nil; static dispatch_once_t once;
  dispatch_once(&once, ^{ f = CTFontCreateWithName(CFSTR("AppleColorEmoji"), 14, NULL); seen = [NSMutableDictionary dictionary]; });
  NSNumber *k = [NSNumber numberWithUnsignedInt:cp]; NSNumber *hit = [seen objectForKey:k]; if (hit) return [hit boolValue];
  UniChar ch[2]; CGGlyph g[2] = {0, 0};
  ch[0] = (UniChar)(0xD800 + ((cp - 0x10000) >> 10)); ch[1] = (UniChar)(0xDC00 + ((cp - 0x10000) & 0x3FF));
  BOOL ok = f ? (CTFontGetGlyphsForCharacters(f, ch, g, 2) && g[0] != 0) : YES;
  [seen setObject:[NSNumber numberWithBool:ok] forKey:k];
  return ok;
}
@implementation WAUI (Emoji)

// Emoji newer than the phone's font (iOS 12 knows Unicode 11): drawn as pictures in the iOS style (emoji-data's Apple set,
// Twemoji as fallback), downloaded once into Documents/Emoji and read from there afterwards. Returns nil when the text needs none.
static NSString *WAEmojiDir(void) {
  NSString *d = [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0] stringByAppendingPathComponent:@"Emoji"];
  static BOOL sChecked;
  if (!sChecked) {                                                                   // pictures saved before they were evened out: fetched again
    sChecked = YES;
    NSString *mark = [d stringByAppendingPathComponent:@".v3"];          // v3: 160px pictures (sharp when shown big)
    if (![[NSFileManager defaultManager] fileExistsAtPath:mark]) { [[NSFileManager defaultManager] removeItemAtPath:d error:NULL]; [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:NULL]; [[NSData data] writeToFile:mark atomically:YES]; }
  }
  [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:NULL];
  return d;
}
// The two sources draw with different margins: trims each picture to its visible part and centres it at the
// same share of the square as Apple's own emoji glyph (about 90 %), so every picture matches the system emoji.
static NSData *WAEvenEmoji(NSData *png) {
  UIImage *im = [UIImage imageWithData:png]; CGImageRef cg = im.CGImage;
  if (!cg) return png;
  size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
  if (w < 8 || h < 8 || w > 512 || h > 512) return png;
  unsigned char *px = calloc(w * h * 4, 1);
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(px, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(cs);
  if (!c) { free(px); return png; }
  CGContextDrawImage(c, CGRectMake(0, 0, w, h), cg);
  long x0 = w, y0 = h, x1 = -1, y1 = -1, x, y;
  for (y = 0; y < (long)h; y++) for (x = 0; x < (long)w; x++) if (px[(y * w + x) * 4 + 3] > 12) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
  CGContextRelease(c); free(px);
  if (x1 < x0 || y1 < y0) return png;
  CGImageRef crop = CGImageCreateWithImageInRect(cg, CGRectMake(x0, y0, x1 - x0 + 1, y1 - y0 + 1));     // bitmap rows run top-down here, like the image
  if (!crop) return png;
  CGFloat S = 160, art = S * 0.9f, cw = x1 - x0 + 1, ch = y1 - y0 + 1, k = art / MAX(cw, ch);
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(S, S), NO, 1);
  CGContextSetInterpolationQuality(UIGraphicsGetCurrentContext(), kCGInterpolationHigh);
  [[UIImage imageWithCGImage:crop] drawInRect:CGRectMake((S - cw * k) / 2, (S - ch * k) / 2, cw * k, ch * k)];
  UIImage *out = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  CGImageRelease(crop);
  NSData *r = out ? UIImagePNGRepresentation(out) : nil;
  return [r length] ? r : png;
}
static NSString *WATwemojiName(NSString *cluster, BOOL keepFE0F) {
  NSMutableArray *parts = [NSMutableArray array]; NSUInteger i, n = [cluster length];
  for (i = 0; i < n; i++) {
    unichar c = [cluster characterAtIndex:i]; UTF32Char cp = c;
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n) { unichar lo = [cluster characterAtIndex:i + 1]; cp = 0x10000 + (((UTF32Char)c - 0xD800) << 10) + ((UTF32Char)lo - 0xDC00); i++; }
    if (cp == 0xFE0F && !keepFE0F) continue;
    [parts addObject:[NSString stringWithFormat:@"%x", (unsigned)cp]];
  }
  return [parts componentsJoinedByString:@"-"];
}
static BOOL WAClusterMissing(NSString *cluster) {
  NSUInteger i, n = [cluster length];
  for (i = 0; i + 1 < n; i++) {
    unichar c = [cluster characterAtIndex:i];
    if (c >= 0xD83C && c <= 0xD83E) { unichar lo = [cluster characterAtIndex:i + 1]; if (lo < 0xDC00 || lo > 0xDFFF) continue;
      UTF32Char cp = 0x10000 + (((UTF32Char)c - 0xD800) << 10) + ((UTF32Char)lo - 0xDC00);
      if (!(cp >= 0x1F3FB && cp <= 0x1F3FF) && !EmojiOK(cp)) return YES; i++; }
  }
  return NO;
}
static NSMutableSet *sEmojiBusy;
static void WAFetchTwemoji(NSString *cluster) {
  NSString *name = WATwemojiName(cluster, [cluster rangeOfString:@"\u200d"].location != NSNotFound);
  if (!sEmojiBusy) sEmojiBusy = [NSMutableSet set];
  if ([sEmojiBusy containsObject:name]) return;
  [sEmojiBusy addObject:name];
  NSString *alt = WATwemojiName(cluster, NO), *path = [WAEmojiDir() stringByAppendingPathComponent:[WATwemojiName(cluster, NO) stringByAppendingString:@".png"]];
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
    NSData *d = nil;
    NSString *full = WATwemojiName(cluster, YES);
    NSArray *urls = [NSArray arrayWithObjects:                                      // the iOS look first (emoji-data's Apple set, 160px), Twemoji if it has none
      [NSString stringWithFormat:@"https://raw.githubusercontent.com/iamcal/emoji-data/master/img-apple-160/%@.png", full],
      [NSString stringWithFormat:@"https://raw.githubusercontent.com/iamcal/emoji-data/master/img-apple-160/%@.png", alt],
      [NSString stringWithFormat:@"https://cdn.jsdelivr.net/npm/emoji-datasource-apple@16.0.0/img/apple/64/%@.png", full],
      [NSString stringWithFormat:@"https://cdn.jsdelivr.net/npm/emoji-datasource-apple@16.0.0/img/apple/64/%@.png", alt],
      [NSString stringWithFormat:@"https://cdn.jsdelivr.net/gh/jdecked/twemoji@16.0.1/assets/72x72/%@.png", name],
      [NSString stringWithFormat:@"https://cdn.jsdelivr.net/gh/jdecked/twemoji@16.0.1/assets/72x72/%@.png", alt],
      // Emoji 17 (e.g. distorted face) is only drawn by Google so far: Noto Color Emoji as the last source
      [NSString stringWithFormat:@"https://cdn.jsdelivr.net/gh/googlefonts/noto-emoji@main/png/128/emoji_u%@.png", [alt stringByReplacingOccurrencesOfString:@"-" withString:@"_"]], nil];
    for (NSString *us in urls) {
      NSURL *u = [NSURL URLWithString:us];
      NSHTTPURLResponse *r = nil; NSData *got = [NSURLConnection sendSynchronousRequest:[NSURLRequest requestWithURL:u cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:20] returningResponse:&r error:NULL];
      if ([r statusCode] == 200 && [got length] > 32) { d = got; break; }
    }
    if (d) { d = WAEvenEmoji(d); [d writeToFile:path atomically:YES]; }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (d) [[NSNotificationCenter defaultCenter] postNotificationName:@"WAStoreChanged" object:nil];
    });
  });
}
static NSDictionary *WAEmojiNames(void);
+ (NSAttributedString *)emojiAttributed:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
  if (!text || [[[UIDevice currentDevice] systemVersion] floatValue] < 10.0f) return nil;
  BOOL any = NO; NSUInteger i, n = [text length];
  for (i = 0; i < n; i++) { unichar ch = [text characterAtIndex:i]; if (ch >= 0xD83C && ch <= 0xD83E) { any = YES; break; } }
  if (!any) return nil;
  NSDictionary *at = [NSDictionary dictionaryWithObjectsAndKeys:font, NSFontAttributeName, color, NSForegroundColorAttributeName, nil];
  NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
  __block BOOL replaced = NO;
  [text enumerateSubstringsInRange:NSMakeRange(0, n) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *cl, NSRange r, NSRange er, BOOL *stop) {
    if ([cl length] >= 2 && WAClusterMissing(cl)) {
      NSString *path = [WAEmojiDir() stringByAppendingPathComponent:[WATwemojiName(cl, NO) stringByAppendingString:@".png"]];
      UIImage *img = [UIImage imageWithContentsOfFile:path];
      if (img) {
        NSTextAttachment *ta = [[NSTextAttachment alloc] init]; ta.image = img;
        // as big as the system's own emoji in this font, on the same middle line
        static NSMutableDictionary *sW; if (!sW) sW = [NSMutableDictionary dictionary];
        NSNumber *kw = [sW objectForKey:[NSNumber numberWithFloat:font.pointSize]];
        if (!kw) { kw = [NSNumber numberWithFloat:[@"\U0001F600" sizeWithAttributes:[NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName]].width]; [sW setObject:kw forKey:[NSNumber numberWithFloat:font.pointSize]]; }
        CGFloat h = [kw floatValue]; if (h < font.pointSize) h = font.pointSize * 1.2f;
        ta.bounds = CGRectMake(0, roundf((font.ascender + font.descender - h) / 2), h, h);
        NSMutableAttributedString *one = [[NSAttributedString attributedStringWithAttachment:ta] mutableCopy];
        [one addAttribute:@"WAEmojiSrc" value:cl range:NSMakeRange(0, [one length])];
        [one addAttributes:at range:NSMakeRange(0, [one length])];                // the text's font on the picture too (else the field falls back to 12 pt)     // the real emoji, to get the text back (input field)
        [out appendAttributedString:one];
      } else { WAFetchTwemoji(cl); [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\u25CC" attributes:at]]; }
      replaced = YES; (void)WAEmojiNames();                                    // have the names ready for notifications
    } else [out appendAttributedString:[[NSAttributedString alloc] initWithString:cl attributes:at]];
  }];
  return replaced ? out : nil;
}
// The plain text behind an attributed string made by emojiAttributed (pictures turned back into their emoji).
+ (NSString *)plainFromEmojiAttributed:(NSAttributedString *)a {
  if (!a) return nil;
  NSMutableString *out = [NSMutableString string];
  [a enumerateAttribute:@"WAEmojiSrc" inRange:NSMakeRange(0, [a length]) options:0 usingBlock:^(id v, NSRange r, BOOL *stop) {
    if ([v isKindOfClass:[NSString class]]) [out appendString:v];
    else [out appendString:[[a string] substringWithRange:r]];
  }];
  return out;
}
// Names of the emoji (from emoji-datasource's emoji.json, fetched once and kept as a small table).
static NSDictionary *WAEmojiNames(void) {
  static NSDictionary *names; static BOOL busy, checked;
  NSString *p = [[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0] stringByAppendingPathComponent:@"Emoji"] stringByAppendingPathComponent:@"names16.plist"];
  BOOL haveList = [[NSFileManager defaultManager] fileExistsAtPath:[[p stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"new16.plist"]];
  if (names && (haveList || checked)) return names;
  if (!names) names = [NSDictionary dictionaryWithContentsOfFile:p];
  if ((names && haveList) || busy) return names;
  checked = YES;                                                                    // names there but not the list of new emoji (older version): fetched once more
  busy = YES;
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
    NSData *d = [NSData dataWithContentsOfURL:[NSURL URLWithString:@"https://cdn.jsdelivr.net/npm/emoji-datasource@16.0.0/emoji.json"]];
    NSArray *all = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSMutableArray *fresh = [NSMutableArray array];                                 // emoji newer than iOS 12 (Unicode 12+), for our own picker
    if ([all isKindOfClass:[NSArray class]]) for (NSDictionary *e in all) {
      if (![e isKindOfClass:[NSDictionary class]]) continue;
      { NSString *ai = [[e objectForKey:@"added_in"] isKindOfClass:[NSString class]] ? [e objectForKey:@"added_in"] : nil;
        NSString *uu = [[e objectForKey:@"unified"] isKindOfClass:[NSString class]] ? [[e objectForKey:@"unified"] lowercaseString] : nil;
        if ([ai floatValue] >= 12.0f && [uu length] && ![[e objectForKey:@"category"] isEqual:@"Component"])
          [fresh addObject:[NSArray arrayWithObjects:uu, [NSNumber numberWithInteger:[[e objectForKey:@"sort_order"] integerValue]], nil]]; }
      NSString *nm = [[e objectForKey:@"name"] isKindOfClass:[NSString class]] ? [[e objectForKey:@"name"] lowercaseString] : nil;
      if (![nm length]) nm = [[e objectForKey:@"short_name"] isKindOfClass:[NSString class]] ? [[e objectForKey:@"short_name"] stringByReplacingOccurrencesOfString:@"_" withString:@" "] : nil;
      NSString *u = [[e objectForKey:@"unified"] isKindOfClass:[NSString class]] ? [[e objectForKey:@"unified"] lowercaseString] : nil;
      if (![u length] || ![nm length]) continue;
      [m setObject:nm forKey:u]; [m setObject:nm forKey:[u stringByReplacingOccurrencesOfString:@"-fe0f" withString:@""]];
      NSDictionary *sv = [e objectForKey:@"skin_variations"];
      if ([sv isKindOfClass:[NSDictionary class]]) for (NSDictionary *v in [sv allValues]) {
        NSString *vu = [[v objectForKey:@"unified"] isKindOfClass:[NSString class]] ? [[v objectForKey:@"unified"] lowercaseString] : nil;
        if ([vu length]) { [m setObject:nm forKey:vu]; [m setObject:nm forKey:[vu stringByReplacingOccurrencesOfString:@"-fe0f" withString:@""]]; }
      }
    }
    if ([m count]) { [[NSFileManager defaultManager] createDirectoryAtPath:[p stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL]; [m writeToFile:p atomically:YES]; }
    if ([fresh count]) {
      [fresh sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [[a objectAtIndex:1] compare:[b objectAtIndex:1]]; }];
      NSMutableArray *codes = [NSMutableArray array]; for (NSArray *x in fresh) [codes addObject:[x objectAtIndex:0]];
      [codes writeToFile:[[p stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"new16.plist"] atomically:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{ if ([m count]) names = m; busy = NO; });
  });
  return nil;
}
+ (NSString *)emojiNamed:(NSString *)text {
  if (![text length] || [[[UIDevice currentDevice] systemVersion] floatValue] < 10.0f) return text;
  BOOL any = NO; NSUInteger i, n = [text length];
  for (i = 0; i < n; i++) { unichar ch = [text characterAtIndex:i]; if (ch >= 0xD83C && ch <= 0xD83E) { any = YES; break; } }
  if (!any) return text;
  NSDictionary *names = WAEmojiNames();
  NSMutableString *out = [NSMutableString string];
  [text enumerateSubstringsInRange:NSMakeRange(0, n) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *cl, NSRange r, NSRange er, BOOL *stop) {
    if ([cl length] >= 2 && WAClusterMissing(cl)) {
      NSString *k = WATwemojiName(cl, YES), *nm = [names objectForKey:k];
      if (!nm) nm = [names objectForKey:WATwemojiName(cl, NO)];
      if (!nm) nm = [names objectForKey:[WATwemojiName(cl, YES) stringByReplacingOccurrencesOfString:@"-fe0f" withString:@""]];
      [out appendFormat:@"(%@)", nm ? nm : @"emoji"];
    } else [out appendString:cl];
  }];
  return out;
}
+ (NSString *)emojiFix:(NSString *)s {
  NSUInteger n = [s length]; if (n < 2) return s;
  // iOS 10+ draws skin tones and combined emoji itself; the few it lacks are drawn as Twemoji pictures (emojiAttributed:)
  if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 10.0f) return s;
  BOOL any = NO; NSUInteger i;
  for (i = 0; i < n; i++) { unichar ch = [s characterAtIndex:i]; if (ch >= 0xD83C && ch <= 0xD83E) { any = YES; break; } }
  if (!any) return s;
  static NSCache *cache = nil; static NSDictionary *map = nil; static dispatch_once_t once;
  dispatch_once(&once, ^{
    cache = [[NSCache alloc] init];
    map = [NSDictionary dictionaryWithObjectsAndKeys:
      @"\U0001F603", [NSNumber numberWithUnsignedInt:0x1F600], @"☺", [NSNumber numberWithUnsignedInt:0x1F642], @"\U0001F609", [NSNumber numberWithUnsignedInt:0x1F643],
      @"\U0001F612", [NSNumber numberWithUnsignedInt:0x1F644], @"\U0001F61E", [NSNumber numberWithUnsignedInt:0x1F641], @"\U0001F602", [NSNumber numberWithUnsignedInt:0x1F923],
      @"\U0001F60D", [NSNumber numberWithUnsignedInt:0x1F929], @"\U0001F60D", [NSNumber numberWithUnsignedInt:0x1F970], @"\U0001F622", [NSNumber numberWithUnsignedInt:0x1F972],
      @"\U0001F622", [NSNumber numberWithUnsignedInt:0x1F979], @"\U0001F622", [NSNumber numberWithUnsignedInt:0x1F97A], @"\U0001F60A", [NSNumber numberWithUnsignedInt:0x1F917],
      @"\U0001F610", [NSNumber numberWithUnsignedInt:0x1F914], @"\U0001F633", [NSNumber numberWithUnsignedInt:0x1F92D], @"\U0001F636", [NSNumber numberWithUnsignedInt:0x1F92B],
      @"\U0001F612", [NSNumber numberWithUnsignedInt:0x1F928], @"\U0001F610", [NSNumber numberWithUnsignedInt:0x1F9D0], @"\U0001F389", [NSNumber numberWithUnsignedInt:0x1F973],
      @"\U0001F635", [NSNumber numberWithUnsignedInt:0x1F974], @"\U0001F613", [NSNumber numberWithUnsignedInt:0x1F975], @"\U0001F628", [NSNumber numberWithUnsignedInt:0x1F976],
      @"\U0001F631", [NSNumber numberWithUnsignedInt:0x1F92F], @"\U0001F637", [NSNumber numberWithUnsignedInt:0x1F927], @"\U0001F637", [NSNumber numberWithUnsignedInt:0x1F912],
      @"\U0001F637", [NSNumber numberWithUnsignedInt:0x1F915], @"\U0001F60D", [NSNumber numberWithUnsignedInt:0x1F911], @"❤", [NSNumber numberWithUnsignedInt:0x1F90D],
      @"❤", [NSNumber numberWithUnsignedInt:0x1F90E], @"\U0001F49B", [NSNumber numberWithUnsignedInt:0x1F9E1], @"✌", [NSNumber numberWithUnsignedInt:0x1F91E],
      @"✌", [NSNumber numberWithUnsignedInt:0x1F91F], @"✌", [NSNumber numberWithUnsignedInt:0x1F918], @"\U0001F44D", [NSNumber numberWithUnsignedInt:0x1F919],
      @"\U0001F44F", [NSNumber numberWithUnsignedInt:0x1F91D], @"\U0001F44A", [NSNumber numberWithUnsignedInt:0x1F90C], @"\U0001F44C", [NSNumber numberWithUnsignedInt:0x1F90F],
      @"\U0001F605", [NSNumber numberWithUnsignedInt:0x1F972], @"\U0001F60F", [NSNumber numberWithUnsignedInt:0x1F978], @"\U0001F60E", [NSNumber numberWithUnsignedInt:0x1F920],
      @"\U0001F4A9", [NSNumber numberWithUnsignedInt:0x1F921], @"\U0001F60B", [NSNumber numberWithUnsignedInt:0x1F924], @"\U0001F60C", [NSNumber numberWithUnsignedInt:0x1F971],
      @"\U0001F40D", [NSNumber numberWithUnsignedInt:0x1F98E], @"\U0001F41B", [NSNumber numberWithUnsignedInt:0x1F997], @"\U0001F43A", [NSNumber numberWithUnsignedInt:0x1F98A],
      @"\U0001F431", [NSNumber numberWithUnsignedInt:0x1F981], @"\U0001F437", [NSNumber numberWithUnsignedInt:0x1F993], @"\U0001F34E", [NSNumber numberWithUnsignedInt:0x1F95D],
      @"\U0001F354", [NSNumber numberWithUnsignedInt:0x1F32F], @"\U0001F355", [NSNumber numberWithUnsignedInt:0x1F959], @"\U0001F37A", [NSNumber numberWithUnsignedInt:0x1F942],
      @"\U0001F37A", [NSNumber numberWithUnsignedInt:0x1F943], @"⚽", [NSNumber numberWithUnsignedInt:0x1F945], @"\U0001F3C6", [NSNumber numberWithUnsignedInt:0x1F947],
      @"\U0001F3C6", [NSNumber numberWithUnsignedInt:0x1F948], @"\U0001F3C6", [NSNumber numberWithUnsignedInt:0x1F949], @"\U0001F6AB", [NSNumber numberWithUnsignedInt:0x1F6D1],
      @"\U0001F697", [NSNumber numberWithUnsignedInt:0x1F6FB], @"\U0001F4A9", [NSNumber numberWithUnsignedInt:0x1F9A0], @"\U0001F4A1", [NSNumber numberWithUnsignedInt:0x1F9E0],
      nil];
  });
  NSString *hit = [cache objectForKey:s]; if (hit) return hit;
  NSMutableString *out = [NSMutableString stringWithCapacity:n];
  for (i = 0; i < n; i++) {
    unichar ch = [s characterAtIndex:i];
    if (ch >= 0xD83C && ch <= 0xD83E && i + 1 < n) {
      unichar lo = [s characterAtIndex:i + 1];
      if (lo >= 0xDC00 && lo <= 0xDFFF) {
        UTF32Char cp = 0x10000 + (((UTF32Char)ch - 0xD800) << 10) + ((UTF32Char)lo - 0xDC00); i++;
        if (cp >= 0x1F3FB && cp <= 0x1F3FF) continue;                       // skin tone modifiers show as squares: keep the base emoji only
        if (EmojiOK(cp)) { [out appendFormat:@"%C%C", ch, lo]; continue; }
        NSString *r = [map objectForKey:[NSNumber numberWithUnsignedInt:cp]];
        [out appendString:r ? r : @"❔"];
        continue;
      }
    }
    if (ch == 0x200D) continue;                                             // joiner of combined emoji: show the parts instead of a square
    [out appendFormat:@"%C", ch];
  }
  [cache setObject:out forKey:s];
  return out;
}
@end


#pragma mark - Classic iOS 6 look on iOS 7 and later
#import <objc/runtime.h>
#import <dlfcn.h>

// YES when UIKit would draw the flat iOS 7+ look for this app (the binary is declared as built with iOS 7+ SDK).
BOOL WAFlatUIKit(void) {
  static int r = -1;
  if (r >= 0) return r == 1;
  r = 0;
  if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0f) {
    typedef uint32_t (*SdkFn)(void);
    SdkFn f = (SdkFn)dlsym(RTLD_DEFAULT, "dyld_get_program_sdk_version");
    r = (!f || f() >= 0x00070000) ? 1 : 0;       // if the binary says "built with SDK 6.x", UIKit already keeps the iOS 6 look
  }
  return r == 1;
}

#pragma mark - iMessage look: true black, green, glass

// Accent colour (You > Chats > Accent colour): ANY colour (default WhatsApp's green #21C063). The bright shade is for buttons,
// badges and unread times; a darker one for my bubbles (white text reads well); tints for chips and borders. Worked out once
// and kept: reading them costs nothing while scrolling.
static const int kAccent[8][3] = { {33, 192, 99}, {10, 132, 255}, {175, 82, 222}, {255, 55, 95}, {255, 149, 0}, {48, 176, 199}, {255, 69, 58}, {152, 152, 157} };
static UIColor *gBrand, *gBubble; static uint32_t gAccentRGB = 0xFFFFFFFF;
uint32_t WAAccentRGB(void) {
  if (gAccentRGB == 0xFFFFFFFF) {
    NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
    if ([u objectForKey:@"wa_accent_rgb"]) gAccentRGB = (uint32_t)[u integerForKey:@"wa_accent_rgb"] & 0xFFFFFF;
    else { NSInteger v = [u integerForKey:@"wa_accent"]; if (v < 0 || v > 7) v = 0; gAccentRGB = (kAccent[v][0] << 16) | (kAccent[v][1] << 8) | kAccent[v][2]; }
  }
  return gAccentRGB;
}
void WASetAccentRGB(uint32_t rgb) {
  gAccentRGB = rgb & 0xFFFFFF; gBrand = nil; gBubble = nil;
  [[NSUserDefaults standardUserDefaults] setInteger:gAccentRGB forKey:@"wa_accent_rgb"]; [[NSUserDefaults standardUserDefaults] synchronize];
}
int WAAccentIndex(void) { uint32_t c = WAAccentRGB(); int i; for (i = 0; i < 8; i++) if ((uint32_t)((kAccent[i][0] << 16) | (kAccent[i][1] << 8) | kAccent[i][2]) == c) return i; return -1; }
void WASetAccentIndex(int i) { if (i < 0 || i > 7) i = 0; WASetAccentRGB((kAccent[i][0] << 16) | (kAccent[i][1] << 8) | kAccent[i][2]); }
NSArray *WAAccentNames(void) { return [NSArray arrayWithObjects:WAT(@"Green"), WAT(@"Blue"), WAT(@"Purple"), WAT(@"Pink"), WAT(@"Orange"), WAT(@"Teal"), WAT(@"Red"), WAT(@"Graphite"), nil]; }
UIColor *WAAccentSwatch(int i) { if (i < 0 || i > 7) i = 0; return WA_RGB(kAccent[i][0], kAccent[i][1], kAccent[i][2]); }
UIColor *WABrandGreen(void) {
  if (!gBrand) { uint32_t c = WAAccentRGB(); gBrand = WA_RGB((c >> 16) & 255, (c >> 8) & 255, c & 255); }
  return gBrand;
}
UIColor *WAGreen(void) {                                                             // bubble: the accent ~30 % darker (WhatsApp green -> its SMS green)
  if (!gBubble && WAAccentRGB() == 0x21C063) gBubble = WA_RGB(25, 134, 56);           // WhatsApp green: exactly the bubble it always had
  if (!gBubble) { uint32_t c = WAAccentRGB(); gBubble = WA_RGB((int)(((c >> 16) & 255) * 0.72f), (int)(((c >> 8) & 255) * 0.70f), (int)((c & 255) * 0.62f)); }
  return gBubble;
}
UIColor *WAAccentTone(CGFloat t) {                                                   // t > 0: towards white by t, t < 0: towards black by -t
  uint32_t c = WAAccentRGB(); CGFloat r = ((c >> 16) & 255) / 255.0f, g = ((c >> 8) & 255) / 255.0f, b = (c & 255) / 255.0f;
  if (t > 0) { r += (1 - r) * t; g += (1 - g) * t; b += (1 - b) * t; } else { r *= 1 + t; g *= 1 + t; b *= 1 + t; }
  return [UIColor colorWithRed:r green:g blue:b alpha:1];
}
UIColor *WAIncomingGray(void) { return WA_RGB(38, 38, 41); }
UIColor *WASecondaryText(void) { return WA_RGB(142, 142, 147); }

// The floating controls: translucent dark, like the keyboard's suggestion bar, with a hairline rim.
// A7/A8 iPhones and iPads, or 1 GB of RAM: live blur (with rounded clipping) is redrawn offscreen on every frame there and makes
// scrolling stutter. Those get the same look as a solid fill.
// The picture already round (aspect-filled, drawn once at screen scale and kept with the image): list rows and bubbles show it
// without cornerRadius + clipping, which made iOS render every row offscreen while scrolling. Looks identical.
UIImage *WARoundImage(UIImage *im, CGFloat pt) {
  if (!im || pt <= 0) return im;
  static char kRound; NSMutableDictionary *have = objc_getAssociatedObject(im, &kRound);   // kept WITH the source picture: goes when it goes
  NSNumber *key = [NSNumber numberWithFloat:pt];
  UIImage *r = [have objectForKey:key]; if (r) return r;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(pt, pt), NO, [UIScreen mainScreen].scale);
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, pt, pt)] addClip];
  CGSize is = im.size; CGFloat sc = MAX(pt / MAX(is.width, 1), pt / MAX(is.height, 1));
  [im drawInRect:CGRectMake((pt - is.width * sc) / 2, (pt - is.height * sc) / 2, is.width * sc, is.height * sc)];
  r = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  if (r) { if (!have) { have = [NSMutableDictionary dictionary]; objc_setAssociatedObject(im, &kRound, have, OBJC_ASSOCIATION_RETAIN_NONATOMIC); } [have setObject:r forKey:key]; }
  return r ? r : im;
}
UIView *WAGlassContent(UIView *v) { return [v isKindOfClass:[UIVisualEffectView class]] ? ((UIVisualEffectView *)v).contentView : v; }   // where to add subviews
BOOL WAIsSlowDevice(void) {
  static int slow = -1;
  if (slow < 0) {
    char m[64] = {0}; size_t n = sizeof m; sysctlbyname("hw.machine", m, &n, NULL, 0);
    NSString *hw = [NSString stringWithUTF8String:m];
    slow = ([hw hasPrefix:@"iPhone6,"] || [hw hasPrefix:@"iPhone7,"] || [hw hasPrefix:@"iPod7,"] || [hw hasPrefix:@"iPad4,"] || [hw hasPrefix:@"iPad5,1"] || [hw hasPrefix:@"iPad5,2"]
            || [NSProcessInfo processInfo].physicalMemory <= 1100ull * 1024 * 1024) ? 1 : 0;
  }
  return slow == 1;
}
UIView *WAGlassView(CGRect frame, CGFloat radius) {
  UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
  v.frame = frame;
  { UIView *tint = [[UIView alloc] initWithFrame:v.bounds]; tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tint.backgroundColor = [UIColor colorWithWhite:0.32f alpha:0.0f]; [v.contentView addSubview:tint]; }
  v.layer.cornerRadius = radius; v.clipsToBounds = YES;
  v.layer.borderWidth = 0.5f; v.layer.borderColor = [[UIColor colorWithWhite:1 alpha:0.12f] CGColor];
  v.userInteractionEnabled = NO;
  return v;
}

// A round glass button: the translucent disc stays behind the glyph whatever UIKit adds later.
@interface WAGlassBtn : UIButton
@property (strong, nonatomic) UIView *glass;
@end
@implementation WAGlassBtn
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat d = MIN(self.bounds.size.width, self.bounds.size.height);
  self.glass.frame = CGRectMake((self.bounds.size.width - d) / 2, (self.bounds.size.height - d) / 2, d, d); self.glass.layer.cornerRadius = d / 2;
  [self sendSubviewToBack:self.glass];
}
@end
UIButton *WAGlassButton(CGRect frame, UIImage *glyph) {
  WAGlassBtn *b = [WAGlassBtn buttonWithType:UIButtonTypeCustom];
  b.frame = frame;
  CGFloat d = MIN(frame.size.width, frame.size.height);
  b.glass = WAGlassView(CGRectMake(0, 0, d, d), d / 2);
  [b insertSubview:b.glass atIndex:0];
  if (glyph) [b setImage:glyph forState:UIControlStateNormal];
  b.adjustsImageWhenHighlighted = YES;
  return b;
}

// Line glyphs for the glass buttons (white, 2pt strokes, on a 24pt grid).
UIImage *WAGlyph(NSString *name, CGFloat size, UIColor *color) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGFloat u = size / 24.0f;
  CGContextScaleCTM(c, u, u);
  [color setStroke]; [color setFill];
  UIBezierPath *p = [UIBezierPath bezierPath];
  p.lineWidth = 2.2f; p.lineCapStyle = kCGLineCapRound; p.lineJoinStyle = kCGLineJoinRound;
  if ([name isEqualToString:@"back"]) { [p moveToPoint:CGPointMake(15, 4)]; [p addLineToPoint:CGPointMake(7, 12)]; [p addLineToPoint:CGPointMake(15, 20)]; p.lineWidth = 2.6f; [p stroke]; }
  else if ([name isEqualToString:@"play"]) { [p moveToPoint:CGPointMake(7.5f, 4.5f)]; [p addLineToPoint:CGPointMake(7.5f, 19.5f)]; [p addLineToPoint:CGPointMake(20, 12)]; [p closePath]; [p fill]; }
  else if ([name isEqualToString:@"close"]) { [p moveToPoint:CGPointMake(6, 6)]; [p addLineToPoint:CGPointMake(18, 18)]; [p moveToPoint:CGPointMake(18, 6)]; [p addLineToPoint:CGPointMake(6, 18)]; [p stroke]; }
  else if ([name isEqualToString:@"plus"]) { [p moveToPoint:CGPointMake(12, 4)]; [p addLineToPoint:CGPointMake(12, 20)]; [p moveToPoint:CGPointMake(4, 12)]; [p addLineToPoint:CGPointMake(20, 12)]; [p stroke]; }
  else if ([name isEqualToString:@"video"]) {
    UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 6.5, 13.5, 11) cornerRadius:2.8f]; body.lineWidth = 1.9f; [body stroke];
    [p moveToPoint:CGPointMake(16.5, 10.5)]; [p addLineToPoint:CGPointMake(22, 7.5)]; [p addLineToPoint:CGPointMake(22, 16.5)]; [p addLineToPoint:CGPointMake(16.5, 13.5)]; [p closePath]; p.lineWidth = 1.9f; [p stroke];
  }
  else if ([name isEqualToString:@"search"]) { UIBezierPath *o = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3.5, 3.5, 12.5, 12.5)]; o.lineWidth = 2.2f; [o stroke]; [p moveToPoint:CGPointMake(14.5, 14.5)]; [p addLineToPoint:CGPointMake(20.5, 20.5)]; [p stroke]; }
  else if ([name isEqualToString:@"mic"]) {                                       // the waveform glyph at the end of the iMessage field
    CGFloat hs[5] = {6, 12, 16, 10, 6}; int i;
    for (i = 0; i < 5; i++) { CGFloat x = 4 + i * 4, h = hs[i]; [p moveToPoint:CGPointMake(x, 12 - h / 2)]; [p addLineToPoint:CGPointMake(x, 12 + h / 2)]; }
    p.lineWidth = 2; [p stroke];
  }
  else if ([name isEqualToString:@"compose"]) {                                   // square and pencil
    [p moveToPoint:CGPointMake(11, 4.5)]; [p addLineToPoint:CGPointMake(6.5, 4.5)]; [p addQuadCurveToPoint:CGPointMake(3.5, 7.5) controlPoint:CGPointMake(3.5, 4.5)];
    [p addLineToPoint:CGPointMake(3.5, 17.5)]; [p addQuadCurveToPoint:CGPointMake(6.5, 20.5) controlPoint:CGPointMake(3.5, 20.5)];
    [p addLineToPoint:CGPointMake(16.5, 20.5)]; [p addQuadCurveToPoint:CGPointMake(19.5, 17.5) controlPoint:CGPointMake(19.5, 20.5)]; [p addLineToPoint:CGPointMake(19.5, 13)]; [p stroke];
    UIBezierPath *q = [UIBezierPath bezierPath]; q.lineWidth = 2.2f; q.lineCapStyle = kCGLineCapRound; q.lineJoinStyle = kCGLineJoinRound;
    [q moveToPoint:CGPointMake(10, 14)]; [q addLineToPoint:CGPointMake(10.6, 11.2)]; [q addLineToPoint:CGPointMake(18.6, 3.2)]; [q addLineToPoint:CGPointMake(20.8, 5.4)]; [q addLineToPoint:CGPointMake(12.8, 13.4)]; [q closePath]; [q stroke];
  }
  else if ([name isEqualToString:@"more"]) { int i; for (i = 0; i < 3; i++) [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3.8f - 1.55f + i * 8.2f, 12 - 1.55f, 3.1f, 3.1f)] fill]; }
  else if ([name isEqualToString:@"camera"]) {                                    // camera body with the bump and the lens
    UIBezierPath *b = [UIBezierPath bezierPath]; b.lineWidth = 1.9f; b.lineJoinStyle = kCGLineJoinRound;
    [b moveToPoint:CGPointMake(5, 7.5)]; [b addLineToPoint:CGPointMake(7.6f, 7.5)]; [b addLineToPoint:CGPointMake(9.2f, 5)]; [b addLineToPoint:CGPointMake(14.8f, 5)]; [b addLineToPoint:CGPointMake(16.4f, 7.5)];
    [b addLineToPoint:CGPointMake(19, 7.5)]; [b addQuadCurveToPoint:CGPointMake(21.5f, 10) controlPoint:CGPointMake(21.5f, 7.5)]; [b addLineToPoint:CGPointMake(21.5f, 17.5f)];
    [b addQuadCurveToPoint:CGPointMake(19, 20) controlPoint:CGPointMake(21.5f, 20)]; [b addLineToPoint:CGPointMake(5, 20)]; [b addQuadCurveToPoint:CGPointMake(2.5f, 17.5f) controlPoint:CGPointMake(2.5f, 20)];
    [b addLineToPoint:CGPointMake(2.5f, 10)]; [b addQuadCurveToPoint:CGPointMake(5, 7.5) controlPoint:CGPointMake(2.5f, 7.5)]; [b closePath]; [b stroke];
    UIBezierPath *l = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(8.3f, 9.3f, 7.4f, 7.4f)]; l.lineWidth = 1.9f; [l stroke];
  }
  else if ([name isEqualToString:@"pencil"]) {
    [p moveToPoint:CGPointMake(4.5f, 19.5f)]; [p addLineToPoint:CGPointMake(5.4f, 15.6f)]; [p addLineToPoint:CGPointMake(15.8f, 5.2f)]; [p addLineToPoint:CGPointMake(18.8f, 8.2f)];
    [p addLineToPoint:CGPointMake(8.4f, 18.6f)]; [p closePath]; p.lineWidth = 1.9f; [p stroke];
    UIBezierPath *q = [UIBezierPath bezierPath]; [q moveToPoint:CGPointMake(13.6f, 7.4f)]; [q addLineToPoint:CGPointMake(16.6f, 10.4f)]; q.lineWidth = 1.9f; [q stroke];
  }
  else if ([name isEqualToString:@"chevron"]) { [p moveToPoint:CGPointMake(9, 5)]; [p addLineToPoint:CGPointMake(16, 12)]; [p addLineToPoint:CGPointMake(9, 19)]; p.lineWidth = 2.4f; [p stroke]; }
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return img;
}

// The green send button: a filled circle with an up arrow.
UIImage *WASendGlyph(CGFloat size) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
  [WAGreen() setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size, size)] fill];
  CGFloat u = size / 24.0f;
  UIBezierPath *p = [UIBezierPath bezierPath];
  [p moveToPoint:CGPointMake(12 * u, 18 * u)]; [p addLineToPoint:CGPointMake(12 * u, 6.5 * u)];
  [p moveToPoint:CGPointMake(7 * u, 11 * u)]; [p addLineToPoint:CGPointMake(12 * u, 6 * u)]; [p addLineToPoint:CGPointMake(17 * u, 11 * u)];
  p.lineWidth = 2.4f * u; p.lineCapStyle = kCGLineCapRound; p.lineJoinStyle = kCGLineJoinRound;
  [[UIColor whiteColor] setStroke]; [p stroke];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return img;
}

// An iMessage bubble: 18pt corners and the curled tail at the bottom corner (right = outgoing).
UIImage *WAMessageBubble(UIColor *fill, BOOL right) {
  CGFloat r = 18, tw = 6, W = 2 * r + tw + 2, H = 2 * r + 2;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(W, H), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (!right) { CGContextTranslateCTM(c, W, 0); CGContextScaleCTM(c, -1, 1); }
  CGFloat bx = W - tw;                                                            // right edge of the body
  UIBezierPath *p = [UIBezierPath bezierPath];
  [p moveToPoint:CGPointMake(r, 0)];
  [p addLineToPoint:CGPointMake(bx - r, 0)];
  [p addArcWithCenter:CGPointMake(bx - r, r) radius:r startAngle:-M_PI_2 endAngle:0 clockwise:YES];
  [p addLineToPoint:CGPointMake(bx, H - 13)];
  [p addCurveToPoint:CGPointMake(W, H) controlPoint1:CGPointMake(bx, H - 4) controlPoint2:CGPointMake(W - 2.5f, H - 0.5f)];       // the tail tip
  [p addCurveToPoint:CGPointMake(bx - 7, H - 3) controlPoint1:CGPointMake(W - 5, H + 0.3f) controlPoint2:CGPointMake(bx - 3.5f, H - 0.8f)];
  [p addCurveToPoint:CGPointMake(bx - r, H) controlPoint1:CGPointMake(bx - 10, H - 0.8f) controlPoint2:CGPointMake(bx - 13, H)];
  [p addLineToPoint:CGPointMake(r, H)];
  [p addArcWithCenter:CGPointMake(r, H - r) radius:r startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
  [p addLineToPoint:CGPointMake(0, r)];
  [p addArcWithCenter:CGPointMake(r, r) radius:r startAngle:M_PI endAngle:M_PI * 1.5f clockwise:YES];
  [p closePath];
  [fill setFill]; [p fill];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  UIEdgeInsets ins = right ? UIEdgeInsetsMake(r, r, r, r + tw) : UIEdgeInsetsMake(r, r + tw, r, r);
  return [img resizableImageWithCapInsets:ins resizingMode:UIImageResizingModeStretch];
}

// ---- dark everywhere -------------------------------------------------------------------------------------------
// The screens were drawn for iOS 6: white tables, linen, black text. Colours are mapped as they are set: light
// backgrounds and patterns become black (or the dark grey of an elevated panel), dark text becomes white (or the
// secondary grey). Saturated colours (green, red, blue) stay. System alerts and the keyboard are left alone.
static void WAComponents(UIColor *col, CGFloat *l, CGFloat *a, CGFloat *spread) {
  CGFloat r = 0, g = 0, b = 0, w = 0; *a = 1;
  if ([col getRed:&r green:&g blue:&b alpha:a]) { *l = 0.2126f * r + 0.7152f * g + 0.0722f * b; *spread = MAX(r, MAX(g, b)) - MIN(r, MIN(g, b)); }
  else if ([col getWhite:&w alpha:a]) { *l = w; *spread = 0; }
  else { *l = -1; *spread = 0; }
}
static BOOL WAIsPattern(UIColor *col) { return col && CGColorGetPattern([col CGColor]) != NULL; }
static UIColor *WADarkBackground(UIColor *col) {
  if (!col) return col;
  if (WAIsPattern(col)) return [UIColor blackColor];
  CGFloat l, a, sp; WAComponents(col, &l, &a, &sp);
  if (l < 0 || a < 0.05f || sp > 0.22f) return col;
  if (l >= 0.86f) return [UIColor colorWithWhite:0 alpha:a];
  if (l >= 0.58f) return [UIColor colorWithRed:28 / 255.0f green:28 / 255.0f blue:30 / 255.0f alpha:a];
  return col;
}
static UIColor *WADarkText(UIColor *col) {
  if (!col) return col;
  CGFloat l, a, sp; WAComponents(col, &l, &a, &sp);
  if (l < 0 || a < 0.2f || sp > 0.3f) return col;
  if (l <= 0.3f) return [UIColor colorWithWhite:1 alpha:a];
  if (l <= 0.52f) return [WASecondaryText() colorWithAlphaComponent:a];
  return col;
}
static BOOL WASystemOwned(UIView *v) {                                       // alerts, action sheets, keyboard, pickers keep their own colours
  for (UIView *u = v; u; u = u.superview) {
    NSString *n = NSStringFromClass([u class]);
    if ([n rangeOfString:@"Alert"].location != NSNotFound || [n rangeOfString:@"ActionSheet"].location != NSNotFound ||
        [n rangeOfString:@"Keyboard"].location != NSNotFound || [n rangeOfString:@"Picker"].location != NSNotFound ||
        [n rangeOfString:@"Popover"].location != NSNotFound) return YES;
  }
  return NO;
}

@interface UIView (WADark)
- (void)wa_setBackgroundColor:(UIColor *)c;
- (void)wa_didMoveToWindow;
@end
@implementation UIView (WADark)
- (void)wa_setBackgroundColor:(UIColor *)c {
  if (c && (self.window ? !WASystemOwned(self) : YES) && ![self isKindOfClass:[UIImageView class]] && ![NSStringFromClass([self class]) hasPrefix:@"_UIVisualEffect"]) c = WADarkBackground(c);   // blur internals keep their own tint
  [self wa_setBackgroundColor:c];
}
- (void)wa_didMoveToWindow {
  [self wa_didMoveToWindow];
  if (!self.window) return;
  if ([self isKindOfClass:[UITextField class]] || [self isKindOfClass:[UITextView class]]) {            // dark keyboard for every field
    id<UITextInputTraits> f = (id<UITextInputTraits>)self;
    if ([f respondsToSelector:@selector(setKeyboardAppearance:)]) [(UITextField *)self setKeyboardAppearance:UIKeyboardAppearanceDark];
  }
  if ([self isKindOfClass:[UISearchBar class]]) { UISearchBar *b = (UISearchBar *)self; b.barStyle = UIBarStyleBlack; b.keyboardAppearance = UIKeyboardAppearanceDark; }
  int sys = -1;
  UIColor *bg = self.backgroundColor;
  if (bg && ![self isKindOfClass:[UIImageView class]]) {
    UIColor *d = WADarkBackground(bg);
    if (d != bg) { sys = WASystemOwned(self); if (!sys) [self wa_setBackgroundColor:d]; }
  }
  if ([self isKindOfClass:[UITextField class]]) {
    UITextField *tf = (UITextField *)self; UIColor *t = tf.textColor ? tf.textColor : [UIColor blackColor], *d = WADarkText(t);
    if (d != t && !WASystemOwned(self)) tf.textColor = d;
  }
  if ([self isKindOfClass:[UILabel class]] || [self isKindOfClass:[UITextView class]]) {
    UIColor *t = [(UILabel *)self textColor]; NSAttributedString *as = [(UILabel *)self attributedText];
    if (sys == -1) sys = WASystemOwned(self);
    if (sys) return;
    BOOL plainText = [self isKindOfClass:[UITextView class]] ? YES : ![as length];
    if (!t && [self isKindOfClass:[UITextView class]]) t = [UIColor blackColor];      // a text view's default text is black
    UIColor *d = WADarkText(t);
    if (d != t && plainText) [(UILabel *)self setTextColor:d];
    else if ([as length] && [self isKindOfClass:[UILabel class]]) {                  // styled text: each dark run becomes light
      NSMutableAttributedString *m = [as mutableCopy]; __block BOOL changed = NO;
      [as enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, [as length]) options:0 usingBlock:^(id v, NSRange r, BOOL *stop) {
        UIColor *c = v ? v : [UIColor blackColor], *dc = WADarkText(c);
        if (dc != c || !v) { [m addAttribute:NSForegroundColorAttributeName value:dc range:r]; changed = YES; }
      }];
      if (changed) [(UILabel *)self setAttributedText:m];
    }
  }
}
@end

@interface UILabel (WADark)
- (void)wa_setTextColor:(UIColor *)c;
@end
@implementation UILabel (WADark)
- (void)wa_setTextColor:(UIColor *)c {
  if (c && !(self.window && WASystemOwned(self))) c = WADarkText(c);
  [self wa_setTextColor:c];
}
@end

@interface UIButton (WADark)
- (void)wa_setTitleColor:(UIColor *)c forState:(UIControlState)st;
@end
@implementation UIButton (WADark)
- (void)wa_setTitleColor:(UIColor *)c forState:(UIControlState)st {
  if (c && !(self.window && WASystemOwned(self))) c = WADarkText(c);
  [self wa_setTitleColor:c forState:st];
}
@end

@interface UINavigationBar (WAClassic)
- (void)wa_setTintColor:(UIColor *)c;
@end
@implementation UINavigationBar (WAClassic)
// The app passes a bar colour here (iOS 6 meaning). Bars are black glass now: buttons green, no bar colour.
- (void)wa_setTintColor:(UIColor *)c {
  [self wa_setTintColor:WAGreen()];
  self.barStyle = UIBarStyleBlack; self.translucent = NO; self.barTintColor = [UIColor blackColor];      // solid black, nothing shows through
}
@end

// ---- WhatsApp's floating tab bar --------------------------------------------------------------------------------
// Measured from WhatsApp for iOS 26: a 56pt capsule 16pt from the screen edges, a 56pt round search button 8pt beside it,
// 24pt line icons with 11.5pt semibold labels under them, a light pill (full height minus 3pt) behind the chosen tab.
void WASetTabReserve(UITabBar *tb, CGFloat r) { (void)tb; (void)r; }
void WALayoutTabCapsule(UITabBar *tb) { for (UIView *v in tb.subviews) if ([v isKindOfClass:[WAFloatTabBar class]]) [(WAFloatTabBar *)v layoutInTabBar]; }
UIImage *WATabImage(NSString *name, BOOL selected) {
  UIImage *im = [UIImage imageNamed:selected ? [name stringByAppendingString:@"_sel"] : name];
  return [im imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

@implementation WAFloatTabBar {
  __weak UITabBarController *_tbc;
  NSArray *_titles, *_icons;
  UIView *_fade, *_cap, *_pill;
  NSMutableArray *_items, *_iconViews, *_labels;
  UILabel *_badge; NSUInteger _badgeIndex;
  NSUInteger _shown;
  UIImage *_avatar;
}
// Measured from WhatsApp for iOS 26 (iPhone 15 Pro, dark): a 61pt capsule 12pt from the edges and 15.5pt above the
// screen's bottom edge; five tabs centred at fixed fractions of the capsule (labels differ in width); 28pt icons centred
// 24pt below the capsule top; 11pt medium labels on a baseline 47pt down; a 70 x 48 pill behind the chosen tab; an
// 18pt green badge 16.7pt right of the Chats icon centre and 17pt below the capsule top.
static const CGFloat kWACenters5[5] = {0.122f, 0.2896f, 0.510f, 0.7127f, 0.877f};
- (id)initWithController:(UITabBarController *)tbc titles:(NSArray *)titles icons:(NSArray *)icons {
  self = [super initWithFrame:CGRectZero];
  if (!self) return nil;
  _tbc = tbc; _titles = titles; _icons = icons; _shown = NSNotFound; _badgeIndex = NSNotFound;
  self.tag = 7320; self.backgroundColor = [UIColor clearColor]; self.clipsToBounds = NO;
  _fade = [[UIView alloc] init]; _fade.userInteractionEnabled = NO;                          // content fades to black behind the bar
  CAGradientLayer *g = [CAGradientLayer layer];
  g.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:0 alpha:0] CGColor], (id)[[UIColor colorWithWhite:0 alpha:0.65f] CGColor], (id)[[UIColor colorWithWhite:0 alpha:0.9f] CGColor], nil];
  g.locations = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0], [NSNumber numberWithFloat:0.5f], [NSNumber numberWithFloat:1], nil];
  [_fade.layer addSublayer:g]; [self addSubview:_fade];
  _cap = [self glass]; [self addSubview:_cap];
  _pill = [[UIView alloc] init]; _pill.userInteractionEnabled = NO;
  _pill.layer.backgroundColor = [WA_RGB(14, 14, 14) CGColor];                                  // layer colour: the dark-mode colour mapping leaves it alone
  [self addSubview:_pill];
  _items = [NSMutableArray array]; _iconViews = [NSMutableArray array]; _labels = [NSMutableArray array];
  NSUInteger i;
  for (i = 0; i < [titles count]; i++) {
    UIControl *c = [[UIControl alloc] init]; c.tag = i;
    [c addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
    [c addTarget:self action:@selector(down:) forControlEvents:UIControlEventTouchDown];
    [c addTarget:self action:@selector(up:) forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchUpInside];
    UIImageView *iv = [[UIImageView alloc] init]; iv.contentMode = UIViewContentModeScaleAspectFit; iv.userInteractionEnabled = NO;
    if ([[icons objectAtIndex:i] isEqualToString:@"@avatar"]) { iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.borderWidth = 1; iv.layer.borderColor = [WA_RGB(142, 142, 147) CGColor]; }
    UILabel *l = [[UILabel alloc] init]; l.text = [titles objectAtIndex:i]; l.textAlignment = NSTextAlignmentCenter; l.userInteractionEnabled = NO;
    l.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium]; l.backgroundColor = [UIColor clearColor];
    l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.75f;
    [c addSubview:iv]; [c addSubview:l]; [self addSubview:c];
    [_items addObject:c]; [_iconViews addObject:iv]; [_labels addObject:l];
  }
  _badge = [[UILabel alloc] init]; _badge.hidden = YES; _badge.userInteractionEnabled = NO;
  _badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; _badge.textColor = [UIColor whiteColor]; _badge.textAlignment = NSTextAlignmentCenter;
  _badge.backgroundColor = [UIColor clearColor]; _badge.layer.backgroundColor = [WABrandGreen() CGColor]; _badge.layer.cornerRadius = 9;
  [self addSubview:_badge];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(unread:) name:@"WAChatsUnread" object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accentChanged) name:@"WAThemeChanged" object:nil];   // new accent colour: the badge at once
  return self;
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)accentChanged { _badge.layer.backgroundColor = [WABrandGreen() CGColor]; }
- (void)setAvatar:(UIImage *)img { _avatar = img; [self refresh]; }
// The bar as in WhatsApp's dark mode (sampled): a solid #252525 capsule, a little lighter at the bottom, with a 1.5pt
// #333 rim; the chosen tab sits in a near-black (#0E0E0E) pill.
// Sampled row by row from WhatsApp's bar: the fill is #252525, a touch lighter near the top and bottom edges; the rim is
// a thin specular line that is bright along the top and bottom (#5B5B5B) and fades out towards the round ends.
- (UIView *)glass {
  // frosted: the list blurs behind it, tinted with WhatsApp's sampled greys (78% so the frost shows)
  UIView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
  v.userInteractionEnabled = NO; v.clipsToBounds = YES;
  CALayer *gHost = ((UIVisualEffectView *)v).contentView.layer;
  CAGradientLayer *g = [CAGradientLayer layer]; g.name = @"fill"; g.opacity = 0.55f;
  int lv[11] = {48, 45, 41, 39, 35, 37, 40, 41, 45, 49, 55}; float at[11] = {0, 0.03f, 0.045f, 0.07f, 0.13f, 0.5f, 0.92f, 0.95f, 0.97f, 0.985f, 1};
  NSMutableArray *cs = [NSMutableArray array], *ls = [NSMutableArray array]; int i;
  for (i = 0; i < 11; i++) { [cs addObject:(id)[WA_RGB(lv[i], lv[i], lv[i]) CGColor]]; [ls addObject:[NSNumber numberWithFloat:at[i]]]; }
  g.colors = cs; g.locations = ls; [gHost addSublayer:g];
  CAGradientLayer *rim = [CAGradientLayer layer]; rim.name = @"rim";
  rim.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:1 alpha:0.24f] CGColor], (id)[[UIColor colorWithWhite:1 alpha:0.03f] CGColor], (id)[[UIColor colorWithWhite:1 alpha:0.0f] CGColor], (id)[[UIColor colorWithWhite:1 alpha:0.03f] CGColor], (id)[[UIColor colorWithWhite:1 alpha:0.21f] CGColor], nil];
  rim.locations = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0], [NSNumber numberWithFloat:0.25f], [NSNumber numberWithFloat:0.5f], [NSNumber numberWithFloat:0.75f], [NSNumber numberWithFloat:1], nil];
  CAShapeLayer *line = [CAShapeLayer layer]; line.fillColor = [[UIColor clearColor] CGColor]; line.strokeColor = [[UIColor whiteColor] CGColor]; line.lineWidth = 1.2f;
  rim.mask = line; [gHost addSublayer:rim];
  return v;
}
- (void)layoutGlass:(UIView *)v {
  [CATransaction begin]; [CATransaction setDisableActions:YES];
  CALayer *host = [v isKindOfClass:[UIVisualEffectView class]] ? ((UIVisualEffectView *)v).contentView.layer : v.layer;
  for (CALayer *l in host.sublayers) {
    if (![l.name isEqualToString:@"fill"] && ![l.name isEqualToString:@"rim"]) continue;
    l.frame = v.bounds;
    if ([l.name isEqualToString:@"rim"]) {
      CAShapeLayer *line = (CAShapeLayer *)l.mask; line.frame = v.bounds;
      CGFloat r = v.bounds.size.height / 2;
      line.path = [[UIBezierPath bezierPathWithRoundedRect:CGRectInset(v.bounds, 0.6f, 0.6f) cornerRadius:r - 0.6f] CGPath];
    }
  }
  [CATransaction commit];
}
- (void)layoutInTabBar {
  UITabBar *tb = (UITabBar *)self.superview; if (!tb) return;
  CGFloat W = tb.bounds.size.width, H = tb.bounds.size.height, sb = 0;
  if (@available(iOS 11.0, *)) sb = tb.safeAreaInsets.bottom;
  CGFloat bh = 61, m = 12;
  CGFloat gap = sb > 0 ? MAX(12, sb - 14.5f) : 10;                                // a touch higher than measured (19.5pt above the edge on Face ID phones)
  CGFloat capY = 30, top = H - gap - bh - capY;                                   // 30pt of fade above the capsule
  self.frame = CGRectMake(0, top, W, H - top);
  // WhatsApp (402pt-wide iPhone): the capsule is 349pt long, the same 26.5pt from both screen edges (6.6% of the width)
  m = roundf(W * 0.066f);
  CGFloat capW = W - 2 * m;
  _cap.frame = CGRectMake(m, capY, capW, bh); _cap.layer.cornerRadius = bh / 2;
  [self layoutGlass:_cap];
  _fade.frame = CGRectMake(0, 0, W, self.bounds.size.height + 40);
  CAGradientLayer *g = (CAGradientLayer *)[_fade.layer.sublayers firstObject];
  [CATransaction begin]; [CATransaction setDisableActions:YES]; g.frame = _fade.bounds; [CATransaction commit];
  NSUInteger n = [_items count], i; if (!n) return;
  CGFloat cx[8];
  // first and last tab sit as far in as WhatsApp's (12.2% and 87.7% of the capsule), the others evenly between
  for (i = 0; i < n && i < 8; i++) cx[i] = m + capW * (n == 5 ? kWACenters5[i] : (n == 1 ? 0.5f : 0.145f + (0.855f - 0.145f) * i / (n - 1)));
  for (i = 0; i < n && i < 8; i++) {
    CGFloat l = i == 0 ? m : (cx[i - 1] + cx[i]) / 2, r = i == n - 1 ? m + capW : (cx[i] + cx[i + 1]) / 2;
    UIControl *c = [_items objectAtIndex:i];
    c.frame = CGRectMake(l, capY, r - l, bh);
    CGFloat lc = cx[i] - l;                                                        // the item centre inside the control
    UIImageView *iv = [_iconViews objectAtIndex:i];
    BOOL av = [[_icons objectAtIndex:i] isEqualToString:@"@avatar"];
    // glyphs at WhatsApp's measured sizes (the image is the glyph's own size), centred 23.6pt below the capsule top
    CGSize gs = av ? CGSizeMake(27, 27) : WATabImage([_icons objectAtIndex:i], NO).size;
    if (gs.width < 1) gs = CGSizeMake(26, 26);
    iv.contentMode = av ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    iv.frame = CGRectMake(roundf(lc - gs.width / 2), roundf(23.6f - gs.height / 2), gs.width, gs.height);
    if (av) iv.layer.cornerRadius = gs.width / 2;
    UILabel *lb = [_labels objectAtIndex:i];
    CGFloat lw = MIN(2 * MIN(lc, (r - l) - lc), 80);
    lb.frame = CGRectMake(lc - lw / 2, roundf(48.8f - lb.font.ascender), lw, ceilf(lb.font.lineHeight));
  }
  [self refresh];
  [tb bringSubviewToFront:self];
}
- (CGFloat)centerOf:(NSUInteger)i {
  UIControl *c = [_items objectAtIndex:i]; UIImageView *iv = [_iconViews objectAtIndex:i];
  return c.frame.origin.x + CGRectGetMidX(iv.frame);
}
- (void)refresh {
  NSUInteger sel = _tbc ? _tbc.selectedIndex : 0, n = [_items count], i;
  for (i = 0; i < n; i++) {
    UIImageView *iv = [_iconViews objectAtIndex:i]; NSString *name = [_icons objectAtIndex:i];
    if ([name isEqualToString:@"@avatar"]) {
      iv.image = _avatar;
      iv.layer.borderWidth = 1.5f; iv.layer.borderColor = [(i == sel ? WA_RGB(200, 200, 205) : WA_RGB(120, 118, 135)) CGColor];
    } else iv.image = WATabImage(name, i == sel);
    UILabel *l = [_labels objectAtIndex:i];
    l.textColor = WA_RGB(237, 237, 237);
  }
  if (sel < n && _cap.bounds.size.width > 0) {
    CGFloat c = [self centerOf:sel], pw = 77.5f, ph = 53;
    CGFloat x = MAX(_cap.frame.origin.x + 4, MIN(CGRectGetMaxX(_cap.frame) - 4 - pw, c - pw / 2));
    CGRect pf = CGRectMake(x, _cap.frame.origin.y + (_cap.bounds.size.height - ph) / 2, pw, ph);
    BOOL anim = (_shown != NSNotFound && _shown != sel && self.window);
    _pill.hidden = NO; _pill.layer.cornerRadius = ph / 2;
    if (anim) [UIView animateWithDuration:0.38 delay:0 usingSpringWithDamping:0.75f initialSpringVelocity:0.2f options:UIViewAnimationOptionBeginFromCurrentState animations:^{ self->_pill.frame = pf; } completion:nil];
    else _pill.frame = pf;
    _shown = sel;
  } else _pill.hidden = YES;
  [self placeBadge];
}
- (void)placeBadge {
  if (_badgeIndex >= [_items count] || _badge.hidden) return;
  CGFloat bw = MAX(18, ceilf([_badge.text sizeWithAttributes:[NSDictionary dictionaryWithObject:_badge.font forKey:NSFontAttributeName]].width) + 10);
  CGFloat c = [self centerOf:_badgeIndex] + 16.7f;
  _badge.frame = CGRectMake(roundf(c - 9), _cap.frame.origin.y + 17 - 9, bw, 18);
  [self bringSubviewToFront:_badge];
}
- (void)unread:(NSNotification *)n {
  UIViewController *nav = [[n userInfo] objectForKey:@"nav"];
  NSInteger cnt = [[[n userInfo] objectForKey:@"count"] integerValue];
  NSUInteger idx = nav ? [_tbc.viewControllers indexOfObject:nav] : NSNotFound;
  if (idx == NSNotFound) return;
  _badgeIndex = idx; _badge.hidden = cnt <= 0;
  _badge.text = cnt > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)cnt];
  [self placeBadge];
}
- (void)down:(UIControl *)c { [UIView animateWithDuration:0.12 animations:^{ c.transform = CGAffineTransformMakeScale(0.92f, 0.92f); }]; }
- (void)up:(UIControl *)c { [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.6f initialSpringVelocity:0 options:0 animations:^{ c.transform = CGAffineTransformIdentity; } completion:nil]; }
- (void)tap:(UIControl *)c {
  UITabBarController *t = _tbc; if (!t) return;
  NSUInteger i = c.tag; if (i >= [t.viewControllers count]) return;
  if (@available(iOS 10.0, *)) { UISelectionFeedbackGenerator *fb = [[UISelectionFeedbackGenerator alloc] init]; [fb selectionChanged]; }
  if (t.selectedIndex == i) {                                                       // tapping the open tab: back to its first screen
    UIViewController *v = [t.viewControllers objectAtIndex:i];
    if ([v isKindOfClass:[UINavigationController class]]) [(UINavigationController *)v popToRootViewControllerAnimated:YES];
    return;
  }
  t.selectedIndex = i;
  [self refresh];
}
// Touches: only the capsule takes them; the fade above lets them through to the list.
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
  if (self.hidden || self.alpha < 0.01f) return nil;
  if (!CGRectContainsPoint(CGRectInset(_cap.frame, 0, -4), p)) return nil;
  UIView *h = [super hitTest:p withEvent:e];
  return h ? h : self;
}
@end

// ---- the long-press menu of WhatsApp for iOS 26: a preview of the chat, and under it a glass list with icons ----------
// 237pt wide, 18pt from the left, rows 40pt (8.8pt padding top and bottom), icons centred 35pt in, titles at 59pt, 17pt.
@interface WAContextMenuHost : UIControl
@property (copy, nonatomic) void (^pick)(NSInteger);
@property (strong, nonatomic) UIView *hl;
@end
@implementation WAContextMenuHost
- (void)close { [UIView animateWithDuration:0.2 animations:^{ self.alpha = 0; } completion:^(BOOL f) { [self removeFromSuperview]; }]; }
- (void)chose:(UIButton *)b { void (^p)(NSInteger) = self.pick; self.pick = nil; NSInteger i = b.tag; [self close]; if (p) p(i); }
- (void)hi:(UIButton *)b { self.hl.hidden = NO; self.hl.frame = CGRectMake(8, b.frame.origin.y + 1, b.bounds.size.width - 16, b.bounds.size.height - 2); }
- (void)lo:(UIButton *)b { self.hl.hidden = YES; }
@end
void WAShowContextMenu(UIView *host, UIView *preview, NSArray *titles, NSArray *icons, NSInteger destructive, void (^pick)(NSInteger index)) {
  if (!host || ![titles count]) return;
  WAContextMenuHost *o = [[WAContextMenuHost alloc] initWithFrame:host.bounds];
  o.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; o.pick = pick;
  [o addTarget:o action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
  UIVisualEffectView *dim = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
  dim.frame = o.bounds; dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; dim.userInteractionEnabled = NO; dim.alpha = 0.45f;
  [o addSubview:dim];
  { UIView *sh = [[UIView alloc] initWithFrame:o.bounds]; sh.autoresizingMask = dim.autoresizingMask; sh.userInteractionEnabled = NO; sh.layer.backgroundColor = [[UIColor colorWithWhite:0 alpha:0.45f] CGColor]; [o addSubview:sh]; }
  CGFloat mw = 237, rh = 40, pad = 8.8f, mh = pad * 2 + rh * [titles count];
  CGFloat top = 20, bot = 0;
  if (@available(iOS 11.0, *)) { top = MAX(20, host.safeAreaInsets.top); bot = host.safeAreaInsets.bottom; }
  UIVisualEffectView *menu = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
  { UIView *tint = [[UIView alloc] initWithFrame:CGRectMake(0, 0, mw, mh)]; tint.layer.backgroundColor = [[UIColor colorWithRed:0.16f green:0.16f blue:0.18f alpha:0.78f] CGColor]; [menu.contentView addSubview:tint]; }
  menu.layer.cornerRadius = 24; menu.clipsToBounds = YES; menu.layer.borderWidth = 0.6f; menu.layer.borderColor = [[UIColor colorWithWhite:1 alpha:0.10f] CGColor];
  o.hl = [[UIView alloc] init]; o.hl.hidden = YES; o.hl.userInteractionEnabled = NO; o.hl.layer.backgroundColor = [[UIColor colorWithWhite:1 alpha:0.13f] CGColor]; o.hl.layer.cornerRadius = 19;
  [menu.contentView addSubview:o.hl];
  NSUInteger i;
  for (i = 0; i < [titles count]; i++) {
    BOOL red = (NSInteger)i == destructive;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = (NSInteger)i;
    b.frame = CGRectMake(0, pad + i * rh, mw, rh);
    UIImage *ic = i < [icons count] ? [[UIImage imageNamed:[icons objectAtIndex:i]] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : nil;
    if (ic) { UIImageView *iv = [[UIImageView alloc] initWithImage:ic]; iv.frame = CGRectMake(35 - 11, (rh - 22) / 2, 22, 22); iv.userInteractionEnabled = NO; [b addSubview:iv]; }
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(59, 0, mw - 59 - 12, rh)]; l.userInteractionEnabled = NO;
    l.text = [titles objectAtIndex:i]; l.font = [UIFont systemFontOfSize:17]; l.backgroundColor = [UIColor clearColor];
    l.textColor = red ? WA_RGB(235, 87, 87) : [UIColor whiteColor];
    [b addSubview:l];
    [b addTarget:o action:@selector(chose:) forControlEvents:UIControlEventTouchUpInside];
    [b addTarget:o action:@selector(hi:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [b addTarget:o action:@selector(lo:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [menu.contentView addSubview:b];
  }
  CGFloat x = 18, ph = preview ? MIN(343, host.bounds.size.height - bot - 16 - mh - 16 - (top + 8)) : 0;
  CGFloat py = top + 8, my = preview ? py + ph + 16 : MAX(top + 8, (host.bounds.size.height - mh) / 2);
  if (preview && ph < 120) { preview = nil; my = MAX(top + 8, host.bounds.size.height - bot - 16 - mh); }
  if (preview) {
    preview.frame = CGRectMake(x, py, mw, ph); preview.layer.cornerRadius = 22; preview.clipsToBounds = YES; preview.userInteractionEnabled = NO;
    preview.layer.borderWidth = 0.6f; preview.layer.borderColor = [[UIColor colorWithWhite:1 alpha:0.12f] CGColor];
    [o addSubview:preview];
  }
  menu.frame = CGRectMake(x, my, mw, mh);
  [o addSubview:menu];
  [host addSubview:o];
  o.alpha = 0; menu.transform = CGAffineTransformMakeScale(0.6f, 0.6f); menu.layer.anchorPoint = CGPointMake(0.15f, 0); menu.frame = CGRectMake(x, my, mw, mh);
  menu.transform = CGAffineTransformMakeScale(0.6f, 0.6f);
  preview.transform = CGAffineTransformMakeScale(0.94f, 0.94f);
  [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.8f initialSpringVelocity:0.3f options:0 animations:^{ o.alpha = 1; menu.transform = CGAffineTransformIdentity; preview.transform = CGAffineTransformIdentity; } completion:nil];
}

@interface UITabBar (WAFloat)
- (UIView *)wa_hitTest:(CGPoint)p withEvent:(UIEvent *)e;
@end
@implementation UITabBar (WAFloat)
// Our capsule reaches above the system bar on Home-button phones: let it take touches there. The system bar's own
// (invisible) buttons never get any.
- (UIView *)wa_hitTest:(CGPoint)p withEvent:(UIEvent *)e {
  UIView *fb = [self viewWithTag:7320];
  if (![fb isKindOfClass:[WAFloatTabBar class]] || self.hidden || self.alpha < 0.01f) return [self wa_hitTest:p withEvent:e];
  UIView *h = [fb hitTest:[self convertPoint:p toView:fb] withEvent:e];
  if (h) return h;
  return CGRectContainsPoint(self.bounds, p) ? self : nil;
}
@end

@interface UIViewController (WADark)
- (void)wa_viewDidLoad;
@end
@implementation UIViewController (WADark)
// Bars are translucent glass: table screens scroll under them, screens laid out by hand start below them.
- (void)wa_viewDidLoad {
  [self wa_viewDidLoad];
  if ([self isKindOfClass:[UINavigationController class]]) {
    UINavigationBar *nb = ((UINavigationController *)self).navigationBar;
    nb.barStyle = UIBarStyleBlack; nb.translucent = NO; nb.barTintColor = [UIColor blackColor]; nb.tintColor = WAGreen();
    nb.shadowImage = [[UIImage alloc] init]; [nb setBackgroundImage:nil forBarMetrics:UIBarMetricsDefault];
  }
  if ([self isKindOfClass:[UITabBarController class]]) {
    // the tabs float: a dark capsule with a hairline rim over the content, like the chat's own buttons
    UITabBar *tb = ((UITabBarController *)self).tabBar;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 1); UIImage *clear = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    tb.translucent = YES; tb.barTintColor = nil; tb.backgroundImage = clear; tb.shadowImage = clear;
    WALayoutTabCapsule(tb);
  }
  if ([self isKindOfClass:[UITableViewController class]]) {
    self.extendedLayoutIncludesOpaqueBars = YES;
    UITableView *tv = ((UITableViewController *)self).tableView;                   // real heights only: estimates make the list jump near the top
    tv.estimatedRowHeight = 0; tv.estimatedSectionHeaderHeight = 0; tv.estimatedSectionFooterHeight = 0;
  }   // otherwise the big title snaps instead of shrinking
  if (![self isKindOfClass:[UITableViewController class]] && ![NSStringFromClass([self class]) isEqualToString:@"ChatViewController"] &&
      [NSStringFromClass([self class]) rangeOfString:@"UI"].location != 0 && [NSStringFromClass([self class]) rangeOfString:@"_"].location != 0)
    self.edgesForExtendedLayout = UIRectEdgeNone;
  if (@available(iOS 11.0, *)) {
    if (self.navigationItem.largeTitleDisplayMode == UINavigationItemLargeTitleDisplayModeAutomatic) self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
  }
}
@end

static void WASwapInstance(Class k, SEL a, SEL b) {
  Method m1 = class_getInstanceMethod(k, a), m2 = class_getInstanceMethod(k, b);
  if (m1 && m2) method_exchangeImplementations(m1, m2);
}

void WAInstallClassicLook(void) {
  WASwapInstance([UIView class], @selector(setBackgroundColor:), @selector(wa_setBackgroundColor:));
  WASwapInstance([UIView class], @selector(didMoveToWindow), @selector(wa_didMoveToWindow));
  WASwapInstance([UILabel class], @selector(setTextColor:), @selector(wa_setTextColor:));
  WASwapInstance([UIButton class], @selector(setTitleColor:forState:), @selector(wa_setTitleColor:forState:));
  WASwapInstance([UINavigationBar class], @selector(setTintColor:), @selector(wa_setTintColor:));
  WASwapInstance([UIViewController class], @selector(viewDidLoad), @selector(wa_viewDidLoad));
  WASwapInstance([UITabBar class], @selector(hitTest:withEvent:), @selector(wa_hitTest:withEvent:));

  UIColor *green = WAGreen(), *white = [UIColor whiteColor];
  UINavigationBar *nb = [UINavigationBar appearance];
  [nb setBarStyle:UIBarStyleBlack]; [nb setTintColor:green]; [nb setBarTintColor:[UIColor blackColor]];
  [nb setTitleTextAttributes:[NSDictionary dictionaryWithObjectsAndKeys:white, NSForegroundColorAttributeName, [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold], NSFontAttributeName, nil]];
  if (@available(iOS 11.0, *)) [nb setLargeTitleTextAttributes:[NSDictionary dictionaryWithObjectsAndKeys:white, NSForegroundColorAttributeName, [UIFont systemFontOfSize:30 weight:UIFontWeightBold], NSFontAttributeName, nil]];
  UIToolbar *tb = [UIToolbar appearance];
  [tb setBarStyle:UIBarStyleBlack]; [tb setTintColor:green];
  UITabBar *tab = [UITabBar appearance];
  [tab setBarStyle:UIBarStyleBlack]; [tab setTintColor:white];                                        // white icons and labels, like WhatsApp
  if (@available(iOS 10.0, *)) [tab setUnselectedItemTintColor:white];
  { NSDictionary *ta = [NSDictionary dictionaryWithObjectsAndKeys:white, NSForegroundColorAttributeName, [UIFont systemFontOfSize:10.5f weight:UIFontWeightSemibold], NSFontAttributeName, nil];
    [[UITabBarItem appearance] setTitleTextAttributes:ta forState:UIControlStateNormal]; [[UITabBarItem appearance] setTitleTextAttributes:ta forState:UIControlStateSelected]; }
  // only appearance properties here: anything else (keyboardAppearance, barStyle of a search bar) makes UIKit throw at launch
  UISearchBar *sb = [UISearchBar appearance];
  [sb setBarTintColor:[UIColor blackColor]]; [sb setTintColor:green];
  [[UISegmentedControl appearance] setTintColor:green];
  [[UISwitch appearance] setOnTintColor:green];
  [[UIProgressView appearance] setProgressTintColor:green];
  UITableView *tv = [UITableView appearance];
  [tv setBackgroundColor:[UIColor blackColor]]; [tv setSeparatorColor:WA_RGB(56, 56, 58)];
  if (@available(iOS 11.0, *)) [[UITableView appearance] setSectionIndexColor:green];
  [[UITableViewCell appearance] setBackgroundColor:[UIColor blackColor]];
  [[UIApplication sharedApplication] setStatusBarStyle:UIStatusBarStyleLightContent];
}

// The list's big title as part of its header: it scrolls away with the rows, no small bar takes its place.
// WhatsApp's tab header: a row of round glass buttons (⋯ on the left, actions on the right), then the big bold title.
UIView *WATitleHeader(NSString *title, UIView *below, CGFloat width) {
  // WhatsApp (iOS 26), measured: 42pt round buttons at the very top, the 30.5pt bold title on a baseline 86pt down
  CGFloat th = 104, bh = below ? below.bounds.size.height : 0;          // (everything 8pt lower than measured: clear of the status bar fade)
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, th + bh)];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth; v.backgroundColor = [UIColor clearColor];   // clear: the pull-to-refresh spinner behind it stays visible
  UIFont *tf = [UIFont systemFontOfSize:30.5f weight:UIFontWeightBold];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(18, roundf(94.3f - tf.ascender), width - 36, ceilf(tf.lineHeight))];
  l.autoresizingMask = UIViewAutoresizingFlexibleWidth; l.tag = 7310;
  l.text = title; l.font = tf; l.textColor = [UIColor whiteColor]; l.backgroundColor = [UIColor clearColor];
  [v addSubview:l];
  if (below) { below.frame = CGRectMake(0, th, width, bh); below.autoresizingMask = UIViewAutoresizingFlexibleWidth; [v addSubview:below]; }
  return v;
}
void WATopShade(UIViewController *vc, BOOL show) {
  UIView *host = vc.navigationController.view;
  if (!host) return;
  UIView *s = [host viewWithTag:7303];
  CGFloat top = [UIApplication sharedApplication].statusBarHidden ? 0 : 20;       // landscape iPhone: no status bar, no shade over the title
  if (@available(iOS 11.0, *)) top = [UIApplication sharedApplication].statusBarHidden ? 0 : MAX(host.safeAreaInsets.top, 20);
  if (top < 1) show = NO;
  if (!s && show) {
    s = [[UIView alloc] init]; s.tag = 7303; s.userInteractionEnabled = NO;
    CAGradientLayer *g = [CAGradientLayer layer];
    g.colors = [NSArray arrayWithObjects:(id)[[UIColor blackColor] CGColor], (id)[[UIColor blackColor] CGColor], (id)[[UIColor colorWithWhite:0 alpha:0] CGColor], nil];
    [s.layer addSublayer:g];
    [host addSubview:s];
  }
  if (!s) return;
  s.frame = CGRectMake(0, 0, host.bounds.size.width, top + 6);                  // a short fade: the round buttons stay clear of it
  CAGradientLayer *g = (CAGradientLayer *)[s.layer.sublayers firstObject];
  g.locations = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0], [NSNumber numberWithFloat:top / (top + 6)], [NSNumber numberWithFloat:1], nil];
  [CATransaction begin]; [CATransaction setDisableActions:YES]; g.frame = s.bounds; [CATransaction commit];
  [host bringSubviewToFront:s];
  s.alpha = show ? 1 : 0;
}

NSHashTable *WAAccentViews(void) { static NSHashTable *t; if (!t) t = [NSHashTable weakObjectsHashTable]; return t; }   // views filled with the accent colour
UIButton *WAHeaderCircle(UIView *header, NSString *glyph, int slot, BOOL green, id target, SEL action) {
  CGFloat d = 42, y = 8, x = slot < 0 ? 18 : header.bounds.size.width - 18 - d - slot * 53.5f;   // WhatsApp: 42pt, 18pt in, centres 53.5pt apart
  UIButton *b;
  if (green) {                                                                       // the accent disc (the + of the chat list): follows a new accent colour at once
    b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(x, y, d, d);
    b.layer.backgroundColor = [WABrandGreen() CGColor]; b.layer.cornerRadius = d / 2;
    [b setImage:WAGlyph(glyph, 24, [UIColor whiteColor]) forState:UIControlStateNormal];
    [WAAccentViews() addObject:b];
  } else {
    UIImage *art = [[UIImage imageNamed:glyph] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];   // e.g. hdr_camera (the filled camera)
    b = WAGlassButton(CGRectMake(x, y, d, d), art ? art : WAGlyph(glyph, 24, [UIColor whiteColor]));
  }
  b.autoresizingMask = slot < 0 ? UIViewAutoresizingFlexibleRightMargin : UIViewAutoresizingFlexibleLeftMargin;
  [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
  [header addSubview:b];
  return b;
}
UIButton *WASmallCircle(NSString *glyph, CGRect frame, id target, SEL action) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = frame;
  CGFloat d = MIN(frame.size.width, frame.size.height);
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(d, d), NO, 0); [WA_RGB(44, 44, 46) setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, d, d)] fill];
  UIImage *disc = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  [b setBackgroundImage:disc forState:UIControlStateNormal];
  [b setImage:WAGlyph(glyph, roundf(d * 0.56f), [UIColor whiteColor]) forState:UIControlStateNormal];
  [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
  return b;
}
UIButton *WATitleHeaderButton(UIView *header, NSString *title, id target, SEL action) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.titleLabel.font = [UIFont systemFontOfSize:17];
  [b setTitle:title forState:UIControlStateNormal]; b.tintColor = WAGreen(); [b setTitleColor:WAGreen() forState:UIControlStateNormal];
  [b setTitleColor:WASecondaryText() forState:UIControlStateDisabled];
  [b sizeToFit];
  CGFloat bw = b.bounds.size.width + 16;
  b.frame = CGRectMake(header.bounds.size.width - bw - 8, 10, bw, 36);
  b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
  [header addSubview:b];
  UILabel *l = (UILabel *)[header viewWithTag:7310];
  if (l) { CGRect f = l.frame; f.size.width = header.bounds.size.width - 32 - bw; l.frame = f; }
  return b;
}

// A frosted menu like iOS's: the screen blurs, a glass list grows out of the button it belongs to.
@interface WAGlassMenuHost : UIControl
@property (copy, nonatomic) void (^pick)(NSInteger);
@end
@implementation WAGlassMenuHost
- (void)close { [UIView animateWithDuration:0.18 animations:^{ self.alpha = 0; } completion:^(BOOL f) { [self removeFromSuperview]; }]; }
- (void)chose:(UIButton *)b { void (^p)(NSInteger) = self.pick; self.pick = nil; NSInteger i = b.tag; [self close]; if (p) p(i); }
@end
void WAShowGlassMenu(UIView *host, CGRect anchor, NSArray *titles, void (^pick)(NSInteger index)) {
  if (!host || ![titles count]) return;
  WAGlassMenuHost *o = [[WAGlassMenuHost alloc] initWithFrame:host.bounds];
  o.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; o.pick = pick;
  [o addTarget:o action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
  UIVisualEffectView *dim = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
  dim.frame = o.bounds; dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; dim.userInteractionEnabled = NO; dim.alpha = 0.7f;
  [o addSubview:dim];
  CGFloat mw = 230, rh = 48, mh = rh * [titles count];
  UIView *menu = WAGlassView(CGRectMake(0, 0, mw, mh), 14); menu.userInteractionEnabled = YES;
  NSUInteger i;
  for (i = 0; i < [titles count]; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = (NSInteger)i;
    b.frame = CGRectMake(0, i * rh, mw, rh);
    b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft; b.contentEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 18);
    b.titleLabel.font = [UIFont systemFontOfSize:17]; [b setTitle:[titles objectAtIndex:i] forState:UIControlStateNormal];
    NSString *tt = [titles objectAtIndex:i]; BOOL red = [tt hasPrefix:WAT(@"Elimina")] || [tt hasPrefix:@"Delete"] || [tt hasPrefix:@"L\u00F6schen"];
    [b setTitleColor:red ? WA_RGB(255, 69, 58) : [UIColor whiteColor] forState:UIControlStateNormal]; [b setTitleColor:[UIColor colorWithWhite:1 alpha:0.5f] forState:UIControlStateHighlighted];
    [b addTarget:o action:@selector(chose:) forControlEvents:UIControlEventTouchUpInside];
    [WAGlassContent(menu) addSubview:b];
    if (i) { UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(0, i * rh, mw, 0.5f)]; sep.backgroundColor = [UIColor colorWithWhite:1 alpha:0.15f]; [WAGlassContent(menu) addSubview:sep]; }
  }
  CGFloat x = MIN(host.bounds.size.width - 12 - mw, MAX(12, CGRectGetMaxX(anchor) - mw));
  BOOL above = CGRectGetMidY(anchor) > host.bounds.size.height / 2;
  CGFloat y = above ? anchor.origin.y - 10 - mh : CGRectGetMaxY(anchor) + 10;
  menu.frame = CGRectMake(x, y, mw, mh);
  menu.layer.anchorPoint = CGPointMake((CGRectGetMidX(anchor) - x) / mw, above ? 1 : 0); menu.frame = CGRectMake(x, y, mw, mh);
  [o addSubview:menu];
  [host addSubview:o];
  o.alpha = 0; menu.transform = CGAffineTransformMakeScale(0.3f, 0.3f);
  [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.8f initialSpringVelocity:0.3f options:0 animations:^{ o.alpha = 1; menu.transform = CGAffineTransformIdentity; } completion:nil];
}


// The emoji that iOS 12 lacks (Unicode 12 and later), as strings, in the usual order. Empty until the list was fetched once.
NSArray *WANewEmoji(void) {
  (void)WAEmojiNames();
  NSString *p = [[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0] stringByAppendingPathComponent:@"Emoji"] stringByAppendingPathComponent:@"new16.plist"];
  NSArray *codes = [NSArray arrayWithContentsOfFile:p];
  if ([codes count] && ![codes containsObject:@"1faea"]) codes = [codes arrayByAddingObject:@"1faea"];   // Emoji 17's distorted face (not in emoji-data yet)
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *u in codes) {
    NSMutableString *s = [NSMutableString string];
    for (NSString *h in [u componentsSeparatedByString:@"-"]) {
      unsigned int cp = 0; [[NSScanner scannerWithString:h] scanHexInt:&cp]; if (!cp) continue;
      uint32_t le = CFSwapInt32HostToLittle(cp);
      NSString *ch = [[NSString alloc] initWithBytes:&le length:4 encoding:NSUTF32LittleEndianStringEncoding]; if (ch) [s appendString:ch];
    }
    if ([s length]) [out addObject:s];
  }
  return out;
}

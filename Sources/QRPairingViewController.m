#import "QRPairingViewController.h"
#import "SocketManager.h"
#import "WAPairing.h"
#import "WACrypto.h"
#import "QRCodeGen.h"
#import "WAModels.h"
#import "WAUI.h"
#import "WAIcons.h"
#import "WASyncScreen.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - QR view (real code, drawn from the encoder's module matrix)

@interface WAQRView : UIView
@property (nonatomic, copy) NSData *modules;     // size*size bytes, 1 = dark
@property (nonatomic, assign) int size;
@end

@implementation WAQRView
@synthesize modules, size;
- (void)drawRect:(CGRect)r {
  CGContextRef c = UIGraphicsGetCurrentContext();
  [[UIColor whiteColor] setFill];
  CGContextFillRect(c, self.bounds);
  if (!self.modules || self.size <= 0) return;
  const uint8_t *m = (const uint8_t *)[self.modules bytes];
  int quiet = 4;                                   // mandatory light margin, in modules
  CGFloat unit = floorf(self.bounds.size.width / (CGFloat)(self.size + 2 * quiet));
  if (unit < 1) unit = 1;
  CGFloat origin = floorf((self.bounds.size.width - unit * self.size) / 2);
  [[UIColor blackColor] setFill];
  for (int y = 0; y < self.size; y++) {
    int x = 0;
    while (x < self.size) {                        // merge horizontal runs: no hairline gaps between modules
      if (!m[y * self.size + x]) { x++; continue; }
      int start = x;
      while (x < self.size && m[y * self.size + x]) x++;
      CGContextFillRect(c, CGRectMake(origin + start * unit, origin + y * unit, (x - start) * unit, unit));
    }
  }
}
@end

#pragma mark - Sync artwork (unchanged from the original screen)

@interface WASyncIconsView : UIView
@end

// Animated: small chat bubbles travel from the phone to the cloud, the cloud "breathes".
@implementation WASyncIconsView {
  NSTimer *_t;
  CFTimeInterval _t0;
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  [_t invalidate]; _t = nil;
  if (self.window) {
    _t0 = CACurrentMediaTime();
    _t = [NSTimer timerWithTimeInterval:1.0 / 30.0 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_t forMode:NSRunLoopCommonModes];
  }
}
- (void)tick { [self setNeedsDisplay]; }
- (void)dealloc { [_t invalidate]; }

- (void)drawRect:(CGRect)r {
  CFTimeInterval now = CACurrentMediaTime() - _t0;
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGFloat kk = self.bounds.size.width / 320.0;      // artwork is designed on 320x140 and scaled for iPhone/iPad
  CGContextScaleCTM(c, kk, kk);
  CGFloat w = 320;
  [[UIColor whiteColor] setStroke];
  UIBezierPath *ph = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(w / 2 - 150, 10, 70, 120) cornerRadius:12];
  ph.lineWidth = 4; [ph stroke];
  UIBezierPath *sc = [UIBezierPath bezierPathWithRect:CGRectMake(w / 2 - 142, 28, 54, 76)];
  sc.lineWidth = 3; [sc stroke];
  UIBezierPath *hb = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(w / 2 - 121, 110, 12, 12)];
  hb.lineWidth = 3; [hb stroke];
  CGFloat ox = w / 2, oy = 25;
  // travelling bubbles (phone -> cloud), each fades in and out along the way
  for (int i = 0; i < 4; i++) {
    CGFloat p = fmod(now * 0.55 + i * 0.25, 1.0);
    CGFloat x = (w / 2 - 70) + p * 70, y = 66 + 6 * sin(p * M_PI * 2 + i);
    CGFloat a = sin(p * M_PI);
    [[UIColor colorWithWhite:1 alpha:0.25 + 0.75 * a] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y - 5, 12, 10) cornerRadius:3] fill];
    UIBezierPath *tail = [UIBezierPath bezierPath];
    [tail moveToPoint:CGPointMake(x + 2, y + 4)]; [tail addLineToPoint:CGPointMake(x, y + 9)]; [tail addLineToPoint:CGPointMake(x + 6, y + 5)]; [tail fill];
  }
  [[UIColor whiteColor] setFill];
  CGContextSaveGState(c);
  { CGFloat br = 1.0 + 0.03 * sin(now * 3.0);                       // cloud breathing
    CGContextTranslateCTM(c, ox + 76, oy + 60); CGContextScaleCTM(c, br, br); CGContextTranslateCTM(c, -(ox + 76), -(oy + 60)); }
  UIBezierPath *cl = [UIBezierPath bezierPath];
  [cl moveToPoint:CGPointMake(ox + 40, oy + 84)];
  [cl addCurveToPoint:CGPointMake(ox + 26, oy + 52) controlPoint1:CGPointMake(ox + 16, oy + 84) controlPoint2:CGPointMake(ox + 8, oy + 62)];
  [cl addCurveToPoint:CGPointMake(ox + 66, oy + 38) controlPoint1:CGPointMake(ox + 24, oy + 30) controlPoint2:CGPointMake(ox + 52, oy + 22)];
  [cl addCurveToPoint:CGPointMake(ox + 114, oy + 52) controlPoint1:CGPointMake(ox + 78, oy + 14) controlPoint2:CGPointMake(ox + 118, oy + 22)];
  [cl addCurveToPoint:CGPointMake(ox + 112, oy + 84) controlPoint1:CGPointMake(ox + 140, oy + 54) controlPoint2:CGPointMake(ox + 138, oy + 84)];
  [cl closePath];
  cl.lineWidth = 4; cl.lineJoinStyle = kCGLineJoinRound;
  [cl stroke];
  CGContextRestoreGState(c);
}
@end

#pragma mark - Sync progress bar (glossy blue with moving barber-pole stripes, iOS 6 style)

@interface WASyncBar : UIView
- (void)setProgress:(float)p animated:(BOOL)a;
@end
@implementation WASyncBar {
  float _target, _shown;
  NSTimer *_t;
  CFTimeInterval _t0;
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  [_t invalidate]; _t = nil;
  if (self.window) {
    _t0 = CACurrentMediaTime();
    _t = [NSTimer timerWithTimeInterval:1.0 / 30.0 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_t forMode:NSRunLoopCommonModes];
  }
}
- (void)dealloc { [_t invalidate]; }
- (void)setProgress:(float)p animated:(BOOL)a { _target = MAX(0, MIN(1, p)); if (!a) _shown = _target; }
- (void)tick { _shown += (_target - _shown) * 0.08f; [self setNeedsDisplay]; }
- (void)drawRect:(CGRect)r {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGRect b = CGRectInset(self.bounds, 0.5, 0.5);
  CGFloat rad = b.size.height / 2;
  UIBezierPath *track = [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:rad];
  CGContextSaveGState(c); [track addClip];
  [WAUI fillRect:b top:WA_RGB(30, 34, 42) bottom:WA_RGB(88, 94, 106)];
  CGFloat fw = MAX(b.size.height, b.size.width * _shown);
  CGRect fr = CGRectMake(b.origin.x, b.origin.y, fw, b.size.height);
  UIBezierPath *fill = [UIBezierPath bezierPathWithRoundedRect:fr cornerRadius:rad];
  CGContextSaveGState(c); [fill addClip];
  [WAUI fillRect:fr top:WA_RGB(150, 200, 250) bottom:WA_RGB(30, 104, 205)];
  CGFloat off = fmod((CACurrentMediaTime() - _t0) * 24, 24);
  [[UIColor colorWithWhite:1 alpha:0.22] setFill];
  for (CGFloat x = fr.origin.x - 24 + off; x < fr.origin.x + fr.size.width + 24; x += 24) {
    UIBezierPath *st = [UIBezierPath bezierPath];
    [st moveToPoint:CGPointMake(x, fr.origin.y + fr.size.height)]; [st addLineToPoint:CGPointMake(x + 12, fr.origin.y + fr.size.height)];
    [st addLineToPoint:CGPointMake(x + 24, fr.origin.y)]; [st addLineToPoint:CGPointMake(x + 12, fr.origin.y)]; [st closePath]; [st fill];
  }
  CGContextRestoreGState(c);
  [WAUI fillRect:CGRectMake(fr.origin.x, fr.origin.y, fr.size.width, fr.size.height / 2) top:[UIColor colorWithWhite:1 alpha:0.5] bottom:[UIColor colorWithWhite:1 alpha:0.05]];
  CGContextRestoreGState(c);
  [WA_RGB(16, 18, 24) setStroke]; track.lineWidth = 1; [track stroke];
}
@end

#pragma mark - Welcome logo (drawn: green glossy badge with speech bubble)

@interface WALogoView : UIView
@end
@implementation WALogoView
- (void)drawRect:(CGRect)r {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGRect b = CGRectInset(self.bounds, 4, 4);
  UIBezierPath *rr = [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:24];
  CGContextSaveGState(c);
  CGContextSetShadowWithColor(c, CGSizeMake(0, 3), 6, [[UIColor colorWithWhite:0 alpha:0.6] CGColor]);
  [WA_RGB(40, 150, 56) setFill]; [rr fill];
  CGContextRestoreGState(c);
  CGContextSaveGState(c);
  [rr addClip];
  CGFloat cols[8] = {0.55, 0.88, 0.50, 1, 0.14, 0.58, 0.20, 1};
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGGradientRef g = CGGradientCreateWithColorComponents(cs, cols, NULL, 2);
  CGContextDrawLinearGradient(c, g, CGPointMake(0, b.origin.y), CGPointMake(0, b.origin.y + b.size.height), 0);
  CGGradientRelease(g);
  CGFloat gl[8] = {1, 1, 1, 0.45, 1, 1, 1, 0.05};
  g = CGGradientCreateWithColorComponents(cs, gl, NULL, 2);
  CGContextDrawLinearGradient(c, g, CGPointMake(0, b.origin.y), CGPointMake(0, b.origin.y + b.size.height / 2), 0);
  CGGradientRelease(g); CGColorSpaceRelease(cs);
  CGContextRestoreGState(c);
  [WA_RGB(24, 98, 36) setStroke]; rr.lineWidth = 2; [rr stroke];
  // speech bubble with a check mark (same artwork as the app icon)
  CGFloat cx = CGRectGetMidX(b), cy = CGRectGetMidY(b) - 4;
  UIBezierPath *bub = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - 32, cy - 30, 64, 58)];
  [bub moveToPoint:CGPointMake(cx - 26, cy + 18)];
  [bub addLineToPoint:CGPointMake(cx - 34, cy + 36)];
  [bub addLineToPoint:CGPointMake(cx - 8, cy + 26)];
  [bub closePath];
  CGContextSaveGState(c);
  CGContextSetShadowWithColor(c, CGSizeMake(0, 2), 3, [[UIColor colorWithWhite:0 alpha:0.35] CGColor]);
  [[UIColor whiteColor] setFill]; [bub fill];
  CGContextRestoreGState(c);
  UIBezierPath *ck = [UIBezierPath bezierPath];
  [ck moveToPoint:CGPointMake(cx - 15, cy)]; [ck addLineToPoint:CGPointMake(cx - 5, cy + 11)]; [ck addLineToPoint:CGPointMake(cx + 16, cy - 12)];
  ck.lineWidth = 7; ck.lineCapStyle = kCGLineCapRound; ck.lineJoinStyle = kCGLineJoinRound;
  [WA_RGB(24, 140, 80) setStroke]; [ck stroke];
}
@end

#pragma mark - Controller

static const int kMaxRerefs = 5;   // the server hands out at most 5 refreshed codes per connection
static NSString *const kInstructions = @"Open WhatsApp on your phone, go to Settings > Linked devices, tap Link a device, then point your phone at this screen to scan the code.";

@interface QRPairingViewController () <WAPairingDelegate>
@end

@implementation QRPairingViewController {
  UIView *_scan, *_sign, *_sync, *_welcome;
  UIScrollView *_wScroll, *_scroll;
  UIView *_wLogo;
  UILabel *_wTitle, *_wText, *_wSteps;
  UIButton *_wBtn;
  UINavigationBar *_nb;
  UIImageView *_card;
  WAQRView *_qr;
  UIActivityIndicatorView *_qrSpin, *_spin;
  UILabel *_status, *_ins, *_syncLabel;
  WASyncScreenView *_syncScreen;
  NSTimer *_refTimer, *_featTimer;
  WAPairing *_pair;
  UIImageView *_featCard; UILabel *_featHead, *_featTitle, *_featBody, *_featSteps; UIPageControl *_dots; UIView *_featBadge; UIImageView *_featIcon; int _featIdx;

  WAKeyPair *_keys;
  NSString *_clientId;
  NSString *_initTag, *_rerefTag;
  int _rerefCount;
  BOOL _canRetry;           // QR expired or the connection failed: tapping the code starts over
  BOOL _restartPending;
  BOOL _finished;           // keys derived and saved; the socket is no longer needed
  BOOL _busy;               // sync animation running
  BOOL _started;            // pairing socket started (after "Agree and Continue")
}

// iPad setup: QR on the left, a "what you can do" slideshow on the right (like the Ubuntu installer).
#define FeatureSlides() WAFeatureSlides()

static UILabel *Label(NSString *t, CGFloat size, BOOL bold, UIColor *col, CGRect f) {
  UILabel *l = [[UILabel alloc] initWithFrame:f];
  l.text = t; l.textAlignment = NSTextAlignmentCenter; l.numberOfLines = 0;
  l.font = bold ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];
  l.textColor = col; l.backgroundColor = [UIColor clearColor];
  l.shadowColor = [UIColor blackColor]; l.shadowOffset = CGSizeMake(0, -1);
  return l;
}

- (UIView *)centerBox:(CGSize)s {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, s.width, s.height)];
  v.center = CGPointMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2);
  v.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
  return v;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [WAUI darkLinen];
  CGRect b = self.view.bounds;
  UIViewAutoresizing full = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  UIViewAutoresizing mid = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
  UIColor *light = WA_RGB(212, 216, 222);
  (void)mid;

  // ---- Welcome page (first screen) ----
  _welcome = [[UIView alloc] initWithFrame:b]; _welcome.autoresizingMask = full;
  [self.view addSubview:_welcome];
  _wScroll = [[UIScrollView alloc] initWithFrame:b]; _wScroll.autoresizingMask = full; _wScroll.alwaysBounceVertical = YES;
  [_welcome addSubview:_wScroll];
  _wLogo = [[WALogoView alloc] initWithFrame:CGRectMake(0, 0, 110, 110)]; _wLogo.backgroundColor = [UIColor clearColor];
  [_wScroll addSubview:_wLogo];
  _wTitle = Label(WAT(@"Benvenuto in WALegacy"), 26, YES, [UIColor whiteColor], CGRectZero);
  [_wScroll addSubview:_wTitle];
  _wText = Label(WAT(@"Tap \u201cAgree and Continue\u201d to link this device to your WhatsApp account. WALegacy is an unofficial app, not affiliated with WhatsApp or Meta."), 15, NO, light, CGRectZero);
  [_wScroll addSubview:_wText];
  _wSteps = Label(WAT(@"1   Open WhatsApp on your phone\n2   Settings \u203A Linked devices\n3   Link a device and scan the code"), 14, NO, WA_RGB(170, 220, 170), CGRectZero);
  _wSteps.textAlignment = NSTextAlignmentLeft;
  [_wScroll addSubview:_wSteps];
  _wBtn = [WAUI glossyButton:WAT(@"Agree and Continue") top:WA_RGB(140, 220, 130) bottom:WA_RGB(44, 148, 56) border:WA_RGB(28, 98, 38) frame:CGRectMake(0, 0, 260, 50)];
  _wBtn.titleLabel.font = [UIFont boldSystemFontOfSize:19];
  [_wBtn addTarget:self action:@selector(agree) forControlEvents:UIControlEventTouchUpInside];
  [_wBtn addTarget:self action:@selector(btnDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
  [_wBtn addTarget:self action:@selector(btnUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
  [_wScroll addSubview:_wBtn];

  // ---- QR page ----
  _scan = [[UIView alloc] initWithFrame:b]; _scan.autoresizingMask = full; _scan.hidden = YES;
  [self.view addSubview:_scan];
  _nb = [[UINavigationBar alloc] initWithFrame:CGRectMake(0, 0, b.size.width, 44)];
  _nb.autoresizingMask = UIViewAutoresizingFlexibleWidth; _nb.tintColor = WA_RGB(51, 54, 60);
  UINavigationItem *ni = [[UINavigationItem alloc] initWithTitle:WAT(@"Scan QR")];
  ni.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Back") style:UIBarButtonItemStyleBordered target:self action:@selector(backToWelcome)];
  [_nb pushNavigationItem:ni animated:NO];
  [_scan addSubview:_nb];
  _scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 44, b.size.width, b.size.height - 44)];
  _scroll.autoresizingMask = full; _scroll.alwaysBounceVertical = YES;
  [_scan addSubview:_scroll];

  _card = [[UIImageView alloc] initWithImage:[WAUI panelImage]];     // paper card with bevel, like iOS 6 grouped cells
  _card.userInteractionEnabled = YES;
  [_scroll addSubview:_card];
  _qr = [[WAQRView alloc] initWithFrame:CGRectMake(0, 0, 236, 236)];
  _qr.layer.cornerRadius = 6; _qr.clipsToBounds = YES;
  _qr.layer.borderWidth = 1; _qr.layer.borderColor = [WA_RGB(150, 156, 166) CGColor];
  [_card addSubview:_qr];
  _qrSpin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
  _qrSpin.center = CGPointMake(118, 118);
  [_qr addSubview:_qrSpin];
  UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(qrTapped)];
  [_qr addGestureRecognizer:tap];
  _status = Label(@"", 13, NO, WA_RGB(90, 98, 112), CGRectZero);
  _status.shadowColor = [UIColor clearColor];
  [_card addSubview:_status];
  _ins = Label(WAT(kInstructions), 15, NO, WA_RGB(50, 56, 68), CGRectZero);
  _ins.shadowColor = [UIColor clearColor];
  [_card addSubview:_ins];

  if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
    _featCard = [[UIImageView alloc] initWithImage:[WAUI panelImage]]; _featCard.userInteractionEnabled = YES; [_scroll addSubview:_featCard];
    _featHead = Label(WAT(@"Benvenuto in WALegacy"), 24, YES, WA_RGB(40, 46, 58), CGRectZero); _featHead.shadowColor = [UIColor clearColor]; [_featCard addSubview:_featHead];
    _featBadge = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 76, 76)]; _featBadge.backgroundColor = WA_RGB(52, 160, 70); _featBadge.layer.cornerRadius = 38; [_featCard addSubview:_featBadge];
    _featIcon = [[UIImageView alloc] initWithFrame:CGRectMake(23, 23, 30, 30)]; [_featBadge addSubview:_featIcon];
    _featTitle = Label(@"", 20, YES, WA_RGB(40, 46, 58), CGRectZero); _featTitle.shadowColor = [UIColor clearColor]; [_featCard addSubview:_featTitle];
    _featBody = Label(@"", 16, NO, WA_RGB(70, 78, 92), CGRectZero); _featBody.shadowColor = [UIColor clearColor]; [_featCard addSubview:_featBody];
    _dots = [[UIPageControl alloc] initWithFrame:CGRectMake(0, 0, 200, 20)]; _dots.numberOfPages = (NSInteger)[FeatureSlides() count]; _dots.userInteractionEnabled = NO;
    if ([_dots respondsToSelector:@selector(setPageIndicatorTintColor:)]) { _dots.pageIndicatorTintColor = WA_RGB(190, 196, 206); _dots.currentPageIndicatorTintColor = WA_RGB(52, 160, 70); }
    [_featCard addSubview:_dots];
    _featSteps = Label(WAT(@"Come collegare questo iPad\n1  Apri WhatsApp sul telefono\n2  Impostazioni \u203A Dispositivi collegati\n3  Collega un dispositivo e inquadra il codice"), 14, NO, WA_RGB(70, 78, 92), CGRectZero);
    _featSteps.shadowColor = [UIColor clearColor]; _featSteps.textAlignment = NSTextAlignmentLeft; [_featCard addSubview:_featSteps];
    _featIdx = -1; [self featTick];
    _featTimer = [NSTimer scheduledTimerWithTimeInterval:5.0 target:self selector:@selector(featTick) userInfo:nil repeats:YES];
  }
  _sign = [[UIView alloc] initWithFrame:b]; _sign.autoresizingMask = full; _sign.hidden = YES;
  [self.view addSubview:_sign];
  UIView *sbox = [self centerBox:CGSizeMake(260, 100)];
  _spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
  _spin.center = CGPointMake(130, 28);
  [sbox addSubview:_spin];
  [sbox addSubview:Label(WAT(@"Signing In..."), 22, YES, [UIColor whiteColor], CGRectMake(0, 62, 260, 30))];
  [_sign addSubview:sbox];

  _sync = [[UIView alloc] initWithFrame:b]; _sync.autoresizingMask = full; _sync.hidden = YES;
  [self.view addSubview:_sync];
  _syncScreen = [[WASyncScreenView alloc] initWithFrame:b]; _syncScreen.autoresizingMask = full; _syncScreen.showsTitleBar = YES;
  [_sync addSubview:_syncScreen];

}

static CGFloat TextH(UILabel *l, CGFloat w) {
  CGSize sz = [l.text sizeWithFont:l.font constrainedToSize:CGSizeMake(w, 2000) lineBreakMode:NSLineBreakByWordWrapping];
  return ceil(sz.height) + 2;
}

// Manual layout from the real bounds: works on iPhone 4/5, iPad, portrait and landscape; text always wraps (numberOfLines = 0).
- (void)featTick {
  if (!_featCard) return;
  if (_featIdx >= 0 && !self.view.window) { [_featTimer invalidate]; _featTimer = nil; return; }       // setup closed
  NSArray *sl = FeatureSlides(); _featIdx = (_featIdx + 1) % (int)[sl count];
  NSArray *s = [sl objectAtIndex:_featIdx];
  [UIView transitionWithView:_featCard duration:0.35 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction animations:^{
    _featTitle.text = [s objectAtIndex:0]; _featBody.text = [s objectAtIndex:1]; _dots.currentPage = _featIdx;
    _featIcon.image = [WAIcons rowIcon:[[s objectAtIndex:2] intValue]];
    [self.view setNeedsLayout];
  } completion:nil];
}

- (void)layoutWelcomeW:(CGFloat)w h:(CGFloat)h {
  BOOL pad = (w >= 700);
  CGFloat cw = MIN(w - 32, pad ? 560 : 420), x = (w - cw) / 2;
  CGFloat y = 0, tw = cw - 8;
  CGFloat ls = pad ? 150 : 110;
  _wTitle.font = [UIFont boldSystemFontOfSize:pad ? 34 : 26];
  _wText.font = [UIFont systemFontOfSize:pad ? 19 : 15];
  _wSteps.font = [UIFont systemFontOfSize:pad ? 17 : 14];
  _wLogo.frame = CGRectMake((w - ls) / 2, 0, ls, ls);
  CGFloat th = TextH(_wTitle, tw), xh = TextH(_wText, tw);
  CGFloat stw = MIN(tw, pad ? 420 : 300);
  CGFloat sth = TextH(_wSteps, stw);
  CGFloat bw = floorf(MIN(cw, pad ? 360 : 300)), bh = pad ? 58 : 50;
  _wBtn.titleLabel.font = [UIFont boldSystemFontOfSize:pad ? 22 : 19];
  CGFloat total = ls + 18 + th + 14 + xh + 22 + sth + 30 + bh + 12 + 44;
  y = floorf(MAX(24, (h - total) / 2));
  _wLogo.frame = CGRectMake((w - ls) / 2, y, ls, ls); y += ls + 18;
  _wTitle.frame = CGRectMake(x + 4, y, tw, th); y += th + 14;
  _wText.frame = CGRectMake(x + 4, y, tw, xh); y += xh + 22;
  _wSteps.frame = CGRectMake(floorf((w - stw) / 2), y, stw, sth); y += sth + 30;
  _wBtn.frame = CGRectMake(floorf((w - bw) / 2), y, bw, bh); y += bh + 12;
  y += 24;
  _wScroll.contentSize = CGSizeMake(w, MAX(y, h));
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
  [self layoutWelcomeW:w h:h];
  if (_featCard && w >= 700) {                                           // iPad: two columns
    CGFloat lw = floorf(w * 0.44), cw2 = MIN(lw - 40, 420), pad2 = 16, qs2 = MIN(236, cw2 - 2 * pad2 - 20);
    CGFloat ih2 = TextH(_ins, cw2 - 2 * pad2), sh2 = TextH(_status, cw2 - 2 * pad2);
    _qr.frame = CGRectMake((cw2 - qs2) / 2, pad2, qs2, qs2); _qrSpin.center = CGPointMake(qs2 / 2, qs2 / 2);
    _status.frame = CGRectMake(pad2, pad2 + qs2 + 10, cw2 - 2 * pad2, sh2);
    _ins.frame = CGRectMake(pad2, pad2 + qs2 + 10 + sh2 + 8, cw2 - 2 * pad2, ih2);
    CGFloat ch2 = pad2 + qs2 + 10 + sh2 + 8 + ih2 + pad2;
    CGFloat rw = w - lw - 24, rx = lw, bodyW = rw - 56;
    CGFloat hh = TextH(_featHead, bodyW), th2 = TextH(_featTitle, bodyW), bh = TextH(_featBody, bodyW), sth2 = TextH(_featSteps, bodyW);
    CGFloat rh = 22 + hh + 20 + 76 + 14 + th2 + 8 + MAX(bh, 100) + 10 + 20 + 16 + sth2 + 22;
    CGFloat top = MAX(16, floorf((h - 44 - MAX(ch2, rh)) / 2));
    _card.hidden = NO; _card.frame = CGRectMake(floorf((lw - cw2) / 2), top, cw2, ch2);
    _featCard.frame = CGRectMake(rx, top, rw, rh);
    CGFloat yy = 22; _featHead.frame = CGRectMake(28, yy, bodyW, hh); yy += hh + 20;
    _featBadge.frame = CGRectMake((rw - 76) / 2, yy, 76, 76); yy += 90;
    _featTitle.frame = CGRectMake(28, yy, bodyW, th2); yy += th2 + 8;
    _featBody.frame = CGRectMake(28, yy, bodyW, MAX(bh, 100)); yy += MAX(bh, 100) + 10;
    _dots.frame = CGRectMake((rw - 200) / 2, yy, 200, 20); yy += 36;
    _featSteps.frame = CGRectMake(28, yy, bodyW, sth2);
    _scroll.contentSize = CGSizeMake(w, top + MAX(ch2, rh) + 24);
    [_qr setNeedsDisplay];
    return;
  }
  CGFloat cw = MIN(w - 32, 420), x = (w - cw) / 2;
  // qr page
  CGFloat pad = 16, qs = MIN(236, cw - 2 * pad - 20);
  CGFloat ih = TextH(_ins, cw - 2 * pad), sh = TextH(_status, cw - 2 * pad);
  _qr.frame = CGRectMake((cw - qs) / 2, pad, qs, qs);
  _qrSpin.center = CGPointMake(qs / 2, qs / 2);
  _status.frame = CGRectMake(pad, pad + qs + 10, cw - 2 * pad, sh);
  _ins.frame = CGRectMake(pad, pad + qs + 10 + sh + 8, cw - 2 * pad, ih);
  CGFloat ch = pad + qs + 10 + sh + 8 + ih + pad;
  _card.frame = CGRectMake(x, 16, cw, ch);
  _scroll.contentSize = CGSizeMake(w, ch + 32);
  [_qr setNeedsDisplay];
}

- (void)btnDown:(UIButton *)b {
  [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut animations:^{
    b.transform = CGAffineTransformMakeScale(0.95, 0.95); b.alpha = 0.9;
  } completion:nil];
}
- (void)btnUp:(UIButton *)b {
  [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut animations:^{
    b.transform = CGAffineTransformMakeScale(1.04, 1.04); b.alpha = 1;
  } completion:^(BOOL f) {
    [UIView animateWithDuration:0.12 animations:^{ b.transform = CGAffineTransformIdentity; }];
  }];
}
- (void)showTerms {
  UIView *ov = [[UIView alloc] initWithFrame:self.view.bounds];
  ov.tag = 7771; ov.backgroundColor = [UIColor colorWithWhite:0.93 alpha:1];
  ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  CGFloat w = ov.bounds.size.width, h = ov.bounds.size.height;
  UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(0, 24, w, 30)];
  t.text = WAT(@"Termini di licenza"); t.textAlignment = NSTextAlignmentCenter; t.backgroundColor = [UIColor clearColor];
  t.font = [UIFont boldSystemFontOfSize:20]; t.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [ov addSubview:t];
  UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(12, 62, w - 24, h - 62 - 74)];
  tv.editable = NO; tv.font = [UIFont systemFontOfSize:14];
  tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  tv.text = WAT(@"TERMINI DI LICENZA E USO\n\nWALegacy \u00e8 un\u2019app non ufficiale, indipendente e gratuita. Non \u00e8 affiliata, approvata o collegata a WhatsApp LLC o Meta Platforms, Inc. WhatsApp \u00e8 un marchio dei rispettivi proprietari.\n\n1. Uso a proprio rischio. L\u2019app \u00e8 fornita \u201ccos\u00ec com\u2019\u00e8\u201d, senza alcuna garanzia. L\u2019uso di client non ufficiali pu\u00f2 violare i Termini di servizio di WhatsApp e il tuo account potrebbe essere limitato o bloccato. L\u2019autore non \u00e8 responsabile di blocchi, perdita di dati, messaggi non consegnati o altri danni.\n\n2. Privacy. Messaggi e chiavi di cifratura restano su questo dispositivo e vengono inviati solo ai server di WhatsApp. L\u2019autore non raccoglie alcun dato.\n\n3. Uso lecito. Ti impegni a usare l\u2019app nel rispetto della legge e a non usarla per spam, molestie o abusi.\n\n4. Componenti di terze parti. L\u2019app include componenti open source, elencati in Impostazioni > Informazioni e licenze, ciascuno con la propria licenza.\n\nToccando \u201cAccetto\u201d dichiari di aver letto e accettato questi termini.");
  [ov addSubview:tv];
  UIButton *no = [UIButton buttonWithType:UIButtonTypeRoundedRect];
  no.frame = CGRectMake(12, h - 60, (w - 36) / 2, 44); no.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  [no setTitle:WAT(@"Rifiuta") forState:UIControlStateNormal]; [no addTarget:self action:@selector(termsNo) forControlEvents:UIControlEventTouchUpInside];
  [ov addSubview:no];
  UIButton *ok = [UIButton buttonWithType:UIButtonTypeRoundedRect];
  ok.frame = CGRectMake(24 + (w - 36) / 2, h - 60, (w - 36) / 2, 44); ok.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
  [ok setTitle:WAT(@"Accetto") forState:UIControlStateNormal]; [ok addTarget:self action:@selector(termsYes) forControlEvents:UIControlEventTouchUpInside];
  [ov addSubview:ok];
  ov.alpha = 0; [self.view addSubview:ov];
  [UIView animateWithDuration:0.25 animations:^{ ov.alpha = 1; }];
}
- (void)termsNo { UIView *ov = [self.view viewWithTag:7771]; [UIView animateWithDuration:0.2 animations:^{ ov.alpha = 0; } completion:^(BOOL f) { [ov removeFromSuperview]; }]; }
- (void)termsYes {
  [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"termsAccepted"]; [[NSUserDefaults standardUserDefaults] synchronize];
  UIView *ov = [self.view viewWithTag:7771];
  [UIView animateWithDuration:0.2 animations:^{ ov.alpha = 0; } completion:^(BOOL f) { [ov removeFromSuperview]; }];
  [self proceedAfterTerms];
}
- (void)agree {
  if (![[NSUserDefaults standardUserDefaults] boolForKey:@"termsAccepted"]) { [self showTerms]; return; }
  [self proceedAfterTerms];
}
- (void)proceedAfterTerms {
  if (!_started) { _started = YES; [self startPairing]; }
  _scan.alpha = 0; _scan.hidden = NO;
  [self.view setNeedsLayout]; [self.view layoutIfNeeded];
  [UIView animateWithDuration:0.35 delay:0.08 options:UIViewAnimationOptionCurveEaseInOut animations:^{
    _welcome.alpha = 0; _scan.alpha = 1;
  } completion:^(BOOL f) { _welcome.hidden = YES; _welcome.alpha = 1; }];
}
- (void)backToWelcome {
  _welcome.alpha = 0; _welcome.hidden = NO;
  [UIView animateWithDuration:0.3 animations:^{ _welcome.alpha = 1; _scan.alpha = 0; } completion:^(BOOL f) { _scan.hidden = YES; _scan.alpha = 1; }];
}

- (void)dealloc {
  [_refTimer invalidate];
  _pair.delegate = nil; if (_pair != [WAPairing live]) [_pair stop];
}

#pragma mark - Pairing flow

- (void)setStatus:(NSString *)text { _status.text = text; [self.view setNeedsLayout]; }

- (void)startPairing {
  if (_finished) return;
  _canRetry = NO;
  _ins.text = WAT(kInstructions);
  [self.view setNeedsLayout];
  [_refTimer invalidate]; _refTimer = nil;
  _qr.modules = nil; _qr.size = 0; [_qr setNeedsDisplay];
  [_qrSpin startAnimating];
  [_pair stop]; _pair.delegate = nil;
  _pair = [[WAPairing alloc] init]; _pair.delegate = self;
  [self setStatus:WAT(@"Connessione a WhatsApp...")];
  [_pair start];
}

- (void)failWithMessage:(NSString *)msg {
  _canRetry = YES;
  [_refTimer invalidate]; _refTimer = nil;
  [_qrSpin stopAnimating];
  _qr.modules = nil; _qr.size = 0; [_qr setNeedsDisplay];
  [self setStatus:WAT(@"Tocca il riquadro per riprovare")];
  _ins.text = msg;
  [self.view setNeedsLayout];
}

- (void)qrTapped {
  if (_canRetry && !_finished) [self startPairing];
}

- (void)refExpired {
  _refTimer = nil;
  if (_finished) return;
  if (![_pair advanceQR]) { [_pair stop]; [self failWithMessage:WAT(@"Codice scaduto.")]; }
}

#pragma mark - WAPairingDelegate

- (void)pairing:(WAPairing *)p status:(NSString *)text { if (p == _pair && !_finished) [self setStatus:text]; }

- (void)pairing:(WAPairing *)p showQR:(NSString *)qrText ttl:(NSTimeInterval)ttl {
  if (p != _pair || _finished) return;
  NSData *bytes = [qrText dataUsingEncoding:NSUTF8StringEncoding];
  NSMutableData *grid = [NSMutableData dataWithLength:WA_QR_BUFFER_BYTES];
  int size = wa_qr_encode((const uint8_t *)[bytes bytes], [bytes length], WA_QR_ECC_M, (uint8_t *)[grid mutableBytes]);
  if (size == 0) { [self failWithMessage:WAT(@"Impossibile generare il codice QR.")]; return; }
  [grid setLength:(NSUInteger)(size * size)];
  _qr.modules = grid; _qr.size = size; [_qr setNeedsDisplay];
  [_qrSpin stopAnimating];
  [self setStatus:WAT(@"Scansiona il codice con WhatsApp")];
  [_refTimer invalidate];
  _refTimer = [NSTimer scheduledTimerWithTimeInterval:ttl target:self selector:@selector(refExpired) userInfo:nil repeats:NO];
}

- (void)pairing:(WAPairing *)p succeeded:(NSDictionary *)info {
  if (p != _pair || _finished) return;
  _finished = YES;
  [_refTimer invalidate]; _refTimer = nil;
  [WAPairing setLive:p];                    // the connection keeps running after this screen is gone
  p.delegate = nil;
  NSString *jid = [info objectForKey:@"jid"];
  NSMutableDictionary *session = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"md", WASessionKeyMode, [NSDate date], WASessionKeyCreated, nil];
  if (jid) [session setObject:jid forKey:WASessionKeyWID];
  [WASession save:session];
  [self runSyncThen:nil];
}

- (void)pairing:(WAPairing *)p loggedIn:(NSDictionary *)info {}

- (void)pairing:(WAPairing *)p failed:(NSString *)reason {
  if (p != _pair || _finished) return;
  [self failWithMessage:reason];
}

#pragma mark - Sync animation (after a successful pairing)

- (void)runSyncThen:(void (^)(void))completion {
  if (_busy) return;
  _busy = YES;
  _scan.hidden = YES; _welcome.hidden = YES; _sign.hidden = NO;
  [_spin startAnimating];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    _sign.hidden = YES; _sync.hidden = NO;
    [_syncScreen setDetail:WAT(@"Sincronizzo i contatti\u2026")];
    [WAContacts load:^(NSArray *c) {
      [_syncScreen setDetail:[NSString stringWithFormat:WAT(@"Preparo le chat\u2026 (%lu contatti)"), (unsigned long)[c count]]];
    }];
  });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    // Triggers the real system prompt: "'<App>' Would Like to Send You Push Notifications"
    [[UIApplication sharedApplication] registerForRemoteNotificationTypes:
      (UIRemoteNotificationTypeAlert | UIRemoteNotificationTypeBadge | UIRemoteNotificationTypeSound)];
  });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (completion) completion();
    [self pollSync:0 saw:NO];
  });
}

// Stay on this screen until the real first sync (contacts, chats, history) is finished, then reveal the filled chat list.
- (void)pollSync:(NSTimeInterval)elapsed saw:(BOOL)saw {
  WAStore *st = [WAStore shared];
  if (st.syncing) saw = YES;
  if ([st.syncText length]) [_syncScreen setDetail:st.syncText];
  BOOL done = (saw && !st.syncing && !st.hideWhileSync) || (!saw && elapsed > 30) || elapsed > 300;
  if (done) { [self dismissViewControllerAnimated:YES completion:nil]; return; }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self pollSync:elapsed + 0.5 saw:saw]; });
}
@end

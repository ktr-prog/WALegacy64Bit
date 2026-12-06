#import "WASyncScreen.h"
#import "WAUI.h"
#import "WAIcons.h"
#import <QuartzCore/QuartzCore.h>
#import "SettingsViewControllers.h"

#pragma mark - animated phone -> cloud icons

@interface WASyncIcons : UIView
@property (nonatomic, assign) BOOL paused;       // stops redrawing (while the "Personalizza" screen covers this one)
@end
@implementation WASyncIcons {
  NSTimer *_t; CFTimeInterval _t0; UIImage *_cloudImg;
}
@synthesize paused;
- (void)didMoveToWindow {
  [super didMoveToWindow];
  [_t invalidate]; _t = nil;
  if (self.window && !self.hidden) { _t0 = CACurrentMediaTime(); _t = [NSTimer timerWithTimeInterval:1.0 / 12.0 target:self selector:@selector(tick) userInfo:nil repeats:YES]; [[NSRunLoop mainRunLoop] addTimer:_t forMode:NSRunLoopCommonModes]; }
}
- (void)setHidden:(BOOL)h { [super setHidden:h]; if (h) { [_t invalidate]; _t = nil; } else [self didMoveToWindow]; }
- (void)setPaused:(BOOL)p { paused = p; if (!p) [self setNeedsDisplay]; }
- (void)tick { if (!paused) [self setNeedsDisplay]; }
- (void)dealloc { [_t invalidate]; }
// The cloud never changes: it is drawn once into an image, then only scaled a little each frame (cheap on old devices).
- (UIImage *)cloudImage {
  if (_cloudImg) return _cloudImg;
  CGFloat ox = 0, oy = 0;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(150, 92), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  UIBezierPath *cl = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(ox + 4, oy + 44, 124, 38) cornerRadius:19];
  [cl appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(ox + 22, oy + 18, 52, 52)]];
  [cl appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(ox + 48, oy + 4, 64, 64)]];
  [cl appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(ox + 80, oy + 24, 44, 44)]];
  CGContextSaveGState(c); [cl addClip];
  [WAUI fillRect:CGRectMake(0, 0, 150, 92) top:[UIColor colorWithRed:0.90 green:0.95 blue:0.99 alpha:1] bottom:[UIColor colorWithRed:0.66 green:0.78 blue:0.88 alpha:1]];
  CGContextRestoreGState(c);
  _cloudImg = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return _cloudImg;
}
- (void)drawRect:(CGRect)r {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CFTimeInterval now = CACurrentMediaTime() - _t0;
  CGFloat k = self.bounds.size.width / 300.0;
  CGContextScaleCTM(c, k, k);
  CGContextTranslateCTM(c, 8, 0);           // visual centre of phone+cloud group
  // phone: clean outline (like the WhatsApp "link a device" artwork): rounded body, earpiece slot, home ring
  UIColor *line = [UIColor colorWithRed:0.86 green:0.92 blue:0.97 alpha:1];
  [line setStroke];
  UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(16, 10, 70, 130) cornerRadius:15]; body.lineWidth = 3.4; [body stroke];
  UIBezierPath *ear = [UIBezierPath bezierPath]; [ear moveToPoint:CGPointMake(41, 24)]; [ear addLineToPoint:CGPointMake(61, 24)]; ear.lineWidth = 3; ear.lineCapStyle = kCGLineCapRound; [ear stroke];
  UIBezierPath *home = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(44, 122, 14, 14)]; home.lineWidth = 2.6; [home stroke];
  // signal: dot + two arcs lighting up one after the other
  CGFloat ph0 = fmod(now * 1.1, 1.0);
  CGPoint o = CGPointMake(116, 75);
  [[UIColor colorWithRed:0.76 green:0.84 blue:0.90 alpha:1] setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(o.x - 4, o.y - 4, 8, 8)] fill];
  for (int i = 0; i < 2; i++) {
    CGFloat a = 0.25 + 0.75 * MAX(0, 1 - fabs(ph0 * 3 - (i + 1)) * 1.1);
    UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:o radius:14 + i * 11 startAngle:-M_PI / 3.2 endAngle:M_PI / 3.2 clockwise:YES];
    arc.lineWidth = 4; arc.lineCapStyle = kCGLineCapRound;
    [[UIColor colorWithRed:0.76 green:0.84 blue:0.90 alpha:a] setStroke]; [arc stroke];
  }
  // cloud (cached image, gentle breathing)
  CGFloat br = 1.0 + 0.025 * sin(now * 2.6);
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, 214, 78); CGContextScaleCTM(c, br, br); CGContextTranslateCTM(c, -214, -78);
  [[self cloudImage] drawInRect:CGRectMake(140, 38, 150, 92)];
  CGContextRestoreGState(c);
}
@end

#pragma mark - screen

// Feature slideshow shared by the iPad pairing page and the iPad sync screen: {title, text, WAIcons row icon}.
NSArray *WALatestNewsSlide(void);
static NSArray *WAFeatureSlidesBase(void);
NSArray *WAFeatureSlides(void) {
  NSArray *news = WALatestNewsSlide();
  NSMutableArray *all = [NSMutableArray array]; if (news) [all addObject:news];
  [all addObjectsFromArray:WAFeatureSlidesBase()];
  return all;
}
static NSArray *WAFeatureSlidesBase(void) {
  return [NSArray arrayWithObjects:
    [NSArray arrayWithObjects:WAT(@"Chat e gruppi"), WAT(@"Messaggi, risposte, modifiche, reazioni e link. Nei gruppi vedi chi ha letto ogni messaggio. Scorri a destra per rispondere, a sinistra per eliminare."), [NSNumber numberWithInt:1], nil],
    [NSArray arrayWithObjects:WAT(@"Foto, video e vocali"), WAT(@"Invia foto e album, registra note vocali, condividi posizione e contatti. Le foto si vedono anche dopo ore offline."), [NSNumber numberWithInt:3], nil],
    [NSArray arrayWithObjects:WAT(@"Stati"), WAT(@"Guarda foto e video degli stati dei tuoi amici e pubblica i tuoi: ogni foto \u00e8 in formato 3:4, uguale per tutti."), [NSNumber numberWithInt:2], nil],
    [NSArray arrayWithObjects:WAT(@"Sondaggi"), WAT(@"Crea un sondaggio con fino a 8 opzioni: gli altri votano toccando e vedi le barre dei voti in tempo reale."), [NSNumber numberWithInt:10], nil],
    [NSArray arrayWithObjects:WAT(@"Dispositivi collegati"), WAT(@"In Impostazioni vedi i dispositivi collegati al tuo account e puoi scollegarli. Aspetto, sfondi e colori sono personalizzabili."), [NSNumber numberWithInt:9], nil],
    nil];
}



@implementation WASyncScreenView {
  UILabel *_title, *_body, *_bold, *_detail; WASyncIcons *_icons; UIActivityIndicatorView *_spin;
  UIButton *_setup;
  UIImageView *_fCard; UILabel *_fHead, *_fTitle, *_fBody; UIView *_fBadge; UIImageView *_fIcon; UIPageControl *_fDots; NSTimer *_fTimer; int _fIdx;
}
@synthesize showsTitleBar;

static UILabel *L(CGFloat sz, BOOL bold, UIColor *col) {
  UILabel *l = [[UILabel alloc] init]; l.backgroundColor = [UIColor clearColor]; l.textAlignment = NSTextAlignmentCenter; l.numberOfLines = 0;
  l.font = bold ? [UIFont boldSystemFontOfSize:sz] : [UIFont systemFontOfSize:sz]; l.textColor = col;
  l.shadowColor = [UIColor colorWithWhite:0 alpha:0.6]; l.shadowOffset = CGSizeMake(0, -1); return l;
}
- (id)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f];
  if (self) {
    self.opaque = YES; self.contentMode = UIViewContentModeRedraw;
    _icons = [[WASyncIcons alloc] init]; _icons.backgroundColor = [UIColor clearColor]; [self addSubview:_icons];
    _body = L(15, NO, [UIColor colorWithRed:0.82 green:0.87 blue:0.91 alpha:1]);
    _body.text = WAT(@"Stiamo sincronizzando i tuoi dati WhatsApp con il server. Potrebbe richiedere qualche minuto e va fatto una sola volta.");
    _bold = L(15, YES, [UIColor whiteColor]); _bold.text = WAT(@"Al termine vedrai le tue chat.");
    _detail = L(15, YES, [UIColor colorWithRed:0.62 green:0.80 blue:1 alpha:1]);
    _title = L(20, YES, [UIColor whiteColor]); _title.text = WAT(@"Sincronizzazione server…"); _title.numberOfLines = 1; _title.hidden = YES;
    _spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    for (UIView *v in [NSArray arrayWithObjects:_body, _bold, _detail, _title, _spin, nil]) [self addSubview:v];
    [_spin startAnimating];
    [self buildSetup];
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
      _fCard = [[UIImageView alloc] initWithImage:[WAUI panelImage]]; _fCard.hidden = YES; [self addSubview:_fCard];
      _fHead = L(24, YES, [UIColor colorWithRed:0.16 green:0.18 blue:0.23 alpha:1]); _fHead.text = WAT(@"Mentre aspetti\u2026"); _fHead.shadowColor = [UIColor clearColor]; [_fCard addSubview:_fHead];
      _fBadge = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 76, 76)]; _fBadge.backgroundColor = [UIColor colorWithRed:0.20 green:0.63 blue:0.27 alpha:1]; _fBadge.layer.cornerRadius = 38; [_fCard addSubview:_fBadge];
      _fIcon = [[UIImageView alloc] initWithFrame:CGRectMake(23, 23, 30, 30)]; [_fBadge addSubview:_fIcon];
      _fTitle = L(20, YES, [UIColor colorWithRed:0.16 green:0.18 blue:0.23 alpha:1]); _fTitle.shadowColor = [UIColor clearColor]; [_fCard addSubview:_fTitle];
      _fBody = L(16, NO, [UIColor colorWithRed:0.27 green:0.31 blue:0.36 alpha:1]); _fBody.shadowColor = [UIColor clearColor]; [_fCard addSubview:_fBody];
      _fDots = [[UIPageControl alloc] initWithFrame:CGRectMake(0, 0, 200, 20)]; _fDots.numberOfPages = (NSInteger)[WAFeatureSlides() count]; _fDots.userInteractionEnabled = NO;
      if ([_fDots respondsToSelector:@selector(setPageIndicatorTintColor:)]) { _fDots.pageIndicatorTintColor = [UIColor colorWithWhite:0.78 alpha:1]; _fDots.currentPageIndicatorTintColor = [UIColor colorWithRed:0.20 green:0.63 blue:0.27 alpha:1]; }
      [_fCard addSubview:_fDots];
      _fIdx = -1; [self slideTick:NO];
    }
  }
  return self;
}

#pragma mark mini setup: one button opens the "Personalizza" screen (live preview, colours, bubble style)

void WACustomizeWarmUp(void);
- (void)buildSetup {
  WACustomizeWarmUp();
  _setup = [UIButton buttonWithType:UIButtonTypeCustom]; _setup.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
  _setup.layer.cornerRadius = 10; _setup.layer.borderWidth = 1; _setup.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.55].CGColor;
  _setup.titleLabel.font = [UIFont boldSystemFontOfSize:16]; [_setup setTitle:WAT(@"Personalizza intanto i colori \u203a") forState:UIControlStateNormal];
  [_setup setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal]; [_setup setTitleColor:[UIColor colorWithWhite:1 alpha:0.6] forState:UIControlStateHighlighted];
  [_setup addTarget:self action:@selector(openCustomize) forControlEvents:UIControlEventTouchUpInside]; [self addSubview:_setup];
}
- (void)customizeClosed { _icons.paused = NO; [[NSNotificationCenter defaultCenter] removeObserver:self name:@"WACustomizeClosed" object:nil]; }
- (void)openCustomize {
  _icons.paused = YES;                                          // nothing animates behind the modal screen: the transition and the colour taps stay smooth
  [[NSNotificationCenter defaultCenter] removeObserver:self name:@"WACustomizeClosed" object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(customizeClosed) name:@"WACustomizeClosed" object:nil];
  UIViewController *top = [UIApplication sharedApplication].keyWindow.rootViewController;
  while (top.presentedViewController) top = top.presentedViewController;
  UINavigationController *nc = [[UINavigationController alloc] initWithRootViewController:[[WACustomizeViewController alloc] init]];
  nc.navigationBar.tintColor = [WAUI navTint];
  if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) nc.modalPresentationStyle = UIModalPresentationFormSheet;
  [top presentViewController:nc animated:YES completion:nil];
}

- (void)slideTick:(BOOL)animated {
  if (!_fCard) return;
  NSArray *sl = WAFeatureSlides(); _fIdx = (_fIdx + 1) % (int)[sl count];
  NSArray *s = [sl objectAtIndex:_fIdx];
  void (^apply)(void) = ^{ _fTitle.text = [s objectAtIndex:0]; _fBody.text = [s objectAtIndex:1]; _fDots.currentPage = _fIdx; _fIcon.image = [WAIcons rowIcon:[[s objectAtIndex:2] intValue]]; [self setNeedsLayout]; };
  if (animated) [UIView transitionWithView:_fCard duration:0.35 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction animations:apply completion:nil];
  else apply();
}
- (void)slideTimer { [self slideTick:YES]; }
- (void)didMoveToWindow {
  [super didMoveToWindow];
  [_fTimer invalidate]; _fTimer = nil;
  if (_fCard && self.window && !self.hidden) _fTimer = [NSTimer scheduledTimerWithTimeInterval:5.0 target:self selector:@selector(slideTimer) userInfo:nil repeats:YES];
}
- (void)setShowsTitleBar:(BOOL)s { showsTitleBar = s; _title.hidden = !s; [self setNeedsDisplay]; [self setNeedsLayout]; }
- (void)setDetail:(NSString *)t { _detail.text = t; [self setNeedsLayout]; }
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)setHidden:(BOOL)h { [super setHidden:h]; if (h) { [_spin stopAnimating]; [_fTimer invalidate]; _fTimer = nil; } else { [_spin startAnimating]; [self didMoveToWindow]; } }

- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat W = self.bounds.size.width, H = self.bounds.size.height, top = showsTitleBar ? 64 : 0;
  _title.frame = CGRectMake(0, 28, W, 30);
  BOOL two = (_fCard != nil && W >= 700);
  _fCard.hidden = !two;
  CGFloat lw = two ? floorf(W * 0.46) : W;                       // width of the column holding the sync animation
  CGFloat iw = MIN(300, lw - 40), ih = iw / 2;
  CGFloat panelH = 44;
  CGFloat tw = MIN(lw - 48, 420), x = (lw - tw) / 2;
  CGFloat h1 = ceilf([_body.text sizeWithFont:_body.font constrainedToSize:CGSizeMake(tw, 400) lineBreakMode:NSLineBreakByWordWrapping].height);
  CGFloat h3 = [_detail.text length] ? ceilf([_detail.text sizeWithFont:_detail.font constrainedToSize:CGSizeMake(tw, 100) lineBreakMode:NSLineBreakByWordWrapping].height) : 0;
  CGFloat y;
  CGFloat need = 8 + ih + 36 + h1 + 12 + 34 + 30 + MAX(h3, 18) + panelH + 8, room = H - top;
  BOOL tight = (need > room);
  if (tight) { iw = MAX(150, iw - 2 * (need - room)); ih = iw / 2; need = 8 + ih + 36 + h1 + 12 + 34 + 30 + MAX(h3, 18) + panelH + 8; }
  _setup.hidden = YES;                                                          // one look: nothing to customise
  if (two) { CGFloat block = ih + 36 + h1 + 12 + 34 + 30 + h3; y = top + floorf(MAX(20, (H - top - block) / 2)); }
  else y = top + MIN((H - top) * 0.12, MAX(8, room - need - 8));
  _icons.frame = CGRectMake((lw - iw) / 2, y, iw, ih);
  y = CGRectGetMaxY(_icons.frame) + 36;
  _body.frame = CGRectMake(x, y, tw, h1); y += h1 + 12;
  _bold.frame = CGRectMake(x, y, tw, 20); y += 34;
  _spin.center = CGPointMake(lw / 2, y + 10); y += 30;
  _detail.frame = CGRectMake(x, y, tw, h3);
  if (!_setup.hidden) { CGFloat sw = MIN(lw - 40, 300); _setup.frame = CGRectMake((lw - sw) / 2, H - panelH - 14, sw, panelH); }
  if (two) {
    CGFloat rw = W - lw - 28, bodyW = rw - 56;
    CGFloat hh = ceilf([_fHead.text sizeWithFont:_fHead.font constrainedToSize:CGSizeMake(bodyW, 200) lineBreakMode:NSLineBreakByWordWrapping].height) + 2;
    CGFloat th = ceilf([_fTitle.text sizeWithFont:_fTitle.font constrainedToSize:CGSizeMake(bodyW, 200) lineBreakMode:NSLineBreakByWordWrapping].height) + 2;
    CGFloat bh = MAX(100, ceilf([_fBody.text sizeWithFont:_fBody.font constrainedToSize:CGSizeMake(bodyW, 400) lineBreakMode:NSLineBreakByWordWrapping].height) + 2);
    CGFloat rh = 22 + hh + 18 + 76 + 14 + th + 8 + bh + 10 + 20 + 22;
    _fCard.frame = CGRectMake(lw, top + floorf(MAX(16, (H - top - rh) / 2)), rw, rh);
    CGFloat yy = 22; _fHead.frame = CGRectMake(28, yy, bodyW, hh); yy += hh + 18;
    _fBadge.frame = CGRectMake((rw - 76) / 2, yy, 76, 76); yy += 90;
    _fTitle.frame = CGRectMake(28, yy, bodyW, th); yy += th + 8;
    _fBody.frame = CGRectMake(28, yy, bodyW, bh); yy += bh + 10;
    _fDots.frame = CGRectMake((rw - 200) / 2, yy, 200, 20);
  }
}

- (void)drawRect:(CGRect)r {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGRect b = self.bounds;
  [WAUI fillRect:b top:[UIColor colorWithRed:0.31 green:0.38 blue:0.44 alpha:1] bottom:[UIColor colorWithRed:0.16 green:0.21 blue:0.26 alpha:1]];
  // linen: faint crossing threads
  CGContextSetLineWidth(c, 1);
  CGFloat y, x;
  [[UIColor colorWithWhite:1 alpha:0.035] setStroke];
  for (y = 0; y < b.size.height; y += 3) { CGContextMoveToPoint(c, 0, y + 0.5); CGContextAddLineToPoint(c, b.size.width, y + 0.5); }
  CGContextStrokePath(c);
  [[UIColor colorWithWhite:0 alpha:0.05] setStroke];
  for (x = 0; x < b.size.width; x += 3) { CGContextMoveToPoint(c, x + 0.5, 0); CGContextAddLineToPoint(c, x + 0.5, b.size.height); }
  CGContextStrokePath(c);
  if (showsTitleBar) {
    CGRect bar = CGRectMake(0, 0, b.size.width, 64);
    UIColor *nt = [WAUI navTint]; CGFloat rr = 0, gg = 0, bb = 0, aa = 0; [nt getRed:&rr green:&gg blue:&bb alpha:&aa];
    [WAUI fillRect:bar top:[UIColor colorWithRed:MIN(1, rr + 0.18) green:MIN(1, gg + 0.18) blue:MIN(1, bb + 0.18) alpha:1] bottom:[UIColor colorWithRed:rr * 0.6 green:gg * 0.6 blue:bb * 0.6 alpha:1]];
    [[UIColor colorWithWhite:0 alpha:0.6] setFill]; CGContextFillRect(c, CGRectMake(0, 63, b.size.width, 1));
  }
}
@end

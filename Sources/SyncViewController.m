#import "SyncViewController.h"
#import "WAUI.h"
#import "WAModels.h"
#import "WAReachability.h"
#import "WAPairing.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - Graphic

@interface WASyncGraphic : UIView
@property (nonatomic, assign) CGFloat phase;       // 0..1 loop
@property (nonatomic, assign) BOOL done;
@end

@implementation WASyncGraphic
@synthesize phase, done;

static void CloudPath(CGContextRef c, CGRect r) {
  CGFloat x = r.origin.x, y = r.origin.y, w = r.size.width, h = r.size.height;
  CGContextAddEllipseInRect(c, CGRectMake(x, y + h * 0.40, w * 0.36, h * 0.55));
  CGContextAddEllipseInRect(c, CGRectMake(x + w * 0.20, y, w * 0.44, h * 0.75));
  CGContextAddEllipseInRect(c, CGRectMake(x + w * 0.50, y + h * 0.25, w * 0.50, h * 0.70));
  CGContextAddRect(c, CGRectMake(x + w * 0.16, y + h * 0.55, w * 0.68, h * 0.40));
}

- (void)drawRect:(CGRect)rect {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
  { CGColorSpaceRef bs = CGColorSpaceCreateDeviceRGB(); CGFloat bg[8] = {0.12, 0.27, 0.50, 1, 0.20, 0.45, 0.74, 1}; CGFloat bl[2] = {0, 1};   // deep-blue panel, lighter towards the bottom
    CGGradientRef bgg = CGGradientCreateWithColorComponents(bs, bg, bl, 2); CGContextDrawLinearGradient(c, bgg, CGPointMake(0, 0), CGPointMake(0, H), 0); CGGradientRelease(bgg);
    CGFloat sh[8] = {1, 1, 1, 0.20, 1, 1, 1, 0.02}; CGGradientRef shg = CGGradientCreateWithColorComponents(bs, sh, bl, 2);                          // glassy top highlight
    CGContextSaveGState(c); CGContextAddRect(c, CGRectMake(0, 0, W, H * 0.46)); CGContextClip(c); CGContextDrawLinearGradient(c, shg, CGPointMake(0, 0), CGPointMake(0, H * 0.46), 0); CGContextRestoreGState(c);
    CGGradientRelease(shg); CGColorSpaceRelease(bs);
    [[UIColor colorWithWhite:1 alpha:0.10] setFill]; int sx; for (sx = 0; sx < 14; sx++) { CGFloat px = fmodf(37.0f + sx * 53.0f, W), py = fmodf(11.0f + sx * 29.0f, H * 0.7f); CGContextFillEllipseInRect(c, CGRectMake(px, py, 2, 2)); } }
  CGFloat pulse = 0.5 + 0.5 * sinf((float)(phase * 2 * M_PI));
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB(); CGFloat loc[2] = {0, 1};
  // phone geometry (classic iPhone 4S proportions), cloud geometry
  CGFloat ph = H * 0.553f, pw = ph * 0.52f;
  CGRect phone = CGRectMake(W * 0.14f, H - ph - H * 0.045f, pw, ph);
  CGFloat ch = H * 0.34f, cw = ch * 1.98f;
  CGRect cloud = CGRectMake(W * 0.92f - cw, H * 0.04f, cw, ch);
  // soft glow behind the cloud while syncing
  { CGFloat gc[8] = {0.6, 0.85, 1, done ? 0.10 : 0.22 + 0.2 * pulse, 0.5, 0.75, 1, 0};
    CGGradientRef g = CGGradientCreateWithColorComponents(cs, gc, loc, 2); CGPoint cc0 = CGPointMake(CGRectGetMidX(cloud), CGRectGetMidY(cloud));
    CGContextDrawRadialGradient(c, g, cc0, 4, cc0, cw * 0.8f, 0); CGGradientRelease(g); }
  // dotted wavy trail from the phone to the cloud
  { CGPoint a = CGPointMake(CGRectGetMidX(phone) + pw * 0.1f, phone.origin.y - 3), b = CGPointMake(cloud.origin.x + cw * 0.10f, CGRectGetMaxY(cloud) - ch * 0.05f);
    int i, N = 16;
    for (i = 0; i < N; i++) {
      CGFloat t = (CGFloat)(i + 1) / (N + 1);
      CGFloat wob = 7 * sinf((float)(t * 2 * M_PI * 1.15)) * (1 - t * 0.4f);
      CGPoint pt = CGPointMake(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * powf((float)t, 0.8f) + wob);
      CGFloat d = fabsf((float)fmodf((float)(phase + 1.0 - t), 1.0f));
      CGFloat alpha = done ? 0.55 : (0.35 + 0.65 * (1 - d));
      CGFloat r = (1.3f + 1.6f * sinf((float)(t * M_PI))) * (done ? 1.0f : (0.8f + 0.5f * (1 - d)));
      [[UIColor colorWithRed:0.78 green:0.92 blue:1.0 alpha:alpha * 0.35f] setFill]; CGContextFillEllipseInRect(c, CGRectMake(pt.x - r * 1.8f, pt.y - r * 1.8f, r * 3.6f, r * 3.6f));
      [[UIColor colorWithRed:0.86 green:0.96 blue:1.0 alpha:alpha] setFill]; CGContextFillEllipseInRect(c, CGRectMake(pt.x - r, pt.y - r, 2 * r, 2 * r));
    }
  }
  // cloud: outline first (it also strokes the inner overlaps), then the gradient fill covers everything but the outer rim
  CGContextSaveGState(c);
  CloudPath(c, cloud); CGContextSetLineWidth(c, 2.4f); [[UIColor colorWithRed:0.38 green:0.50 blue:0.68 alpha:0.85] setStroke]; CGContextStrokePath(c);
  CGContextRestoreGState(c);
  CGContextSaveGState(c);
  CloudPath(c, cloud); CGContextClip(c);
  { CGFloat cg[8] = {0.98, 0.99, 1, 1, 0.62, 0.70, 0.80, 1}; CGGradientRef g2 = CGGradientCreateWithColorComponents(cs, cg, loc, 2);
    CGContextDrawLinearGradient(c, g2, CGPointMake(0, cloud.origin.y), CGPointMake(0, CGRectGetMaxY(cloud)), 0); CGGradientRelease(g2); }
  CGContextRestoreGState(c);
  { CGPoint gc2 = CGPointMake(CGRectGetMidX(cloud), CGRectGetMidY(cloud) + ch * 0.06f); CGFloat gr = ch * 0.20f;
    if (done) {
      [[UIColor colorWithRed:0.18 green:0.62 blue:0.28 alpha:1] setStroke]; CGContextSetLineWidth(c, ch * 0.09f); CGContextSetLineCap(c, kCGLineCapRound); CGContextSetLineJoin(c, kCGLineJoinRound);
      CGContextMoveToPoint(c, gc2.x - gr * 0.9f, gc2.y + gr * 0.1f); CGContextAddLineToPoint(c, gc2.x - gr * 0.25f, gc2.y + gr * 0.75f); CGContextAddLineToPoint(c, gc2.x + gr * 1.0f, gc2.y - gr * 0.7f); CGContextStrokePath(c);
    } else {
      CGContextSaveGState(c); CGContextTranslateCTM(c, gc2.x, gc2.y); CGContextRotateCTM(c, (CGFloat)(phase * 2 * M_PI)); CGContextTranslateCTM(c, -gc2.x, -gc2.y);
      [[UIColor colorWithRed:0.45 green:0.52 blue:0.62 alpha:1] setStroke]; [[UIColor colorWithRed:0.45 green:0.52 blue:0.62 alpha:1] setFill];
      CGContextSetLineWidth(c, gr * 0.28f); CGContextSetLineCap(c, kCGLineCapButt);
      CGContextAddArc(c, gc2.x, gc2.y, gr, (CGFloat)(-0.10 * M_PI), (CGFloat)(0.78 * M_PI), 0); CGContextStrokePath(c);
      CGContextAddArc(c, gc2.x, gc2.y, gr, (CGFloat)(0.90 * M_PI), (CGFloat)(1.78 * M_PI), 0); CGContextStrokePath(c);
      CGFloat hs = gr * 0.55f;
      CGContextMoveToPoint(c, gc2.x + gr + hs * 0.5f, gc2.y - hs * 0.3f); CGContextAddLineToPoint(c, gc2.x + gr - hs * 0.9f, gc2.y - hs * 0.3f); CGContextAddLineToPoint(c, gc2.x + gr, gc2.y + hs * 0.8f); CGContextFillPath(c);
      CGContextMoveToPoint(c, gc2.x - gr - hs * 0.5f, gc2.y + hs * 0.3f); CGContextAddLineToPoint(c, gc2.x - gr + hs * 0.9f, gc2.y + hs * 0.3f); CGContextAddLineToPoint(c, gc2.x - gr, gc2.y - hs * 0.8f); CGContextFillPath(c);
      CGContextRestoreGState(c);
    }
  }
  // phone: black glass, silver rim, blue screen with the Wi-Fi sync symbol, home button
  { UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:phone cornerRadius:pw * 0.14f];
    CGContextSaveGState(c); [body addClip];
    { CGFloat bgc[8] = {0.32, 0.32, 0.34, 1, 0.04, 0.04, 0.05, 1}; CGGradientRef gb = CGGradientCreateWithColorComponents(cs, bgc, loc, 2);
      CGContextDrawLinearGradient(c, gb, phone.origin, CGPointMake(phone.origin.x, CGRectGetMaxY(phone)), 0); CGGradientRelease(gb); }
    CGContextRestoreGState(c);
    [[UIColor colorWithWhite:0.78 alpha:1] setStroke]; body.lineWidth = 1.6f; [body stroke];
    CGRect scr = CGRectMake(phone.origin.x + pw * 0.075f, phone.origin.y + ph * 0.115f, pw * 0.85f, ph * 0.70f);
    CGContextSaveGState(c); [[UIBezierPath bezierPathWithRect:scr] addClip];
    { CGFloat sg[8] = {0.42, 0.74, 1, 1, 0.08, 0.33, 0.74, 1}; CGGradientRef g3 = CGGradientCreateWithColorComponents(cs, sg, loc, 2);
      CGContextDrawLinearGradient(c, g3, scr.origin, CGPointMake(scr.origin.x, CGRectGetMaxY(scr)), 0); CGGradientRelease(g3); }
    [[UIColor colorWithWhite:1 alpha:0.12f] setFill];
    { UIBezierPath *gl = [UIBezierPath bezierPath]; [gl moveToPoint:scr.origin]; [gl addLineToPoint:CGPointMake(CGRectGetMaxX(scr), scr.origin.y)];
      [gl addLineToPoint:CGPointMake(scr.origin.x, scr.origin.y + scr.size.height * 0.45f)]; [gl closePath]; [gl fill]; }
    CGPoint wo = CGPointMake(CGRectGetMidX(scr), scr.origin.y + scr.size.height * 0.56f);
    [[UIColor whiteColor] setFill]; CGContextFillEllipseInRect(c, CGRectMake(wo.x - pw * 0.03f, wo.y - pw * 0.03f, pw * 0.06f, pw * 0.06f));
    for (int w = 0; w < 3; w++) {
      CGFloat a = done ? 0.9 : (0.35 + 0.65 * MAX(0, 1 - fabsf((float)(phase * 4 - (w + 1))) * 0.9f));
      UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:wo radius:pw * (0.12f + 0.12f * w) startAngle:(CGFloat)(-0.75 * M_PI) endAngle:(CGFloat)(-0.25 * M_PI) clockwise:YES];
      arc.lineWidth = pw * 0.055f; arc.lineCapStyle = kCGLineCapRound; [[UIColor colorWithWhite:1 alpha:a] setStroke]; [arc stroke];
    }
    { CGPoint so = CGPointMake(wo.x, wo.y + pw * 0.13f); CGFloat sr = pw * 0.06f;
      [[UIColor colorWithWhite:1 alpha:0.9f] setStroke]; CGContextSetLineWidth(c, pw * 0.028f);
      CGContextAddArc(c, so.x, so.y, sr, (CGFloat)(-0.1 * M_PI), (CGFloat)(0.8 * M_PI), 0); CGContextStrokePath(c);
      CGContextAddArc(c, so.x, so.y, sr, (CGFloat)(0.9 * M_PI), (CGFloat)(1.8 * M_PI), 0); CGContextStrokePath(c); }
    CGContextRestoreGState(c);
    [[UIColor colorWithWhite:0.42f alpha:1] setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(CGRectGetMidX(phone) - pw * 0.13f, phone.origin.y + ph * 0.055f, pw * 0.26f, ph * 0.016f) cornerRadius:2] fill];
    [[UIColor colorWithWhite:0.60f alpha:1] setStroke];
    UIBezierPath *hb = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(CGRectGetMidX(phone) - pw * 0.11f, CGRectGetMaxY(phone) - ph * 0.145f, pw * 0.22f, pw * 0.22f)]; hb.lineWidth = 1.3f; [hb stroke];
    UIBezierPath *hs = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(CGRectGetMidX(phone) - pw * 0.04f, CGRectGetMaxY(phone) - ph * 0.145f + pw * 0.07f, pw * 0.08f, pw * 0.08f) cornerRadius:1.5f]; hs.lineWidth = 1; [hs stroke];
  }
  CGColorSpaceRelease(cs);
}
@end


#pragma mark - Step dot and tile

@interface WAStepDot : UIView
@property (nonatomic, assign) int state;           // 0 waiting, 1 working, 2 done
@end
@implementation WAStepDot { UIActivityIndicatorView *_sp; }
@synthesize state = _state;
- (id)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f];
  if (self) {
    self.backgroundColor = [UIColor clearColor];
    _sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _sp.center = CGPointMake(f.size.width / 2, f.size.height / 2); _sp.hidesWhenStopped = YES; [self addSubview:_sp];
  }
  return self;
}
- (void)setState:(int)s { if (s == _state && s != 1) return; _state = s; if (s == 1) [_sp startAnimating]; else [_sp stopAnimating]; [self setNeedsDisplay]; }
- (void)drawRect:(CGRect)r {
  CGContextRef c = UIGraphicsGetCurrentContext(); CGRect e = CGRectInset(self.bounds, 3, 3);
  if (_state == 0) { [[UIColor colorWithWhite:0.72 alpha:1] setStroke]; CGContextSetLineWidth(c, 2); CGContextStrokeEllipseInRect(c, e); return; }
  if (_state == 1) return;
  CGContextSaveGState(c); CGContextAddEllipseInRect(c, e); CGContextClip(c);
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB(); CGFloat g[8] = {0.45, 0.82, 0.40, 1, 0.14, 0.58, 0.20, 1}; CGFloat l[2] = {0, 1};
  CGGradientRef gr = CGGradientCreateWithColorComponents(cs, g, l, 2); CGContextDrawLinearGradient(c, gr, e.origin, CGPointMake(e.origin.x, CGRectGetMaxY(e)), 0);
  CGGradientRelease(gr); CGColorSpaceRelease(cs); CGContextRestoreGState(c);
  [[UIColor whiteColor] setStroke]; CGContextSetLineWidth(c, 2.6); CGContextSetLineCap(c, kCGLineCapRound); CGContextSetLineJoin(c, kCGLineJoinRound);
  CGFloat cx = CGRectGetMidX(e), cy = CGRectGetMidY(e);
  CGContextMoveToPoint(c, cx - 5, cy); CGContextAddLineToPoint(c, cx - 1.5, cy + 4); CGContextAddLineToPoint(c, cx + 5.5, cy - 4); CGContextStrokePath(c);
}
@end

@interface WASyncTile : UIView
@property (nonatomic, strong) UILabel *value, *caption;
@end
@implementation WASyncTile
@synthesize value, caption;
- (id)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f];
  if (self) {
    self.backgroundColor = [UIColor whiteColor]; self.layer.cornerRadius = 9; self.layer.borderWidth = 1; self.layer.borderColor = [UIColor colorWithWhite:0.72 alpha:1].CGColor;
    self.layer.shadowColor = [UIColor blackColor].CGColor; self.layer.shadowOpacity = 0.12; self.layer.shadowOffset = CGSizeMake(0, 1); self.layer.shadowRadius = 2;
    value = [[UILabel alloc] initWithFrame:CGRectMake(0, 8, f.size.width, 28)]; value.textAlignment = NSTextAlignmentCenter; value.backgroundColor = [UIColor clearColor];
    value.font = [UIFont boldSystemFontOfSize:27]; value.textColor = WA_RGB(36, 92, 170); value.text = @"–"; value.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    caption = [[UILabel alloc] initWithFrame:CGRectMake(0, 38, f.size.width, 18)]; caption.textAlignment = NSTextAlignmentCenter; caption.backgroundColor = [UIColor clearColor];
    caption.font = [UIFont systemFontOfSize:12]; caption.textColor = WA_RGB(110, 118, 132); caption.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self addSubview:value]; [self addSubview:caption];
  }
  return self;
}
@end

#pragma mark - Controller

@implementation SyncViewController {
  UIScrollView *_sv;
  UIView *_panel, *_track, *_card;
  CAGradientLayer *_fill;
  WASyncGraphic *_g;
  UILabel *_title, *_step, *_detail, *_last, *_pct;
  UIButton *_again;
  WAStepDot *_dots[4]; UILabel *_rows[4];
  WASyncTile *_tiles[3];
  NSTimer *_anim;
  CFTimeInterval _t0;
  CGFloat _progress;
  BOOL _running;
  CFTimeInterval _syncT0; NSUInteger _msgs0;
  int _gen;
}

- (id)init {
  self = [super init];
  if (self) { self.title = WAT(@"Sync"); }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [WAUI linen];
  _sv = [[UIScrollView alloc] initWithFrame:self.view.bounds]; _sv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; _sv.alwaysBounceVertical = YES;
  [self.view addSubview:_sv];
  _panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 300, 190)];
  _panel.layer.cornerRadius = 14; _panel.layer.masksToBounds = YES; _panel.layer.borderWidth = 1; _panel.layer.borderColor = [UIColor colorWithRed:0.05 green:0.14 blue:0.30 alpha:1].CGColor;
  [_sv addSubview:_panel];
  _g = [[WASyncGraphic alloc] initWithFrame:_panel.bounds]; _g.backgroundColor = [UIColor clearColor]; _g.contentMode = UIViewContentModeRedraw; _g.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_panel addSubview:_g];
  _title = [[UILabel alloc] initWithFrame:CGRectZero]; _title.textAlignment = NSTextAlignmentCenter; _title.backgroundColor = [UIColor clearColor];
  _title.font = [UIFont boldSystemFontOfSize:24]; _title.textColor = WA_RGB(52, 64, 88); _title.shadowColor = [UIColor whiteColor]; _title.shadowOffset = CGSizeMake(0, 1);
  [_sv addSubview:_title];
  _step = [[UILabel alloc] initWithFrame:CGRectZero]; _step.textAlignment = NSTextAlignmentCenter; _step.backgroundColor = [UIColor clearColor];
  _step.font = [UIFont systemFontOfSize:15]; _step.textColor = WA_RGB(40, 120, 60); [_sv addSubview:_step];
  _track = [[UIView alloc] initWithFrame:CGRectZero]; _track.backgroundColor = [UIColor colorWithWhite:0.80 alpha:1]; _track.layer.cornerRadius = 7; _track.layer.masksToBounds = YES;
  _track.layer.borderWidth = 1; _track.layer.borderColor = [UIColor colorWithWhite:0.62 alpha:1].CGColor; [_sv addSubview:_track];
  _fill = [CAGradientLayer layer]; _fill.colors = [NSArray arrayWithObjects:(id)WA_RGB(130, 190, 250).CGColor, (id)WA_RGB(36, 112, 220).CGColor, (id)WA_RGB(24, 84, 176).CGColor, nil];
  _fill.locations = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0], [NSNumber numberWithFloat:0.5], [NSNumber numberWithFloat:1], nil]; _fill.cornerRadius = 7; [_track.layer addSublayer:_fill];
  _pct = [[UILabel alloc] initWithFrame:CGRectZero]; _pct.textAlignment = NSTextAlignmentCenter; _pct.backgroundColor = [UIColor clearColor]; _pct.font = [UIFont boldSystemFontOfSize:10]; _pct.textColor = [UIColor whiteColor];
  _pct.shadowColor = [UIColor colorWithWhite:0 alpha:0.5]; _pct.shadowOffset = CGSizeMake(0, -1); [_track addSubview:_pct];
  static NSString *const cap[3] = {@"Contatti", @"Chat", @"Messaggi"};
  int i; for (i = 0; i < 3; i++) { _tiles[i] = [[WASyncTile alloc] initWithFrame:CGRectMake(0, 0, 90, 60)]; _tiles[i].caption.text = WAT(cap[i]); [_sv addSubview:_tiles[i]]; }
  _card = [[UIView alloc] initWithFrame:CGRectZero]; _card.backgroundColor = [UIColor whiteColor]; _card.layer.cornerRadius = 10; _card.layer.borderWidth = 1; _card.layer.borderColor = [UIColor colorWithWhite:0.72 alpha:1].CGColor;
  _card.layer.shadowColor = [UIColor blackColor].CGColor; _card.layer.shadowOpacity = 0.12; _card.layer.shadowOffset = CGSizeMake(0, 1); _card.layer.shadowRadius = 2; [_sv addSubview:_card];
  static NSString *const rn[4] = {@"Connessione sicura", @"Contatti", @"Chat e messaggi", @"Stati"};
  for (i = 0; i < 4; i++) {
    _dots[i] = [[WAStepDot alloc] initWithFrame:CGRectMake(12, 8 + i * 40, 26, 26)]; [_card addSubview:_dots[i]];
    _rows[i] = [[UILabel alloc] initWithFrame:CGRectZero]; _rows[i].backgroundColor = [UIColor clearColor]; _rows[i].font = [UIFont systemFontOfSize:16]; _rows[i].textColor = WA_RGB(52, 60, 76); _rows[i].text = WAT(rn[i]); [_card addSubview:_rows[i]];
    if (i) { UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(46, i * 40, 1, 0.5)]; ln.tag = 900 + i; ln.backgroundColor = [UIColor colorWithWhite:0.86 alpha:1]; [_card addSubview:ln]; }
  }
  _detail = [[UILabel alloc] initWithFrame:CGRectZero]; _detail.numberOfLines = 0; _detail.textAlignment = NSTextAlignmentCenter; _detail.backgroundColor = [UIColor clearColor];
  _detail.font = [UIFont systemFontOfSize:14]; _detail.textColor = WA_RGB(100, 108, 122); _detail.shadowColor = [UIColor whiteColor]; _detail.shadowOffset = CGSizeMake(0, 1); [_sv addSubview:_detail];
  _last = [[UILabel alloc] initWithFrame:CGRectZero]; _last.textAlignment = NSTextAlignmentCenter; _last.backgroundColor = [UIColor clearColor]; _last.font = [UIFont systemFontOfSize:12];
  _last.textColor = WA_RGB(120, 128, 142); _last.shadowColor = [UIColor whiteColor]; _last.shadowOffset = CGSizeMake(0, 1); [_sv addSubview:_last];
  _again = [WAUI glossyButton:WAT(@"Sincronizza di nuovo") top:WA_RGB(120, 160, 224) bottom:WA_RGB(40, 90, 180) border:WA_RGB(28, 60, 120) frame:CGRectMake(0, 0, 220, 44)];
  [_again addTarget:self action:@selector(begin) forControlEvents:UIControlEventTouchUpInside];
  _again.alpha = 0; _again.userInteractionEnabled = NO; [_sv addSubview:_again];
  [self resetSteps]; [self updateLast];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGFloat W = self.view.bounds.size.width, cw = MIN(W - 24, 520), x = (W - cw) / 2, y = 14; int i;
  _panel.frame = CGRectMake(x, y, cw, 190); y += 190 + 14;
  _title.frame = CGRectMake(x, y, cw, 28); y += 30;
  _step.frame = CGRectMake(x, y, cw, 22); y += 28;
  _track.frame = CGRectMake(x, y, cw, 14); _pct.frame = _track.bounds; [self applyProgress]; y += 14 + 16;
  CGFloat tw = (cw - 16) / 3; for (i = 0; i < 3; i++) _tiles[i].frame = CGRectMake(x + i * (tw + 8), y, tw, 60); y += 60 + 16;
  _card.frame = CGRectMake(x, y, cw, 4 * 40 + 8);
  for (i = 0; i < 4; i++) { _dots[i].frame = CGRectMake(12, 10 + i * 40, 26, 26); _rows[i].frame = CGRectMake(50, 8 + i * 40, cw - 62, 30); [_card viewWithTag:900 + i].frame = CGRectMake(50, i * 40 + 4, cw - 50, 0.5); }
  y += 4 * 40 + 8 + 16;
  CGSize ds = [_detail.text sizeWithFont:_detail.font constrainedToSize:CGSizeMake(cw - 16, 80)];
  _detail.frame = CGRectMake(x + 8, y, cw - 16, MAX(20, ds.height)); y += MAX(20, ds.height) + 6;
  _last.frame = CGRectMake(x, y, cw, 18); y += 18 + 14;
  _again.frame = CGRectMake((W - 220) / 2, y, 220, 44); y += 44 + 24;
  _sv.contentSize = CGSizeMake(W, y);
}

- (void)applyProgress {
  [CATransaction begin]; [CATransaction setDisableActions:YES];
  CGFloat w = _track.bounds.size.width * _progress; _fill.frame = CGRectMake(0, 0, MAX(w, _progress > 0 ? 14 : 0), _track.bounds.size.height);
  [CATransaction commit];
  _pct.text = _progress > 0.05 ? [NSString stringWithFormat:@"%d%%", (int)(_progress * 100 + 0.5)] : nil; _pct.frame = _fill.frame;
}
- (void)setProgress:(CGFloat)p {
  _progress = p;
  [CATransaction begin]; [CATransaction setAnimationDuration:0.45];
  CGFloat w = _track.bounds.size.width * p; _fill.frame = CGRectMake(0, 0, MAX(w, p > 0 ? 14 : 0), _track.bounds.size.height);
  [CATransaction commit];
  _pct.text = p > 0.05 ? [NSString stringWithFormat:@"%d%%", (int)(p * 100 + 0.5)] : nil; _pct.frame = CGRectMake(0, 0, MAX(w, 14), _track.bounds.size.height);
}
- (void)resetSteps { int i; for (i = 0; i < 4; i++) _dots[i].state = 0; for (i = 0; i < 3; i++) _tiles[i].value.text = @"–"; _progress = 0; [self applyProgress]; }
- (void)updateLast {
  double t = [[NSUserDefaults standardUserDefaults] doubleForKey:@"wa_lastsync"];
  NSString *when = WAT(@"mai");
  if (t > 0) { NSDateFormatter *f = [[NSDateFormatter alloc] init]; f.dateStyle = NSDateFormatterShortStyle; f.timeStyle = NSDateFormatterShortStyle; when = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]]; }
  _last.text = [NSString stringWithFormat:WAT(@"Ultima sincronizzazione: %@"), when];
}
- (void)setDot:(int)i state:(int)s { if (i >= 0 && i < 4) _dots[i].state = s; }

- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; [self begin]; }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; _gen++; [_anim invalidate]; _anim = nil; _running = NO; }
- (void)dealloc { [_anim invalidate]; }

- (void)tick {
  CFTimeInterval t = CACurrentMediaTime() - _t0;
  _g.phase = (CGFloat)fmod(t / 1.6, 1.0);
  [_g setNeedsDisplay];
}

- (void)setStep:(NSString *)s detail:(NSString *)d {
  [UIView transitionWithView:_step duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction animations:^{ _step.text = s; } completion:nil];
  [UIView transitionWithView:_detail duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction animations:^{ _detail.text = d; } completion:nil];
  [self.view setNeedsLayout];
}

- (void)after:(NSTimeInterval)s gen:(int)gen do:(void (^)(void))blk {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((int)(s * 1000)) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (gen == _gen) blk(); });
}

- (void)begin {
  if (_running) return;
  _running = YES; int gen = ++_gen;
  _g.done = NO; _title.text = WAT(@"Sincronizzazione server..."); _again.userInteractionEnabled = NO; [self resetSteps];
  [UIView animateWithDuration:0.2 animations:^{ _again.alpha = 0; }];
  [_anim invalidate]; _t0 = CACurrentMediaTime();
  _anim = [NSTimer scheduledTimerWithTimeInterval:1.0 / 24 target:self selector:@selector(tick) userInfo:nil repeats:YES];
  WAReachability *rc = [WAReachability shared];
  [self setDot:0 state:1]; [self setProgress:0.06];
  [self setStep:WAT(@"Controllo della connessione...") detail:WAT(@"Verifico che il dispositivo sia online.")];
  [self after:0.5 gen:gen do:^{
    if (!rc.online) { [self setDot:0 state:0]; [self finishOffline]; return; }
    [self setStep:WAT(@"Connessione sicura al server...") detail:[NSString stringWithFormat:WAT(@"Rete: %@. Canale cifrato end-to-end."), rc.kind == WANetWiFi ? @"Wi-Fi" : WAT(@"dati cellulare")]];
    [self setProgress:0.15];
    [[WAPairing live] resyncNow];                                           // really drop the connection and log in again: the server hands over everything we missed
    _syncT0 = CACurrentMediaTime();
    _msgs0 = 0; for (WAChat *c in [WAStore shared].chats) _msgs0 += [c.messages count];
    [self poll:gen];
  }];
}

- (void)poll:(int)gen {
  if (gen != _gen) return;
  WAPairing *p = [WAPairing live]; CFTimeInterval el = CACurrentMediaTime() - _syncT0;
  NSUInteger msgs = 0; for (WAChat *c in [WAStore shared].chats) msgs += [c.messages count];
  _tiles[2].value.text = [NSString stringWithFormat:@"%lu", (unsigned long)msgs];
  if (![p resyncDone]) {
    if (el > 60) { [self finishFailed]; return; }
    if ([p isConnected]) {
      [self setDot:0 state:2]; [self setDot:1 state:1];
      [self setStep:WAT(@"Ricevo i messaggi in sospeso...") detail:[NSString stringWithFormat:WAT(@"Nuovi messaggi: %lu"), (unsigned long)(msgs > _msgs0 ? msgs - _msgs0 : 0)]];
      [self setProgress:MIN(0.7, 0.35 + el * 0.03)];
    } else [self setProgress:MIN(0.3, 0.15 + el * 0.02)];
    [self after:0.4 gen:gen do:^{ [self poll:gen]; }];
    return;
  }
  [self setDot:0 state:2]; [self setDot:1 state:1]; [self setProgress:0.8];
  [self setStep:WAT(@"Sincronizzazione contatti...") detail:WAT(@"Leggo la rubrica del dispositivo.")];
  [WAContacts load:^(NSArray *contacts) {
    if (gen != _gen) return;
    _tiles[0].value.text = [NSString stringWithFormat:@"%lu", (unsigned long)[contacts count]];
    _tiles[1].value.text = [NSString stringWithFormat:@"%lu", (unsigned long)[[WAStore shared].chats count]];
    [self setDot:1 state:2]; [self setDot:2 state:2]; [self setDot:3 state:1]; [self setProgress:0.95];
    [self setStep:WAT(@"Aggiornamento stati...") detail:WAT(@"Scarico gli stati degli ultimi 24 ore.")];
    [self after:0.6 gen:gen do:^{ [self finishOK]; }];
  }];
}

- (void)finishFailed {
  [_anim invalidate]; _anim = nil; _running = NO; [self setProgress:0];
  _title.text = WAT(@"Impossibile sincronizzare");
  [self setStep:WAT(@"Il server non risponde") detail:WAT(@"Riprova tra poco: l'app continuer\u00e0 a ricollegarsi da sola.")];
  [self showAgain];
}

- (void)finishOK {
  _g.done = YES; [_g setNeedsDisplay]; [self setDot:3 state:2]; [self setProgress:1.0];
  [_anim invalidate]; _anim = nil; _running = NO;
  [[NSUserDefaults standardUserDefaults] setDouble:[[NSDate date] timeIntervalSince1970] forKey:@"wa_lastsync"]; [self updateLast];
  _title.text = WAT(@"Sync completata");
  [self setStep:WAT(@"Tutto aggiornato") detail:WAT(@"Il tuo telefono e il server sono allineati.")];
  [self showAgain];
}
- (void)finishOffline {
  [_anim invalidate]; _anim = nil; _running = NO; [self setProgress:0];
  _title.text = WAT(@"Impossibile sincronizzare");
  [self setStep:WAT(@"Nessuna connessione") detail:WAT(@"Collegati a una rete Wi-Fi o ai dati cellulare e riprova.")];
  [self showAgain];
}
- (void)showAgain {
  _again.userInteractionEnabled = YES;
  [UIView animateWithDuration:0.3 animations:^{ _again.alpha = 1; }];
}
@end

#import "SettingsViewControllers.h"
#import "AppDelegate.h"
#import <QuartzCore/QuartzCore.h>
#import "WAModels.h"
#import "WAUI.h"
#import "WABackup.h"
#import "ListViewControllers.h"
#import "MediaViewControllers.h"
#import "ExtraViewControllers.h"
#import "WANetProbe.h"
#import "WAPairing.h"
#import "WAIcons.h"
#import "SocketManager.h"
#import "SyncViewController.h"
#import "WACallManager.h"
#import "WAReachability.h"
#import "WAPairing.h"
#import "WASignal.h"

static NSArray *StatusPresets(void) {
  return [NSArray arrayWithObjects:WAT(@"Disponibile"), WAT(@"Occupato"), WAT(@"A scuola"), WAT(@"Al cinema"), WAT(@"Al lavoro"),
    WAT(@"Batteria quasi scarica"), WAT(@"Non posso parlare"), WAT(@"Solo WhatsApp"), WAT(@"In riunione"), WAT(@"In palestra"), WAT(@"Dormo"), WAT(@"Solo chiamate urgenti"), nil];
}

#pragma mark - Settings ("Me")

// Read-only header: blurred photo backdrop, round photo, name and phone number.
// own display name: the one typed in Profile, otherwise the WhatsApp profile name received from the account
static NSString *WAOwnName(void) {
  NSString *nm = [WASettings string:@"profileName" def:@""];
  if ([nm length]) return nm;
  NSString *mp = [WASettings string:@"wa_myphone" def:@""];
  NSString *pn = [mp length] ? [WAContacts pushNameForPhone:mp] : nil;
  if ([pn length]) return pn;
  NSString *saved = [WASettings string:@"wa_myname" def:@""]; if ([saved length] && ![saved isEqualToString:@"?"]) return saved;
  // WhatsApp only tells a linked device your profile name with the first message you send from the phone; until then: your number
  return [mp length] ? [@"+" stringByAppendingString:mp] : @"";
}

@interface WAMeHeader : UIView
- (void)reload;
@end

@implementation WAMeHeader {
  UIImageView *_photo, *_chev;
  UILabel *_name, *_phone;
  UIControl *_card;
}
// The header listens for store changes: it must unregister itself, or a freed header gets the next notification (crash).
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (id)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f];
  if (self) {
    self.backgroundColor = [UIColor clearColor];
    _card = [[UIControl alloc] init]; _card.layer.backgroundColor = [WA_RGB(28, 28, 30) CGColor]; _card.layer.cornerRadius = 26;
    [_card addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_card];
    _photo = [[UIImageView alloc] init]; _photo.layer.cornerRadius = 30; _photo.clipsToBounds = YES; _photo.contentMode = UIViewContentModeScaleAspectFill;
    _name = [[UILabel alloc] init]; _phone = [[UILabel alloc] init];
    _name.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold]; _name.textColor = [UIColor whiteColor];
    _phone.font = [UIFont systemFontOfSize:15]; _phone.textColor = WASecondaryText();
    _name.backgroundColor = _phone.backgroundColor = [UIColor clearColor];
    _chev = [[UIImageView alloc] initWithImage:WAGlyph(@"chevron", 16, WA_RGB(110, 110, 115))];
    for (UIView *v in [NSArray arrayWithObjects:_photo, _name, _phone, _chev, nil]) { v.userInteractionEnabled = NO; [_card addSubview:v]; }
    [self reload];
  }
  return self;
}
- (void)open {
  UIViewController *vc = nil; UIResponder *r = self;
  while ((r = [r nextResponder])) if ([r isKindOfClass:[UIViewController class]]) { vc = (UIViewController *)r; break; }
  [vc.navigationController pushViewController:[[ProfileViewController alloc] init] animated:YES];
}
- (void)reload {
  NSString *nm = WAOwnName();
  if (![nm length]) nm = WAT(@"Il tuo nome");
  NSString *about = [WASettings string:@"status" def:@""];
  NSString *ph = [WASettings string:@"profilePhone" def:@""];
  if (![ph length]) { NSString *jid = [[WASession load] objectForKey:WASessionKeyWID]; ph = [jid length] ? [@"+" stringByAppendingString:[[[[jid componentsSeparatedByString:@"@"] objectAtIndex:0] componentsSeparatedByString:@":"] objectAtIndex:0]] : WAT(@"Numero non impostato"); }
  UIImage *img = [WASettings profilePhoto];
  if (!img) img = [WAStore personPhotoForPhone:[WASettings string:@"wa_myphone" def:@""]];
  _photo.image = img ? [WAUI scaled:img max:180] : [WAUI avatarForName:nm size:60];
  _name.text = nm; _phone.text = [about length] ? about : ph;
  { NSCharacterSet *nd = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];          // the name IS the number (no profile name yet): not twice
    NSString *a1 = [[nm componentsSeparatedByCharactersInSet:nd] componentsJoinedByString:@""], *a2 = [[_phone.text componentsSeparatedByCharactersInSet:nd] componentsJoinedByString:@""];
    if ([a1 length] > 5 && [a1 isEqualToString:a2]) _phone.text = nil; }
  [self setNeedsLayout];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat w = self.bounds.size.width;
  _card.frame = CGRectMake(16, 6, w - 32, 84);
  _photo.frame = CGRectMake(12, 12, 60, 60);
  _chev.frame = CGRectMake(w - 32 - 14 - 16, 34, 16, 16);
  _name.frame = CGRectMake(84, [_phone.text length] ? 18 : 29, w - 32 - 84 - 36, 26); _phone.frame = CGRectMake(84, 45, w - 32 - 84 - 36, 20);
}
@end

// Chat-related options (the former notification / cloud switches, All Media, blocked contacts).
#pragma mark - Bubble colour picker with live preview

@interface WABubbleColorViewController : UIViewController
- (id)initOutgoing:(BOOL)out;
@end
@implementation WABubbleColorViewController {
  BOOL _out; int _sel; UIView *_pv; NSMutableArray *_sw;
  UIImageView *_bIn, *_bOut;
}
- (id)initOutgoing:(BOOL)out {
  self = [super init];
  if (self) { _out = out; _sel = [WAUI bubbleColorIndexOutgoing:out]; self.title = out ? WAT(@"Mie bolle") : WAT(@"Bolle ricevute"); }
  return self;
}
- (CAGradientLayer *)glossOn:(UIView *)v {
  CAGradientLayer *g = [CAGradientLayer layer];
  g.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:1 alpha:0.5] CGColor], (id)[[UIColor colorWithWhite:1 alpha:0.0] CGColor], nil];
  g.cornerRadius = 4; [v.layer addSublayer:g]; return g;
}
- (UIImageView *)bubbleWithText:(NSString *)t out:(BOOL)out frame:(CGRect)f gloss:(CAGradientLayer **)gl {
  UIImageView *b = [[UIImageView alloc] initWithFrame:f];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(out ? 12 : 12 + [WAUI tailWidth], 6, f.size.width - 30, f.size.height - 14)];
  l.text = t; l.font = [UIFont systemFontOfSize:16]; l.backgroundColor = [UIColor clearColor]; l.numberOfLines = 2;
  CAGradientLayer *g = [self glossOn:b]; g.frame = CGRectMake(out ? 1 : [WAUI tailWidth] + 1, 1, f.size.width - [WAUI tailWidth] - 2, floorf((f.size.height - 2) * 0.48));
  [b addSubview:l]; if (gl) *gl = g; return b;
}
- (void)loadView {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 460)]; v.backgroundColor = WA_RGB(226, 229, 235);
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; self.view = v;
  _pv = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 170)]; _pv.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  _pv.backgroundColor = [WAUI chatWallpaper]; _pv.clipsToBounds = YES; [v addSubview:_pv];
  CAGradientLayer *gi = nil, *go = nil;
  _bIn = [self bubbleWithText:WAT(@"Ciao! Come va?") out:NO frame:CGRectMake(10, 14, 190, 44) gloss:&gi]; [_pv addSubview:_bIn];
  _bOut = [self bubbleWithText:WAT(@"Tutto bene, grazie! \u2713\u2713") out:YES frame:CGRectMake(320 - 210, 66, 200, 44) gloss:&go]; _bOut.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; [_pv addSubview:_bOut];
  UILabel *cap = [[UILabel alloc] initWithFrame:CGRectMake(16, 178, 288, 20)]; cap.text = WAT(@"Scegli un colore: l'anteprima si aggiorna subito"); cap.font = [UIFont systemFontOfSize:13];
  cap.textColor = WA_RGB(90, 96, 108); cap.backgroundColor = [UIColor clearColor]; cap.autoresizingMask = UIViewAutoresizingFlexibleWidth; [v addSubview:cap];
  _sw = [NSMutableArray array]; NSArray *names = [WAUI bubbleColorNames]; int i;
  for (i = 0; i < 10; i++) {
    CGFloat x = 12 + (i % 5) * 60, y = 206 + (i / 5) * 78;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(x, y, 56, 46); b.tag = i;
    [b setBackgroundImage:[WAUI bubbleIndex:i outgoing:_out] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside];
    [v addSubview:b]; [_sw addObject:b];
    UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(x - 2, y + 48, 60, 16)]; n.text = [names objectAtIndex:i]; n.textAlignment = NSTextAlignmentCenter; n.font = [UIFont systemFontOfSize:11];
    n.textColor = WA_RGB(70, 76, 88); n.backgroundColor = [UIColor clearColor]; [v addSubview:n];
  }
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Applica") style:UIBarButtonItemStyleDone target:self action:@selector(apply)];
  [self refreshPreview];
}
- (void)refreshPreview {
  int oi = _out ? _sel : [WAUI bubbleColorIndexOutgoing:YES], ii = _out ? [WAUI bubbleColorIndexOutgoing:NO] : _sel;
  _bOut.image = [WAUI bubbleIndex:oi outgoing:YES]; _bIn.image = [WAUI bubbleIndex:ii outgoing:NO];
  for (UIButton *b in _sw) { b.layer.borderWidth = 0; b.alpha = (b.tag == _sel) ? 1 : 0.8; b.transform = (b.tag == _sel) ? CGAffineTransformMakeScale(1.12, 1.12) : CGAffineTransformIdentity; }
}
- (void)pick:(UIButton *)b { _sel = (int)b.tag; [UIView animateWithDuration:0.15 animations:^{ [self refreshPreview]; }]; }
- (void)apply { [WAUI setBubbleColorIndex:_sel outgoing:_out]; [self.navigationController popViewControllerAnimated:YES]; }
@end

@interface WABubbleStyleViewController : UIViewController
@end
@implementation WABubbleStyleViewController {
  BOOL _round; UIImageView *_bIn, *_bOut; UIButton *_tile[2];
}
- (id)init { self = [super init]; if (self) { self.title = WAT(@"Stile bolle"); _round = [[NSUserDefaults standardUserDefaults] boolForKey:@"wa_bubround"]; } return self; }
- (UIImageView *)bubbleWithText:(NSString *)t out:(BOOL)out frame:(CGRect)f {
  UIImageView *b = [[UIImageView alloc] initWithFrame:f];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(out ? 14 : 14 + [WAUI tailWidth], 6, f.size.width - 34, f.size.height - 14)];
  l.text = t; l.font = [UIFont systemFontOfSize:16]; l.backgroundColor = [UIColor clearColor]; [b addSubview:l]; return b;
}
- (void)loadView {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 460)]; v.backgroundColor = WA_RGB(226, 229, 235);
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; self.view = v;
  UIView *pv = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 170)]; pv.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  pv.backgroundColor = [WAUI chatWallpaper]; pv.clipsToBounds = YES; [v addSubview:pv];
  _bIn = [self bubbleWithText:WAT(@"Ciao! Come va?") out:NO frame:CGRectMake(10, 14, 190, 44)]; [pv addSubview:_bIn];
  _bOut = [self bubbleWithText:WAT(@"Tutto bene, grazie! \u2713\u2713") out:YES frame:CGRectMake(110, 66, 200, 44)]; _bOut.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; [pv addSubview:_bOut];
  UILabel *cap = [[UILabel alloc] initWithFrame:CGRectMake(16, 178, 288, 20)]; cap.text = WAT(@"Scegli uno stile: l'anteprima si aggiorna subito"); cap.font = [UIFont systemFontOfSize:13];
  cap.textColor = WA_RGB(90, 96, 108); cap.backgroundColor = [UIColor clearColor]; cap.autoresizingMask = UIViewAutoresizingFlexibleWidth; [v addSubview:cap];
  NSArray *names = [NSArray arrayWithObjects:WAT(@"Classico"), WAT(@"Rotonde"), nil]; int i;
  for (i = 0; i < 2; i++) {
    CGFloat x = 40 + i * 140, y = 214;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(x, y, 100, 60); b.tag = i;
    [b setBackgroundImage:[WAUI bubbleIndex:[WAUI bubbleColorIndexOutgoing:YES] outgoing:YES round:i == 1] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside]; [v addSubview:b]; _tile[i] = b;
    UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(x, y + 64, 100, 18)]; n.text = [names objectAtIndex:i]; n.textAlignment = NSTextAlignmentCenter; n.font = [UIFont boldSystemFontOfSize:13];
    n.textColor = WA_RGB(70, 76, 88); n.backgroundColor = [UIColor clearColor]; [v addSubview:n];
  }
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Applica") style:UIBarButtonItemStyleDone target:self action:@selector(apply)];
  [self refresh];
}
- (void)refresh {
  _bOut.image = [WAUI bubbleIndex:[WAUI bubbleColorIndexOutgoing:YES] outgoing:YES round:_round];
  _bIn.image = [WAUI bubbleIndex:[WAUI bubbleColorIndexOutgoing:NO] outgoing:NO round:_round];
  int i; for (i = 0; i < 2; i++) { BOOL on = (i == 1) == _round; _tile[i].alpha = on ? 1 : 0.75; _tile[i].transform = on ? CGAffineTransformMakeScale(1.12, 1.12) : CGAffineTransformIdentity; }
}
- (void)pick:(UIButton *)b { _round = (b.tag == 1); [UIView animateWithDuration:0.15 animations:^{ [self refresh]; }]; }
- (void)apply {
  [[NSUserDefaults standardUserDefaults] setBool:_round forKey:@"wa_bubround"]; [[NSUserDefaults standardUserDefaults] synchronize];
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WABubbleColorChanged" object:nil]; [[NSNotificationCenter defaultCenter] postNotificationName:@"WAThemeChanged" object:nil];
  [self.navigationController popViewControllerAnimated:YES];
}
@end


// ---- "Personalizza": live preview + colour pickers (opened from the sync screen and usable anywhere) ---------------------
static UIColor *WABubbleSample(UIImage *im) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 24), NO, 1); [im drawInRect:CGRectMake(0, 0, 24, 24)];
  UIImage *r = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  CGImageRef crop = CGImageCreateWithImageInRect(r.CGImage, CGRectMake(12, 12, 1, 1));
  unsigned char px[4] = {0, 0, 0, 0}; CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast); CGColorSpaceRelease(cs);
  CGContextDrawImage(c, CGRectMake(0, 0, 1, 1), crop); CGContextRelease(c); CGImageRelease(crop);
  CGFloat a = px[3] > 0 ? px[3] / 255.0 : 1;
  return [UIColor colorWithRed:px[0] / 255.0 / a green:px[1] / 255.0 / a blue:px[2] / 255.0 / a alpha:1];
}
// Colour dots are sampled from the bubble images: do it once (and one bubble per run-loop turn in advance), not every time the screen opens.
static UIColor *sDotCol[2][10];
static UIColor *WADotColor(int i, BOOL out) {
  if (i < 0 || i > 9) i = 0;
  if (!sDotCol[out ? 1 : 0][i]) sDotCol[out ? 1 : 0][i] = WABubbleSample([WAUI bubbleIndex:i outgoing:out round:NO]);
  return sDotCol[out ? 1 : 0][i];
}
static void WACustomizePrewarm(int k) {
  if (k >= 20) return;
  WADotColor(k % 10, k < 10);
  dispatch_async(dispatch_get_main_queue(), ^{ WACustomizePrewarm(k + 1); });
}
void WACustomizeWarmUp(void) { static BOOL once = NO; if (once) return; once = YES; dispatch_async(dispatch_get_main_queue(), ^{ WACustomizePrewarm(0); }); }
static const int kCustNav[6][3] = {{22, 22, 24}, {109, 132, 162}, {44, 120, 70}, {104, 78, 140}, {160, 48, 48}, {92, 96, 104}};

@implementation WACustomizeViewController {
  UIScrollView *_sv; UIView *_pv, *_fakeBar; UILabel *_fakeTitle; UIImageView *_b1, *_b2, *_b3; UILabel *_t1, *_t2, *_t3;
  NSMutableArray *_nav, *_out, *_in; NSMutableArray *_heads; UIButton *_tile[2]; UILabel *_tileLbl[2]; BOOL _round, _navDirty;
}
- (id)init { self = [super init]; if (self) { self.title = WAT(@"Personalizza"); _round = [[NSUserDefaults standardUserDefaults] boolForKey:@"wa_bubround"]; } return self; }
- (UILabel *)head:(NSString *)t {
  UILabel *l = [[UILabel alloc] init]; l.text = t; l.font = [UIFont boldSystemFontOfSize:15]; l.textColor = WA_RGB(70, 76, 88);
  l.backgroundColor = [UIColor clearColor]; l.shadowColor = [UIColor colorWithWhite:1 alpha:0.8]; l.shadowOffset = CGSizeMake(0, 1); [_sv addSubview:l]; [_heads addObject:l]; return l;
}
- (UIButton *)dot:(int)i color:(UIColor *)col action:(SEL)sel {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = i; b.backgroundColor = col; b.layer.masksToBounds = NO;
  b.layer.shadowColor = [UIColor blackColor].CGColor; b.layer.shadowOpacity = 0.35; b.layer.shadowRadius = 2; b.layer.shadowOffset = CGSizeMake(0, 1); b.layer.shouldRasterize = YES; b.layer.rasterizationScale = [UIScreen mainScreen].scale;
  UILabel *ck = [[UILabel alloc] init]; ck.tag = 77; ck.text = @"✓"; ck.textAlignment = NSTextAlignmentCenter; ck.font = [UIFont boldSystemFontOfSize:20];
  ck.textColor = [UIColor whiteColor]; ck.shadowColor = [UIColor colorWithWhite:0 alpha:0.6]; ck.shadowOffset = CGSizeMake(0, 1); ck.backgroundColor = [UIColor clearColor]; ck.userInteractionEnabled = NO; ck.hidden = YES; [b addSubview:ck];
  [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside]; [_sv addSubview:b]; return b;
}
- (UIImageView *)bubble:(NSString *)t label:(UILabel * __strong *)lab {
  UIImageView *b = [[UIImageView alloc] init]; UILabel *l = [[UILabel alloc] init]; l.text = t; l.font = [UIFont systemFontOfSize:16]; l.backgroundColor = [UIColor clearColor]; [b addSubview:l]; *lab = l; [_pv addSubview:b]; return b;
}
- (void)loadView {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 460)]; v.backgroundColor = WA_RGB(226, 229, 235); v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; self.view = v;
  _sv = [[UIScrollView alloc] initWithFrame:v.bounds]; _sv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; _sv.alwaysBounceVertical = YES; [v addSubview:_sv];
  _heads = [NSMutableArray array]; _nav = [NSMutableArray array]; _out = [NSMutableArray array]; _in = [NSMutableArray array];
  _pv = [[UIView alloc] init]; _pv.backgroundColor = [WAUI chatWallpaper]; _pv.clipsToBounds = YES; [_sv addSubview:_pv];
  _fakeBar = [[UIView alloc] init]; [_pv addSubview:_fakeBar];
  _fakeTitle = [[UILabel alloc] init]; _fakeTitle.text = @"WALegacy"; _fakeTitle.textAlignment = NSTextAlignmentCenter; _fakeTitle.font = [UIFont boldSystemFontOfSize:17]; _fakeTitle.textColor = [UIColor whiteColor]; _fakeTitle.backgroundColor = [UIColor clearColor]; [_fakeBar addSubview:_fakeTitle];
  _b1 = [self bubble:WAT(@"Ciao! Hai visto WALegacy?") label:&_t1];
  _b2 = [self bubble:WAT(@"Sì, è bellissima! ✓✓") label:&_t2];
  _b3 = [self bubble:WAT(@"Ottima scelta di colori :)") label:&_t3];
  [self head:WAT(@"Barra")]; int i;
  for (i = 0; i < 6; i++) [_nav addObject:[self dot:i color:WA_RGB(kCustNav[i][0], kCustNav[i][1], kCustNav[i][2]) action:@selector(pickNav:)]];
  [self head:WAT(@"Mie bolle")];
  for (i = 0; i < 10; i++) [_out addObject:[self dot:i color:WADotColor(i, YES) action:@selector(pickOut:)]];
  [self head:WAT(@"Bolle ricevute")];
  for (i = 0; i < 10; i++) [_in addObject:[self dot:i color:WADotColor(i, NO) action:@selector(pickIn:)]];
  [self head:WAT(@"Stile bolle")];
  NSArray *names = [NSArray arrayWithObjects:WAT(@"Classico"), WAT(@"Rotonde"), nil];
  for (i = 0; i < 2; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = i; [b addTarget:self action:@selector(pickStyle:) forControlEvents:UIControlEventTouchUpInside]; [_sv addSubview:b]; _tile[i] = b;
    UILabel *n = [[UILabel alloc] init]; n.text = [names objectAtIndex:i]; n.textAlignment = NSTextAlignmentCenter; n.font = [UIFont boldSystemFontOfSize:13]; n.textColor = WA_RGB(70, 76, 88); n.backgroundColor = [UIColor clearColor]; [_sv addSubview:n]; _tileLbl[i] = n;
  }
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Fatto") style:UIBarButtonItemStyleDone target:self action:@selector(done)];
  [self refresh];
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self layoutAll]; }
- (void)layoutAll {
  CGFloat W = self.view.bounds.size.width, m = 16, y = 0;
  _pv.frame = CGRectMake(0, 0, W, 196); _fakeBar.frame = CGRectMake(0, 0, W, 38); _fakeTitle.frame = CGRectMake(0, 7, W, 24);
  CGFloat tw = [WAUI tailWidth];
  _b1.frame = CGRectMake(8, 50, 210 + tw, 44); _t1.frame = CGRectMake(14 + tw, 6, 196, 30);
  _b2.frame = CGRectMake(W - 238 - tw, 100, 230 + tw, 44); _t2.frame = CGRectMake(14, 6, 206, 30);
  _b3.frame = CGRectMake(8, 150, 220 + tw, 40); _t3.frame = CGRectMake(14 + tw, 5, 200, 30);
  y = 196 + 14; int hi = 0, i;
  // bar colours: one row of 6
  { UILabel *h = [_heads objectAtIndex:hi++]; h.frame = CGRectMake(m, y, W - 2 * m, 20); y += 26;
    CGFloat gap = 10, d = MIN(44, floorf((W - 2 * m - gap * 5) / 6)), x0 = floorf((W - (d * 6 + gap * 5)) / 2);
    for (i = 0; i < 6; i++) [self place:[_nav objectAtIndex:i] x:x0 + i * (d + gap) y:y d:d]; y += d + 18; }
  NSArray *groups = [NSArray arrayWithObjects:_out, _in, nil]; int gi;
  for (gi = 0; gi < 2; gi++) { NSArray *g = [groups objectAtIndex:gi]; UILabel *h = [_heads objectAtIndex:hi++]; h.frame = CGRectMake(m, y, W - 2 * m, 20); y += 26;
    CGFloat gap = 10, d = MIN(44, floorf((W - 2 * m - gap * 4) / 5)), x0 = floorf((W - (d * 5 + gap * 4)) / 2);
    for (i = 0; i < 10; i++) [self place:[g objectAtIndex:i] x:x0 + (i % 5) * (d + gap) y:y + (i / 5) * (d + gap) d:d];
    y += d * 2 + gap + 18; }
  { UILabel *h = [_heads objectAtIndex:hi++]; h.frame = CGRectMake(m, y, W - 2 * m, 20); y += 28;
    for (i = 0; i < 2; i++) { CGFloat x = W / 2 - 110 + i * 130; _tile[i].bounds = CGRectMake(0, 0, 90, 56); _tile[i].center = CGPointMake(x + 45, y + 28); _tileLbl[i].frame = CGRectMake(x - 10, y + 62, 110, 18); }
    y += 96; }
  _sv.contentSize = CGSizeMake(W, y);
}
- (void)place:(UIButton *)b x:(CGFloat)x y:(CGFloat)y d:(CGFloat)d {
  b.frame = CGRectMake(x, y, d, d); b.layer.cornerRadius = d / 2; b.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:b.bounds].CGPath; UILabel *ck = (UILabel *)[b viewWithTag:77]; ck.frame = b.bounds;
}
- (void)mark:(NSArray *)a sel:(int)sel {
  int i; for (i = 0; i < (int)[a count]; i++) { UIButton *b = [a objectAtIndex:i]; BOOL on = (i == sel); b.layer.borderWidth = on ? 3 : 1; b.layer.borderColor = on ? [UIColor whiteColor].CGColor : [UIColor colorWithWhite:0 alpha:0.18].CGColor; [b viewWithTag:77].hidden = !on; }
}
- (void)refresh {
  NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:@"wa_navcolor"]; int nv = n ? [n intValue] : 0; if (nv < 0 || nv > 5) nv = 0;
  int o = [WAUI bubbleColorIndexOutgoing:YES], inI = [WAUI bubbleColorIndexOutgoing:NO];
  _fakeBar.backgroundColor = WA_RGB(kCustNav[nv][0], kCustNav[nv][1], kCustNav[nv][2]);
  _b1.image = [WAUI bubbleIndex:inI outgoing:NO round:_round]; _b3.image = [WAUI bubbleIndex:inI outgoing:NO round:_round]; _b2.image = [WAUI bubbleIndex:o outgoing:YES round:_round];
  [self mark:_nav sel:nv]; [self mark:_out sel:o]; [self mark:_in sel:inI];
  int i; for (i = 0; i < 2; i++) { BOOL on = (i == 1) == _round; [_tile[i] setBackgroundImage:[WAUI bubbleIndex:o outgoing:YES round:i == 1] forState:UIControlStateNormal]; _tile[i].alpha = on ? 1 : 0.6; _tile[i].transform = on ? CGAffineTransformMakeScale(1.12, 1.12) : CGAffineTransformIdentity; }
}
// Taps update the preview at once; the app-wide refresh (bars, open chats, lists) is merged and runs a moment later, so fast tapping stays smooth.
- (void)scheduleApply {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyNow) object:nil];
  [self performSelector:@selector(applyNow) withObject:nil afterDelay:0.35];
}
- (void)applyNow {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyNow) object:nil];
  [[NSUserDefaults standardUserDefaults] synchronize];
  if (_navDirty) { _navDirty = NO; [WAUI applyThemeEverywhere]; }
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WABubbleColorChanged" object:nil]; [[NSNotificationCenter defaultCenter] postNotificationName:@"WAThemeChanged" object:nil];
}
- (void)pickNav:(UIButton *)b { [[NSUserDefaults standardUserDefaults] setInteger:b.tag forKey:@"wa_navcolor"]; _navDirty = YES; [self refresh]; [self scheduleApply]; }
- (void)pickOut:(UIButton *)b { [[NSUserDefaults standardUserDefaults] setInteger:b.tag forKey:@"wa_bubout"]; [self refresh]; [self scheduleApply]; }
- (void)pickIn:(UIButton *)b { [[NSUserDefaults standardUserDefaults] setInteger:b.tag forKey:@"wa_bubin"]; [self refresh]; [self scheduleApply]; }
- (void)pickStyle:(UIButton *)b {
  _round = (b.tag == 1); [[NSUserDefaults standardUserDefaults] setBool:_round forKey:@"wa_bubround"];
  [UIView animateWithDuration:0.15 animations:^{ [self refresh]; }];
  [self scheduleApply];
}
- (void)done { [self applyNow]; [self dismissViewControllerAnimated:YES completion:^{ [[NSNotificationCenter defaultCenter] postNotificationName:@"WACustomizeClosed" object:nil]; }]; }
@end

// Accent colour: any colour. Live preview (bubble, badge, button), 8 quick colours, hue / saturation / brightness sliders.
// The app takes the colour when a slider is let go (not on every pixel of a drag), so choosing costs nothing.
@interface WAAccentPickerViewController : UIViewController
@end
@implementation WAAccentPickerViewController {
  UISlider *_hue, *_sat, *_bri; UIImageView *_bubble; UILabel *_badge; UIButton *_btn; UIView *_dot; CGFloat _h, _s, _b; NSMutableArray *_quick;
}
static UIImage *WASliderTrack(NSArray *colors) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(240, 8), NO, 0);
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB(); NSMutableArray *cg = [NSMutableArray array]; for (UIColor *c in colors) [cg addObject:(id)c.CGColor];
  CGGradientRef gr = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cg, NULL);
  [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 240, 8) cornerRadius:4] addClip];
  CGContextDrawLinearGradient(UIGraphicsGetCurrentContext(), gr, CGPointZero, CGPointMake(240, 0), 0);
  CGGradientRelease(gr); CGColorSpaceRelease(cs);
  UIImage *im = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return [im resizableImageWithCapInsets:UIEdgeInsetsMake(0, 4, 0, 4)];
}
- (UISlider *)slider:(CGFloat)y {
  UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(24, y, self.view.bounds.size.width - 48, 34)];
  sl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [sl addTarget:self action:@selector(moved) forControlEvents:UIControlEventValueChanged];
  [sl addTarget:self action:@selector(apply) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
  [self.view addSubview:sl]; return sl;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = WAT(@"Accent colour"); self.view.layer.backgroundColor = [UIColor blackColor].CGColor;
  uint32_t c = WAAccentRGB(); [[UIColor colorWithRed:((c >> 16) & 255) / 255.0f green:((c >> 8) & 255) / 255.0f blue:(c & 255) / 255.0f alpha:1] getHue:&_h saturation:&_s brightness:&_b alpha:NULL];
  CGFloat w = self.view.bounds.size.width, y = 20;
  _bubble = [[UIImageView alloc] initWithFrame:CGRectMake(w - 24 - 190, y, 190, 44)]; _bubble.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; [self.view addSubview:_bubble];
  UILabel *bt = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, 160, 40)]; bt.text = WAT(@"Hello!"); bt.textColor = [UIColor whiteColor]; bt.font = [UIFont systemFontOfSize:17]; bt.backgroundColor = [UIColor clearColor]; [_bubble addSubview:bt];
  _badge = [[UILabel alloc] initWithFrame:CGRectMake(24, y + 12, 24, 20)]; _badge.text = @"3"; _badge.textAlignment = NSTextAlignmentCenter; _badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; _badge.textColor = [UIColor blackColor]; _badge.layer.cornerRadius = 10; [self.view addSubview:_badge];
  _btn = [UIButton buttonWithType:UIButtonTypeCustom]; _btn.frame = CGRectMake(60, y + 6, 32, 32); _btn.layer.cornerRadius = 16; [_btn setImage:WAGlyph(@"plus", 16, [UIColor blackColor]) forState:UIControlStateNormal]; _btn.userInteractionEnabled = NO; [self.view addSubview:_btn];
  y += 70;
  _quick = [NSMutableArray array];
  CGFloat d = 34, gap = (w - 48 - 8 * d) / 7;
  for (int i = 0; i < 8; i++) {
    UIButton *q = [UIButton buttonWithType:UIButtonTypeCustom]; q.frame = CGRectMake(24 + i * (d + gap), y, d, d); q.tag = i;
    q.layer.backgroundColor = WAAccentSwatch(i).CGColor; q.layer.cornerRadius = d / 2;
    [q addTarget:self action:@selector(quick:) forControlEvents:UIControlEventTouchUpInside]; [self.view addSubview:q]; [_quick addObject:q];
  }
  y += d + 30;
  NSArray *labels = [NSArray arrayWithObjects:WAT(@"Hue"), WAT(@"Saturation"), WAT(@"Brightness"), nil];
  for (int i = 0; i < 3; i++) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(24, y + i * 62, w - 48, 18)]; l.text = [labels objectAtIndex:i]; l.font = [UIFont systemFontOfSize:13]; l.textColor = WA_RGB(142, 142, 147); l.backgroundColor = [UIColor clearColor]; [self.view addSubview:l];
  }
  _hue = [self slider:y + 18]; _sat = [self slider:y + 80]; _bri = [self slider:y + 142];
  _bri.minimumValue = 0.25f;                                                         // never so dark that buttons disappear on black
  NSMutableArray *rainbow = [NSMutableArray array]; for (int i = 0; i <= 12; i++) [rainbow addObject:[UIColor colorWithHue:i / 12.0f saturation:1 brightness:1 alpha:1]];
  UIImage *rt = WASliderTrack(rainbow); [_hue setMinimumTrackImage:rt forState:UIControlStateNormal]; [_hue setMaximumTrackImage:rt forState:UIControlStateNormal];
  y += 200;
  UIButton *reset = [UIButton buttonWithType:UIButtonTypeCustom]; reset.frame = CGRectMake(24, y, w - 48, 44); reset.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  reset.layer.backgroundColor = WA_RGB(28, 28, 30).CGColor; reset.layer.cornerRadius = 12;
  [reset setTitle:WAT(@"WhatsApp green") forState:UIControlStateNormal]; [reset setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  [reset addTarget:self action:@selector(reset) forControlEvents:UIControlEventTouchUpInside]; [self.view addSubview:reset];
  _hue.value = _h; _sat.value = _s; _bri.value = MAX(0.25f, _b);
  [self paint];
}
- (UIColor *)chosen { return [UIColor colorWithHue:_hue.value saturation:_sat.value brightness:_bri.value alpha:1]; }
- (void)paint {                                                                      // the preview only (cheap)
  UIColor *c = [self chosen]; CGFloat r, g, b; [c getRed:&r green:&g blue:&b alpha:NULL];
  UIColor *bub = (fabs(r - 33 / 255.0) < 0.004 && fabs(g - 192 / 255.0) < 0.004 && fabs(b - 99 / 255.0) < 0.004) ? WA_RGB(25, 134, 56) : [UIColor colorWithRed:r * 0.72f green:g * 0.70f blue:b * 0.62f alpha:1];
  _bubble.image = [WAMessageBubble(bub, YES) resizableImageWithCapInsets:UIEdgeInsetsMake(18, 18, 18, 24)];
  _badge.layer.backgroundColor = c.CGColor; _btn.layer.backgroundColor = c.CGColor;
  [_sat setMinimumTrackImage:WASliderTrack([NSArray arrayWithObjects:[UIColor colorWithHue:_hue.value saturation:0 brightness:_bri.value alpha:1], [UIColor colorWithHue:_hue.value saturation:1 brightness:_bri.value alpha:1], nil]) forState:UIControlStateNormal];
  [_sat setMaximumTrackImage:[_sat minimumTrackImageForState:UIControlStateNormal] forState:UIControlStateNormal];
  [_bri setMinimumTrackImage:WASliderTrack([NSArray arrayWithObjects:[UIColor colorWithHue:_hue.value saturation:_sat.value brightness:0.25f alpha:1], [UIColor colorWithHue:_hue.value saturation:_sat.value brightness:1 alpha:1], nil]) forState:UIControlStateNormal];
  [_bri setMaximumTrackImage:[_bri minimumTrackImageForState:UIControlStateNormal] forState:UIControlStateNormal];
  int sel = WAAccentIndex();
  for (UIButton *q in _quick) { q.layer.borderWidth = q.tag == sel ? 3 : 0; q.layer.borderColor = [UIColor whiteColor].CGColor; }
}
- (void)moved { [self paint]; }
- (void)setRGBFrom:(UIColor *)c {
  CGFloat r, g, b; [c getRed:&r green:&g blue:&b alpha:NULL];
  WASetAccentRGB(((uint32_t)lroundf(r * 255) << 16) | ((uint32_t)lroundf(g * 255) << 8) | (uint32_t)lroundf(b * 255));
  [WAUI applyThemeEverywhere];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];   // lists and chats redraw once in the new colour
  [self paint];
}
- (void)apply { [self setRGBFrom:[self chosen]]; }
- (void)quick:(UIButton *)q {
  WASetAccentIndex((int)q.tag); [WAUI applyThemeEverywhere]; [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
  CGFloat h, s, b; [WAAccentSwatch((int)q.tag) getHue:&h saturation:&s brightness:&b alpha:NULL];
  _hue.value = h; _sat.value = s; _bri.value = MAX(0.25f, b); [self paint];
}
- (void)reset { [self quick:[_quick objectAtIndex:0]]; }
@end

@interface WAChatSettingsViewController : UITableViewController <UIActionSheetDelegate>
@end
@implementation WAChatSettingsViewController {
  BOOL _look;
}
- (NSInteger)realSec:(NSInteger)s { return _look ? 3 : (s == 2 ? 4 : (s == 3 ? 2 : s)); }   // 0 notifications, 1 media, 4 accent colour, 2 blocked
- (id)initAppearance { self = [self init]; if (self) { _look = YES; self.title = WAT(@"Aspetto"); } return self; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (id)init { self = [super initWithStyle:UITableViewStyleGrouped]; if (self) self.title = WAT(@"Chats"); return self; }
static NSArray *SwitchKeys(void) { return [NSArray arrayWithObjects:@"showPreview", @"inAppSounds", @"autoWifi", @"autoCell", @"optimized", @"keepAlive", nil]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _look ? 1 : 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { static const int n[5] = {3, 3, 1, 5, 1}; return n[[self realSec:s]]; }   /* "All Media" row removed */
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { s = [self realSec:s]; return s == 0 ? WAT(@"Notifiche") : (s == 1 ? WAT(@"Cloud e media") : ((s == 3 || s == 4) ? WAT(@"Aspetto") : nil)); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { s = [self realSec:s]; return s == 1 ? WAT(@"I download ottimizzati riducono la qualità dei media su reti lente.") : (s == 0 ? WAT(@"Mantiene l\u2019app collegata per ricevere messaggi e chiamate anche con lo schermo spento o dopo aver premuto Home. Usa un po\u2019 pi\u00f9 di batteria.") : nil); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  NSInteger sec = [self realSec:ip.section];
  if (sec < 2) {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"sw"];
    if (!c) {
      c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"sw"];
      c.selectionStyle = UITableViewCellSelectionStyleNone;
      UISwitch *sw = [[UISwitch alloc] init]; [sw addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged]; c.accessoryView = sw;
    }
    NSInteger tag = sec == 0 ? (ip.row == 2 ? 5 : ip.row) : 2 + ip.row;
    NSArray *titles = [NSArray arrayWithObjects:WAT(@"Mostra anteprima"), WAT(@"Suoni in-app"), WAT(@"Download automatico (Wi-Fi)"), WAT(@"Download automatico (cellulare)"), WAT(@"Download ottimizzati"), WAT(@"Resta attiva in background"), nil];
    c.textLabel.text = [titles objectAtIndex:tag]; c.textLabel.font = [UIFont boldSystemFontOfSize:15];
    UISwitch *sw = (UISwitch *)c.accessoryView; sw.tag = tag; sw.on = [WASettings flag:[SwitchKeys() objectAtIndex:tag] def:(tag != 3 && tag != 4)];   // mobile auto-download and data saving: off until switched on
    return c;
  }
  if (sec == 4) {                                                                    // accent colour: bubbles, buttons, badges
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; c.textLabel.font = [UIFont boldSystemFontOfSize:15];
    c.textLabel.text = WAT(@"Accent colour"); c.detailTextLabel.text = WAAccentIndex() >= 0 ? [WAAccentNames() objectAtIndex:WAAccentIndex()] : WAT(@"Custom");
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0); [WABrandGreen() setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 20, 20)] fill];
    c.imageView.image = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    return c;
  }
  if (sec == 3) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; c.textLabel.font = [UIFont boldSystemFontOfSize:15];
    if (ip.row == 0) { c.textLabel.text = WAT(@"Sfondo chat"); c.detailTextLabel.text = [UIImage imageWithContentsOfFile:[[WASettings documentsPath] stringByAppendingPathComponent:@"wp_globaldefault.jpg"]] ? WAT(@"Scelto") : WAT(@"Predefinito"); }
    else if (ip.row == 4) { c.textLabel.text = WAT(@"Stile bolle"); c.detailTextLabel.text = [[NSUserDefaults standardUserDefaults] boolForKey:@"wa_bubround"] ? WAT(@"Rotonde") : WAT(@"Classico"); }
    else if (ip.row >= 2) { BOOL o = ip.row == 2; c.textLabel.text = o ? WAT(@"Colore mie bolle") : WAT(@"Colore bolle ricevute"); c.detailTextLabel.text = [[WAUI bubbleColorNames] objectAtIndex:[WAUI bubbleColorIndexOutgoing:o]]; }
    else { NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:@"wa_navcolor"]; c.textLabel.text = WAT(@"Colore barra"); c.detailTextLabel.text = [[WAUI navColorNames] objectAtIndex:n ? MIN(5, MAX(0, [n intValue])) : 0]; }
    return c;
  }
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"n"];
  if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"n"];
  c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  c.imageView.image = [WAIcons rowIcon:15];
  c.textLabel.text = WAT(@"Contatti bloccati");
  return c;
}
- (void)actionSheet:(UIActionSheet *)a clickedButtonAtIndex:(NSInteger)i {
  if (a.tag == 4404) {
    if (i == a.cancelButtonIndex || i < 0 || i > 7) return;
    WASetAccentIndex((int)i);
    [WAUI applyThemeEverywhere];
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];   // lists and chats redraw in the new colour
    [self.tableView reloadData];
    [WAUI alert:WAT(@"A few places (the tab bar, some buttons) change after restarting the app.")];
    return;
  }
  if ((a.tag == 4402 || a.tag == 4403) && i != a.cancelButtonIndex) { [WAUI setBubbleColorIndex:(int)i outgoing:a.tag == 4402]; [self.tableView reloadData]; return; }
  if (a.tag != 4401 || i == a.cancelButtonIndex) return;
  [[NSUserDefaults standardUserDefaults] setInteger:i forKey:@"wa_navcolor"]; [[NSUserDefaults standardUserDefaults] synchronize];
  [WAUI applyThemeEverywhere];
  [self.tableView reloadData];
}
- (void)recolor:(UIViewController *)vc tint:(UIColor *)tint {
  if ([vc isKindOfClass:[UINavigationController class]]) ((UINavigationController *)vc).navigationBar.tintColor = tint;
  if ([vc isKindOfClass:[UITabBarController class]]) for (UIViewController *c in ((UITabBarController *)vc).viewControllers) [self recolor:c tint:tint];
  if (vc.presentedViewController) [self recolor:vc.presentedViewController tint:tint];
}
- (void)flip:(UISwitch *)sw { [WASettings setFlag:sw.on key:[SwitchKeys() objectAtIndex:sw.tag]]; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  NSInteger sec = [self realSec:ip.section];
  if (sec == 4) { [self.navigationController pushViewController:[[WAAccentPickerViewController alloc] init] animated:YES]; return; }
  if (sec == 3) {
    if (ip.row == 0) [self.navigationController pushViewController:[[WAWallpaperViewController alloc] initWithChatId:nil] animated:YES];
    else if (ip.row == 4) [self.navigationController pushViewController:[[WABubbleStyleViewController alloc] init] animated:YES];
    else if (ip.row >= 2) [self.navigationController pushViewController:[[WABubbleColorViewController alloc] initOutgoing:ip.row == 2] animated:YES];
    else {
      UIActionSheet *a = [[UIActionSheet alloc] initWithTitle:WAT(@"Colore della barra in alto") delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
      for (NSString *n in [WAUI navColorNames]) [a addButtonWithTitle:n];
      a.cancelButtonIndex = [a addButtonWithTitle:WAT(@"Annulla")]; a.tag = 4401; [a showInView:self.view];
    }
    return;
  }
  if (sec != 2) return;
  UIViewController *v = [[BlockedViewController alloc] init];
  [self.navigationController pushViewController:v animated:YES];
}
@end

#pragma mark - Live connection log

@interface WALiveLogViewController : UIViewController
@end
@implementation WALiveLogViewController {
  UITextView *_tv;
}
- (id)init { self = [super init]; if (self) { self.title = WAT(@"Registro connessione"); } return self; }
- (void)loadView {
  _tv = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 320, 480)];
  _tv.editable = NO; _tv.font = [UIFont fontWithName:@"Courier" size:11]; _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  self.view = _tv;
}
- (void)refresh {
#ifndef WA_TECH
#define WA_TECH 0
#endif
  NSString *t = [WAPairing recentLog:(WA_TECH ? 1200 : 200)];
  NSString *crash = [[NSUserDefaults standardUserDefaults] stringForKey:@"wa_lastcrash"];
  NSString *head = [WAPairing live] ? ([[WAPairing live] isConnected] ? @"STATE: connected\n\n" : @"STATE: not connected\n\n") : @"STATE: no active connection\n\n";     // the log is in English, whatever the phone's language
  if (![t length]) { NSString *lp = [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0] stringByAppendingPathComponent:@"wa_live.log"];
    NSString *old = [NSString stringWithContentsOfFile:lp encoding:NSUTF8StringEncoding error:NULL]; if ([old length] > 6000) old = [old substringFromIndex:[old length] - 6000]; t = old; }
  NSString *cr = [crash length] ? [NSString stringWithFormat:@"LAST CRASH:\n%@\n-----\n", crash] : @"";
  _tv.text = [[head stringByAppendingString:cr] stringByAppendingString:[t length] ? t : @"(no events)"];
  if ([_tv.text length]) [_tv scrollRangeToVisible:NSMakeRange([_tv.text length] - 1, 1)];
}
- (void)copyLog { [UIPasteboard generalPasteboard].string = _tv.text; [WAUI alert:WAT(@"Registro copiato negli appunti.")]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Copia") style:UIBarButtonItemStyleBordered target:self action:@selector(copyLog)];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:WALiveLogChanged object:nil]; [self refresh];
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
@end

#pragma mark - Novità e correzioni

NSArray *WALatestNewsSlide(void);

static NSArray *ChangelogData(void) {
  return [NSArray arrayWithObjects:
    [NSArray arrayWithObjects:WAT(@"Versione 1.0.5"),
      WAT(@"Messaggi in coda: dopo una pausa o una notte l'app scarica tutti i messaggi arrivati nel frattempo"),
      WAT(@"Stati: i nuovi stati dei contatti arrivano di nuovo (il server li invia in un formato nuovo)"),
      WAT(@"Registro connessione sempre visibile in Impostazioni: serve per segnalare i problemi"),
      WAT(@"Stati: trascina verso il basso per aggiornare e scaricare quelli nuovi"),
      WAT(@"Menzione in uno stato: appare come scheda con anteprima e toccandola si apre lo stato"),
      WAT(@"Risposte e citazioni restano anche dopo aver chiuso l'app"),
      WAT(@"Chat: il titolo resta sempre \"Chats\", la sincronizzazione avviene comunque"),
      WAT(@"Tema classic: tolti i riquadri quadrati dietro le bolle"),
      WAT(@"Accesso: il registro annota se le credenziali vengono salvate, per risolvere il problema su alcuni iPhone"),
      nil],
    [NSArray arrayWithObjects:WAT(@"Versione 1.0.4"),
      WAT(@"Quando torna il Wi-Fi o la rete l'app si ricollega e sincronizza da sola i messaggi mancanti"),
      WAT(@"Menzione in uno stato: ora vedi \"Ti ha menzionato in uno stato\" invece di messaggio incompatibile"),
      WAT(@"Stati: le miniature hanno tutte la stessa dimensione"),
      WAT(@"Cronologia pi\u00f9 lunga: le chat recenti mostrano pi\u00f9 messaggi dopo la sincronizzazione"),
      WAT(@"Info messaggio: per i messaggi vecchi appare \"Non disponibile\" invece di 0"),
      WAT(@"Accesso: il collegamento non viene pi\u00f9 cancellato al primo rifiuto del server, solo se si ripete"),
      WAT(@"Reazioni, voti dei sondaggi e modifiche inviati con gli stessi attributi dei client ufficiali"),
      nil],
    [NSArray arrayWithObjects:WAT(@"Versione 1.0.3"),
      WAT(@"Pulsante Sincronizza ora davvero efficace: ti ricollega subito e scarica tutti i messaggi mancanti"),
      WAT(@"Stati: al posto di numeri casuali ora vedi il nome del contatto"),
      WAT(@"Corretti i rallentamenti dopo la sincronizzazione e i blocchi casuali dell'app"),
      WAT(@"Icona dell'app con gli angoli arrotondati e schermata di avvio identica all'interfaccia reale"),
      WAT(@"Messaggi e chiamate in background: l'app resta collegata per ore (interruttore in Impostazioni \u203a Chats)"),
      WAT(@"Corretti l'arresto e il blocco dopo la sincronizzazione con molte chat, gruppi e messaggi: ora usa molta meno memoria"),
      WAT(@"Niente pi\u00f9 forme grigie di caricamento a ogni apertura; schermate di avvio corrette su iPad"),
      WAT(@"\u201cContinua a leggere\u201d \u00e8 ora in grassetto e sottolineato"),
      WAT(@"Su iOS 7 e successivi sistemati gli spazi tra icone, testi e frecce nelle impostazioni"),
      WAT(@"Personalizza durante la sincronizzazione \u00e8 pi\u00f9 fluido e il telefono \u00e8 disegnato a contorno"),
      WAT(@"App pi\u00f9 veloce e leggera: meno memoria con tante foto e liste pi\u00f9 scorrevoli"),
      WAT(@"Notifiche su iOS 8 e successivi: l'app ora chiede il permesso per mostrarle"),
      WAT(@"Gruppi e stati: corretto il caso in cui i messaggi dei gruppi e gli stati dei contatti smettevano di arrivare (la chiave del mittente non veniva ritrovata)"),
      WAT(@"Elenchi delle Impostazioni: i titoli ora si leggono per intero (niente pi\u00f9 \"A\u2026\")"),
      WAT(@"Chat: corretta la sovrapposizione tra video, foto e messaggi vocali"),
      WAT(@"Messaggi modificati da un amico: ora vedi il testo modificato invece di \"messaggio non compatibile\""),
      WAT(@"Stati dei contatti: vengono importati anche quelli gi\u00e0 pubblicati e la schermata si aggiorna da sola"),
      WAT(@"Info messaggio: foto profilo quadrate e centrate, e il nome del contatto al posto del numero"),
      nil],
    [NSArray arrayWithObjects:WAT(@"Versione 1.0.2"),
      WAT(@"Corretto un arresto improvviso durante la prima sincronizzazione"),
      WAT(@"L'app si apre subito, senza schermata con il logo"),
      WAT(@"Sincronizzazione: le chat vengono salvate man mano, anche se l'app si blocca non le perdi"),
      WAT(@"I messaggi molto lunghi si accorciano con \u201cContinua a leggere\u201d e si espandono con un tocco"),
      nil],
    [NSArray arrayWithObjects:WAT(@"Versione 1.0.1"),
      WAT(@"Su iOS 7 e successivi l'app mantiene il look classico iOS 6 con testi leggibili"),
      WAT(@"Su iOS 7 e successivi i testi hanno la stessa grandezza di iOS 6 e restano dentro i riquadri"),
      nil],
    [NSArray arrayWithObjects:WAT(@"Chat e messaggi"),
      WAT(@"Chat e gruppi, archivio, silenzia e blocca contatti"),
      WAT(@"Controllo aggiornamenti: l'app ti avvisa quando esce una nuova versione"),
      WAT(@"Mini-setup durante la sincronizzazione: scegli colore barra e bolle"),
      WAT(@"Messaggi non supportati (es. sticker con audio) mostrati come tali"),
      WAT(@"Rispondi, inoltra (con foto profilo), elimina per tutti, modifica entro 15 minuti"),
      WAT(@"Reazioni, sondaggi (crea e vota) e messaggi con stella"),
      WAT(@"Cerca dentro una chat, anteprima dei link, messaggi \u201cvisualizza una volta\u201d"),
      nil],
    [NSArray arrayWithObjects:WAT(@"Media e stati"),
      WAT(@"Foto, video, album, note vocali, sticker, documenti, posizione e contatti"),
      WAT(@"Stati con foto e video, dispositivi collegati"),
      nil],
    [NSArray arrayWithObjects:WAT(@"Aspetto e uso"),
      WAT(@"Look classico iOS 6, iPad a due colonne, sfondi e colori delle bolle per ogni chat"),
      WAT(@"Notifiche in background e risposta rapida dal banner"),
      WAT(@"8 lingue: italiano, inglese, spagnolo, francese, tedesco, portoghese, russo, turco"),
      nil],
    [NSArray arrayWithObjects:WAT(@"Chiamate"),
      WAT(@"Schermata chiamata con foto, suoneria e registro chiamate"),
      WAT(@"L\u2019audio delle chiamate non c\u2019\u00e8 ancora: rispondi dal telefono"),
      nil],
    nil];
}

// Slide for the setup screens: the newest changelog entry (title + first items).
NSArray *WALatestNewsSlide(void) {
  NSArray *cl = ChangelogData(); NSArray *e = [cl count] > 4 ? [cl objectAtIndex:[cl count] - 4] : nil;     // the welcome list (newest version sections come first) if ([e count] < 2) return nil;
  NSMutableString *b = [NSMutableString string]; NSUInteger k;
  for (k = 1; k < [e count] && k <= 3; k++) { if ([b length]) [b appendString:@"\n"]; [b appendFormat:@"\u2022 %@", [e objectAtIndex:k]]; }
  if ([b length] > 260) { [b deleteCharactersInRange:NSMakeRange(257, [b length] - 257)]; [b appendString:@"\u2026"]; }
  return [NSArray arrayWithObjects:[e objectAtIndex:0], b, [NSNumber numberWithInt:1], nil];
}

@interface WAChangelogViewController : UITableViewController
@end
@implementation WAChangelogViewController
- (id)init { self = [super initWithStyle:UITableViewStyleGrouped]; if (self) self.title = WAT(@"Novit\u00e0 e correzioni"); return self; }
- (void)viewDidLoad {
  [super viewDidLoad];
  UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 86)]; h.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 18, 320, 30)]; l.autoresizingMask = UIViewAutoresizingFlexibleWidth; l.textAlignment = NSTextAlignmentCenter;
  l.backgroundColor = [UIColor clearColor]; l.font = [UIFont boldSystemFontOfSize:24]; l.textColor = [UIColor colorWithWhite:0.25 alpha:1]; l.shadowColor = [UIColor whiteColor]; l.shadowOffset = CGSizeMake(0, 1);
  l.text = WAT(@"Benvenuto in WALegacy 1.0"); [h addSubview:l];
  UILabel *v = [[UILabel alloc] initWithFrame:CGRectMake(0, 50, 320, 18)]; v.autoresizingMask = UIViewAutoresizingFlexibleWidth; v.textAlignment = NSTextAlignmentCenter;
  v.backgroundColor = [UIColor clearColor]; v.font = [UIFont systemFontOfSize:13]; v.textColor = [UIColor colorWithWhite:0.4 alpha:1]; v.text = WAT(@"Ecco cosa puoi fare"); [h addSubview:v];
  self.tableView.tableHeaderView = h;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return (NSInteger)[ChangelogData() count]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)[[ChangelogData() objectAtIndex:s] count] - 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return [[ChangelogData() objectAtIndex:s] objectAtIndex:0]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return s == (NSInteger)[ChangelogData() count] - 1 ? WAT(@"App non ufficiale, non affiliata a WhatsApp o Meta. Usala a tuo rischio.") : nil; }
- (NSString *)itemAt:(NSIndexPath *)ip { return [@"\u2022 " stringByAppendingString:[[ChangelogData() objectAtIndex:ip.section] objectAtIndex:ip.row + 1]]; }
- (CGFloat)textWidth:(UITableView *)t { CGFloat w = t.bounds.size.width; return w - (w >= 700 ? 90 : 20) - 28; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
  CGSize sz = [[self itemAt:ip] sizeWithFont:[UIFont systemFontOfSize:14] constrainedToSize:CGSizeMake([self textWidth:t], 2000) lineBreakMode:NSLineBreakByWordWrapping];
  return MAX(36, ceilf(sz.height) + 18);
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"cl"];
  if (!c) { c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"cl"]; c.selectionStyle = UITableViewCellSelectionStyleNone; c.textLabel.numberOfLines = 0; c.textLabel.font = [UIFont systemFontOfSize:14]; c.textLabel.lineBreakMode = NSLineBreakByWordWrapping; }
  c.textLabel.text = [self itemAt:ip];
  return c;
}
@end

#pragma mark - About and licenses


// Square crop for the profile picture: drag and pinch the photo under the frame, like in WhatsApp.
@interface WACropViewController : UIViewController <UIScrollViewDelegate> {
  UIImage *_img; UIScrollView *_sv; UIImageView *_iv; void (^_done)(UIImage *);
}
- (id)initWithImage:(UIImage *)img done:(void (^)(UIImage *))done;
@end
@implementation WACropViewController
- (id)initWithImage:(UIImage *)img done:(void (^)(UIImage *))done {
  self = [super init]; if (self) { _img = img; _done = [done copy]; self.title = WAT(@"Sposta e ridimensiona"); }
  return self;
}
- (CGFloat)side { CGSize b = self.view.bounds.size; return MAX(120, MIN(b.width - 24, b.height - 24)); }
- (void)loadView { UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 460)]; v.backgroundColor = [UIColor blackColor]; v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; self.view = v; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Annulla") style:UIBarButtonItemStyleBordered target:self action:@selector(cancel)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Scegli") style:UIBarButtonItemStyleDone target:self action:@selector(choose)];
  _sv = [[UIScrollView alloc] initWithFrame:CGRectZero]; _sv.delegate = self; _sv.showsHorizontalScrollIndicator = NO; _sv.showsVerticalScrollIndicator = NO;
  _sv.bounces = YES; _sv.clipsToBounds = YES; _sv.layer.borderColor = [[UIColor whiteColor] CGColor]; _sv.layer.borderWidth = 2;
  _iv = [[UIImageView alloc] initWithImage:_img]; [_sv addSubview:_iv]; _sv.contentSize = _img.size;
  [self.view addSubview:_sv];
}
- (void)viewWillLayoutSubviews {
  CGFloat S = [self side]; CGSize b = self.view.bounds.size;
  CGRect nf = CGRectMake(floorf((b.width - S) / 2), floorf((b.height - S) / 2), S, S);
  if (!CGRectEqualToRect(_sv.frame, nf)) {
    BOOL first = _sv.frame.size.width < 1; _sv.frame = nf;
    CGFloat mn = MAX(S / _img.size.width, S / _img.size.height);
    _sv.minimumZoomScale = mn; _sv.maximumZoomScale = mn * 5;
    if (first || _sv.zoomScale < mn) { _sv.zoomScale = mn; _sv.contentOffset = CGPointMake((_img.size.width * mn - S) / 2, (_img.size.height * mn - S) / 2); }
  }
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)s { return _iv; }
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)choose {
  CGFloat S = _sv.bounds.size.width, zs = _sv.zoomScale; if (zs <= 0) zs = 1;
  CGFloat rx = _sv.contentOffset.x / zs, ry = _sv.contentOffset.y / zs, k = 640.0f / (S / zs);
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(640, 640), YES, 1.0f);
  [_img drawInRect:CGRectMake(-rx * k, -ry * k, _img.size.width * k, _img.size.height * k)];
  UIImage *out = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  void (^d)(UIImage *) = _done;
  [self dismissViewControllerAnimated:YES completion:^{ if (d) d(out); }];
}
@end

@interface WAAboutViewController : UIViewController
@end
@implementation WAAboutViewController
- (id)init { self = [super init]; if (self) self.title = WAT(@"About and licenses"); return self; }
- (void)loadView {
  UITextView *tv = [[UITextView alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
  tv.editable = NO; tv.font = [UIFont systemFontOfSize:14]; tv.backgroundColor = [UIColor whiteColor];
  tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  NSString *lic = @"WALegacy\nCopyright (C) 2026 andygeeked (AndyOldTech). Free software under the GNU General Public License v3 or later. This program comes with ABSOLUTELY NO WARRANTY. Modified versions must keep this notice and stay under the same licence.\n\nOPUS CODEC (voice notes)\nCopyright 2001-2011 Xiph.Org, Skype Limited, Octasic, Jean-Marc Valin, Timothy B. Terriberry, CSIRO, Gregory Maxwell, Mark Borgerding, Erik de Castro Lopo. BSD-style license (Opus is also covered by royalty-free patent licenses from Xiph.Org, Microsoft and Broadcom). Redistribution and use in source and binary forms, with or without modification, are permitted provided that the copyright notice, this list of conditions and the disclaimer are retained; the names of the copyright holders may not be used to endorse derived products. THIS SOFTWARE IS PROVIDED \"AS IS\" WITHOUT WARRANTY OF ANY KIND.\n\nQR CODE ENCODER\nBased on the QR Code generator library by Project Nayuki (MIT License). Copyright (c) Project Nayuki. Permission is hereby granted, free of charge, to any person obtaining a copy of the software to deal in it without restriction, subject to keeping this notice. THE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND.\n\nCURVE25519 / ED25519\nDerived from the public-domain TweetNaCl reference implementation.\n\nWEBP DECODER AND SHA / NOISE PROTOCOL CODE\nWritten for WALegacy from the public specifications (RFC 6386, WebP lossless, FIPS 180, Noise Protocol Framework).\n\nWhatsApp is a trademark of its respective owner. WALegacy is not affiliated with it.";
  tv.text = [NSString stringWithFormat:@"WALegacy %@\n\n%@\n\n%@\n\n%@\n\n%@\n\n%@\n\n%@\n\n%@\n\n%@",
    [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"],
    WAT(@"Made by AndyOldTech\n\nClient WhatsApp nativo per iOS 6."),
    WAT(@"Built with Claude, the AI assistant by Anthropic, which designed and wrote this project."),
    WAT(@"Special thanks to Gabriele N., who tested the app on his own iPhone 4S."),
    WAT(@"WALegacy is an unofficial app. It is not affiliated with, endorsed by or connected to WhatsApp LLC or Meta Platforms, Inc. WhatsApp is a trademark of its owners. Using unofficial apps may go against the WhatsApp Terms of Service and your account could be limited: use it at your own risk."),
    WAT(@"The author of this app, AndyOldTech, is not responsible for anything: you use WALegacy entirely at your own risk. It is provided \"as is\", without warranty of any kind, and the author is not liable for any damage, data loss, account restriction or ban, or any other consequence arising from its use."),
    WAT(@"Your messages and encryption keys stay on this device and are sent only to WhatsApp\u2019s servers. The connection log never leaves the device unless you copy and share it yourself."),
    WAT(@"Open-source components"), lic];
  self.view = tv;
}
@end

@interface SettingsViewController () <UIAlertViewDelegate>
@end

#pragma mark - Linked devices

@interface WALinkedDevicesViewController : UITableViewController <UIAlertViewDelegate>
@end
@implementation WALinkedDevicesViewController {
  NSArray *_devs; NSString *_err; BOOL _loading; int _removing;
}
- (id)init { return [super initWithStyle:UITableViewStyleGrouped]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = WAT(@"Dispositivi collegati");
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(load)];
  [self load];
}
- (void)load {
  if (_loading) return;
  _loading = YES; _err = nil; [self.tableView reloadData];
  WAPairing *p = [WAPairing live];
  if (!p || ![p isConnected]) { _loading = NO; _err = WAT(@"Non sei connesso a WhatsApp."); [self.tableView reloadData]; return; }
  [p fetchLinkedDevices:^(NSArray *devs, NSString *err) {
    dispatch_async(dispatch_get_main_queue(), ^{ _loading = NO; _devs = devs; _err = err; [self.tableView reloadData]; });
  }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (_loading || _err || ![_devs count]) ? 1 : (NSInteger)[_devs count]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return WAT(@"Tocca un dispositivo collegato per disconnetterlo dal tuo account. Il telefono principale e questo dispositivo non si possono disconnettere da qui."); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"ld"];
  if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ld"];
  c.accessoryType = UITableViewCellAccessoryNone; c.selectionStyle = UITableViewCellSelectionStyleNone; c.accessoryView = nil;
  c.textLabel.font = [UIFont boldSystemFontOfSize:16]; c.detailTextLabel.text = nil; c.textLabel.textColor = [UIColor blackColor];
  if (_loading) { c.textLabel.text = WAT(@"Caricamento\u2026"); UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray]; [sp startAnimating]; c.accessoryView = sp; return c; }
  if (_err) { c.textLabel.text = _err; c.textLabel.textColor = WA_RGB(200, 50, 40); return c; }
  if (![_devs count]) { c.textLabel.text = WAT(@"Nessun dispositivo"); return c; }
  NSDictionary *d = [_devs objectAtIndex:ip.row]; int did = [[d objectForKey:@"id"] intValue]; BOOL me = [[d objectForKey:@"me"] boolValue];
  if (did == 0) { c.textLabel.text = WAT(@"Telefono principale"); c.detailTextLabel.text = WAT(@"Il tuo telefono con WhatsApp"); }
  else if (me) { c.textLabel.text = @"WA for Legacy iOS"; c.detailTextLabel.text = WAT(@"Questo dispositivo"); }
  else { c.textLabel.text = [NSString stringWithFormat:WAT(@"Dispositivo collegato %d"), did]; c.detailTextLabel.text = WAT(@"Tocca per disconnettere"); c.selectionStyle = UITableViewCellSelectionStyleBlue; c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; }
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (_loading || _err || ![_devs count]) return;
  NSDictionary *d = [_devs objectAtIndex:ip.row]; int did = [[d objectForKey:@"id"] intValue];
  if (did == 0 || [[d objectForKey:@"me"] boolValue]) return;
  _removing = did;
  UIAlertView *a = [[UIAlertView alloc] initWithTitle:WAT(@"Disconnettere il dispositivo?") message:[NSString stringWithFormat:WAT(@"Il dispositivo collegato %d verr\u00e0 scollegato dal tuo account."), did] delegate:self cancelButtonTitle:WAT(@"Annulla") otherButtonTitles:WAT(@"Disconnetti"), nil];
  a.tag = 77; [a show];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)i {
  if (a.tag != 77 || i == a.cancelButtonIndex) return;
  WAPairing *p = [WAPairing live];
  [p removeLinkedDevice:_removing completion:^(BOOL ok) { dispatch_async(dispatch_get_main_queue(), ^{
    if (!ok) { UIAlertView *e = [[UIAlertView alloc] initWithTitle:WAT(@"Non riuscito") message:WAT(@"Il server non ha accettato la richiesta.") delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil]; [e show]; }
    [self load];
  }); }];
}
@end

#pragma mark - Starred messages

@interface WAStarredViewController : UITableViewController { NSArray *_rows; }
@end
@implementation WAStarredViewController
- (id)init {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) { self.title = WAT(@"Messaggi con stella"); self.navigationItem.titleView = [WAUI titleViewWithText:self.title]; }
  return self;
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self reload]; }
- (void)reload {
  NSMutableArray *r = [NSMutableArray array];
  for (WAChat *c in [[WAStore shared].chats copy]) for (WAMessage *m in [c.messages copy]) if (m.starred) [r addObject:[NSArray arrayWithObjects:c, m, nil]];
  [r sortUsingComparator:^NSComparisonResult(id x, id y) {
    NSDate *a = [[x objectAtIndex:1] date], *b = [[y objectAtIndex:1] date];
    if (!a) return NSOrderedDescending; if (!b) return NSOrderedAscending; return [b compare:a];
  }];
  _rows = r; [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)[_rows count]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return [_rows count] ? nil : WAT(@"Nessun messaggio con stella. Tieni premuto un messaggio in una chat e scegli Stella.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"st"];
  if (!c) { c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"st"]; c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; c.detailTextLabel.numberOfLines = 2; }
  NSArray *e = [_rows objectAtIndex:ip.row]; WAChat *ch = [e objectAtIndex:0]; WAMessage *m = [e objectAtIndex:1];
  static NSDateFormatter *df; if (!df) { df = [[NSDateFormatter alloc] init]; df.dateStyle = NSDateFormatterShortStyle; df.timeStyle = NSDateFormatterShortStyle; }
  NSString *who = m.outgoing ? WAT(@"You") : ([m.senderName length] ? m.senderName : ch.name);
  c.textLabel.text = [NSString stringWithFormat:@"%@ → %@", who, ch.name];
  NSString *body = [m.text length] ? m.text : (m.kind == WAKindImage ? WAT(@"Photo") : (m.kind == WAKindAudio ? WAT(@"Voice message") : (m.kind == WAKindDocument && m.docName ? m.docName : WAT(@"Messaggio"))));
  c.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", m.date ? [df stringFromDate:m.date] : @"", body];
  c.detailTextLabel.numberOfLines = 3;
  return c;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return 76; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  WAChat *ch = [[_rows objectAtIndex:ip.row] objectAtIndex:0];
  [(AppDelegate *)[UIApplication sharedApplication].delegate pushChat:ch];
}
- (NSString *)tableView:(UITableView *)t titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip { return WAT(@"Togli stella"); }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)es forRowAtIndexPath:(NSIndexPath *)ip {
  WAMessage *m = [[_rows objectAtIndex:ip.row] objectAtIndex:1]; m.starred = NO;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
  [self reload];
}
@end

@implementation SettingsViewController {
  WAMeHeader *_header;
}

- (id)init {
  self = [super initWithStyle:UITableViewStyleGrouped];
  if (self) self.title = WAT(@"You");
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  [[NSNotificationCenter defaultCenter] removeObserver:self];             // viewDidLoad can run again after a memory warning (iOS 6 unloads views)
  if (_header) [[NSNotificationCenter defaultCenter] removeObserver:_header];
  _header = [[WAMeHeader alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 96)];
  _header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  self.tableView.tableHeaderView = WATitleHeader(WAT(@"You"), _header, self.view.bounds.size.width);   // big title + the profile card, like WhatsApp
  { UILabel *fl = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 54)];   // plain line at the very end (not a button, not a link)
    fl.text = WAT(@"Report bugs or logs to me on Discord: .uasset"); fl.textAlignment = NSTextAlignmentCenter;
    fl.font = [UIFont systemFontOfSize:13]; fl.textColor = WASecondaryText(); fl.backgroundColor = [UIColor clearColor];
    fl.numberOfLines = 2; fl.userInteractionEnabled = NO; fl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.tableView.tableFooterView = fl; }
  if (@available(iOS 11.0, *)) { self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever; self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways; }
  [WAUI darkOverscrollFor:self.tableView];
  [[NSNotificationCenter defaultCenter] addObserver:_header selector:@selector(reload) name:WAStoreChanged object:nil];
  [[WAReachability shared] start];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(netChanged) name:WAReachabilityChanged object:nil];
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)netChanged { [self.tableView reloadData]; }
- (BOOL)isRoot { return [self.navigationController.viewControllers firstObject] == self; }
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated]; [_header reload]; [self.tableView reloadData];
  if ([self isRoot]) { [self.navigationController setNavigationBarHidden:YES animated:animated]; WATopShade(self, YES); }
}
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated]; WATopShade(self, NO);
  if ([self isRoot] && self.navigationController.topViewController != self) [self.navigationController setNavigationBarHidden:NO animated:animated];
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; if (self.view.window && [self isRoot] && self.navigationController.topViewController == self) WATopShade(self, YES); }

// Rows: 0 About, Chats, Sync, Cloud | 1 Feedback, About WA for Legacy iOS | 2 Diagnostica, Disconnetti
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { static const int n[3] = {5, 2, 4};   /* no "What's new and fixes" row */ if (s == 3) return 2; return s == 2 ? ([WASettings flag:@"devMode" def:NO] ? 4 : 2) : n[s]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return s == 3 ? WAT(@"A backup file survives deleting the app. Keep it in Files or iCloud Drive and restore it after a reinstall. Photos, videos and voice notes are included, so the file can be large.") : nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"me"];
  if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"me"];
  c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; c.selectionStyle = UITableViewCellSelectionStyleBlue;
  c.detailTextLabel.text = nil; c.imageView.image = nil; c.textLabel.font = [UIFont boldSystemFontOfSize:16];
  NSInteger s = ip.section, r = ip.row;
  if (s == 0 && r >= 2) r++;                                                    // no "Aspetto": the app has one look
  if (s == 1) r++;                                                              // no "What's new and fixes" (removed on request)
  if (s == 3) {                                                                 // backup kept outside the app
    c.textLabel.text = r == 0 ? WAT(@"Export backup") : WAT(@"Restore backup");
    c.accessoryType = UITableViewCellAccessoryNone;
    return c;
  }
  if (s == 0) {
    static NSString *const T[6] = {@"About", @"Chats", @"Aspetto", @"Sync", @"Dispositivi collegati", @"Cloud"};
    c.textLabel.text = WAT(T[r]); c.imageView.image = [WAIcons rowIcon:r == 4 ? 11 : (r == 5 ? 3 : (r == 3 ? 2 : (r == 2 ? 16 : (int)r)))];
    if (r == 0) c.detailTextLabel.text = [WASettings string:@"status" def:WAT(@"Disponibile")];
    if (r == 5) {
      BOOL on = [WAReachability shared].online;
      if ([WAPairing live]) on = on && [[WAPairing live] isConnected];
      c.detailTextLabel.text = on ? WAT(@"Connected") : WAT(@"Disconnected");
      c.detailTextLabel.textColor = on ? WABrandGreen() : WA_RGB(200, 50, 40);
      c.accessoryType = UITableViewCellAccessoryNone; c.selectionStyle = UITableViewCellSelectionStyleNone;
    }
  } else if (s == 1 && r == 2) {
    c.textLabel.text = WAT(@"Messaggi con stella"); c.imageView.image = [WAIcons rowIcon:14];
  } else if (s == 1 && r == 0) {
    c.textLabel.text = WAT(@"Novit\u00e0 e correzioni"); c.imageView.image = [WAIcons rowIcon:12]; c.detailTextLabel.text = @"1.0.5";
  } else if (s == 1) {
    c.textLabel.text = WAT(@"About and licenses");
    { static UIImage *ai = nil; if (!ai) { UIImage *src = [UIImage imageNamed:@"Icon.png"]; UIGraphicsBeginImageContextWithOptions(CGSizeMake(29, 29), NO, 0);
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:6] addClip]; [src drawInRect:CGRectMake(0, 0, 29, 29)]; ai = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); }
      c.imageView.image = [WAIcons rowIcon:13]; (void)ai; }
  } else {
    if (![WASettings flag:@"devMode" def:NO]) r = (r == 0) ? 1 : 3;               // normal build: "Registro connessione" (for bug reports) and "Disconnetti"
    c.textLabel.text = r == 0 ? WAT(@"Diagnostica rete") : (r == 1 ? WAT(@"Registro connessione") : (r == 2 ? WAT(@"Prova audio chiamata") : WAT(@"Disconnetti (elimina sessione)")));
    c.imageView.image = [WAIcons rowIcon:r == 0 ? 9 : (r == 1 ? 9 : (r == 2 ? 9 : 17))];
    if (r >= 2) c.accessoryType = UITableViewCellAccessoryNone;
  }
  return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  NSInteger s = ip.section, r = ip.row;
  if (s == 0 && r >= 2) r++;
  if (s == 1) r++;
  if (s == 3) { if (r == 0) [WABackup exportFrom:self]; else [WABackup importFrom:self]; return; }
  if (s == 2 && ![WASettings flag:@"devMode" def:NO]) r = (r == 0) ? 1 : 3;
  UINavigationController *nav = self.navigationController;
  if (s == 1 && r == 0) {                                                       // hidden switch for the developer tools: tap "Novita e correzioni" 7 times
    static int taps; static NSDate *first;
    if (!first || [[NSDate date] timeIntervalSinceDate:first] > 8) { first = [NSDate date]; taps = 0; }
    if (++taps >= 7) {
      taps = 0; BOOL on = ![WASettings flag:@"devMode" def:NO]; [WASettings setFlag:on key:@"devMode"]; [t reloadData];
      [WAUI alert:on ? WAT(@"Strumenti sviluppatore attivati.") : WAT(@"Strumenti sviluppatore nascosti.")];
      return;
    }
  }
  if (s == 0 && r == 0) [nav pushViewController:[[StatusViewController alloc] init] animated:YES];
  else if (s == 0 && r == 1) [nav pushViewController:[[WAChatSettingsViewController alloc] init] animated:YES];
  else if (s == 0 && r == 2) [nav pushViewController:[[WAChatSettingsViewController alloc] initAppearance] animated:YES];
  else if (s == 0 && r == 3) [nav pushViewController:[[SyncViewController alloc] init] animated:YES];
  else if (s == 0 && r == 4) [nav pushViewController:[[WALinkedDevicesViewController alloc] init] animated:YES];
  else if (s == 1 && r == 2) [nav pushViewController:[[WAStarredViewController alloc] init] animated:YES];
  else if (s == 1 && r == 0) [nav pushViewController:[[WAChangelogViewController alloc] init] animated:YES];
  else if (s == 1 && r == 1) {
    [nav pushViewController:[[WAAboutViewController alloc] init] animated:YES];
  } else if (s == 2 && r == 0) [nav pushViewController:[[WADiagViewController alloc] init] animated:YES];
  else if (s == 2 && r == 1) [nav pushViewController:[[WALiveLogViewController alloc] init] animated:YES];
  else if (s == 2 && r == 2) {
    [WAUI alert:WAT(@"Prova di 6 secondi: parla nel microfono e ascolta la tua voce in cuffia. Non serve nessuna chiamata.")];
    [WACallManager runSelfTest:6 completion:^(NSString *rep) { [WAUI alert:rep]; }];
  } else if (s == 2 && r == 3) {
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:WAT(@"Disconnect") message:WAT(@"Are you sure you want to disconnect?") delegate:self cancelButtonTitle:WAT(@"Cancel") otherButtonTitles:WAT(@"Disconnect"), nil];
    a.tag = 901; [a show];
  }
}

- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)i {
  if (a.tag != 901 || i == a.cancelButtonIndex) return;
  [WAPairing setLive:nil];
  [[WAStore shared] resetForLogout];
  [WASession clear];
  [WAPairing clearStoredLogin];
  [[WASignal shared] wipe];
  [WASettings setString:@"" key:@"status"];
  [WAUI alert:WAT(@"Sessione eliminata. Riavvia l’app per ripetere la configurazione.")];
}
@end

#pragma mark - Profile

@interface ProfileViewController () <UITextFieldDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end

@implementation ProfileViewController {
  UIPopoverController *_pop;
}

- (id)init {
  self = [super initWithStyle:UITableViewStyleGrouped];
  if (self) {
    self.title = WAT(@"Profile");
  }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.titleView = nil;                                                // opened from the Settings tab: plain "Profile" title, back to Settings
  if (@available(iOS 11.0, *)) { self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever; self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways; }
}
- (void)openSettings { [self.navigationController pushViewController:[[SettingsViewController alloc] init] animated:YES]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.navigationController setNavigationBarHidden:NO animated:animated]; [self.tableView reloadData]; }

- (NSArray *)statusList { [[WAStatusStore shared] purgeExpired]; NSMutableArray *a = [NSMutableArray array]; for (WAStatus *s in [WAStatusStore shared].items) if (s.mine) [a addObject:s]; return a; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 5; }      // 0 photo, 1 name, 2 about, 3 phone, 4 statuses
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 4 ? MAX(1, (NSInteger)[[self statusList] count]) : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
  switch (s) { case 1: return WAT(@"Nome"); case 2: return WAT(@"About"); case 3: return WAT(@"Numero di telefono"); case 4: return WAT(@"I tuoi stati (24 ore)"); default: return nil; }
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0 ? 96 : (ip.section == 4 ? 56 : 44); }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  NSInteger s = ip.section;
  if (s == 4) {
    NSArray *lst = [self statusList];
    UITableViewCell *sc = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (![lst count]) { sc.textLabel.text = WAT(@"Nessuno stato"); sc.detailTextLabel.text = WAT(@"Pubblica uno stato dalla scheda Status"); sc.selectionStyle = UITableViewCellSelectionStyleNone; return sc; }
    WAStatus *st = [lst objectAtIndex:ip.row];
    sc.imageView.image = [WAUI scaled:st.image max:80]; sc.imageView.layer.cornerRadius = 6; sc.imageView.clipsToBounds = YES;
    sc.textLabel.text = st.mine ? WAT(@"Il tuo stato") : st.name; sc.textLabel.font = [UIFont boldSystemFontOfSize:16];
    int mins = (int)([[NSDate date] timeIntervalSinceDate:st.date] / 60);
    sc.detailTextLabel.text = [st.caption length] ? st.caption : (mins < 1 ? WAT(@"Adesso") : (mins < 60 ? [NSString stringWithFormat:WAT(@"%d min fa"), mins] : [NSString stringWithFormat:WAT(@"%d h fa"), mins / 60]));
    sc.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return sc;
  }
  NSString *rid = [NSString stringWithFormat:@"p%ld", (long)s];
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:rid];
  if (!c) {
    c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid];
    if (s == 1 || s == 2 || s == 3) {
      c.selectionStyle = UITableViewCellSelectionStyleNone;
      UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(12, 11, c.contentView.bounds.size.width - 24, 22)];
      tf.autoresizingMask = UIViewAutoresizingFlexibleWidth; tf.delegate = self; tf.tag = s;
      tf.returnKeyType = UIReturnKeyDone; tf.clearButtonMode = UITextFieldViewModeWhileEditing;
      tf.placeholder = (s == 1) ? WAT(@"Il tuo nome") : (s == 2 ? WAT(@"Disponibile") : @"+39 ...");
      tf.font = [UIFont systemFontOfSize:16];
      if (s == 3) tf.keyboardType = UIKeyboardTypePhonePad;
      [c.contentView addSubview:tf];
    }
  }
  if (s == 0) {
    NSString *nm = WAOwnName(); if (![nm length]) nm = WAT(@"Il tuo nome");
    UIImage *ph = [WASettings profilePhoto];
    if (!ph) ph = [WAStore personPhotoForPhone:[WASettings string:@"wa_myphone" def:@""]];      // photo of the WhatsApp account
    c.imageView.image = ph ? [WAUI scaled:ph max:72] : [WAUI avatarForName:nm size:72];
    c.textLabel.text = WAT(@"Aggiorna foto");
    c.textLabel.textColor = WA_RGB(56, 84, 135);
  } else if (s == 1) {
    ((UITextField *)[c.contentView viewWithTag:1]).text = WAOwnName();
  } else if (s == 2) {
    ((UITextField *)[c.contentView viewWithTag:2]).text = [WASettings string:@"status" def:WAT(@"Disponibile")];
  } else {
    ((UITextField *)[c.contentView viewWithTag:3]).text = [WASettings string:@"profilePhone" def:@""];
  }
  return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (ip.section == 4) {
    NSArray *lst = [self statusList];
    if ((NSUInteger)ip.row < [lst count]) { StatusPlayerViewController *pv = [[StatusPlayerViewController alloc] initWithStatuses:lst startIndex:(NSUInteger)ip.row]; [self presentViewController:pv animated:YES completion:nil]; }
    return;
  }
  if (ip.section != 0) return;
  if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
  UIImagePickerController *p = [[UIImagePickerController alloc] init];
  p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary; p.delegate = self;
  if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
    _pop = [[UIPopoverController alloc] initWithContentViewController:p];
    [_pop presentPopoverFromRect:[t rectForRowAtIndexPath:ip] inView:t permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
  } else [self presentViewController:p animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  UIImage *img = [info objectForKey:UIImagePickerControllerOriginalImage];
  UIImage *big = img ? [WAUI scaled:img max:1600] : nil;
  void (^present)(void) = ^{
    if (!big) return;
    WACropViewController *cv = [[WACropViewController alloc] initWithImage:big done:^(UIImage *out) {
      UIImage *sm = [WAUI scaled:out max:400]; [WASettings setProfilePhoto:sm]; [WAPairing pushMyPhoto:out];
      [self.tableView reloadData];
    }];
    UINavigationController *nv = [[UINavigationController alloc] initWithRootViewController:cv]; nv.navigationBar.barStyle = UIBarStyleBlack;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) nv.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:nv animated:YES completion:nil];
  };
  if (_pop) { [_pop dismissPopoverAnimated:YES]; _pop = nil; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)), dispatch_get_main_queue(), present); }
  else [self dismissViewControllerAnimated:YES completion:present];
  [self.tableView reloadData];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p {
  if (_pop) { [_pop dismissPopoverAnimated:YES]; _pop = nil; } else [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }
- (void)textFieldDidEndEditing:(UITextField *)f {
  NSString *k = (f.tag == 1) ? @"profileName" : (f.tag == 2 ? @"status" : @"profilePhone");
  [WASettings setString:f.text key:k];
  if (f.tag == 2) [WAPairing pushMyAbout:f.text];
}
@end

#pragma mark - Status

@interface StatusViewController () <UITextFieldDelegate>
@end

@implementation StatusViewController
- (id)init {
  self = [super initWithStyle:UITableViewStyleGrouped];
  if (self) self.title = WAT(@"Stato");
  return self;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : [StatusPresets() count]; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? WAT(@"Il tuo stato attuale") : WAT(@"Scegli il tuo stato"); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return s == 0 ? WAT(@"Lo stato viene salvato sul dispositivo; la sincronizzazione richiede un backend.") : nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  NSString *cur = [WASettings string:@"status" def:WAT(@"Disponibile")];
  if (ip.section == 0) {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"st0"];
    if (!c) {
      c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"st0"];
      c.selectionStyle = UITableViewCellSelectionStyleNone;
      UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(12, 11, c.contentView.bounds.size.width - 24, 22)];
      tf.autoresizingMask = UIViewAutoresizingFlexibleWidth; tf.tag = 9; tf.delegate = self;
      tf.returnKeyType = UIReturnKeyDone; tf.clearButtonMode = UITextFieldViewModeWhileEditing;
      [c.contentView addSubview:tf];
    }
    ((UITextField *)[c.contentView viewWithTag:9]).text = cur;
    return c;
  }
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"st1"];
  if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"st1"];
  NSString *p = [StatusPresets() objectAtIndex:ip.row];
  c.textLabel.text = p;
  c.accessoryType = [p isEqualToString:cur] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (ip.section != 1) return;
  [WASettings setString:[StatusPresets() objectAtIndex:ip.row] key:@"status"]; [WAPairing pushMyAbout:[StatusPresets() objectAtIndex:ip.row]];
  [t reloadData];
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }
- (void)textFieldDidEndEditing:(UITextField *)f {
  NSString *s = [f.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([s length]) { [WASettings setString:s key:@"status"]; [WAPairing pushMyAbout:s]; }
  [self.tableView reloadData];
}
@end

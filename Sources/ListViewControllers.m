#import "ListViewControllers.h"
#import "WAUI.h"
#import "WASignal.h"
#import "WAPairing.h"
#import "WASyncScreen.h"
#import "WAIcons.h"
#import "AppDelegate.h"
#import "ChatViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "MediaViewControllers.h"
#import <objc/runtime.h>

#pragma mark - Chat list cell

@interface WAChatCell : UITableViewCell
- (void)configureWithChat:(WAChat *)ch;
+ (UIImage *)pinGlyph;
+ (UIImage *)muteGlyph;
@end

// Profile pictures can be huge: scale them once to the size shown (kept with the image), so scrolling never rescales a big bitmap and RAM stays low.
static const char kWAThumbKey;
static UIImage *WAThumb(UIImage *im, CGFloat pt) {
  if (!im || MAX(im.size.width, im.size.height) <= pt * 2.2) return im;
  UIImage *t = objc_getAssociatedObject(im, &kWAThumbKey); if (t) return t;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(pt, pt), NO, [UIScreen mainScreen].scale);
  [im drawInRect:CGRectMake(0, 0, pt, pt)]; t = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  if (t) objc_setAssociatedObject(im, &kWAThumbKey, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return t ? t : im;
}
@implementation WAChatCell {
  UIImageView *_avatar, *_tick;
  UILabel *_name, *_preview, *_date, *_badge, *_mute;
  UIImageView *_pvIcon, *_chev;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
  self = [super initWithStyle:style reuseIdentifier:rid];
  if (self) {
    _avatar = [[UIImageView alloc] init];
    _avatar.layer.cornerRadius = 28; _avatar.clipsToBounds = YES; _avatar.contentMode = UIViewContentModeScaleAspectFill;
    self.backgroundColor = [UIColor blackColor];
    UIView *sel = [[UIView alloc] init]; sel.backgroundColor = WA_RGB(44, 44, 46); self.selectedBackgroundView = sel;
    _tick = [[UIImageView alloc] init]; _tick.contentMode = UIViewContentModeScaleAspectFit;
    _name = [[UILabel alloc] init]; _name.backgroundColor = [UIColor clearColor];
    _name.font = [UIFont systemFontOfSize:[WAUI fs:15.5f] weight:UIFontWeightSemibold]; _name.textColor = [UIColor whiteColor]; _name.lineBreakMode = NSLineBreakByTruncatingTail;
    _preview = [[UILabel alloc] init]; _preview.backgroundColor = [UIColor clearColor];
    _preview.font = [UIFont systemFontOfSize:[WAUI fs:13.5f]]; _preview.textColor = WASecondaryText();
    _preview.lineBreakMode = NSLineBreakByTruncatingTail;
    _date = [[UILabel alloc] init]; _date.backgroundColor = [UIColor clearColor];
    _date.font = [UIFont systemFontOfSize:[WAUI fs:15]]; _date.textAlignment = NSTextAlignmentRight;
    _chev = [[UIImageView alloc] init]; _chev.contentMode = UIViewContentModeCenter; [self.contentView addSubview:_chev];   // the pin, on the second line
    _badge = [[UILabel alloc] init];
    _badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; _badge.textColor = [UIColor blackColor]; _badge.textAlignment = NSTextAlignmentCenter;
    _badge.layer.backgroundColor = [WABrandGreen() CGColor]; _badge.backgroundColor = [UIColor clearColor]; _badge.layer.cornerRadius = 10; _badge.clipsToBounds = YES; _badge.layer.shouldRasterize = YES; _badge.layer.rasterizationScale = [UIScreen mainScreen].scale;
    _mute = [[UILabel alloc] init]; _mute.backgroundColor = [UIColor clearColor]; _mute.font = [UIFont systemFontOfSize:13];
    _mute.text = @"\U0001F515";
    _pvIcon = [[UIImageView alloc] init]; _pvIcon.contentMode = UIViewContentModeScaleAspectFit; _pvIcon.hidden = YES;
    for (UIView *v in [NSArray arrayWithObjects:_avatar, _name, _tick, _pvIcon, _preview, _date, _badge, _mute, nil]) [self.contentView addSubview:v];
  }
  return self;
}

- (void)configureWithChat:(WAChat *)ch {
  WAMessage *last = [ch lastMessage];
  _avatar.image = ch.groupPhoto ? WAThumb(ch.groupPhoto, 56) : [WAUI avatarForName:ch.name size:56];
  _name.text = [WAContacts decorate:[[ch.name stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"\r" withString:@" "]];
  { NSAttributedString *na = [WAUI emojiAttributed:_name.text font:_name.font color:_name.textColor ? _name.textColor : [UIColor whiteColor]]; if (na) _name.attributedText = na; }   // new emoji in names as pictures
  _preview.text = [[[ch preview] stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
  _name.numberOfLines = 1; _preview.numberOfLines = 2;
  UIImage *pi = nil;
  if (last) switch (last.kind) {
    case WAKindImage: pi = last.videoPath ? [WAIcons videoIcon] : [WAIcons cameraIcon]; break;
    case WAKindText: if (last.mediaTag > 0) pi = last.mediaTag == 1 ? [WAIcons cameraIcon] : (last.mediaTag == 2 ? [WAIcons videoIcon] : (last.mediaTag == 3 ? [WAIcons micIcon] : [WAIcons pinIcon])); break;
    case WAKindAudio: pi = [WAIcons micIcon]; break;
    case WAKindLocation: pi = [WAIcons pinIcon]; break;
    default: break;
  }
  _pvIcon.image = pi; _pvIcon.hidden = (pi == nil);
  BOOL showTick = (last && last.outgoing && last.kind != WAKindSystem);
  _tick.hidden = YES;
  if (showTick) _tick.image = [WAUI ticksForState:last.state];
  // ticks and the media icon go inside the preview text: a second line starts at the left edge, like any two-line preview
  { NSMutableAttributedString *pv = [[NSMutableAttributedString alloc] init];
    UIFont *pf = _preview.font;
    NSArray *ims = [NSArray arrayWithObjects:(showTick ? [WAUI ticksForState:last.state] : [NSNull null]), (pi ? pi : (id)[NSNull null]), nil];
    for (id im in ims) {
      if (![im isKindOfClass:[UIImage class]]) continue;
      NSTextAttachment *ta = [[NSTextAttachment alloc] init]; ta.image = im;
      CGSize is = [(UIImage *)im size];
      ta.bounds = CGRectMake(0, roundf((pf.capHeight - is.height) / 2), is.width, is.height);      // on the middle of the capitals
      [pv appendAttributedString:[NSAttributedString attributedStringWithAttachment:ta]];
      [pv appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:[NSDictionary dictionaryWithObject:pf forKey:NSFontAttributeName]]];
    }
    { NSString *pt = _preview.text ? _preview.text : @"";
      NSAttributedString *ea = [WAUI emojiAttributed:pt font:pf color:WASecondaryText()];          // emoji newer than iOS 12: pictures here too
      [pv appendAttributedString:ea ? ea : [[NSAttributedString alloc] initWithString:pt attributes:[NSDictionary dictionaryWithObjectsAndKeys:pf, NSFontAttributeName, WASecondaryText(), NSForegroundColorAttributeName, nil]]]; }
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init]; ps.lineBreakMode = NSLineBreakByTruncatingTail;
    [pv addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, [pv length])];
    _preview.attributedText = pv;
    _tick.hidden = YES; _pvIcon.hidden = YES; }
  _date.text = last ? [WAUI listDate:[ch lastDate]] : @"";
  _date.textColor = ch.unread > 0 ? WABrandGreen() : WASecondaryText();             // WhatsApp: the time turns green while unread
  _date.font = [UIFont systemFontOfSize:[WAUI fs:12.5f] weight:(ch.unread > 0 ? UIFontWeightMedium : UIFontWeightRegular)];
  _badge.hidden = (ch.unread <= 0);
  _badge.text = ch.unread > 0 ? (ch.unread > 999 ? @"999+" : [NSString stringWithFormat:@"%ld", (long)ch.unread]) : @"";
  _chev.image = ch.pinned > 0 ? [WAChatCell pinGlyph] : nil; _chev.hidden = (ch.pinned <= 0);
  _mute.hidden = !ch.muted; _mute.text = nil; _mute.attributedText = nil;
  if (ch.muted && !_mute.subviews.count) { UIImageView *mi = [[UIImageView alloc] initWithImage:[WAChatCell muteGlyph]]; mi.contentMode = UIViewContentModeCenter; mi.frame = CGRectMake(0, 0, 18, 18); [_mute addSubview:mi]; }
  [self setNeedsLayout];
}

// WhatsApp: (picture) Name ................. time
//                    two lines of preview   (pin)(mute)(count)
+ (UIImage *)pinGlyph {
  static UIImage *im; if (im) return im;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext(); CGContextTranslateCTM(c, 8, 8); CGContextRotateCTM(c, M_PI / 4); CGContextTranslateCTM(c, -8, -8);
  [WASecondaryText() setFill];
  [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(5, 1.5f, 6, 7) cornerRadius:1.5f] fill];
  [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3, 8, 10, 2) cornerRadius:1] fill];
  [[UIBezierPath bezierPathWithRect:CGRectMake(7.3f, 10, 1.4f, 5)] fill];
  im = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return im;
}
+ (UIImage *)muteGlyph {
  static UIImage *im; if (im) return im;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), NO, 0);
  [WASecondaryText() setFill]; [WASecondaryText() setStroke];
  UIBezierPath *bell = [UIBezierPath bezierPath];
  [bell moveToPoint:CGPointMake(3, 11.5f)]; [bell addLineToPoint:CGPointMake(4.3f, 9.6f)]; [bell addLineToPoint:CGPointMake(4.3f, 6.5f)];
  [bell addCurveToPoint:CGPointMake(11.7f, 6.5f) controlPoint1:CGPointMake(4.3f, 1.6f) controlPoint2:CGPointMake(11.7f, 1.6f)];
  [bell addLineToPoint:CGPointMake(11.7f, 9.6f)]; [bell addLineToPoint:CGPointMake(13, 11.5f)]; [bell closePath]; [bell fill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(6.5f, 12, 3, 3)] fill];
  UIBezierPath *sl = [UIBezierPath bezierPath]; [sl moveToPoint:CGPointMake(2, 2)]; [sl addLineToPoint:CGPointMake(14, 14)]; sl.lineWidth = 1.6f; sl.lineCapStyle = kCGLineCapRound;
  CGContextSetBlendMode(UIGraphicsGetCurrentContext(), kCGBlendModeClear); UIBezierPath *gap = [sl copy]; gap.lineWidth = 3.4f; [gap stroke];
  CGContextSetBlendMode(UIGraphicsGetCurrentContext(), kCGBlendModeNormal); [sl stroke];
  im = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return im;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
  CGFloat ah = 56, ay = floorf((h - ah) / 2), tx = 15 + ah + 13;
  _avatar.frame = CGRectMake(15, ay, ah, ah);
  CGFloat dw = MIN(110, ceilf([_date.text sizeWithAttributes:[NSDictionary dictionaryWithObject:_date.font forKey:NSFontAttributeName]].width) + 2);
  _date.frame = CGRectMake(w - 15 - dw, 10, dw, 18);
  _name.frame = CGRectMake(tx, 8, MAX(20, _date.frame.origin.x - 8 - tx), 21);
  // the right column of line two: count, then mute and pin to its left
  CGFloat rx = w - 15, cy = 42;
  if (!_badge.hidden) {
    CGFloat bw = MAX(20, ceilf([_badge.text sizeWithAttributes:[NSDictionary dictionaryWithObject:_badge.font forKey:NSFontAttributeName]].width) + 12);
    _badge.frame = CGRectMake(rx - bw, cy - 10, bw, 20); rx -= bw + 6;
  }
  if (!_mute.hidden) { _mute.frame = CGRectMake(rx - 18, cy - 9, 18, 18); rx -= 22; }
  if (!_chev.hidden) { _chev.frame = CGRectMake(rx - 16, cy - 8, 16, 16); rx -= 20; }
  CGFloat px = tx, ly = 29, lh = ceilf(_preview.font.lineHeight);
  CGFloat pw = MAX(20, MIN(rx, w - 16) - 6 - px);
  CGFloat ph = MIN(ceilf([_preview sizeThatFits:CGSizeMake(pw, 100)].height), lh * 2 + 1);
  _preview.frame = CGRectMake(px, ly, pw, MAX(lh, ph));
  self.separatorInset = UIEdgeInsetsMake(0, tx, 0, 0);
}
@end

#pragma mark - Call cell (fixed frames: nothing can overlap)

@interface WACallCell : UITableViewCell {
  UIImageView *_av; UILabel *_nm, *_sub, *_dt;
}
@property (nonatomic, readonly) UIImageView *av;
@property (nonatomic, readonly) UILabel *nm, *sub, *dt;
@end
@implementation WACallCell
@synthesize av = _av, nm = _nm, sub = _sub, dt = _dt;
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
  self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid];
  if (self) {
    _av = [[UIImageView alloc] init];
    _nm = [[UILabel alloc] init]; _nm.backgroundColor = [UIColor clearColor]; _nm.numberOfLines = 1; _nm.lineBreakMode = NSLineBreakByTruncatingTail;
    _nm.font = [UIFont boldSystemFontOfSize:[WAUI fs:17]];
    _sub = [[UILabel alloc] init]; _sub.backgroundColor = [UIColor clearColor]; _sub.numberOfLines = 1; _sub.lineBreakMode = NSLineBreakByTruncatingTail;
    _sub.font = [UIFont systemFontOfSize:[WAUI fs:14]]; _sub.textColor = WA_RGB(110, 112, 118);
    _dt = [[UILabel alloc] init]; _dt.backgroundColor = [UIColor clearColor]; _dt.numberOfLines = 1; _dt.textAlignment = NSTextAlignmentRight;
    _dt.font = [UIFont systemFontOfSize:[WAUI fs:13]]; _dt.textColor = WA_RGB(42, 111, 209); _dt.lineBreakMode = NSLineBreakByClipping;
    for (UIView *v in [NSArray arrayWithObjects:_av, _nm, _sub, _dt, nil]) [self.contentView addSubview:v];
  }
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
  CGFloat ah = 44, ay = floorf((h - ah) / 2);
  _av.frame = CGRectMake(10, ay, ah, ah);
  CGFloat dw = MIN(100, ceilf([_dt.text sizeWithFont:_dt.font].width) + 2);
  _dt.frame = CGRectMake(w - 10 - dw, ay + 2, dw, 18);
  _nm.frame = CGRectMake(64, ay, MAX(20, w - 64 - 10 - dw - 6), 22);
  _sub.frame = CGRectMake(64, ay + 23, MAX(20, w - 64 - 10), 20);
}
@end

#pragma mark - Chats

// Skeleton placeholder (grey avatar + text bars with a moving shimmer) shown while the chat list is loading.
@interface WASkeletonView : UIView
@end
@implementation WASkeletonView
- (id)initWithFrame:(CGRect)f {
  if ((self = [super initWithFrame:f])) {
    self.backgroundColor = [UIColor whiteColor]; self.userInteractionEnabled = NO; self.clipsToBounds = YES;
    UIColor *g = [UIColor colorWithWhite:0.90 alpha:1]; int i; CGFloat rowH = 72;
    for (i = 0; i < 12; i++) {
      CGFloat y = i * rowH; CGFloat w = f.size.width;
      UIView *av = [[UIView alloc] initWithFrame:CGRectMake(12, y + 10, 52, 52)]; av.backgroundColor = g; av.layer.cornerRadius = 26; [self addSubview:av];
      UIView *b1 = [[UIView alloc] initWithFrame:CGRectMake(76, y + 17, (w - 76) * (0.38 + 0.08 * (i % 3)), 14)]; b1.backgroundColor = g; b1.layer.cornerRadius = 4; [self addSubview:b1];
      UIView *b2 = [[UIView alloc] initWithFrame:CGRectMake(76, y + 40, (w - 76) * (0.55 + 0.1 * ((i + 1) % 3)), 11)]; b2.backgroundColor = g; b2.layer.cornerRadius = 4; [self addSubview:b2];
      UIView *tm = [[UIView alloc] initWithFrame:CGRectMake(w - 52, y + 18, 40, 10)]; tm.backgroundColor = g; tm.layer.cornerRadius = 4; [self addSubview:tm];
    }
    CAGradientLayer *sh = [CAGradientLayer layer]; sh.name = @"shimmer"; sh.frame = CGRectMake(-160, 0, 160, f.size.height);
    sh.colors = [NSArray arrayWithObjects:(id)[UIColor colorWithWhite:1 alpha:0].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.85].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor, nil];
    sh.startPoint = CGPointMake(0, 0.5); sh.endPoint = CGPointMake(1, 0.5);
    [self.layer addSublayer:sh];
  }
  return self;
}
- (void)start {
  CALayer *sh = nil; for (CALayer *l in self.layer.sublayers) if ([l.name isEqualToString:@"shimmer"]) sh = l;
  if (!sh || [sh animationForKey:@"s"]) return;
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position.x"]; a.fromValue = [NSNumber numberWithFloat:-80]; a.toValue = [NSNumber numberWithFloat:self.bounds.size.width + 80];
  a.duration = 1.2; a.repeatCount = HUGE_VALF; [sh addAnimation:a forKey:@"s"];
}
@end

@interface ChatsViewController () <UISearchBarDelegate, UIActionSheetDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end

@implementation ChatsViewController {
  BOOL _archive;
  NSString *_query;
  NSArray *_visible;
  BOOL _shownSync;
  WASkeletonView *_skel; NSTimeInterval _skelUntil; BOOL _skelInit;
  WASyncScreenView *_syncScreen;
  UISearchBar *_search;
  NSInteger _filter;                    // 0 All, 1 Unread, 2 Groups, 3 Favourites
  UIScrollView *_chips; BOOL _searching;
  WAChat *_target;
  UIButton *_plusBtn; BOOL _onScreen;
  UIImage *_shot;                       // photo from the camera button, waiting for its chat
  NSInteger _lastUnread;
}

- (id)init {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) self.title = WAT(@"Chats");
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Chats") style:UIBarButtonItemStyleBordered target:nil action:nil];
  CGFloat w = self.view.bounds.size.width;
  _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, w, 44)];               // shown when the round search button beside the tabs is tapped
  _search.delegate = self; _search.placeholder = WAT(@"Search"); _search.tintColor = WAGreen(); _search.showsCancelButton = YES;
  _search.barStyle = UIBarStyleBlack; _search.searchBarStyle = UISearchBarStyleMinimal; _search.keyboardAppearance = UIKeyboardAppearanceDark;
  { UITextField *sf = [_search valueForKey:@"searchField"]; if ([sf isKindOfClass:[UITextField class]]) { sf.textColor = [UIColor whiteColor]; sf.backgroundColor = WA_RGB(28, 28, 30); sf.layer.cornerRadius = 10; sf.clipsToBounds = YES; } }
  [self buildHeader];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(focusSearch) name:@"WAFocusChatSearch" object:nil];
  [WAUI darkOverscrollFor:self.tableView];
  self.tableView.rowHeight = 70;
  self.tableView.allowsSelectionDuringEditing = YES;
  _query = @"";
  self.title = WAT(@"Chats");                                                  // big title over the list, like Messages
  if (@available(iOS 11.0, *)) { self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever; self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways; }   // the title lives in the list itself
  self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;   // drag the list down: the search keyboard follows and closes
  { UIRefreshControl *rc = [[UIRefreshControl alloc] init]; rc.tintColor = [UIColor whiteColor];   // pull down: reconnect and fetch what was missed, with a spinner
    [rc addTarget:self action:@selector(pullRefresh:) forControlEvents:UIControlEventValueChanged]; self.refreshControl = rc; }

  UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPress:)];
  lp.minimumPressDuration = 0.6;
  [self.tableView addGestureRecognizer:lp];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scheduleReload) name:WAStoreChanged object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated]; _search.tintColor = WAGreen(); [self reload];
  [self.navigationController setNavigationBarHidden:YES animated:animated];
  _onScreen = YES; WATopShade(self, YES);
}
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated]; WATopShade(self, NO); _onScreen = NO;
  if (self.navigationController.topViewController != self && ![self.navigationController.topViewController isKindOfClass:NSClassFromString(@"ChatViewController")]) [self.navigationController setNavigationBarHidden:NO animated:animated];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (self.navigationController) [[NSNotificationCenter defaultCenter] postNotificationName:@"WAChatsUnread" object:nil userInfo:[NSDictionary dictionaryWithObjectsAndKeys:self.navigationController, @"nav", [NSNumber numberWithInteger:_lastUnread], @"count", nil]];   // the tab bar may have been built after the last count
}
- (BOOL)waHidesNavBar { return YES; }
- (void)pullRefresh:(UIRefreshControl *)rc { if ([WAPairing live]) [[WAPairing live] resyncNow]; [self pullPoll:[NSNumber numberWithInt:0]]; }
- (void)pullPoll:(NSNumber *)n {
  WAPairing *p = [WAPairing live];
  if (!p || [p resyncDone] || [n intValue] >= 24) { [self reload]; [self.refreshControl endRefreshing]; return; }
  [self performSelector:@selector(pullPoll:) withObject:[NSNumber numberWithInt:[n intValue] + 1] afterDelay:0.5];
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; if (self.view.window && self.navigationController.topViewController == self) WATopShade(self, YES); }

// WhatsApp's header: ⋯ on the left, camera and the green + on the right, the big title, then the filter chips.
- (void)buildHeader {
  CGFloat w = self.view.bounds.size.width, top = _searching ? 50 : 0;
  UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, top + 54)];
  head.backgroundColor = [UIColor clearColor];
  if (_searching) { _search.frame = CGRectMake(4, 2, w - 8, 44); _search.autoresizingMask = UIViewAutoresizingFlexibleWidth; [head addSubview:_search]; }
  if (!_chips) { _chips = [[UIScrollView alloc] init]; _chips.showsHorizontalScrollIndicator = NO; _chips.alwaysBounceHorizontal = YES; _chips.backgroundColor = [UIColor clearColor]; }
  _chips.frame = CGRectMake(0, top + 4, w, 40); _chips.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [head addSubview:_chips];
  [self buildChips];
  UIView *hd = WATitleHeader(_archive ? WAT(@"Archived") : WAT(@"Chats"), head, w);
  WAHeaderCircle(hd, _archive ? @"back" : @"more", -1, NO, self, _archive ? @selector(toggleArchive) : @selector(moreMenu:));
  if (!_archive) { _plusBtn = WAHeaderCircle(hd, @"plus", 0, YES, self, @selector(compose)); WAHeaderCircle(hd, @"camera", 1, NO, self, @selector(camera)); }
  self.tableView.tableHeaderView = hd;
}
- (void)buildChips {
  if (!_chips) return;
  CGPoint off = _chips.contentOffset;
  for (UIView *v in [_chips.subviews copy]) if ([v isKindOfClass:[UIButton class]]) [v removeFromSuperview];
  NSInteger unread = 0; for (WAChat *c in [WAStore shared].chats) if (!c.archived && c.unread > 0) unread++;
  NSArray *t = [NSArray arrayWithObjects:WAT(@"All"), unread > 0 ? [NSString stringWithFormat:@"%@ %ld", WAT(@"Unread"), (long)unread] : WAT(@"Unread"), WAT(@"Groups"), WAT(@"Favourites"), @"+", nil];
  CGFloat x = 16; NSUInteger i;
  UIFont *f = [UIFont systemFontOfSize:13.5f weight:UIFontWeightMedium];
  for (i = 0; i < [t count]; i++) {
    NSString *tt = [t objectAtIndex:i]; BOOL plus = [tt isEqualToString:@"+"], on = !plus && (NSInteger)i == _filter;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = 600 + i;
    CGFloat bw = plus ? 32 : ceilf([tt sizeWithAttributes:[NSDictionary dictionaryWithObject:f forKey:NSFontAttributeName]].width) + 24;
    b.frame = CGRectMake(x, 4, bw, 32); b.layer.cornerRadius = 16;
    if (plus) [b setImage:WAGlyph(@"plus", 16, WA_RGB(220, 220, 224)) forState:UIControlStateNormal];
    else { [b setTitle:tt forState:UIControlStateNormal]; b.titleLabel.font = on ? [UIFont systemFontOfSize:13.5f weight:UIFontWeightSemibold] : f; }
    [b setTitleColor:on ? WA_RGB(214, 250, 212) : WA_RGB(210, 210, 214) forState:UIControlStateNormal];
    b.layer.backgroundColor = [on ? WA_RGB(16, 58, 36) : WA_RGB(28, 28, 30) CGColor];      // filled grey chips, the chosen one dark green
    b.layer.borderWidth = on ? 0 : 0.75f; b.layer.borderColor = [WA_RGB(52, 52, 55) CGColor];
    [b addTarget:self action:@selector(chipTap:) forControlEvents:UIControlEventTouchUpInside];
    [_chips addSubview:b]; x += bw + 7;
  }
  _chips.contentSize = CGSizeMake(x + 8, 40);
  _chips.contentOffset = CGPointMake(MAX(0, MIN(off.x, _chips.contentSize.width - _chips.bounds.size.width)), 0);
}
- (void)chipTap:(UIButton *)b {
  NSInteger i = b.tag - 600;
  if (i == 4) { [self addFavourite]; return; }
  if (i == _filter) return;
  _filter = i;
  if (@available(iOS 10.0, *)) { UISelectionFeedbackGenerator *fb = [[UISelectionFeedbackGenerator alloc] init]; [fb selectionChanged]; }
  [self reload];
}
// "+" after the filters: pick a chat to add to Favourites.
- (void)addFavourite {
  ContactsViewController *c = [[ContactsViewController alloc] init];
  __weak ChatsViewController *ws = self;
  c.pickHandler = ^(NSDictionary *d) {
    NSString *name = [d objectForKey:@"name"]; if (![name length]) return;
    WAChat *ch = [[WAStore shared] chatNamed:name create:YES];
    ch.favorite = YES; [[WAStore shared] scheduleSave];
    ChatsViewController *ss = ws; if (ss) { ss->_filter = 3; [ss reload]; }
  };
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:c] animated:YES completion:nil];
}
- (void)focusSearch {
  if (_archive) { _archive = NO; }
  _searching = YES; [self buildHeader]; [self reload];
  [self.tableView setContentOffset:CGPointMake(0, -self.tableView.contentInset.top) animated:NO];
  if (@available(iOS 11.0, *)) [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
  [_search becomeFirstResponder];
}
- (void)moreMenu:(UIButton *)sender {
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect a = [host convertRect:sender.frame fromView:sender.superview];
  __weak ChatsViewController *ws = self;
  NSArray *t = [NSArray arrayWithObjects:WAT(@"Archived"), WAT(@"Read all"), WAT(@"New Group"), WAT(@"Nuovo broadcast"), nil];
  WAShowGlassMenu(host, a, t, ^(NSInteger i) {
    ChatsViewController *ss = ws; if (!ss) return;
    if (i == 0) [ss toggleArchive];
    else if (i == 1) [ss readAll];
    else if (i == 2) [ss newGroup];
    else { WABroadcastViewController *bv = [[WABroadcastViewController alloc] init]; [ss presentViewController:[[UINavigationController alloc] initWithRootViewController:bv] animated:YES completion:nil]; }
  });
}
- (void)readAll {
  for (WAChat *c in [WAStore shared].chats) c.unread = 0;
  [UIApplication sharedApplication].applicationIconBadgeNumber = 0;
  [[WAStore shared] scheduleSave]; [self reload];
}
- (void)manageUnread:(UIButton *)sender {
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect a = [host convertRect:sender.frame fromView:sender.superview];
  __weak ChatsViewController *ws = self;
  WAShowGlassMenu(host, a, [NSArray arrayWithObject:WAT(@"Mark all as read")], ^(NSInteger i) { [ws readAll]; });
}
// Camera: take a photo, pick the chat, it is sent there.
- (void)camera {
  UIImagePickerControllerSourceType st = [UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera] ? UIImagePickerControllerSourceTypeCamera : UIImagePickerControllerSourceTypePhotoLibrary;
  UIImagePickerController *p = [[UIImagePickerController alloc] init]; p.sourceType = st; p.delegate = self;
  [self presentViewController:p animated:YES completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  _shot = [info objectForKey:UIImagePickerControllerOriginalImage]; p.delegate = nil;
  __weak ChatsViewController *ws = self;
  [self dismissViewControllerAnimated:YES completion:^{
    ChatsViewController *ss = ws; if (!ss || !ss->_shot) return;
    ContactsViewController *c = [[ContactsViewController alloc] init];
    c.pickHandler = ^(NSDictionary *d) {
      ChatsViewController *s2 = ws; if (!s2) return;
      UIImage *img = s2->_shot; s2->_shot = nil;
      NSString *name = [d objectForKey:@"name"]; if (![name length] || !img) return;
      WAChat *ch = [[WAStore shared] chatNamed:name create:YES]; ch.archived = NO;
      AppDelegate *ad = (AppDelegate *)[UIApplication sharedApplication].delegate;
      [ad openChat:ch];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UINavigationController *n = (UINavigationController *)ad.tabs.selectedViewController;
        UIViewController *top = [n isKindOfClass:[UINavigationController class]] ? n.topViewController : nil;
        if ([top isKindOfClass:[ChatViewController class]]) [(ChatViewController *)top sendImageNow:img];
      });
    };
    [ss presentViewController:[[UINavigationController alloc] initWithRootViewController:c] animated:YES completion:nil];
  }];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p { _shot = nil; [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)scheduleReload {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
  [self performSelector:@selector(reload) withObject:nil afterDelay:0.35];
}

- (void)reload {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
  // the title always stays "Chats": syncing still happens, it is just not announced in the header any more
  { BOOL show = [WAStore shared].hideWhileSync && !_archive;
    UIView *host = self.tabBarController ? self.tabBarController.view : self.view;
    if (show && !_syncScreen) { _syncScreen = [[WASyncScreenView alloc] initWithFrame:host.bounds]; _syncScreen.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; _syncScreen.showsTitleBar = YES; [host addSubview:_syncScreen]; }
    if (_syncScreen) {
      _syncScreen.hidden = !show; self.tableView.scrollEnabled = !show;
      if (show) { _syncScreen.frame = host.bounds; [_syncScreen setDetail:[[WAStore shared].syncText length] ? [WAStore shared].syncText : WAT(@"Mi collego a WhatsApp\u2026")]; [host bringSubviewToFront:_syncScreen]; }
    }
  }
  {
    BOOL empty = ![[WAStore shared].chats count] && !_archive && ![_query length];
    BOOL want = !_archive && ![WAStore shared].hideWhileSync && empty && [WAStore shared].syncing && UI_USER_INTERFACE_IDIOM() != UIUserInterfaceIdiomPad;   // grey placeholders only while the list is really empty and syncing (never on every launch, never on iPad)
    if (want && !_skel) {
      CGFloat top = self.tableView.tableHeaderView ? self.tableView.tableHeaderView.frame.size.height : 0;
      _skel = [[WASkeletonView alloc] initWithFrame:CGRectMake(0, top, self.tableView.bounds.size.width, MAX(self.tableView.bounds.size.height, 700))];
      _skel.autoresizingMask = UIViewAutoresizingFlexibleWidth; _skel.alpha = 0;
      [self.tableView addSubview:_skel]; [_skel start]; self.tableView.scrollEnabled = NO;
      [UIView animateWithDuration:0.15 animations:^{ _skel.alpha = 1; }];
    } else if (!want && _skel) {
      WASkeletonView *sk = _skel; _skel = nil; self.tableView.scrollEnabled = YES;
      [UIView animateWithDuration:0.25 animations:^{ sk.alpha = 0; } completion:^(BOOL fin) { [sk removeFromSuperview]; }];
    }
  }
  NSInteger f = _filter;
  [self buildChips];
  { NSInteger un = 0; for (WAChat *c in [WAStore shared].chats) if (!c.archived && c.unread > 0) un++;       // the green count on the Chats tab
    _lastUnread = un;
    if (self.navigationController) [[NSNotificationCenter defaultCenter] postNotificationName:@"WAChatsUnread" object:nil userInfo:[NSDictionary dictionaryWithObjectsAndKeys:self.navigationController, @"nav", [NSNumber numberWithInteger:un], @"count", nil]]; }
  NSMutableArray *a = [NSMutableArray array];
  NSInteger archivedCount = 0;
  for (WAChat *c in [WAStore shared].chats) {
    if ([WAStore shared].hideWhileSync) break;
    if (c.archived) archivedCount++;
    if (c.archived != _archive) continue;
    if (f == 1 && c.unread <= 0) continue;
    if (f == 2 && !c.isGroup) continue;
    if (f == 3 && !c.favorite) continue;
    if ([_query length] && [c.name rangeOfString:_query options:NSCaseInsensitiveSearch].location == NSNotFound) {
      BOOL hit = NO;                                                    // not the name: look inside the messages (2+ letters)
      if ([_query length] >= 2) for (WAMessage *msg in c.messages) { if ([msg.text length] && [msg.text rangeOfString:_query options:NSCaseInsensitiveSearch].location != NSNotFound) { hit = YES; break; } }
      if (!hit) continue;
    }
    [a addObject:c];
  }
  _visible = [a sortedArrayUsingComparator:^NSComparisonResult(id x, id y) {      // pinned first (most recently pinned on top), then by last message
    WAChat *cx = x, *cy = y;
    if ((cx.pinned > 0) != (cy.pinned > 0)) return cx.pinned > 0 ? NSOrderedAscending : NSOrderedDescending;
    if (cx.pinned > 0 && cy.pinned > 0 && cx.pinned != cy.pinned) return cx.pinned > cy.pinned ? NSOrderedAscending : NSOrderedDescending;
    return [[cy lastDate] compare:[cx lastDate]]; }];
  [self updateFooter:archivedCount];
  [self.tableView reloadData];
}

- (void)updateFooter:(NSInteger)archivedCount {
  if (!_archive && _filter == 1) {                                                // like WhatsApp: "Manage Unread" under the unread chats
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 52)]; box.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = box.bounds; b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    b.titleLabel.font = [UIFont systemFontOfSize:[WAUI fs:13.5f] weight:UIFontWeightMedium]; [b setTitleColor:WABrandGreen() forState:UIControlStateNormal];
    [b setTitle:WAT(@"Manage Unread") forState:UIControlStateNormal]; [b addTarget:self action:@selector(manageUnread:) forControlEvents:UIControlEventTouchUpInside];
    [box addSubview:b]; self.tableView.tableFooterView = box; return;
  }
  if (_filter != 0 && !_archive) { self.tableView.tableFooterView = [[UIView alloc] init]; return; }
  if (!_archive && archivedCount == 0) { self.tableView.tableFooterView = [[UIView alloc] init]; return; }
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
  b.frame = CGRectMake(0, 0, self.view.bounds.size.width, 48);
  b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  b.titleLabel.font = [UIFont systemFontOfSize:[WAUI fs:15]];
  [b setTitleColor:WAGreen() forState:UIControlStateNormal];
  [b setTitle:_archive ? WAT(@"Back to Chats") : [NSString stringWithFormat:WAT(@"Archived Chats (%ld)"), (long)archivedCount] forState:UIControlStateNormal];
  [b addTarget:self action:@selector(toggleArchive) forControlEvents:UIControlEventTouchUpInside];
  self.tableView.tableFooterView = b;
}

- (void)filterChanged { [self reload]; }
- (void)dummyNoop {}

- (void)toggleEdit {
  BOOL e = !self.tableView.editing;
  [self.tableView setEditing:e animated:YES];
  self.navigationItem.leftBarButtonItem.title = e ? WAT(@"Done") : WAT(@"Edit");
}

- (void)toggleArchive {
  _archive = !_archive; _searching = NO;
  [self buildHeader];
  [self reload];
}

- (void)compose {                                                                // frosted menu under the green + button
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect a = _plusBtn.superview ? [host convertRect:_plusBtn.frame fromView:_plusBtn.superview] : CGRectMake(host.bounds.size.width - 60, 60, 44, 44);
  __weak ChatsViewController *ws = self;
  WAShowGlassMenu(host, a, [NSArray arrayWithObjects:WAT(@"New Chat"), WAT(@"New Group"), WAT(@"Nuovo broadcast"), nil], ^(NSInteger i) {
    ChatsViewController *ss = ws; if (!ss) return;
    if (i == 0) [ss newChat]; else if (i == 1) [ss newGroup];
    else { WABroadcastViewController *bv = [[WABroadcastViewController alloc] init]; [ss presentViewController:[[UINavigationController alloc] initWithRootViewController:bv] animated:YES completion:nil]; }
  });
}

- (void)newChat {
  ContactsViewController *c = [[ContactsViewController alloc] init];
  c.pickHandler = ^(NSDictionary *d) {
    NSString *name = [d objectForKey:@"name"];
    if (![name length]) return;
    WAChat *ch = [[WAStore shared] chatNamed:name create:YES];
    ch.archived = NO;
    [(AppDelegate *)[UIApplication sharedApplication].delegate openChat:ch];
  };
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:c] animated:YES completion:nil];
}

- (void)newGroup {
  GroupCreateViewController *g = [[GroupCreateViewController alloc] init];
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:g] animated:YES completion:nil];
}

- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)t { _query = t ? t : @""; [self reload]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb { [sb resignFirstResponder]; }
- (void)searchBarCancelButtonClicked:(UISearchBar *)sb { sb.text = @""; _query = @""; [sb resignFirstResponder]; _searching = NO; [self buildHeader]; [self reload]; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_visible count]; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return 70; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  WAChatCell *c = (WAChatCell *)[t dequeueReusableCellWithIdentifier:@"chat"];
  if (!c) c = [[WAChatCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"chat"];
  if ((NSUInteger)ip.row < [_visible count]) [c configureWithChat:[_visible objectAtIndex:ip.row]];
  return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if ((NSUInteger)ip.row >= [_visible count]) return;
  [_search resignFirstResponder];
  [(AppDelegate *)[UIApplication sharedApplication].delegate openChat:[_visible objectAtIndex:ip.row]];
}

// swipe / Edit mode: delete
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return NO; }     // no Edit button, no swipe to delete
- (NSString *)tableView:(UITableView *)t titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip { return WAT(@"Delete"); }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
  if (st != UITableViewCellEditingStyleDelete || (NSUInteger)ip.row >= [_visible count]) return;
  [[WAStore shared] removeChat:[_visible objectAtIndex:ip.row]];   // posts WAStoreChanged -> reload
}

#pragma mark long press: delete / archive / mute

- (void)longPress:(UILongPressGestureRecognizer *)g {
  if (g.state != UIGestureRecognizerStateBegan || self.tableView.editing) return;
  NSIndexPath *ip = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
  if (!ip || (NSUInteger)ip.row >= [_visible count]) return;
  WAChat *c = [_visible objectAtIndex:ip.row];
  // frosted menu next to the chat: pin, mute, archive, mark read, delete
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect r = [host convertRect:[self.tableView rectForRowAtIndexPath:ip] fromView:self.tableView];
  CGRect anchor = CGRectMake(CGRectGetMaxX(r) - 20, CGRectGetMidY(r) - 10, 10, 20);
  NSMutableArray *t = [NSMutableArray arrayWithObjects:(c.pinned > 0 ? WAT(@"Unpin") : WAT(@"Pin")), (c.favorite ? WAT(@"Remove from Favourites") : WAT(@"Add to Favourites")), (c.muted ? WAT(@"Unmute") : WAT(@"Mute")), (c.archived ? WAT(@"Unarchive") : WAT(@"Archive")), nil];
  if (c.unread > 0) [t addObject:WAT(@"Mark as read")];
  [t addObject:WAT(@"Delete Chat")];
  if (@available(iOS 10.0, *)) { UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium]; [fb impactOccurred]; }
  __weak ChatsViewController *ws = self;
  WAShowGlassMenu(host, anchor, t, ^(NSInteger i) {
    NSString *what = [t objectAtIndex:i];
    if ([what isEqualToString:WAT(@"Pin")]) c.pinned = [[NSDate date] timeIntervalSince1970];
    else if ([what isEqualToString:WAT(@"Unpin")]) c.pinned = 0;
    else if ([what isEqualToString:WAT(@"Add to Favourites")] || [what isEqualToString:WAT(@"Remove from Favourites")]) c.favorite = !c.favorite;
    else if ([what isEqualToString:WAT(@"Mute")] || [what isEqualToString:WAT(@"Unmute")]) c.muted = !c.muted;
    else if ([what isEqualToString:WAT(@"Archive")] || [what isEqualToString:WAT(@"Unarchive")]) c.archived = !c.archived;
    else if ([what isEqualToString:WAT(@"Mark as read")]) { c.unread = 0; [UIApplication sharedApplication].applicationIconBadgeNumber = [[WAStore shared] totalUnread]; }
    else if ([what isEqualToString:WAT(@"Delete Chat")]) {
      UIAlertController *a = [UIAlertController alertControllerWithTitle:c.name message:WAT(@"Delete this chat on this iPhone?") preferredStyle:UIAlertControllerStyleAlert];
      [a addAction:[UIAlertAction actionWithTitle:WAT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
      [a addAction:[UIAlertAction actionWithTitle:WAT(@"Delete Chat") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [[WAStore shared] removeChat:c]; }]];
      [ws presentViewController:a animated:YES completion:nil]; return;
    }
    [[WAStore shared] scheduleSave];
    [ws reload];
  });
}

- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)i {
  if (s.tag == 77) {                       // compose
    if (i == 0) [self newChat]; else if (i == 1) [self newGroup]; else if (i == 2) { WABroadcastViewController *bv = [[WABroadcastViewController alloc] init]; UINavigationController *bn = [[UINavigationController alloc] initWithRootViewController:bv]; [self presentViewController:bn animated:YES completion:nil]; }
    return;
  }
  WAChat *c = _target; _target = nil;
  if (!c || i == s.cancelButtonIndex) return;
  if (i == s.destructiveButtonIndex) { [[WAStore shared] removeChat:c]; return; }
  if (i == s.firstOtherButtonIndex) c.archived = !c.archived;
  else if (i == s.firstOtherButtonIndex + 1) c.muted = !c.muted;
  [self reload];
}
- (void)actionSheetCancel:(UIActionSheet *)s { _target = nil; }
@end

#pragma mark - Calls

@implementation CallsViewController {
  NSArray *_items;
  UIButton *_clearBtn;
}

- (id)init {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) self.title = WAT(@"Calls");
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.titleView = nil;
  UIView *hd = WATitleHeader(WAT(@"Calls"), nil, self.view.bounds.size.width);      // same big title as Chats and Status, it scrolls away
  _clearBtn = WAHeaderCircle(hd, @"more", -1, NO, self, @selector(callsMenu:));      // ⋯ like WhatsApp: clear the call log from there
  self.tableView.tableHeaderView = hd;
  if (@available(iOS 11.0, *)) { self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever; self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways; }
  self.tableView.rowHeight = 60;
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self.navigationController setNavigationBarHidden:YES animated:animated]; WATopShade(self, YES);
  [self refresh];
}
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; WATopShade(self, NO); if (self.navigationController.topViewController != self) [self.navigationController setNavigationBarHidden:NO animated:animated]; }
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; if (self.view.window && self.navigationController.topViewController == self) WATopShade(self, YES); }

- (void)refresh {
  _items = [WACallLog entries];
  if ([_items count]) {
    self.tableView.tableFooterView = nil;
  } else {
    CGFloat tw = self.tableView.bounds.size.width; if (tw < 200 || tw > 400) tw = [UIScreen mainScreen].bounds.size.width;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tw, 130)];
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(24, 10, tw - 48, 110)];
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    l.text = WAT(@"No recent calls.\nStart one from the phone or video buttons at the top of a chat.");
    l.lineBreakMode = NSLineBreakByWordWrapping;
    l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter; l.font = [UIFont systemFontOfSize:[WAUI fs:15]];
    l.textColor = [UIColor grayColor]; l.backgroundColor = [UIColor clearColor];
    [box addSubview:l]; box.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.tableView.tableFooterView = box;
  }
  [self.tableView reloadData];
}

- (void)callsMenu:(UIButton *)sender {
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect a = [host convertRect:sender.frame fromView:sender.superview];
  __weak CallsViewController *ws = self;
  if (![_items count]) { WAShowGlassMenu(host, a, [NSArray arrayWithObject:WAT(@"No recent calls")], ^(NSInteger i) {}); return; }
  WAShowGlassMenu(host, a, [NSArray arrayWithObject:WAT(@"Clear call log")], ^(NSInteger i) { [ws clearAll]; });
}
- (void)clearAll { [WACallLog clear]; [self refresh]; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_items count]; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  WACallCell *c = (WACallCell *)[t dequeueReusableCellWithIdentifier:@"call"];
  if (!c) c = [[WACallCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"call"];
  if ((NSUInteger)ip.row >= [_items count]) return c;
  NSDictionary *e = [_items objectAtIndex:ip.row];
  NSString *name = [e objectForKey:@"name"];
  BOOL video = [[e objectForKey:@"video"] boolValue];
  int dur = (int)[[e objectForKey:@"duration"] doubleValue];
  c.av.image = [WAUI avatarForName:name size:44];
  c.nm.text = name;
  BOOL inc = [[e objectForKey:@"incoming"] boolValue], missed = [[e objectForKey:@"missed"] boolValue];
  NSString *kind = video ? WAT(@"Video call") : WAT(@"Audio call");
  if (missed) { c.sub.text = [NSString stringWithFormat:WAT(@"Missed %@"), [kind lowercaseString]]; c.nm.textColor = WA_RGB(200, 40, 30); }
  else { c.sub.text = [NSString stringWithFormat:@"%@ \u2022 %d:%02d", [NSString stringWithFormat:inc ? WAT(@"Incoming %@") : WAT(@"Outgoing %@"), [kind lowercaseString]], dur / 60, dur % 60]; c.nm.textColor = [UIColor blackColor]; }
  c.dt.text = [WAUI listDate:[e objectForKey:@"date"]];
  [c setNeedsLayout];
  return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if ((NSUInteger)ip.row >= [_items count]) return;
  [WAUI alert:WAT(@"Le chiamate vocali e video non sono ancora supportate: richiama dal telefono.")];
}
@end

#pragma mark - Contacts

@interface ContactsViewController () <UISearchBarDelegate>
@end

@implementation ContactsViewController {
  NSArray *_all, *_shown;
  BOOL _loaded;
}

@synthesize pickHandler;

- (id)init {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) self.title = WAT(@"Contatti");
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  UISearchBar *sb = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
  sb.delegate = self; sb.placeholder = WAT(@"Cerca"); sb.tintColor = [WAUI navTint];
  self.tableView.tableHeaderView = sb;
  if (self.pickHandler) {
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
  }
  if (!self.pickHandler) self.navigationItem.titleView = [WAUI titleViewWithText:WAT(@"Contatti")];
  _all = [WAContacts cached]; _shown = _all;
  [WAContacts load:^(NSArray *c) { _loaded = YES; _all = c; _shown = c; [self.tableView reloadData]; }];
}

- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)t {
  if (![t length]) { _shown = _all; }
  else {
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *d in _all) if ([[d objectForKey:@"name"] rangeOfString:t options:NSCaseInsensitiveSearch].location != NSNotFound) [a addObject:d];
    _shown = a;
  }
  [self.tableView reloadData];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb { [sb resignFirstResponder]; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_shown count] ? [_shown count] : 1; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"k"];
  if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"k"];
  if (![_shown count]) {
    c.imageView.image = nil; c.textLabel.text = _loaded ? WAT(@"Nessun contatto") : WAT(@"Caricamento...");
    c.detailTextLabel.text = _loaded ? WAT(@"Consenti l\u2019accesso ai Contatti in Impostazioni.") : @"";
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
  }
  NSDictionary *d = [_shown objectAtIndex:ip.row];
  c.selectionStyle = UITableViewCellSelectionStyleBlue;
  c.imageView.image = [WAUI avatarForName:[d objectForKey:@"name"] size:40];
  c.textLabel.text = [WAContacts decorate:[d objectForKey:@"name"]];
  c.detailTextLabel.text = [d objectForKey:@"phone"];
  return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (![_shown count]) return;
  NSDictionary *d = [_shown objectAtIndex:ip.row];
  if (self.pickHandler) {
    void (^h)(NSDictionary *) = self.pickHandler;
    [self dismissViewControllerAnimated:YES completion:^{ h(d); }];
    return;
  }
  WAChat *c = [[WAStore shared] chatNamed:[d objectForKey:@"name"] create:YES];
  c.archived = NO;
  [(AppDelegate *)[UIApplication sharedApplication].delegate openChat:c];
}
@end

#pragma mark - New group


@implementation WABroadcastViewController
- (id)init {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) {
    self.title = WAT(@"Nuovo broadcast"); _sel = [NSMutableSet set];
    _people = [[WAContacts cached] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) { return [[a objectForKey:@"name"] caseInsensitiveCompare:[b objectForKey:@"name"]]; }];
  }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Annulla") style:UIBarButtonItemStyleBordered target:self action:@selector(cancel)];
  [self upd];
}
- (void)upd {
  UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:[_sel count] ? [NSString stringWithFormat:WAT(@"Avanti (%lu)"), (unsigned long)[_sel count]] : WAT(@"Avanti") style:UIBarButtonItemStyleDone target:self action:@selector(next)];
  b.enabled = [_sel count] > 0; self.navigationItem.rightBarButtonItem = b;
}
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)next {
  UIAlertView *a = [[UIAlertView alloc] initWithTitle:WAT(@"Messaggio broadcast") message:[NSString stringWithFormat:WAT(@"Sar\u00e0 inviato a %lu contatti."), (unsigned long)[_sel count]] delegate:self cancelButtonTitle:WAT(@"Annulla") otherButtonTitles:WAT(@"Invia"), nil];
  a.alertViewStyle = UIAlertViewStylePlainTextInput; [a show];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)i {
  if (i == a.cancelButtonIndex) return;
  NSString *t = [[a textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![t length]) return;
  for (NSString *nm in _sel) {
    WAChat *ch = [[WAStore shared] chatNamed:nm create:YES]; if (!ch) continue;
    ch.archived = NO; [[WAConnection shared] sendMessage:[WAMessage text:t outgoing:YES] inChat:ch];
  }
  [self dismissViewControllerAnimated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_people count]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"b"]; if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"b"];
  NSDictionary *d = [_people objectAtIndex:ip.row];
  c.textLabel.text = [d objectForKey:@"name"]; c.detailTextLabel.text = [d objectForKey:@"phone"];
  c.accessoryType = [_sel containsObject:[d objectForKey:@"name"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  NSString *nm = [[_people objectAtIndex:ip.row] objectForKey:@"name"];
  if ([_sel containsObject:nm]) [_sel removeObject:nm]; else [_sel addObject:nm];
  [t reloadRowsAtIndexPaths:[NSArray arrayWithObject:ip] withRowAnimation:UITableViewRowAnimationNone]; [self upd];
}
@end

@interface GroupCreateViewController () <UITextFieldDelegate, UITextViewDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIActionSheetDelegate>
@end

// Wizard, always in this order: 1 name -> 2 photo -> 3 description -> 4 participants. Every step is mandatory.
@implementation GroupCreateViewController {
  NSArray *_contacts;
  NSMutableSet *_picked;
  UITextField *_name;
  UITextView *_desc;
  UIImageView *_photoView;
  UIImage *_photo;
  NSInteger _step;
  NSString *_nameText, *_descText;
}

- (id)init {
  self = [super initWithStyle:UITableViewStylePlain];
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = WAT(@"Nuovo gruppo");
  _picked = [NSMutableSet set];
  self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
  _contacts = [WAContacts cached];
  [WAContacts load:^(NSArray *c) { _contacts = c; [self.tableView reloadData]; }];
  [self showStep];
}

- (UILabel *)heading:(NSString *)t width:(CGFloat)w {
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(14, 12, w - 28, 40)];
  l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  l.numberOfLines = 0; l.font = [UIFont boldSystemFontOfSize:15]; l.textColor = WA_RGB(64, 70, 84);
  l.backgroundColor = [UIColor clearColor]; l.text = t;
  CGSize sz = [t sizeWithFont:l.font constrainedToSize:CGSizeMake(w - 28, 200) lineBreakMode:NSLineBreakByWordWrapping];
  CGRect f = l.frame; f.size.height = ceil(sz.height) + 2; l.frame = f;
  return l;
}

- (BOOL)stepValid {
  switch (_step) {
    case 0: return [[_name.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;
    case 1: return _photo != nil;
    case 2: return [[_desc.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;
    default: return [_picked count] > 0;
  }
}

- (void)refreshButtons {
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:_step == 0 ? WAT(@"Annulla") : WAT(@"Indietro")
    style:UIBarButtonItemStyleBordered target:self action:@selector(back)];
  UIBarButtonItem *n = [[UIBarButtonItem alloc] initWithTitle:_step == 3 ? WAT(@"Crea") : WAT(@"Avanti") style:UIBarButtonItemStyleDone target:self action:@selector(next)];
  n.enabled = [self stepValid];
  self.navigationItem.rightBarButtonItem = n;
}

- (void)showStep {
  CGFloat w = self.tableView.bounds.size.width;
  UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 60)];
  h.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  NSArray *titles = [NSArray arrayWithObjects:WAT(@"Passo 1 di 4 \u2022 Come si chiama il gruppo?"), WAT(@"Passo 2 di 4 \u2022 Scegli la foto del gruppo (obbligatoria)"),
    WAT(@"Passo 3 di 4 \u2022 Scrivi la descrizione del gruppo"), WAT(@"Passo 4 di 4 \u2022 Scegli i partecipanti"), nil];
  UILabel *hl = [self heading:[titles objectAtIndex:_step] width:w];
  [h addSubview:hl];
  CGFloat y = hl.frame.origin.y + hl.frame.size.height + 10;
  [_name resignFirstResponder]; [_desc resignFirstResponder];
  if (_step == 0) {
    _name = [[UITextField alloc] initWithFrame:CGRectMake(14, y, w - 28, 36)];
    _name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _name.borderStyle = UITextBorderStyleRoundedRect; _name.delegate = self;
    _name.placeholder = WAT(@"Nome del gruppo"); _name.text = _nameText;
    _name.returnKeyType = UIReturnKeyNext; _name.clearButtonMode = UITextFieldViewModeWhileEditing;
    [_name addTarget:self action:@selector(changed) forControlEvents:UIControlEventEditingChanged];
    [h addSubview:_name]; y += 46;
  } else if (_step == 1) {
    CGFloat ps = 120;
    _photoView = [[UIImageView alloc] initWithFrame:CGRectMake((w - ps) / 2, y, ps, ps)];
    _photoView.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    _photoView.contentMode = UIViewContentModeScaleAspectFill; _photoView.clipsToBounds = YES;
    _photoView.layer.cornerRadius = 10; _photoView.layer.borderWidth = 1; _photoView.layer.borderColor = [WA_RGB(150, 156, 166) CGColor];
    _photoView.backgroundColor = WA_RGB(226, 230, 236);
    _photoView.image = _photo ? _photo : [WAUI avatarForName:_nameText size:ps];
    [h addSubview:_photoView]; y += ps + 12;
    UIButton *pick = [WAUI glossyButton:_photo ? WAT(@"Cambia foto") : WAT(@"Scegli foto") top:WA_RGB(120, 160, 224) bottom:WA_RGB(40, 90, 180) border:WA_RGB(28, 60, 120)
                                  frame:CGRectMake((w - 200) / 2, y, 200, 38)];
    pick.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [pick addTarget:self action:@selector(choosePhoto) forControlEvents:UIControlEventTouchUpInside];
    [h addSubview:pick]; y += 50;
  } else if (_step == 2) {
    _desc = [[UITextView alloc] initWithFrame:CGRectMake(14, y, w - 28, 110)];
    _desc.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _desc.font = [UIFont systemFontOfSize:16]; _desc.delegate = self; _desc.text = _descText;
    _desc.layer.cornerRadius = 6; _desc.layer.borderWidth = 1; _desc.layer.borderColor = [WA_RGB(170, 176, 186) CGColor];
    [h addSubview:_desc]; y += 120;
  } else {
    y += 4;
  }
  CGRect f = h.frame; f.size.height = y; h.frame = f;
  self.tableView.tableHeaderView = h;
  [self.tableView reloadData];
  [self refreshButtons];
  if (_step == 0) [_name becomeFirstResponder];
  else if (_step == 2) [_desc becomeFirstResponder];
}

- (void)changed { [self refreshButtons]; }
- (void)textViewDidChange:(UITextView *)tv { [self refreshButtons]; }
- (BOOL)textFieldShouldReturn:(UITextField *)f { if ([self stepValid]) [self next]; return NO; }

- (void)back {
  if (_step == 0) { [self dismissViewControllerAnimated:YES completion:nil]; return; }
  [self saveFields];
  _step--;
  [self showStep];
}

- (void)saveFields {
  if (_step == 0) _nameText = [_name.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (_step == 2) _descText = [_desc.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (void)next {
  if (![self stepValid]) return;
  [self saveFields];
  if (_step < 3) { _step++; [self showStep]; return; }
  WAChat *c = [[WAStore shared] createGroup:_nameText members:[_picked allObjects] photo:_photo description:_descText];
  [self dismissViewControllerAnimated:YES completion:^{
    [(AppDelegate *)[UIApplication sharedApplication].delegate openChat:c];
  }];
}

#pragma mark photo

- (void)choosePhoto {
  [_name resignFirstResponder];
  UIActionSheet *s = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
  if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) [s addButtonWithTitle:WAT(@"Libreria foto")];
  if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) [s addButtonWithTitle:WAT(@"Scatta foto")];
  s.cancelButtonIndex = [s addButtonWithTitle:WAT(@"Annulla")];
  if (s.numberOfButtons == 1) { [WAUI alert:WAT(@"Nessuna sorgente foto disponibile.")]; return; }
  [s showInView:self.view];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)i {
  if (i == s.cancelButtonIndex) return;
  NSString *t = [s buttonTitleAtIndex:i];
  UIImagePickerControllerSourceType st = [t isEqualToString:WAT(@"Scatta foto")] ? UIImagePickerControllerSourceTypeCamera : UIImagePickerControllerSourceTypePhotoLibrary;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self.presentedViewController) return;
    UIImagePickerController *p = [[UIImagePickerController alloc] init];
    p.sourceType = st; p.delegate = self; p.allowsEditing = YES;     // editing = the user crops a square
    [self presentViewController:p animated:YES completion:nil];
  });
}
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  UIImage *im = [info objectForKey:UIImagePickerControllerEditedImage];
  if (!im) im = [info objectForKey:UIImagePickerControllerOriginalImage];
  p.delegate = nil;
  [self dismissViewControllerAnimated:YES completion:^{
    if (im) { _photo = [WAUI scaled:im max:512]; [self showStep]; }
  }];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p { p.delegate = nil; [self dismissViewControllerAnimated:YES completion:nil]; }

#pragma mark participants

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _step == 3 ? [_contacts count] : 0; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"g"];
  if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"g"];
  NSString *n = [[_contacts objectAtIndex:ip.row] objectForKey:@"name"];
  c.imageView.image = [WAUI avatarForName:n size:36];
  c.textLabel.text = n;
  c.accessoryType = [_picked containsObject:n] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  NSString *n = [[_contacts objectAtIndex:ip.row] objectForKey:@"name"];
  if ([_picked containsObject:n]) [_picked removeObject:n]; else [_picked addObject:n];
  [t reloadRowsAtIndexPaths:[NSArray arrayWithObject:ip] withRowAnimation:UITableViewRowAnimationNone];
  [self refreshButtons];
}
@end

#pragma mark - Reactions list

// Header shared by the reactions and message-info screens: the message bubble on a soft blue-grey gradient (like Messages on iOS 6).
// The message on top of the reactions list, as a bubble of our own (dark, green for mine), emoji as the chat draws them.
static UIView *BubbleHeader(WAMessage *m, CGFloat width) {
  CGFloat h = 112;
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, h)];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth; v.backgroundColor = [UIColor blackColor];
  NSString *t = m.text; if (![t length]) t = m.kind == WAKindImage ? ([m.videoPath length] ? WAT(@"Video") : WAT(@"Foto")) : (m.kind == WAKindAudio ? WAT(@"Messaggio vocale") : WAT(@"Messaggio"));
  UIFont *f = [UIFont systemFontOfSize:16];
  CGFloat maxW = MIN(width - 90, 300);
  NSAttributedString *at = [WAUI emojiAttributed:t font:f color:[UIColor whiteColor]];
  if (!at) at = [[NSAttributedString alloc] initWithString:t attributes:[NSDictionary dictionaryWithObjectsAndKeys:f, NSFontAttributeName, [UIColor whiteColor], NSForegroundColorAttributeName, nil]];
  CGRect br = [at boundingRectWithSize:CGSizeMake(maxW, 66) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading context:nil];
  CGFloat bw = MAX(60, ceilf(br.size.width) + 30), bh = MAX(36, MIN(80, ceilf(br.size.height)) + 16);
  UIImageView *b = [[UIImageView alloc] initWithImage:WAMessageBubble(m.outgoing ? WAGreen() : WAIncomingGray(), m.outgoing)];
  b.frame = CGRectMake(floorf((width - bw) / 2), floorf((h - bh) / 2), bw, bh); b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(14, 8, bw - 28, bh - 16)];
  l.attributedText = at; l.backgroundColor = [UIColor clearColor]; l.numberOfLines = 3; l.lineBreakMode = NSLineBreakByTruncatingTail;
  [b addSubview:l]; [v addSubview:b];
  return v;
}

static UIImage *AvatarWithBadge(UIImage *av, NSString *emoji) {
  CGFloat S = 56;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(S, S), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 48, 48)] addClip];
  [av drawInRect:CGRectMake(0, 0, 48, 48)];
  CGContextRestoreGState(c);
  if ([emoji length]) {                                                           // the reaction on a dark round badge; emoji iOS 12 lacks come as pictures
    CGRect bd = CGRectMake(S - 26, S - 26, 26, 26);
    [WA_RGB(44, 44, 46) setFill]; CGContextFillEllipseInRect(c, bd);
    [[UIColor blackColor] setStroke]; CGContextSetLineWidth(c, 2); CGContextStrokeEllipseInRect(c, CGRectInset(bd, -1, -1));
    UIFont *ef = [UIFont systemFontOfSize:15];
    NSAttributedString *ea = [WAUI emojiAttributed:emoji font:ef color:[UIColor whiteColor]];
    if (!ea) ea = [[NSAttributedString alloc] initWithString:emoji attributes:[NSDictionary dictionaryWithObject:ef forKey:NSFontAttributeName]];
    CGSize es = [ea size];
    [ea drawAtPoint:CGPointMake(CGRectGetMidX(bd) - es.width / 2, CGRectGetMidY(bd) - es.height / 2)];
  }
  UIImage *r = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return r;
}

@implementation ReactionsViewController {
  WAMessage *_m;
}
- (id)initWithMessage:(WAMessage *)m {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) { _m = m; self.title = WAT(@"Reazioni"); }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
  self.tableView.rowHeight = 66;
  self.tableView.tableHeaderView = BubbleHeader(_m, self.view.bounds.size.width);
  self.tableView.tableFooterView = [[UIView alloc] init];
}
// Your own reaction: swipe left and remove it (sent to the others too)
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
  return ip.row < (NSInteger)[_m.reactions count] && [[[_m.reactions objectAtIndex:ip.row] objectForKey:@"who"] isEqualToString:WAT(@"You")] && self.removeMine;
}
- (NSString *)tableView:(UITableView *)t titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip { return WAT(@"Remove"); }
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)ip { return [self tableView:t canEditRowAtIndexPath:ip] ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone; }
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip API_AVAILABLE(ios(11.0)) {
  if (![self tableView:t canEditRowAtIndexPath:ip]) return [UISwipeActionsConfiguration configurationWithActions:[NSArray array]];
  __weak ReactionsViewController *ws = self;
  UIContextualAction *a = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:WAT(@"Remove") handler:^(UIContextualAction *x, UIView *src, void (^done)(BOOL)) { [ws removeMineNow]; done(YES); }];
  return [UISwipeActionsConfiguration configurationWithActions:[NSArray arrayWithObject:a]];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (![self tableView:t canEditRowAtIndexPath:ip]) return;
  UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Remove reaction") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [self removeMineNow]; }]];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:a animated:YES completion:nil];
}
- (void)removeMineNow { if (!self.removeMine) return; self.removeMine(); [self.tableView reloadData]; if (![_m.reactions count]) [self done]; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
  if (st != UITableViewCellEditingStyleDelete || !self.removeMine) return;
  self.removeMine();
  [t reloadData];
  if (![_m.reactions count]) [self done];
}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_m.reactions count]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"r"];
  if (!c) { c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"r"]; c.selectionStyle = UITableViewCellSelectionStyleNone; c.textLabel.font = [UIFont boldSystemFontOfSize:19]; c.detailTextLabel.font = [UIFont systemFontOfSize:14]; }
  NSDictionary *r = [_m.reactions objectAtIndex:ip.row];
  NSString *who = [r objectForKey:@"who"]; BOOL me = [who isEqualToString:WAT(@"You")];
  UIImage *ph = me ? [WASettings profilePhoto] : [WAStore personPhotoForPhone:[r objectForKey:@"phone"]];
  c.imageView.image = AvatarWithBadge(ph ? ph : [WAUI avatarForName:who size:48], [r objectForKey:@"emoji"]);
  c.textLabel.text = me ? WAT(@"Tu") : [WAContacts decorate:who];
  c.detailTextLabel.text = me ? WAT(@"Tap or swipe left to remove") : WAT(@"Reazione");
  c.textLabel.textColor = [UIColor whiteColor]; c.detailTextLabel.textColor = WASecondaryText(); c.backgroundColor = [UIColor blackColor];
  c.accessoryView = nil; c.selectionStyle = me ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
  return c;
}
@end

#pragma mark - Message info (groups: who read / received)

@implementation MessageInfoViewController {
  WAMessage *_m; NSArray *_read, *_deliv; BOOL _unavail;
}
- (id)initWithMessage:(WAMessage *)m {
  self = [super initWithStyle:UITableViewStyleGrouped];
  if (self) {
    _m = m; self.title = WAT(@"Info messaggio");
    _read = [m.readBy copy];
    NSMutableArray *d = [NSMutableArray array];
    for (NSString *p in m.deliveredTo) if (![m.readBy containsObject:p]) [d addObject:p];
    _deliv = d;
    _unavail = ![_read count] && ![_deliv count] && [[NSDate date] timeIntervalSinceDate:m.date] > 6 * 3600;      // old messages: the receipts were never recorded
  }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
  self.tableView.tableHeaderView = BubbleHeader(_m, self.view.bounds.size.width);
}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { NSArray *a = s == 0 ? _read : _deliv; return MAX(1, (NSInteger)[a count]); }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { if (_unavail) return s == 0 ? WAT(@"Letto da") : WAT(@"Consegnato a");
  return [NSString stringWithFormat:@"%@ (%lu)", s == 0 ? WAT(@"Letto da") : WAT(@"Consegnato a"), (unsigned long)[(s == 0 ? _read : _deliv) count]]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return s == 1 ? WAT(@"Chi ha disattivato le conferme di lettura non compare tra chi ha letto.") : nil; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"mi"];
  if (!c) { c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"mi"]; c.selectionStyle = UITableViewCellSelectionStyleNone; c.textLabel.font = [UIFont boldSystemFontOfSize:16]; }
  NSArray *a = ip.section == 0 ? _read : _deliv;
  if (![a count]) { c.textLabel.text = _unavail ? WAT(@"Non disponibile per i messaggi vecchi") : WAT(@"Nessuno"); c.textLabel.textColor = [UIColor grayColor]; c.imageView.image = nil; return c; }
  NSString *ph = [a objectAtIndex:ip.row];
  { NSString *real = [[WASignal shared] userForLid:ph]; if ([real length]) ph = real; }          // LID -> phone number
  NSString *n = [WAContacts nameForPhone:ph];
  if (![n length]) { NSString *pn = [WAContacts pushNameForPhone:ph]; if ([pn length]) n = [pn hasPrefix:@"~"] ? pn : [@"~" stringByAppendingString:pn]; }
  if (![n length]) n = [@"+" stringByAppendingString:ph];
  c.textLabel.textColor = [UIColor blackColor]; c.textLabel.text = n;
  UIImage *pi = [WAStore personPhotoForPhone:ph]; UIImage *src = pi ? pi : [WAUI avatarForName:n size:40];
  const CGFloat S = 40;                                              // square, centred in the row (44 pt)
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(S, S), NO, 0);
  CGContextSaveGState(UIGraphicsGetCurrentContext());
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, S, S)] addClip];   // round, like everywhere else
  CGSize is = src.size; CGFloat sc = MAX(S / MAX(is.width, 1), S / MAX(is.height, 1));   // aspect-fill, centred
  [src drawInRect:CGRectMake((S - is.width * sc) / 2, (S - is.height * sc) / 2, is.width * sc, is.height * sc)];
  CGContextRestoreGState(UIGraphicsGetCurrentContext());
  c.imageView.image = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  c.imageView.contentMode = UIViewContentModeCenter;
  return c;
}
@end

#pragma mark - Blocked contacts

@implementation BlockedViewController {
  NSArray *_contacts;
}
- (id)init {
  self = [super initWithStyle:UITableViewStyleGrouped];
  if (self) self.title = WAT(@"Contatti bloccati");
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _contacts = [WAContacts cached];
  [WAContacts load:^(NSArray *c) { _contacts = c; [self.tableView reloadData]; }];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_contacts count]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return [_contacts count] ? WAT(@"I contatti bloccati non ricevono risposte automatiche.") : WAT(@"Nessun contatto disponibile.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"b"];
  if (!c) {
    c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"b"];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    UISwitch *sw = [[UISwitch alloc] init];
    [sw addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged];
    c.accessoryView = sw;
  }
  NSString *n = [[_contacts objectAtIndex:ip.row] objectForKey:@"name"];
  c.textLabel.text = n;
  UISwitch *sw = (UISwitch *)c.accessoryView;
  sw.tag = ip.row;
  sw.on = [WASettings isBlocked:n];
  return c;
}
- (void)flip:(UISwitch *)sw {
  if (sw.tag < [_contacts count]) { NSDictionary *cd = [_contacts objectAtIndex:sw.tag]; [WASettings setBlocked:sw.on name:[cd objectForKey:@"name"] phone:[cd objectForKey:@"phone"]]; }
}
@end

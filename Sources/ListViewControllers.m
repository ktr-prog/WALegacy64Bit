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
#import "ExtraViewControllers.h"
#import <objc/runtime.h>

#pragma mark - Chat list cell

@interface WAChatCell : UITableViewCell
- (void)configureWithChat:(WAChat *)ch;
@property (nonatomic, copy) void (^onAvatar)(void);       // set while the person has a status: the picture opens it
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
  CAShapeLayer *_ring;
  UIImageView *_avatar, *_tick;
  UILabel *_name, *_preview, *_date, *_badge, *_mute;
  UIImageView *_pvIcon, *_chev;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
  self = [super initWithStyle:style reuseIdentifier:rid];
  if (self) {
    _avatar = [[UIImageView alloc] init];
    _avatar.contentMode = UIViewContentModeScaleAspectFill;                       // round picture drawn once (WARoundImage): no clipping per frame
    _ring = [CAShapeLayer layer]; _ring.fillColor = [UIColor clearColor].CGColor; _ring.lineWidth = 2.2f; _ring.hidden = YES;   // status ring, as in WhatsApp
    [self.contentView.layer addSublayer:_ring];
    _avatar.userInteractionEnabled = YES;
    [_avatar addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(avatarTapped:)]];
    self.backgroundColor = [UIColor blackColor];
    UIView *sel = [[UIView alloc] init]; sel.backgroundColor = WA_RGB(44, 44, 46); self.selectedBackgroundView = sel;
    _tick = [[UIImageView alloc] init]; _tick.contentMode = UIViewContentModeScaleAspectFit;
    _name = [[UILabel alloc] init]; _name.backgroundColor = [UIColor clearColor];
    _name.font = [UIFont systemFontOfSize:[WAUI fs:17] weight:UIFontWeightSemibold]; _name.textColor = [UIColor whiteColor]; _name.lineBreakMode = NSLineBreakByTruncatingTail;
    _preview = [[UILabel alloc] init]; _preview.backgroundColor = [UIColor clearColor];
    _preview.font = [UIFont systemFontOfSize:[WAUI fs:15]]; _preview.textColor = WASecondaryText();
    _preview.lineBreakMode = NSLineBreakByTruncatingTail;
    _date = [[UILabel alloc] init]; _date.backgroundColor = [UIColor clearColor];
    _date.font = [UIFont systemFontOfSize:[WAUI fs:15]]; _date.textAlignment = NSTextAlignmentRight;
    _chev = [[UIImageView alloc] init]; _chev.contentMode = UIViewContentModeCenter; [self.contentView addSubview:_chev];   // the pin, on the second line
    _badge = [[UILabel alloc] init];
    _badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; _badge.textColor = [UIColor blackColor]; _badge.textAlignment = NSTextAlignmentCenter;
    _badge.layer.backgroundColor = [WABrandGreen() CGColor]; _badge.backgroundColor = [UIColor clearColor]; _badge.layer.cornerRadius = 8.5f;   // a layer background is drawn rounded without clipping (no offscreen pass)
    _mute = [[UILabel alloc] init]; _mute.backgroundColor = [UIColor clearColor]; _mute.font = [UIFont systemFontOfSize:13];
    _mute.text = @"\U0001F515";
    _pvIcon = [[UIImageView alloc] init]; _pvIcon.contentMode = UIViewContentModeScaleAspectFit; _pvIcon.hidden = YES;
    for (UIView *v in [NSArray arrayWithObjects:_avatar, _name, _tick, _pvIcon, _preview, _date, _badge, _mute, nil]) [self.contentView addSubview:v];
  }
  return self;
}

// The preview starts on the FIRST line: no leading spaces, and a very long word (a link) may break anywhere
// (it used to jump whole to line 2, leaving line 1 with only the tick / camera icon).
static NSString *WABreakableLine(NSString *t) {
  t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([t length] < 18) return t;
  NSMutableString *o = [NSMutableString stringWithCapacity:[t length] + 16]; NSUInteger run = 0;
  for (NSUInteger i = 0; i < [t length]; ) {
    NSRange r = [t rangeOfComposedCharacterSequenceAtIndex:i]; NSString *ch = [t substringWithRange:r];
    [o appendString:ch]; i = NSMaxRange(r);
    if ([ch rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]].location != NSNotFound) run = 0;
    else if (++run >= 10) { [o appendString:@"\u200B"]; run = 0; }                  // invisible break chance
  }
  return o;
}
- (void)avatarTapped:(UITapGestureRecognizer *)g {
  if (self.onAvatar) { self.onAvatar(); return; }
  UITableView *tv = (UITableView *)self.superview; while (tv && ![tv isKindOfClass:[UITableView class]]) tv = (UITableView *)tv.superview;   // no status: a normal tap on the row
  NSIndexPath *ip = [tv indexPathForCell:self]; if (ip && [tv.delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) [tv.delegate tableView:tv didSelectRowAtIndexPath:ip];
}
- (void)setStatusRing:(int)ring {
  _ring.hidden = (ring == 0);
  if (ring) { _ring.strokeColor = (ring == 2 ? WABrandGreen() : WA_RGB(99, 99, 102)).CGColor; _ring.lineWidth = ring == 2 ? 2.4f : 1.6f; }
  _avatar.transform = ring ? CGAffineTransformMakeScale(46.0f / 53, 46.0f / 53) : CGAffineTransformIdentity;   // the picture a bit smaller inside the ring
}
- (void)configureWithChat:(WAChat *)ch {
  WAMessage *last = [ch lastMessage];
  [self setStatusRing:(!ch.isGroup && [ch.phone length]) ? [[WAStatusStore shared] ringForPhone:ch.phone] : 0];
  _avatar.image = WARoundImage(ch.groupPhoto ? WAThumb(ch.groupPhoto, 53) : [WAUI avatarForName:ch.name size:53], 53);
  _name.text = [WAContacts decorate:[[ch.name stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"\r" withString:@" "]];
  { NSAttributedString *na = [WAUI emojiAttributed:_name.text font:_name.font color:_name.textColor ? _name.textColor : [UIColor whiteColor]]; if (na) _name.attributedText = na; }   // new emoji in names as pictures
  _preview.text = WABreakableLine([[[ch preview] stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"\r" withString:@" "]);
  _name.numberOfLines = 1; _preview.numberOfLines = 2;
  UIImage *pi = nil;
  if (last) switch (last.kind) {
    case WAKindImage: pi = [last isVideo] ? [WAIcons videoIcon] : [WAIcons cameraIcon]; break;
    case WAKindText: if (last.mediaTag > 0) pi = last.mediaTag == 1 ? [WAIcons cameraIcon] : (last.mediaTag == 2 ? [WAIcons videoIcon] : (last.mediaTag == 3 ? [WAIcons micIcon] : [WAIcons pinIcon])); break;
    case WAKindAudio: pi = [WAIcons micIcon]; break;
    case WAKindLocation: pi = [WAIcons pinIcon]; break;
    default: break;
  }
  if ([ch showsReaction]) pi = nil;                                                // "X reacted …": no photo/mic icon, no ticks
  _pvIcon.image = pi; _pvIcon.hidden = (pi == nil);
  BOOL showTick = (last && last.outgoing && last.kind != WAKindSystem && ![ch showsReaction]);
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
    if ([ch.draft length]) {                                                                         // WhatsApp: "Draft:" in green, then the typed text
      pv = [[NSMutableAttributedString alloc] initWithString:WAT(@"Draft: ") attributes:[NSDictionary dictionaryWithObjectsAndKeys:[UIFont systemFontOfSize:pf.pointSize weight:UIFontWeightMedium], NSFontAttributeName, WABrandGreen(), NSForegroundColorAttributeName, nil]];
      NSString *dt = [[ch.draft stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
      NSAttributedString *ea = [WAUI emojiAttributed:dt font:pf color:WASecondaryText()];
      [pv appendAttributedString:ea ? ea : [[NSAttributedString alloc] initWithString:dt attributes:[NSDictionary dictionaryWithObjectsAndKeys:pf, NSFontAttributeName, WASecondaryText(), NSForegroundColorAttributeName, nil]]];
    } else { NSString *pt = _preview.text ? _preview.text : @"";
      NSAttributedString *ea = [WAUI emojiAttributed:pt font:pf color:WASecondaryText()];          // emoji newer than iOS 12: pictures here too
      [pv appendAttributedString:ea ? ea : [[NSAttributedString alloc] initWithString:pt attributes:[NSDictionary dictionaryWithObjectsAndKeys:pf, NSFontAttributeName, WASecondaryText(), NSForegroundColorAttributeName, nil]]]; }
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init]; ps.lineBreakMode = NSLineBreakByTruncatingTail; ps.lineSpacing = 1.7f;
    [pv addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, [pv length])];
    _preview.attributedText = pv;
    _tick.hidden = YES; _pvIcon.hidden = YES; }
  _date.text = last ? [WAUI listDate:[ch lastDate]] : @"";
  _date.textColor = ch.unread > 0 ? WABrandGreen() : WASecondaryText();             // WhatsApp: the time turns green while unread
  _date.font = [UIFont systemFontOfSize:[WAUI fs:15] weight:(ch.unread > 0 ? UIFontWeightMedium : UIFontWeightRegular)];
  _badge.hidden = (ch.unread <= 0); _badge.layer.backgroundColor = [WABrandGreen() CGColor];   // (rows made before a colour change too)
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
// WhatsApp (iOS 26), measured: 77pt rows, 53pt picture 18pt in, text at 83.5pt; name 17 semibold and the time 15
// (14pt from the right) on a baseline 24.8pt down; preview 15 grey, first baseline 20.7pt lower, two lines; the unread
// dot (17pt) 14pt from the right with its centre 40.6pt down, the pin 6pt left of it.
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
  CGFloat ah = 53, ay = floorf((h - ah) / 2), tx = 83.5f, rm = 14;
  _avatar.bounds = CGRectMake(0, 0, ah, ah); _avatar.center = CGPointMake(18 + ah / 2, ay + ah / 2);
  _ring.frame = self.contentView.bounds;
  _ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(CGRectMake(18, ay, ah, ah), 0.8f, 0.8f)].CGPath;
  CGFloat dw = MIN(110, ceilf([_date.text sizeWithAttributes:[NSDictionary dictionaryWithObject:_date.font forKey:NSFontAttributeName]].width) + 2);
  _date.frame = CGRectMake(w - rm - dw, roundf(24.8f - _date.font.ascender), dw, ceilf(_date.font.lineHeight));
  _name.frame = CGRectMake(tx, roundf(24.8f - _name.font.ascender), MAX(20, _date.frame.origin.x - 8 - tx), ceilf(_name.font.lineHeight));
  CGFloat rx = w - rm, cy = 40.6f;
  if (!_badge.hidden) {
    CGFloat bw = MAX(17, ceilf([_badge.text sizeWithAttributes:[NSDictionary dictionaryWithObject:_badge.font forKey:NSFontAttributeName]].width) + 10);
    _badge.frame = CGRectMake(rx - bw, roundf(cy - 8.5f), bw, 17); rx -= bw + 6;
  }
  if (!_mute.hidden) { _mute.frame = CGRectMake(rx - 16, roundf(cy - 8), 16, 16); rx -= 20; }
  if (!_chev.hidden) { _chev.frame = CGRectMake(rx - 15, roundf(cy - 7.5f), 15, 15); rx -= 19; }
  CGFloat lh = ceilf(_preview.font.lineHeight), py = roundf(45.5f - _preview.font.ascender);
  CGFloat pw = MAX(20, MIN(rx, w - rm) - 6 - tx);
  CGFloat ph = MIN(ceilf([_preview sizeThatFits:CGSizeMake(pw, 100)].height), lh * 2 + 4);
  _preview.frame = CGRectMake(tx, py, pw, MAX(lh, ph));
  self.separatorInset = UIEdgeInsetsMake(0, tx, 0, rm);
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
    // same look as the Updates rows: round 53pt picture, 15.5 semibold name, grey 13.5 line, grey time
    _av = [[UIImageView alloc] init]; _av.contentMode = UIViewContentModeScaleAspectFill;   // round picture drawn once (WARoundImage)
    _nm = [[UILabel alloc] init]; _nm.backgroundColor = [UIColor clearColor]; _nm.numberOfLines = 1; _nm.lineBreakMode = NSLineBreakByTruncatingTail;
    _nm.font = [UIFont systemFontOfSize:[WAUI fs:15.5f] weight:UIFontWeightSemibold];
    _sub = [[UILabel alloc] init]; _sub.backgroundColor = [UIColor clearColor]; _sub.numberOfLines = 1; _sub.lineBreakMode = NSLineBreakByTruncatingTail;
    _sub.font = [UIFont systemFontOfSize:[WAUI fs:13.5f]]; _sub.textColor = WASecondaryText();
    _dt = [[UILabel alloc] init]; _dt.backgroundColor = [UIColor clearColor]; _dt.numberOfLines = 1; _dt.textAlignment = NSTextAlignmentRight;
    _dt.font = [UIFont systemFontOfSize:[WAUI fs:13]]; _dt.textColor = WASecondaryText(); _dt.lineBreakMode = NSLineBreakByClipping;
    self.backgroundColor = [UIColor blackColor];
    for (UIView *v in [NSArray arrayWithObjects:_av, _nm, _sub, _dt, nil]) [self.contentView addSubview:v];
  }
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
  CGFloat ah = 53, ay = floorf((h - ah) / 2), tx = 84;
  _av.frame = CGRectMake(16, ay, ah, ah);
  CGFloat dw = MIN(100, ceilf([_dt.text sizeWithFont:_dt.font].width) + 2);
  _dt.frame = CGRectMake(w - 14 - dw, floorf(h / 2) - 20, dw, 18);
  _nm.frame = CGRectMake(tx, floorf(h / 2) - 22, MAX(20, w - tx - 14 - dw - 6), 21);
  _sub.frame = CGRectMake(tx, floorf(h / 2) + 1, MAX(20, w - tx - 14), 19);
  self.separatorInset = UIEdgeInsetsMake(0, tx, 0, 0);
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

@interface ChatsViewController () <UISearchBarDelegate, UITextFieldDelegate, UIActionSheetDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end

@implementation ChatsViewController {
  BOOL _archive;
  NSString *_query;
  NSArray *_visible;
  BOOL _shownSync;
  WASkeletonView *_skel; NSTimeInterval _skelUntil; BOOL _skelInit;
  WASyncScreenView *_syncScreen;
  UITextField *_search;                 // WhatsApp's always-visible search field under the title
  NSInteger _filter;                    // 0 All, 1 Unread, 2 Favorites, 3 Groups, 4 Communities
  UIScrollView *_chips; BOOL _searching;
  WAChat *_target;
  UIButton *_plusBtn; BOOL _onScreen;
  UIImage *_shot;                       // photo from the camera button, waiting for its chat
  NSInteger _lastUnread;
  BOOL _headArch;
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
  (void)w;
  _search = [[UITextField alloc] init];
  _search.delegate = self; _search.font = [UIFont systemFontOfSize:17]; _search.textColor = [UIColor whiteColor]; _search.tintColor = WABrandGreen();
  _search.attributedPlaceholder = [[NSAttributedString alloc] initWithString:WAT(@"Search") attributes:[NSDictionary dictionaryWithObject:WA_RGB(142, 142, 147) forKey:NSForegroundColorAttributeName]];
  _search.clearButtonMode = UITextFieldViewModeWhileEditing; _search.returnKeyType = UIReturnKeySearch; _search.keyboardAppearance = UIKeyboardAppearanceDark;
  _search.autocorrectionType = UITextAutocorrectionTypeNo; _search.backgroundColor = [UIColor clearColor];
  [_search addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
  [self buildHeader];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(focusSearch) name:@"WAFocusChatSearch" object:nil];
  [WAUI darkOverscrollFor:self.tableView];
  self.tableView.rowHeight = 77;
  self.tableView.separatorInset = UIEdgeInsetsMake(0, 83.5f, 0, 14);
  self.tableView.allowsSelectionDuringEditing = YES;
  _query = @"";
  self.title = WAT(@"Chats");                                                  // big title over the list, like Messages
  if (@available(iOS 11.0, *)) { self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever; self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways; }   // the title lives in the list itself
  self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;   // drag the list down: the search keyboard follows and closes
  // no pull-to-refresh (removed on request): the connection catches up on its own

  // (no long-press menu / preview in the chat list: removed on request; swipe a chat for its actions)
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scheduleReload) name:WAStoreChanged object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated]; [self reload];
  [self.navigationController setNavigationBarHidden:YES animated:animated];
  _onScreen = YES; WATopShade(self, YES);
  _search.tintColor = WABrandGreen();                                               // accent colour may have changed meanwhile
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

// WhatsApp (iOS 26), measured on an iPhone 15 Pro and laid out relative to the top of the list:
// ⋯ / camera / green + (42pt) · "Chats" · search field 41pt high, 6.8pt under the title block · chips 30pt high at 69pt ·
// the "Archived" row (46pt, icon centred on the avatar column, label at 83.5pt) · then the chats, 77pt rows.
- (void)buildHeader {
  CGFloat w = self.view.bounds.size.width;
  NSInteger arch = 0; for (WAChat *c in [WAStore shared].chats) if (c.archived) arch++;
  BOOL showArch = !_archive && arch > 0;
  UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, showArch ? 161.5f : 113)];
  head.backgroundColor = [UIColor clearColor];
  UIView *field = [[UIView alloc] initWithFrame:CGRectMake(18, 6.8f, w - 36, 41)];
  field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  field.layer.backgroundColor = [WA_RGB(36, 36, 39) CGColor]; field.layer.cornerRadius = 11;
  UIImageView *mag = [[UIImageView alloc] initWithImage:WAGlyph(@"search", 18, WA_RGB(142, 142, 147))]; mag.frame = CGRectMake(9.5f, 11.5f, 18, 18); [field addSubview:mag];
  _search.frame = CGRectMake(33, 0, w - 36 - 33 - 6, 41); _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [field addSubview:_search];
  [field addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:_search action:@selector(becomeFirstResponder)]];
  [head addSubview:field];
  if (!_chips) { _chips = [[UIScrollView alloc] init]; _chips.showsHorizontalScrollIndicator = NO; _chips.alwaysBounceHorizontal = YES; _chips.backgroundColor = [UIColor clearColor]; }
  _chips.frame = CGRectMake(0, 69.2f, w, 30); _chips.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [head addSubview:_chips];
  [self buildChips];
  if (showArch) {
    UIControl *row = [[UIControl alloc] initWithFrame:CGRectMake(0, 114.8f, w, 46)]; row.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [row addTarget:self action:@selector(toggleArchive) forControlEvents:UIControlEventTouchUpInside];
    UIImageView *ai = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"row_archive"]]; ai.frame = CGRectMake(44.5f - 11, 12, 22, 22); ai.userInteractionEnabled = NO; [row addSubview:ai];
    UILabel *al = [[UILabel alloc] initWithFrame:CGRectMake(83.5f, 12, w - 83.5f - 60, 22)]; al.userInteractionEnabled = NO;
    al.text = WAT(@"Archived"); al.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold]; al.textColor = WA_RGB(142, 142, 147); al.backgroundColor = [UIColor clearColor];
    [row addSubview:al];
    NSInteger au = 0; for (WAChat *c in [WAStore shared].chats) if (c.archived && c.unread > 0) au++;
    if (au > 0) { UILabel *cl = [[UILabel alloc] initWithFrame:CGRectMake(w - 14 - 60, 12, 60, 22)]; cl.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; cl.textAlignment = NSTextAlignmentRight;
      cl.text = [NSString stringWithFormat:@"%ld", (long)au]; cl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium]; cl.textColor = WABrandGreen(); cl.backgroundColor = [UIColor clearColor]; [row addSubview:cl]; }
    [head addSubview:row];
    UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(83.5f, 161.0f, w - 83.5f - 14, 0.5f)]; sep.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sep.layer.backgroundColor = [WA_RGB(56, 56, 58) CGColor]; [head addSubview:sep];
  }
  UIView *hd = WATitleHeader(_archive ? WAT(@"Archived") : WAT(@"Chats"), head, w);
  WAHeaderCircle(hd, _archive ? @"back" : @"more", -1, NO, self, _archive ? @selector(toggleArchive) : @selector(moreMenu:));
  if (!_archive) { _plusBtn = WAHeaderCircle(hd, @"plus", 0, YES, self, @selector(compose)); WAHeaderCircle(hd, @"hdr_camera", 1, NO, self, @selector(camera)); }
  self.tableView.tableHeaderView = hd;
  _headArch = showArch;
}
- (void)buildChips {
  if (!_chips) return;
  CGPoint off = _chips.contentOffset;
  for (UIView *v in [_chips.subviews copy]) if ([v isKindOfClass:[UIButton class]]) [v removeFromSuperview];
  NSInteger unread = 0, favs = 0; for (WAChat *c in [WAStore shared].chats) { if (!c.archived && c.unread > 0) unread++; if (c.favorite) favs++; }
  NSArray *t = [NSArray arrayWithObjects:WAT(@"All"), WAT(@"Unread"), WAT(@"Groups"), nil];   // (Favorites, Communities and "+" removed on request)
  NSArray *cnt = [NSArray arrayWithObjects:@"", unread > 0 ? [NSString stringWithFormat:@" %ld", (long)unread] : @"", @"", nil]; (void)favs;
  CGFloat x = 18; NSUInteger i;
  UIFont *f = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium], *cf = [UIFont systemFontOfSize:13.5f weight:UIFontWeightRegular];
  for (i = 0; i < [t count]; i++) {
    NSString *tt = [t objectAtIndex:i]; BOOL plus = [tt isEqualToString:@"+"], on = !plus && (NSInteger)i == _filter;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = 600 + i;
    NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:tt attributes:[NSDictionary dictionaryWithObjectsAndKeys:f, NSFontAttributeName, (on ? WAAccentTone(0.82f) : WA_RGB(235, 235, 240)), NSForegroundColorAttributeName, nil]];
    [as appendAttributedString:[[NSAttributedString alloc] initWithString:[cnt objectAtIndex:i] attributes:[NSDictionary dictionaryWithObjectsAndKeys:cf, NSFontAttributeName, (on ? WAAccentTone(0.6f) : WA_RGB(142, 142, 147)), NSForegroundColorAttributeName, nil]]];
    CGFloat bw = plus ? 30 : ceilf([as size].width) + 22.8f;
    b.frame = CGRectMake(x, 0, bw, 30); b.layer.cornerRadius = 15;
    if (plus) [b setImage:WAGlyph(@"plus", 15, WA_RGB(235, 235, 240)) forState:UIControlStateNormal];
    else [b setAttributedTitle:as forState:UIControlStateNormal];
    b.layer.backgroundColor = [on ? WAAccentTone(-0.74f) : [UIColor clearColor] CGColor];
    b.layer.borderWidth = 1; b.layer.borderColor = [(on ? WAAccentTone(-0.55f) : WA_RGB(58, 58, 61)) CGColor];
    [b addTarget:self action:@selector(chipTap:) forControlEvents:UIControlEventTouchUpInside];
    [_chips addSubview:b]; x += bw + 8.6f;
  }
  _chips.contentSize = CGSizeMake(x + 10, 30);
  _chips.contentOffset = CGPointMake(MAX(0, MIN(off.x, _chips.contentSize.width - _chips.bounds.size.width)), 0);
}
- (void)searchChanged { _query = _search.text ? _search.text : @""; [self reload]; }
- (BOOL)textFieldShouldReturn:(UITextField *)tf { [tf resignFirstResponder]; return YES; }
- (BOOL)textFieldShouldClear:(UITextField *)tf { _query = @""; [self performSelector:@selector(reload) withObject:nil afterDelay:0]; return YES; }
- (void)chipTap:(UIButton *)b {
  NSInteger i = b.tag - 600;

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
    ChatsViewController *ss = ws; if (ss) { ss->_filter = 2; [ss reload]; }
  };
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:c] animated:YES completion:nil];
}
- (void)focusSearch {
  if (_archive) { _archive = NO; [self buildHeader]; [self reload]; }
  if (@available(iOS 11.0, *)) [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
  [_search becomeFirstResponder];
}
- (void)moreMenu:(UIButton *)sender {
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect a = [host convertRect:sender.frame fromView:sender.superview];
  __weak ChatsViewController *ws = self;
  WAShowGlassMenu(host, a, [NSArray arrayWithObject:WAT(@"Mark all as read")], ^(NSInteger i) { [ws readAll]; });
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
  [self performSelector:@selector(reload) withObject:nil afterDelay:(self.isViewLoaded && self.view.window) ? 0.35 : 2.0];   // hidden behind an open chat: less often (it reloads on appearing anyway)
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
  { BOOL wantArch = NO; if (!_archive) for (WAChat *c in [WAStore shared].chats) if (c.archived) { wantArch = YES; break; }
    if (wantArch != _headArch && ![_search isFirstResponder]) [self buildHeader]; else [self buildChips]; }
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

// Under the list: "🔒 Your personal messages are end-to-end encrypted" (the last words green), 24.5pt under the last row.
- (void)updateFooter:(NSInteger)archivedCount {
  (void)archivedCount;
  CGFloat w = self.view.bounds.size.width;
  UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 60)]; box.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  UILabel *l = [[UILabel alloc] init]; l.backgroundColor = [UIColor clearColor];
  UIFont *f = [UIFont systemFontOfSize:13];
  NSMutableAttributedString *a = [[NSMutableAttributedString alloc] init];
  NSTextAttachment *ta = [[NSTextAttachment alloc] init]; ta.image = [UIImage imageNamed:@"row_lock"]; ta.bounds = CGRectMake(0, -2.5f, 13, 13);
  [a appendAttributedString:[NSAttributedString attributedStringWithAttachment:ta]];
  [a appendAttributedString:[[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:WAT(@"Your personal messages are ")] attributes:[NSDictionary dictionaryWithObjectsAndKeys:f, NSFontAttributeName, WA_RGB(142, 142, 147), NSForegroundColorAttributeName, nil]]];
  [a appendAttributedString:[[NSAttributedString alloc] initWithString:WAT(@"end-to-end encrypted") attributes:[NSDictionary dictionaryWithObjectsAndKeys:[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold], NSFontAttributeName, WABrandGreen(), NSForegroundColorAttributeName, nil]]];
  l.attributedText = a; l.textAlignment = NSTextAlignmentCenter; l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.8f;
  l.frame = CGRectMake(12, 24.5f - 9, w - 24, 18); l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [box addSubview:l];
  self.tableView.tableFooterView = box;
}

- (void)filterChanged { [self reload]; }
- (void)dummyNoop {}

- (void)toggleEdit {
  BOOL e = !self.tableView.editing;
  [self.tableView setEditing:e animated:YES];
  self.navigationItem.leftBarButtonItem.title = e ? WAT(@"Done") : WAT(@"Edit");
}

- (void)toggleArchive {
  _archive = !_archive; _searching = NO; [_search resignFirstResponder];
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



- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_visible count]; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return 77; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  WAChatCell *c = (WAChatCell *)[t dequeueReusableCellWithIdentifier:@"chat"];
  if (!c) c = [[WAChatCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"chat"];
  if ((NSUInteger)ip.row < [_visible count]) {
    WAChat *ch = [_visible objectAtIndex:ip.row];
    [c configureWithChat:ch];
    NSArray *sts = (!ch.isGroup && [ch.phone length]) ? [[WAStatusStore shared] statusesForPhone:ch.phone] : nil;
    __weak UIViewController *wself = self;
    c.onAvatar = [sts count] ? ^{                                                // the ring: tap the picture to watch that person's status
      NSUInteger st = 0; for (NSUInteger q = 0; q < [sts count]; q++) if (![[sts objectAtIndex:q] viewed]) { st = q; break; }
      [wself presentViewController:[[StatusPlayerViewController alloc] initWithStatuses:sts startIndex:st] animated:YES completion:nil];
    } : nil;
  }
  return c;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if ((NSUInteger)ip.row >= [_visible count]) return;
  [_search resignFirstResponder];
  [(AppDelegate *)[UIApplication sharedApplication].delegate openChat:[_visible objectAtIndex:ip.row]];
}

// swipe / Edit mode: delete
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }    // swipe actions, as in WhatsApp
- (NSString *)tableView:(UITableView *)t titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip { return WAT(@"Delete"); }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
  if (st != UITableViewCellEditingStyleDelete || (NSUInteger)ip.row >= [_visible count]) return;
  [[WAStore shared] removeChat:[_visible objectAtIndex:ip.row]];   // posts WAStoreChanged -> reload
}

#pragma mark long press: delete / archive / mute

// Long press: WhatsApp's menu — a preview of the chat on top, then Mark as unread · Archive · Mute · Lock chat ·
// Add to Favorites · Add to list · Block · Clear chat · Delete chat.
- (void)longPress:(UILongPressGestureRecognizer *)g {
  if (g.state != UIGestureRecognizerStateBegan || self.tableView.editing) return;
  NSIndexPath *ip = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
  if (!ip || (NSUInteger)ip.row >= [_visible count]) return;
  if (@available(iOS 10.0, *)) { UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium]; [fb impactOccurred]; }
  [self showMenuForChat:[_visible objectAtIndex:ip.row]];
}
// "More" when swiping a chat: a plain list of what you can do, no preview.
- (void)optionsForChat:(WAChat *)c {
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect a = CGRectMake(host.bounds.size.width - 60, host.bounds.size.height / 2, 40, 10);
  NSArray *t = [NSArray arrayWithObjects:(c.muted ? WAT(@"Unmute") : WAT(@"Mute")), WAT(@"Clear chat"), WAT(@"Delete chat"), nil];
  __weak ChatsViewController *ws = self;
  WAShowGlassMenu(host, a, t, ^(NSInteger i) {
    ChatsViewController *ss = ws; if (!ss) return;
    if (i == 0) { c.muted = !c.muted; [[WAStore shared] scheduleSave]; [ss reload]; return; }
    BOOL del = (i == 2);
    UIAlertController *al = [UIAlertController alertControllerWithTitle:c.name message:del ? WAT(@"Delete this chat on this iPhone?") : WAT(@"Delete all messages in this chat on this iPhone?") preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:WAT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:del ? WAT(@"Delete chat") : WAT(@"Clear chat") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { if (del) [[WAStore shared] removeChat:c]; else [[WAStore shared] clearChat:c]; }]];
    [ss presentViewController:al animated:YES completion:nil];
  });
}
- (void)showMenuForChat:(WAChat *)c {
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  BOOL blocked = [WASettings isChatBlocked:c];
  NSMutableArray *t = [NSMutableArray array], *ic = [NSMutableArray array], *act = [NSMutableArray array];
  #define ITEM(T, I, A) do { [t addObject:(T)]; [ic addObject:(I)]; [act addObject:(A)]; } while (0)
  ITEM(c.unread > 0 ? WAT(@"Mark as read") : WAT(@"Mark as unread"), c.unread > 0 ? @"menu_read" : @"menu_unread", @"unread");
  ITEM(c.archived ? WAT(@"Unarchive") : WAT(@"Archive"), @"menu_archive", @"archive");
  ITEM(c.muted ? WAT(@"Unmute") : WAT(@"Mute"), c.muted ? @"menu_unmute" : @"menu_mute", @"mute");
  ITEM(WAT(@"Lock chat"), @"menu_lock", @"lock");
  ITEM(c.favorite ? WAT(@"Remove from Favorites") : WAT(@"Add to Favorites"), c.favorite ? @"menu_unfav" : @"menu_fav", @"fav");
  ITEM(WAT(@"Add to list"), @"menu_list", @"list");
  if (!c.isGroup) { NSString *bt = [NSString stringWithFormat:@"%@ %@", blocked ? WAT(@"Unblock") : WAT(@"Block"), c.name ? c.name : @""]; ITEM(bt, @"menu_block", @"block"); }
  ITEM(WAT(@"Clear chat"), @"menu_clear", @"clear");
  ITEM(WAT(@"Delete chat"), @"menu_delete", @"delete");
  #undef ITEM
  __weak ChatsViewController *ws = self;
  WAShowContextMenu(host, [self peekForChat:c], t, ic, (NSInteger)[t count] - 1, ^(NSInteger i) {
    ChatsViewController *ss = ws; if (!ss || i < 0 || i >= (NSInteger)[act count]) return;
    NSString *a = [act objectAtIndex:i];
    if ([a isEqualToString:@"unread"]) { c.unread = c.unread > 0 ? 0 : 1; [UIApplication sharedApplication].applicationIconBadgeNumber = [[WAStore shared] totalUnread]; }
    else if ([a isEqualToString:@"archive"]) c.archived = !c.archived;
    else if ([a isEqualToString:@"mute"]) c.muted = !c.muted;
    else if ([a isEqualToString:@"fav"]) c.favorite = !c.favorite;
    else if ([a isEqualToString:@"lock"] || [a isEqualToString:@"list"]) { [WAUI alert:WAT(@"This isn't available in WALegacy yet.")]; return; }
    else if ([a isEqualToString:@"block"]) { [WASettings setBlocked:!blocked name:c.name phone:c.phone]; }
    else if ([a isEqualToString:@"clear"] || [a isEqualToString:@"delete"]) {
      BOOL del = [a isEqualToString:@"delete"];
      UIAlertController *al = [UIAlertController alertControllerWithTitle:c.name message:del ? WAT(@"Delete this chat on this iPhone?") : WAT(@"Delete all messages in this chat on this iPhone?") preferredStyle:UIAlertControllerStyleAlert];
      [al addAction:[UIAlertAction actionWithTitle:WAT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
      [al addAction:[UIAlertAction actionWithTitle:del ? WAT(@"Delete chat") : WAT(@"Clear chat") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { if (del) [[WAStore shared] removeChat:c]; else [[WAStore shared] clearChat:c]; }]];
      [ss presentViewController:al animated:YES completion:nil]; return;
    }
    [[WAStore shared] scheduleSave];
    [ss reload];
  });
}
// The card above the menu: the chat's name, its last messages as small bubbles, and an input bar (like WhatsApp's peek).
- (UIView *)peekForChat:(WAChat *)c {
  { UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;      // the real chat, scaled down like WhatsApp's preview
    CGFloat vw = host.bounds.size.width; CGSize vs = CGSizeMake(vw, roundf(vw * 343.0f / 237.0f));
    UIImage *shot = [ChatViewController peekImageForChat:c size:vs inView:host];
    if (shot) { UIImageView *iv = [[UIImageView alloc] initWithImage:shot]; iv.frame = CGRectMake(0, 0, 237, 343); iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.backgroundColor = [UIColor blackColor]; return iv; } }
  CGFloat W = 237, H = 343;
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
  v.layer.backgroundColor = [[UIColor blackColor] CGColor];
  v.layer.borderWidth = 0.6f; v.layer.borderColor = [[UIColor colorWithWhite:1 alpha:0.12f] CGColor];
  UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 30)]; bar.layer.backgroundColor = [WA_RGB(28, 28, 30) CGColor]; bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  UILabel *tl = [[UILabel alloc] initWithFrame:CGRectMake(10, 0, W - 20, 30)]; tl.text = c.name; tl.textAlignment = NSTextAlignmentCenter;
  tl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; tl.textColor = [UIColor whiteColor]; tl.backgroundColor = [UIColor clearColor]; tl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [bar addSubview:tl]; [v addSubview:bar];
  UIView *inp = [[UIView alloc] initWithFrame:CGRectMake(0, H - 30, W, 30)]; inp.layer.backgroundColor = [WA_RGB(28, 28, 30) CGColor]; inp.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  UIImageView *pl = [[UIImageView alloc] initWithImage:WAGlyph(@"plus", 12, WA_RGB(200, 200, 205))]; pl.frame = CGRectMake(8, 9, 12, 12); [inp addSubview:pl];
  UIView *fld = [[UIView alloc] initWithFrame:CGRectMake(26, 7, W - 26 - 50, 16)]; fld.layer.backgroundColor = [WA_RGB(44, 44, 46) CGColor]; fld.layer.cornerRadius = 8; fld.autoresizingMask = UIViewAutoresizingFlexibleWidth; [inp addSubview:fld];
  UIImageView *cm = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"hdr_camera"]]; cm.frame = CGRectMake(W - 42, 8, 14, 14); cm.alpha = 0.8f; cm.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; [inp addSubview:cm];
  UIImageView *mc = [[UIImageView alloc] initWithImage:WAGlyph(@"mic", 14, WA_RGB(200, 200, 205))]; mc.frame = CGRectMake(W - 22, 8, 14, 14); mc.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; [inp addSubview:mc];
  [v addSubview:inp];
  // bubbles from the bottom up
  CGFloat y = H - 30 - 8, maxW = W * 0.72f;
  UIFont *f = [UIFont systemFontOfSize:11];
  NSArray *ms = c.messages; NSInteger k;
  for (k = (NSInteger)[ms count] - 1; k >= 0 && y > 40; k--) {
    WAMessage *m = [ms objectAtIndex:k];
    if (m.kind == WAKindDate) continue;
    NSString *tx = [m.text length] ? m.text : (m.kind == WAKindImage ? (m.videoPath ? WAT(@"Video") : WAT(@"Photo")) : (m.kind == WAKindAudio ? WAT(@"Voice message") : (m.kind == WAKindDocument ? (m.docName ? m.docName : WAT(@"Document")) : (m.kind == WAKindLocation ? WAT(@"Location") : (m.kind == WAKindContact ? WAT(@"Contact") : @"…")))));
    BOOL sys = m.kind == WAKindSystem;
    CGSize ts = [tx boundingRectWithSize:CGSizeMake((sys ? W - 40 : maxW) - 16, 60) options:NSStringDrawingUsesLineFragmentOrigin attributes:[NSDictionary dictionaryWithObject:f forKey:NSFontAttributeName] context:nil].size;
    CGFloat bw = ceilf(ts.width) + 16, bh = MIN(ceilf(ts.height), 54) + 10;
    y -= bh;
    UIView *b = [[UIView alloc] initWithFrame:CGRectMake(sys ? (W - bw) / 2 : (m.outgoing ? W - 8 - bw : 8), y, bw, bh)];
    b.layer.cornerRadius = sys ? 7 : 11;
    b.layer.backgroundColor = [(sys ? WA_RGB(36, 36, 38) : (m.outgoing ? WAGreen() : WAIncomingGray())) CGColor];
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(8, 5, bw - 16, bh - 10)]; l.numberOfLines = 4; l.font = f; l.text = tx;
    l.textColor = sys ? WA_RGB(200, 200, 205) : [UIColor whiteColor]; l.textAlignment = sys ? NSTextAlignmentCenter : NSTextAlignmentLeft; l.backgroundColor = [UIColor clearColor];
    [b addSubview:l]; [v addSubview:b];
    y -= 5;
  }
  return v;
}

// Swipes, as in WhatsApp: right → Unread/Read and Pin; left → More and Archive.
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip API_AVAILABLE(ios(11.0)) {
  if ((NSUInteger)ip.row >= [_visible count]) return nil;
  WAChat *c = [_visible objectAtIndex:ip.row];
  __weak ChatsViewController *ws = self;
  UIContextualAction *u = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:(c.unread > 0 ? WAT(@"Read") : WAT(@"Unread")) handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
    c.unread = c.unread > 0 ? 0 : 1; [UIApplication sharedApplication].applicationIconBadgeNumber = [[WAStore shared] totalUnread]; [[WAStore shared] scheduleSave]; done(YES); [ws reload]; }];
  u.backgroundColor = WA_RGB(10, 132, 255); u.image = [UIImage imageNamed:c.unread > 0 ? @"menu_read" : @"menu_unread"];
  UIContextualAction *p = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:(c.pinned > 0 ? WAT(@"Unpin") : WAT(@"Pin")) handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
    c.pinned = c.pinned > 0 ? 0 : [[NSDate date] timeIntervalSince1970]; [[WAStore shared] scheduleSave]; done(YES); [ws reload]; }];
  p.backgroundColor = WA_RGB(99, 99, 102); p.image = [UIImage imageNamed:c.pinned > 0 ? @"menu_unpin" : @"menu_pin"];
  return [UISwipeActionsConfiguration configurationWithActions:[NSArray arrayWithObjects:u, p, nil]];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip API_AVAILABLE(ios(11.0)) {
  if ((NSUInteger)ip.row >= [_visible count]) return nil;
  WAChat *c = [_visible objectAtIndex:ip.row];
  __weak ChatsViewController *ws = self;
  UIContextualAction *ar = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:(c.archived ? WAT(@"Unarchive") : WAT(@"Archive")) handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
    c.archived = !c.archived; [[WAStore shared] scheduleSave]; done(YES); [ws reload]; }];
  ar.backgroundColor = WA_RGB(10, 132, 255); ar.image = [UIImage imageNamed:@"menu_archive"];
  UIContextualAction *mo = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:WAT(@"More") handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
    done(YES); [ws optionsForChat:c]; }];
  mo.backgroundColor = WA_RGB(99, 99, 102); mo.image = WAGlyph(@"more", 24, [UIColor whiteColor]);
  UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:[NSArray arrayWithObjects:ar, mo, nil]];
  cfg.performsFirstActionWithFullSwipe = YES;
  return cfg;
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
  self.tableView.rowHeight = 72; self.tableView.separatorInset = UIEdgeInsetsMake(0, 84, 0, 0);   // like the Updates list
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
  { WAChat *cc = [[WAStore shared] chatNamed:name create:NO]; UIImage *ph = cc.groupPhoto;           // the real profile picture when we have it
    c.av.image = WARoundImage(ph ? WAThumb(ph, 53) : [WAUI avatarForName:name size:53], 53); }
  c.nm.text = [WAContacts decorate:name];
  BOOL inc = [[e objectForKey:@"incoming"] boolValue], missed = [[e objectForKey:@"missed"] boolValue];
  // whole phrases, so German keeps "Audioanruf" with a capital A
  NSString *kindLine = missed ? (video ? WAT(@"Missed video call") : WAT(@"Missed audio call"))
                              : (inc ? (video ? WAT(@"Incoming video call") : WAT(@"Incoming audio call")) : (video ? WAT(@"Outgoing video call") : WAT(@"Outgoing audio call")));
  if (missed) { c.sub.text = kindLine; c.nm.textColor = WA_RGB(255, 69, 58); }
  else { c.sub.text = dur > 0 ? [NSString stringWithFormat:@"%@ \u2022 %d:%02d", kindLine, dur / 60, dur % 60] : kindLine; c.nm.textColor = [UIColor whiteColor]; }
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
  // The same text to many people at once is the clearest spam signal there is. So: at most 10 people per broadcast,
  // and one message every 20 s, never a burst.
  NSArray *who = [[_sel allObjects] subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)10, [_sel count]))];
  NSUInteger k;
  for (k = 0; k < [who count]; k++) {
    NSString *nm = [who objectAtIndex:k];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(k * 20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      WAChat *ch = [[WAStore shared] chatNamed:nm create:YES]; if (!ch) return;
      ch.archived = NO; [[WAConnection shared] sendMessage:[WAMessage text:t outgoing:YES] inChat:ch];
    });
  }
  if ([_sel count] > 10) [WAUI alert:WAT(@"Per proteggere il tuo account, un broadcast va al massimo a 10 persone (un messaggio ogni 20 secondi).")];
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
  NSString *t = m.text; if (![t length]) t = m.kind == WAKindImage ? ([m isVideo] ? WAT(@"Video") : WAT(@"Foto")) : (m.kind == WAKindAudio ? WAT(@"Messaggio vocale") : WAT(@"Messaggio"));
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
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip { [t deselectRowAtIndexPath:ip animated:YES]; }   // removing: only swipe + button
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
  NSString *rp = [r objectForKey:@"phone"]; { NSString *real = [[WASignal shared] userForLid:rp]; if ([real length]) rp = real; }   // LID -> number
  if (![rp length] && [who hasPrefix:@"+"]) { rp = [who substringFromIndex:1]; NSString *real = [[WASignal shared] userForLid:rp]; if ([real length]) rp = real; }
  UIImage *ph = me ? [WASettings profilePhoto] : [WAStore personPhotoForPhone:rp];
  if (!ph && me) ph = [WAStore personPhotoForPhone:[WASettings string:@"wa_myphone" def:@""]];   // my WhatsApp picture, as under "You"
  NSString *shown = who;                                                           // the name as it is NOW (saved contact > push name > number)
  if (!me && [rp length]) { NSString *cn = [WAContacts nameForPhone:rp]; if (![cn length]) { NSString *pn = [WAContacts pushNameForPhone:rp]; if ([pn length]) cn = [pn hasPrefix:@"~"] ? pn : [@"~" stringByAppendingString:pn]; } if ([cn length]) shown = cn; }
  c.imageView.image = AvatarWithBadge(ph ? ph : [WAUI avatarForName:shown size:48], [r objectForKey:@"emoji"]);
  c.textLabel.text = me ? WAT(@"Tu") : [WAContacts decorate:shown];
  c.detailTextLabel.text = me ? WAT(@"Swipe left to remove") : WAT(@"Reazione");
  c.textLabel.textColor = [UIColor whiteColor]; c.detailTextLabel.textColor = WASecondaryText(); c.backgroundColor = [UIColor blackColor];
  c.accessoryView = nil; c.selectionStyle = UITableViewCellSelectionStyleNone;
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
    NSString *me = [WASettings string:@"wa_myphone" def:@""], *myLid = [me length] ? [[WASignal shared] lidAliasForUser:me] : nil;
    BOOL (^isMe)(NSString *) = ^BOOL(NSString *p) { NSString *r = [[WASignal shared] userForLid:p]; return [me length] && ([p isEqualToString:me] || [r isEqualToString:me] || [p isEqualToString:myLid]); };   // my phone / other Web clients
    NSMutableArray *r = [NSMutableArray array], *d = [NSMutableArray array];
    for (NSString *p in m.readBy) if (!isMe(p)) [r addObject:p];
    for (NSString *p in m.deliveredTo) if (![m.readBy containsObject:p] && !isMe(p)) [d addObject:p];
    _read = r; _deliv = d;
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

#pragma mark - Communities (placeholder tab)

@implementation CommunitiesViewController
- (id)init { self = [super initWithStyle:UITableViewStylePlain]; if (self) self.title = WAT(@"Communities"); return self; }
- (void)viewDidLoad {
  [super viewDidLoad];
  CGFloat w = self.view.bounds.size.width;
  UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 420)]; box.backgroundColor = [UIColor clearColor];
  UIView *art = [[UIView alloc] initWithFrame:CGRectMake((w - 96) / 2, 48, 96, 96)];
  art.layer.backgroundColor = [WA_RGB(16, 56, 36) CGColor]; art.layer.cornerRadius = 26; art.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
  UIImageView *iv = [[UIImageView alloc] initWithImage:[[UIImage imageNamed:@"tab_communities_sel"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
  iv.tintColor = WABrandGreen(); iv.frame = CGRectMake(18, 18, 60, 60); [art addSubview:iv]; [box addSubview:art];
  UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(32, 166, w - 64, 28)]; t.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  t.text = WAT(@"Stay connected with a community"); t.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold]; t.textColor = [UIColor whiteColor]; t.textAlignment = NSTextAlignmentCenter; t.backgroundColor = [UIColor clearColor];
  [box addSubview:t];
  UILabel *d = [[UILabel alloc] initWithFrame:CGRectMake(32, 200, w - 64, 80)]; d.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  d.text = WAT(@"Communities bring members together in topic-based groups, and make it easy to get admin announcements. Any community you're added to will appear here.");
  d.numberOfLines = 0; d.font = [UIFont systemFontOfSize:15]; d.textColor = WASecondaryText(); d.textAlignment = NSTextAlignmentCenter; d.backgroundColor = [UIColor clearColor];
  [box addSubview:d];
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake((w - 200) / 2, 300, 200, 46);
  b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
  b.layer.backgroundColor = [WABrandGreen() CGColor]; b.layer.cornerRadius = 23;
  [b setTitle:WAT(@"New community") forState:UIControlStateNormal]; b.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
  [b setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
  [b addTarget:self action:@selector(notYet) forControlEvents:UIControlEventTouchUpInside];
  [box addSubview:b];
  UIView *hd = WATitleHeader(WAT(@"Communities"), box, w);
  WAHeaderCircle(hd, @"more", -1, NO, self, @selector(notYet));
  self.tableView.tableHeaderView = hd;
  self.tableView.tableFooterView = [[UIView alloc] init];
  self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
  if (@available(iOS 11.0, *)) { self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever; self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways; }
}
- (void)notYet { [WAUI alert:WAT(@"Communities aren't available in WALegacy yet.")]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.navigationController setNavigationBarHidden:YES animated:animated]; WATopShade(self, YES); }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; WATopShade(self, NO); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 0; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip { return [[UITableViewCell alloc] init]; }
@end

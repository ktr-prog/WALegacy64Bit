#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>
#import "ExtraViewControllers.h"
#import "WAIcons.h"
#import <QuartzCore/QuartzCore.h>
#import "WAUI.h"
#import <CommonCrypto/CommonDigest.h>
#import "MediaViewControllers.h"
#import "ListViewControllers.h"
#import "WAPairing.h"
#import "WASignal.h"
#import "AppDelegate.h"
#import <Contacts/Contacts.h>
#import <ContactsUI/ContactsUI.h>

// A picture full screen on black: pinch to zoom, tap to close.
@interface WAFullPhotoViewController : UIViewController <UIScrollViewDelegate> { UIImage *_img; UIScrollView *_sv; UIImageView *_iv; }
- (id)initWithImage:(UIImage *)img;
@end
@implementation WAFullPhotoViewController
- (id)initWithImage:(UIImage *)img { self = [super init]; if (self) { _img = img; self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve; } return self; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor blackColor];
  _sv = [[UIScrollView alloc] initWithFrame:self.view.bounds];
  _sv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _sv.delegate = self; _sv.minimumZoomScale = 1; _sv.maximumZoomScale = 4; _sv.showsVerticalScrollIndicator = _sv.showsHorizontalScrollIndicator = NO;
  _iv = [[UIImageView alloc] initWithImage:_img]; _iv.frame = _sv.bounds; _iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _iv.contentMode = UIViewContentModeScaleAspectFit;
  [_sv addSubview:_iv]; [self.view addSubview:_sv];
  [self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)sv { return _iv; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [[UIApplication sharedApplication] setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade]; }   // full screen: no clock/battery bar (the app manages the status bar itself)
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationFade]; }
@end

#pragma mark - Contact info

@interface ContactInfoViewController () <UIActionSheetDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIAlertViewDelegate, CNContactViewControllerDelegate> {
  UIPopoverController *_pop;
}
@end

#import <objc/runtime.h>
static char kWAStThumbKey;
static UIImage *WAStatusThumb(UIImage *im) {
  const CGFloat S = 44;
  if (!im) return [WAUI avatarForName:@"?" size:S];
  UIImage *t = objc_getAssociatedObject(im, &kWAStThumbKey); if (t) return t;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(S, S), NO, [UIScreen mainScreen].scale);
  CGSize is = im.size; CGFloat sc = MAX(S / MAX(is.width, 1), S / MAX(is.height, 1));       // aspect-fill, centred crop
  [im drawInRect:CGRectMake((S - is.width * sc) / 2, (S - is.height * sc) / 2, is.width * sc, is.height * sc)];
  t = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  if (t) objc_setAssociatedObject(im, &kWAStThumbKey, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return t ? t : im;
}
@implementation ContactInfoViewController {
  WAChat *_chat;
}

- (id)initWithChat:(WAChat *)chat {
  self = [super initWithStyle:UITableViewStyleGrouped];
  if (self) { _chat = chat; self.title = chat.isGroup ? WAT(@"Info gruppo") : WAT(@"Info contatto"); self.hidesBottomBarWhenPushed = YES; }
  return self;
}

- (NSString *)phoneDigits {
  NSMutableString *d = [NSMutableString string]; NSString *p = _chat.phone;
  if (![p length]) p = [WAPairing recipientUserForChatName:_chat.name];
  for (NSUInteger i = 0; i < [p length]; i++) { unichar ch = [p characterAtIndex:i]; if (ch >= '0' && ch <= '9') [d appendFormat:@"%C", ch]; }
  return d;
}
- (void)notifySwitch:(UISwitch *)sw { [WAPairing setNotifyOnline:sw.on forPhone:[self phoneDigits]]; }
- (void)aboutChanged { [self.tableView reloadData]; }
- (NSString *)phone {
  if ([_chat.phone length]) return [@"+" stringByAppendingString:_chat.phone];
  for (NSDictionary *d in [WAContacts cached]) if ([[d objectForKey:@"name"] isEqualToString:_chat.name]) return [d objectForKey:@"phone"];
  return @"";
}

// A dark tile: the green icon over a small label (iOS contact card).
- (UIButton *)actionButton:(NSString *)title icon:(int)icon frame:(CGRect)f action:(SEL)sel {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
  b.frame = f; b.backgroundColor = WA_RGB(28, 28, 30); b.layer.cornerRadius = 12; b.clipsToBounds = YES;
  UIImage *g = icon == 1 ? WAGlyph(@"video", 24, WAGreen()) : [[WAIcons actionGlyph:icon] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
  UIImageView *iv = [[UIImageView alloc] initWithImage:g]; iv.tintColor = WAGreen(); iv.contentMode = UIViewContentModeCenter;
  iv.frame = CGRectMake(0, 10, f.size.width, 24); iv.autoresizingMask = UIViewAutoresizingFlexibleWidth; iv.tag = 1; [b addSubview:iv];
  UILabel *l = [[UILabel alloc] init]; l.text = title; l.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]; l.textColor = WAGreen();
  l.textAlignment = NSTextAlignmentCenter; l.backgroundColor = [UIColor clearColor]; l.tag = 2;
  l.frame = CGRectMake(0, 38, f.size.width, 16); l.autoresizingMask = UIViewAutoresizingFlexibleWidth; [b addSubview:l];
  b.autoresizesSubviews = YES;
  [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
  return b;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  // a contact card like iOS: the round picture, the name and number centred, a row of dark tiles for call, video, mute
  CGFloat W = self.view.bounds.size.width;
  UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 290)];
  h.tag = 9000; h.backgroundColor = [UIColor blackColor];
  UIImage *pic = _chat.groupPhoto;
  if (!pic && [[self phoneDigits] length]) pic = [WAStore personPhotoForPhone:[self phoneDigits]];
  if (!pic) pic = [WAUI avatarForName:_chat.name size:112];
  UIImageView *iv = [[UIImageView alloc] initWithImage:pic];
  iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 56;
  iv.tag = 9001; [h addSubview:iv];
  iv.userInteractionEnabled = YES;                                               // tap the picture: full screen
  [iv addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(photoTapped)]];
  UILabel *n = [[UILabel alloc] init];
  n.tag = 9003; n.font = [UIFont systemFontOfSize:26 weight:UIFontWeightSemibold]; n.text = _chat.name; n.textAlignment = NSTextAlignmentCenter;
  n.backgroundColor = [UIColor clearColor]; n.textColor = [UIColor whiteColor]; n.adjustsFontSizeToFitWidth = YES; n.minimumScaleFactor = 0.6f;
  [h addSubview:n];
  UILabel *sub = [[UILabel alloc] init];
  sub.tag = 9004; sub.font = [UIFont systemFontOfSize:15]; sub.backgroundColor = [UIColor clearColor]; sub.textAlignment = NSTextAlignmentCenter;
  sub.textColor = WASecondaryText();
  sub.text = _chat.isGroup ? [NSString stringWithFormat:WAT(@"%lu partecipanti"), (unsigned long)[_chat.members count]] : ([[self phone] length] ? [self phone] : @"");
  [h addSubview:sub];
  [h addSubview:[self actionButton:WAT(@"Call") icon:0 frame:CGRectZero action:@selector(callTapped)]];
  [h addSubview:[self actionButton:WAT(@"Video") icon:1 frame:CGRectZero action:@selector(videoTapped)]];
  [h addSubview:[self actionButton:_chat.muted ? WAT(@"Unmute") : WAT(@"Mute") icon:2 frame:CGRectZero action:@selector(muteTapped:)]];
  { int bt = 9011; for (UIView *v in [h subviews]) if ([v isKindOfClass:[UIButton class]]) v.tag = bt++; }
  [self layoutCard:h width:W];
  self.tableView.tableHeaderView = h;
  if (!_chat.isGroup) {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(aboutChanged) name:WAPresenceChanged object:nil];
    [[WAPairing live] fetchAboutOf:[self phoneDigits]];
  }
}
// The header is built before the table has its final width (the iPad detail pane is narrower), and autoresizing used to squash the three buttons to a negative width:
// every frame is therefore recomputed from the real width.
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  UIView *h = self.tableView.tableHeaderView; if (!h || h.tag != 9000) return;
  CGFloat W = self.tableView.bounds.size.width;
  if (W < 50 || fabs(h.frame.size.width - W) < 0.5) return;
  [self layoutCard:h width:W];
  self.tableView.tableHeaderView = h;
}
- (void)layoutCard:(UIView *)h width:(CGFloat)W {
  h.frame = CGRectMake(0, 0, W, 290);
  [h viewWithTag:9001].frame = CGRectMake(floorf((W - 112) / 2), 14, 112, 112);
  [h viewWithTag:9003].frame = CGRectMake(20, 136, W - 40, 32);
  [h viewWithTag:9004].frame = CGRectMake(20, 170, W - 40, 20);
  CGFloat bw = floorf((W - 16 * 2 - 8 * 2) / 3), by = 206;
  for (int i = 0; i < 3; i++) { UIView *b = [h viewWithTag:9011 + i]; b.frame = CGRectMake(16 + i * (bw + 8), by, bw, 64); }
}
// grouped rows on dark grey cards
- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)c forRowAtIndexPath:(NSIndexPath *)ip {
  c.backgroundColor = WA_RGB(28, 28, 30);
  if (!c.selectedBackgroundView) { UIView *sv = [[UIView alloc] init]; sv.backgroundColor = WA_RGB(44, 44, 46); c.selectedBackgroundView = sv; }
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)photoTapped {
  UIImage *pic = [WAStore fullPhotoForChat:_chat phone:[self phoneDigits]];     // full size from the file
  if (!pic) pic = _chat.groupPhoto;
  if (!pic && [[self phoneDigits] length]) pic = [WAStore personPhotoForPhone:[self phoneDigits]];
  if (!pic) return;                                                             // only a monogram: nothing to enlarge
  [self presentViewController:[[WAFullPhotoViewController alloc] initWithImage:pic] animated:YES completion:nil];
}

// The phone number: save it to the phone's contacts (new or existing), call it, or copy it.
- (void)phoneTapped {
  NSString *ph = [self phone]; if (![ph length]) return;
  UIAlertController *ac = [UIAlertController alertControllerWithTitle:ph message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  __weak ContactInfoViewController *ws = self;
  [ac addAction:[UIAlertAction actionWithTitle:WAT(@"Neuen Kontakt erstellen") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [ws saveContact:NO]; }]];
  [ac addAction:[UIAlertAction actionWithTitle:WAT(@"Zu Kontakt hinzuf\u00fcgen") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [ws saveContact:YES]; }]];
  [ac addAction:[UIAlertAction actionWithTitle:WAT(@"Anrufen") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
    NSString *d = [[ph componentsSeparatedByCharactersInSet:[[NSCharacterSet characterSetWithCharactersInString:@"+0123456789"] invertedSet]] componentsJoinedByString:@""];
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"tel:" stringByAppendingString:d]]]; }]];
  [ac addAction:[UIAlertAction actionWithTitle:WAT(@"Kopieren") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [UIPasteboard generalPasteboard].string = ph; }]];
  [ac addAction:[UIAlertAction actionWithTitle:WAT(@"Annulla") style:UIAlertActionStyleCancel handler:nil]];
  if (ac.popoverPresentationController) { ac.popoverPresentationController.sourceView = self.view; ac.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, 300, 1, 1); }
  [self presentViewController:ac animated:YES completion:nil];
}
- (void)saveContact:(BOOL)existing {
  NSString *ph = [self phone];
  CNMutableContact *ct = [[CNMutableContact alloc] init];
  ct.phoneNumbers = [NSArray arrayWithObject:[CNLabeledValue labeledValueWithLabel:CNLabelPhoneNumberMobile value:[CNPhoneNumber phoneNumberWithStringValue:ph]]];
  NSString *nm = [_chat.name stringByReplacingOccurrencesOfString:@"~" withString:@""];
  if ([nm length] && ![nm hasPrefix:@"+"]) {
    NSRange sp = [nm rangeOfString:@" "];
    if (sp.location == NSNotFound) ct.givenName = nm; else { ct.givenName = [nm substringToIndex:sp.location]; ct.familyName = [nm substringFromIndex:sp.location + 1]; }
  }
  CNContactViewController *cv = existing ? [CNContactViewController viewControllerForUnknownContact:ct] : [CNContactViewController viewControllerForNewContact:ct];
  cv.delegate = self; cv.contactStore = [[CNContactStore alloc] init]; cv.allowsActions = NO;
  if (existing) { cv.allowsEditing = YES; [self.navigationController pushViewController:cv animated:YES]; return; }
  UINavigationController *nc = [[UINavigationController alloc] initWithRootViewController:cv];
  [self presentViewController:nc animated:YES completion:nil];
}
- (void)contactViewController:(CNContactViewController *)vc didCompleteWithContact:(CNContact *)contact {
  if (vc.presentingViewController) [vc dismissViewControllerAnimated:YES completion:nil];
  if (contact) [WAContacts load:^(NSArray *c) { [[WAStore shared] refreshNames]; }];        // the new name shows in the chats
}

- (void)callTapped { [WAUI alert:WAT(@"Le chiamate vocali e video non sono ancora supportate: rispondi o chiama dal telefono.")]; }
- (void)videoTapped { [WAUI alert:WAT(@"Le chiamate vocali e video non sono ancora supportate: rispondi o chiama dal telefono.")]; }
- (void)muteTapped:(UIButton *)b {
  _chat.muted = !_chat.muted;
  ((UILabel *)[b viewWithTag:2]).text = _chat.muted ? WAT(@"Unmute") : WAT(@"Mute");
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}

// Sections: 0 participants / info, 1 All Media + Archive, 2 Block
- (BOOL)realGroup { return _chat.isGroup && [_chat.groupJid length]; }
- (NSInteger)baseSections { return _chat.isGroup ? ([self realGroup] ? 3 : 2) : 3; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return [self baseSections]; }          // one look: no bubble colours
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
  if (s == [self baseSections]) return 2;
  if (s == 0) return _chat.isGroup ? MAX(1, [_chat.members count]) + ([self realGroup] ? 1 : 0) : 2;   // (no "notify me when online": that is what last-seen trackers do)
  if (s == 1) return 2;                                                        // All Media, Archive (one look: no wallpaper)
  return 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return (s == 0 && _chat.isGroup) ? WAT(@"Partecipanti") : nil; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
  c.textLabel.font = [UIFont boldSystemFontOfSize:16];
  NSInteger s = ip.section, r = ip.row;
  if (s == [self baseSections]) {
    BOOL o = r == 0; int ci = [WAUI chatBubbleIndex:_chat.chatId outgoing:o];
    c.textLabel.text = o ? WAT(@"Colore mie bolle") : WAT(@"Colore bolle ricevute");
    c.detailTextLabel.text = ci >= 0 ? [[WAUI bubbleColorNames] objectAtIndex:ci] : WAT(@"Predefinito");
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; return c;
  }
  if (s == 0) {
    if (_chat.isGroup && [self realGroup] && r >= (NSInteger)[_chat.members count]) {
      c.textLabel.text = WAT(@"Aggiungi partecipante"); c.textLabel.textColor = WAGreen(); c.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
      UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0); [WA_RGB(44, 44, 46) setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 40, 40)] fill];
      [WAGlyph(@"plus", 18, WAGreen()) drawInRect:CGRectMake(11, 11, 18, 18)]; c.imageView.image = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
      c.selectionStyle = UITableViewCellSelectionStyleDefault; return c; }
    if (_chat.isGroup) {
      { NSString *nm = [_chat.members count] ? [_chat.members objectAtIndex:r] : nil;
        NSString *ph = r < (NSInteger)[_chat.memberPhones count] ? [_chat.memberPhones objectAtIndex:r] : nil;
        NSString *saved = nil;
        if ([ph length]) { NSString *d = [[ph componentsSeparatedByString:@"@"] firstObject]; d = [[d componentsSeparatedByString:@":"] firstObject]; saved = [WAContacts nameForPhone:d]; }   // saved since the group was loaded
        c.textLabel.text = nm ? ([saved length] ? saved : [WAContacts decorate:nm]) : WAT(@"Nessun partecipante"); }
      if ([_chat.members count]) {
        NSString *ph = (NSInteger)[_chat.memberPhones count] > r ? [_chat.memberPhones objectAtIndex:r] : @"";
        if (r == 0) ph = [WASettings string:@"wa_myphone" def:@""];
        UIImage *pic = [ph length] ? [WAStore personPhotoForPhone:ph] : nil;
        if (r == 0 && !pic) pic = [WASettings profilePhoto];
        if (!pic) pic = [WAUI avatarForName:[_chat.members objectAtIndex:r] size:80];
        // round pictures drawn into the image itself (a corner radius on the cell's image view is lost when the cell re-lays out)
        { UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0); [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 40, 40)] addClip];
          CGSize ps = pic.size; CGFloat k = MAX(40 / MAX(ps.width, 1), 40 / MAX(ps.height, 1));
          [pic drawInRect:CGRectMake((40 - ps.width * k) / 2, (40 - ps.height * k) / 2, ps.width * k, ps.height * k)];
          c.imageView.image = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); }
        c.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        if (r == 0) { c.detailTextLabel.text = WAT(@"You"); c.detailTextLabel.textColor = WASecondaryText(); }
        if (r > 0 && [ph length]) { c.detailTextLabel.text = nil; c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; c.selectionStyle = UITableViewCellSelectionStyleDefault; return c; }
      }
    }
    else if (r == 0) {
      NSString *ab = [WAPairing aboutForPhone:[self phoneDigits]];
      c.textLabel.text = WAT(@"Info");
      c.detailTextLabel.text = ab ? ([ab length] ? ab : @"—") : WAT(@"Carico\u2026");
      c.detailTextLabel.lineBreakMode = NSLineBreakByTruncatingTail; c.detailTextLabel.font = [UIFont systemFontOfSize:14];
      if ([ab length]) c.selectionStyle = UITableViewCellSelectionStyleBlue; else c.selectionStyle = UITableViewCellSelectionStyleNone;
      return c;
    }
    else if (r == 1) { c.textLabel.text = WAT(@"Telefono"); c.detailTextLabel.text = [[self phone] length] ? [self phone] : @"—"; c.detailTextLabel.textColor = WAGreen(); c.selectionStyle = UITableViewCellSelectionStyleDefault; }
    else {
      c.textLabel.text = WAT(@"Avvisami quando è online"); c.textLabel.font = [UIFont boldSystemFontOfSize:15];
      UISwitch *sw = [[UISwitch alloc] init]; sw.on = [WAPairing notifyOnlineForPhone:[self phoneDigits]];
      [sw addTarget:self action:@selector(notifySwitch:) forControlEvents:UIControlEventValueChanged]; c.accessoryView = sw;
    }
    c.selectionStyle = UITableViewCellSelectionStyleNone;
  } else if (s == 1 && r == 0) {
    NSInteger n = 0;
    for (WAMessage *m in _chat.messages) if (m.kind == WAKindImage) n++;
    c.textLabel.text = WAT(@"All Media");
    c.detailTextLabel.text = [NSString stringWithFormat:@"%ld", (long)n];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  } else if (s == 1 && r == 2) {
    c.textLabel.text = WAT(@"Sfondo chat");
    c.detailTextLabel.text = [WASettings chatWallpaperForId:_chat.chatId] ? WAT(@"Personalizzato") : WAT(@"Predefinito");
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  } else if (s == 1 && r == 3) {
    c.textLabel.text = WAT(@"Ripristina sfondo predefinito");
    c.textLabel.textColor = WA_RGB(200, 40, 30);
  } else if (s == 1) {
    c.textLabel.text = _chat.archived ? WAT(@"Unarchive") : WAT(@"Archive");
    c.textLabel.textColor = WA_RGB(56, 84, 135);
  } else if (s == 2 && _chat.isGroup) {
    c.textLabel.text = WAT(@"Esci dal gruppo"); c.textLabel.textColor = WA_RGB(200, 40, 30);
  } else {
    c.textLabel.text = WAT(@"Blocca contatto");
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = [WASettings isChatBlocked:_chat];
    [sw addTarget:self action:@selector(block:) forControlEvents:UIControlEventValueChanged];
    c.accessoryView = sw; c.selectionStyle = UITableViewCellSelectionStyleNone;
  }
  return c;
}

- (void)alertView:(UIAlertView *)av clickedButtonAtIndex:(NSInteger)i {
  if (i == av.cancelButtonIndex) return;
  [[WAPairing live] groupLeave:_chat.groupJid];
  [self.navigationController popToRootViewControllerAnimated:YES];
}

- (void)block:(UISwitch *)sw { [WASettings setBlocked:sw.on name:_chat.name phone:_chat.phone]; }

- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
  return (ip.section == 0 && _chat.isGroup && ip.row < (NSInteger)[_chat.members count]) ? 54 : 44;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (ip.section == [self baseSections]) {
    UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:ip.row == 0 ? WAT(@"Colore mie bolle") : WAT(@"Colore bolle ricevute") delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    [as addButtonWithTitle:WAT(@"Predefinito")]; for (NSString *n in [WAUI bubbleColorNames]) [as addButtonWithTitle:n];
    as.cancelButtonIndex = [as addButtonWithTitle:WAT(@"Annulla")]; as.tag = 5500 + (int)ip.row;
    [as showInView:self.view]; return;
  }
  if (ip.section == 1 && ip.row == 2) { [self.navigationController pushViewController:[[WAWallpaperViewController alloc] initWithChatId:_chat.chatId] animated:YES]; return; }
  if (ip.section == 0 && !_chat.isGroup && ip.row == 1) { [self phoneTapped]; return; }
  if (ip.section == 0 && !_chat.isGroup && ip.row == 0) {                      // read the whole Info text
    NSString *ab = [WAPairing aboutForPhone:[self phoneDigits]];
    if ([ab length]) { UIAlertView *av = [[UIAlertView alloc] initWithTitle:_chat.name message:ab delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil]; [av show]; }
    return;
  }
  if (ip.section == 0 && _chat.isGroup && ip.row > 0 && ip.row < (NSInteger)[_chat.memberPhones count]) {       // private chat with a participant
    NSString *ph = [_chat.memberPhones objectAtIndex:ip.row];
    if ([ph length]) {
      WAChat *dest = [[WAStore shared] chatForPhone:ph create:YES];
      if (dest) { dest.archived = NO; [(AppDelegate *)[UIApplication sharedApplication].delegate pushChat:dest]; }
      return;
    }
  }
  if (ip.section == 0 && [self realGroup] && ip.row >= (NSInteger)[_chat.members count]) {
    ContactsViewController *cv = [[ContactsViewController alloc] init];
    NSString *gj = _chat.groupJid;
    cv.pickHandler = ^(NSDictionary *d) {
      NSString *ph = [WAPairing recipientUserForChatName:[d objectForKey:@"name"]];
      if (![ph length]) { [WAUI alert:WAT(@"Numero non valido.")]; return; }
      [[WAPairing live] groupAdd:[NSArray arrayWithObject:ph] to:gj];
      [WAUI alert:WAT(@"Richiesta inviata. L\u2019elenco si aggiorna a breve.")];
    };
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:cv] animated:YES completion:nil];
    return;
  }
  if (ip.section == 2 && _chat.isGroup) {
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:WAT(@"Esci dal gruppo") message:WAT(@"Vuoi davvero uscire da questo gruppo?") delegate:self cancelButtonTitle:WAT(@"Annulla") otherButtonTitles:WAT(@"Esci"), nil];
    [av show];
    return;
  }
  if (ip.section == 1 && ip.row == 0) {
    [self.navigationController pushViewController:[[ChatMediaViewController alloc] initWithChat:_chat] animated:YES];
  } else if (ip.section == 1 && ip.row == 1) {
    _chat.archived = !_chat.archived;
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
    [t reloadData];
  } else if (ip.section == 1 && ip.row == 2) {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) { [WAUI alert:WAT(@"Libreria foto non disponibile.")]; return; }
    UIImagePickerController *p = [[UIImagePickerController alloc] init];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary; p.delegate = self;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
      _pop = [[UIPopoverController alloc] initWithContentViewController:p];
      [_pop presentPopoverFromRect:[t rectForRowAtIndexPath:ip] inView:t permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
    } else [self presentViewController:p animated:YES completion:nil];
  } else if (ip.section == 1 && ip.row == 3) {
    [WASettings setChatWallpaper:nil forId:_chat.chatId];
    [t reloadData];
  }
}

- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  UIImage *img = [info objectForKey:UIImagePickerControllerOriginalImage];
  if (img) [WASettings setChatWallpaper:[WAUI scaled:img max:960] forId:_chat.chatId];
  if (_pop) { [_pop dismissPopoverAnimated:YES]; _pop = nil; } else [self dismissViewControllerAnimated:YES completion:nil];
  [self.tableView reloadData];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p {
  if (_pop) { [_pop dismissPopoverAnimated:YES]; _pop = nil; } else [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)i {
  if (s.tag != 5500 && s.tag != 5501) return;
  if (i == s.cancelButtonIndex) return;
  [WAUI setChatBubbleIndex:(int)i - 1 outgoing:s.tag == 5500 forChat:_chat.chatId];
  [self.tableView reloadData];
}
@end

#pragma mark - Wallpapers

static NSArray *WPNames(void) { return [NSArray arrayWithObjects:WAT(@"Classico"), WAT(@"Menta"), WAT(@"Cielo"), WAT(@"Notte"), WAT(@"Lavanda"), WAT(@"Tramonto"), WAT(@"Foresta"), WAT(@"Grafite"), nil]; }

// built-in wallpapers, drawn in code (two-colour gradient + soft doodle dots)
static UIImage *WPDraw(int i, CGSize sz) {
  static const int cols[8][6] = {{236, 228, 214, 224, 214, 196}, {214, 240, 226, 176, 220, 196}, {200, 226, 246, 150, 190, 232}, {24, 32, 56, 8, 12, 28},
                                 {228, 218, 244, 190, 172, 224}, {255, 190, 120, 214, 90, 120}, {44, 96, 70, 16, 44, 30}, {120, 124, 130, 70, 72, 78}};
  UIGraphicsBeginImageContextWithOptions(sz, YES, 1);
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGFloat comp[8] = {cols[i][0] / 255.0, cols[i][1] / 255.0, cols[i][2] / 255.0, 1, cols[i][3] / 255.0, cols[i][4] / 255.0, cols[i][5] / 255.0, 1};
  CGGradientRef g = CGGradientCreateWithColorComponents(cs, comp, NULL, 2);
  CGContextDrawLinearGradient(c, g, CGPointMake(0, 0), CGPointMake(sz.width * 0.4, sz.height), 0);
  CGGradientRelease(g); CGColorSpaceRelease(cs);
  BOOL dark = (i == 3 || i == 6 || i == 7);
  [[UIColor colorWithWhite:dark ? 1 : 0 alpha:dark ? 0.07 : 0.05] setFill];
  CGFloat step = 44; int row = 0;
  for (CGFloat y = 14; y < sz.height; y += step, row++)
    for (CGFloat x = (row % 2) ? 36 : 14; x < sz.width; x += step) {
      switch ((row + (int)(x / step)) % 3) {
        case 0: CGContextFillEllipseInRect(c, CGRectMake(x, y, 9, 9)); break;
        case 1: CGContextFillRect(c, CGRectMake(x, y + 3, 11, 3)); CGContextFillRect(c, CGRectMake(x + 4, y - 1, 3, 11)); break;
        default: { UIBezierPath *p = [UIBezierPath bezierPath]; [p moveToPoint:CGPointMake(x, y + 9)]; [p addLineToPoint:CGPointMake(x + 5, y)]; [p addLineToPoint:CGPointMake(x + 10, y + 9)]; [p closePath]; [p fill]; }
      }
    }
  UIImage *im = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return im;
}

@interface WAWallpaperViewController () <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end
@implementation WAWallpaperViewController {
  NSString *_cid; UIPopoverController *_pop;
}
- (id)initWithChatId:(NSString *)chatId { self = [super initWithStyle:UITableViewStyleGrouped]; if (self) { _cid = chatId; self.title = WAT(@"Sfondo chat"); } return self; }
- (NSString *)key { return [_cid length] ? _cid : @"globaldefault"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 2 : 8; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 1 ? WAT(@"Sfondi predefiniti") : nil; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1 ? 76 : 44; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.font = [UIFont boldSystemFontOfSize:16];
  if (ip.section == 0) {
    c.textLabel.text = ip.row == 0 ? WAT(@"Scegli dalla libreria foto\u2026") : WAT(@"Nessuno (sfondo classico)");
    c.textLabel.textColor = ip.row == 0 ? WA_RGB(56, 84, 135) : WA_RGB(200, 40, 30);
  } else {
    c.textLabel.text = [WPNames() objectAtIndex:ip.row];
    c.imageView.image = WPDraw((int)ip.row, CGSizeMake(54, 72)); c.imageView.layer.borderWidth = 1; c.imageView.layer.borderColor = [[UIColor colorWithWhite:0.5 alpha:0.6] CGColor];
  }
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (ip.section == 1) {
    [WASettings setChatWallpaper:WPDraw((int)ip.row, CGSizeMake(320, 480)) forId:[self key]];
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
    [self.navigationController popViewControllerAnimated:YES];
  } else if (ip.row == 1) {
    [WASettings setChatWallpaper:nil forId:[self key]];
    [self.navigationController popViewControllerAnimated:YES];
  } else {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) { [WAUI alert:WAT(@"Libreria foto non disponibile.")]; return; }
    UIImagePickerController *p = [[UIImagePickerController alloc] init];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary; p.delegate = self;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
      _pop = [[UIPopoverController alloc] initWithContentViewController:p];
      [_pop presentPopoverFromRect:[t rectForRowAtIndexPath:ip] inView:t permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
    } else [self presentViewController:p animated:YES completion:nil];
  }
}
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  UIImage *img = [info objectForKey:UIImagePickerControllerOriginalImage];
  if (img) [WASettings setChatWallpaper:[WAUI scaled:img max:960] forId:[self key]];
  if (_pop) { [_pop dismissPopoverAnimated:YES]; _pop = nil; } else [self dismissViewControllerAnimated:YES completion:nil];
  [self.navigationController popViewControllerAnimated:YES];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p {
  if (_pop) { [_pop dismissPopoverAnimated:YES]; _pop = nil; } else [self dismissViewControllerAnimated:YES completion:nil];
}
@end

#pragma mark - Chat media

@implementation ChatMediaViewController {
  WAChat *_chat;
  NSMutableArray *_imgs;
}

- (id)initWithChat:(WAChat *)chat {
  UICollectionViewFlowLayout *l = [[UICollectionViewFlowLayout alloc] init];
  l.itemSize = CGSizeMake(76, 76); l.minimumInteritemSpacing = 2; l.minimumLineSpacing = 2;
  l.sectionInset = UIEdgeInsetsMake(2, 2, 2, 2);
  self = [super initWithCollectionViewLayout:l];
  if (self) { _chat = chat; self.title = WAT(@"Media condivisi"); }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.collectionView.backgroundColor = [WAUI linen];
  [self.collectionView registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"i"];
  _imgs = [NSMutableArray array];
  for (WAMessage *m in _chat.messages) if (m.kind == WAKindImage) { [m ensureImage]; if (m.image) [_imgs addObject:m.image]; }
}

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s { return [_imgs count]; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
  UICollectionViewCell *c = [cv dequeueReusableCellWithReuseIdentifier:@"i" forIndexPath:ip];
  UIImageView *iv = (UIImageView *)[c.contentView viewWithTag:7];
  if (!iv) {
    iv = [[UIImageView alloc] initWithFrame:c.contentView.bounds];
    iv.tag = 7; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES;
    [c.contentView addSubview:iv];
  }
  iv.image = [_imgs objectAtIndex:ip.item];
  return c;
}
- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip {
  PhotoViewerViewController *v = [[PhotoViewerViewController alloc] initWithImage:[_imgs objectAtIndex:ip.item]];
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
}
@end

#pragma mark - Status / stories

@interface StatusStoriesViewController () <UIActionSheetDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end


// Status pictures are always 3:4 (720x960): the photo is fitted in the middle on black, so it looks the same on every phone.
static UIImage *StatusFrame34(UIImage *im) {
  CGSize T = CGSizeMake(720, 960);
  UIGraphicsBeginImageContextWithOptions(T, YES, 1);
  [[UIColor blackColor] setFill]; UIRectFill(CGRectMake(0, 0, T.width, T.height));
  CGFloat sc = MIN(T.width / im.size.width, T.height / im.size.height);
  CGSize d = CGSizeMake(floorf(im.size.width * sc), floorf(im.size.height * sc));
  [im drawInRect:CGRectMake(floorf((T.width - d.width) / 2), floorf((T.height - d.height) / 2), d.width, d.height)];
  UIImage *r = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return r ? r : im;
}

// A status in the list: the picture in a circle inside a ring, green while there is something unseen, grey after.
static UIImage *StatusRing(UIImage *pic, BOOL seen, BOOL plus) {
  CGFloat S = 56;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(S, S), NO, 0);
  if (!plus) {
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(1.5f, 1.5f, S - 3, S - 3)]; ring.lineWidth = 2.5f;
    [(seen ? WA_RGB(72, 72, 74) : WABrandGreen()) setStroke]; [ring stroke];
  }
  CGRect in = plus ? CGRectMake(2, 2, S - 4, S - 4) : CGRectMake(5, 5, S - 10, S - 10);
  CGContextSaveGState(UIGraphicsGetCurrentContext());
  [[UIBezierPath bezierPathWithOvalInRect:in] addClip];
  if (pic) { CGFloat k = MAX(in.size.width / pic.size.width, in.size.height / pic.size.height); CGSize d = CGSizeMake(pic.size.width * k, pic.size.height * k);
    [pic drawInRect:CGRectMake(CGRectGetMidX(in) - d.width / 2, CGRectGetMidY(in) - d.height / 2, d.width, d.height)]; }
  else { [WA_RGB(58, 58, 60) setFill]; UIRectFill(in); }
  CGContextRestoreGState(UIGraphicsGetCurrentContext());
  if (plus) {                                                                       // "add": a green + badge at the corner
    [[UIColor blackColor] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(S - 22, S - 22, 22, 22)] fill];
    [WABrandGreen() setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(S - 20, S - 20, 18, 18)] fill];
    UIBezierPath *p = [UIBezierPath bezierPath]; [p moveToPoint:CGPointMake(S - 11, S - 16)]; [p addLineToPoint:CGPointMake(S - 11, S - 6)];
    [p moveToPoint:CGPointMake(S - 16, S - 11)]; [p addLineToPoint:CGPointMake(S - 6, S - 11)]; p.lineWidth = 2; p.lineCapStyle = kCGLineCapRound;
    [[UIColor whiteColor] setStroke]; [p stroke];
  }
  UIImage *r = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return r;
}

static NSString *StatusAgo(NSDate *d);
@implementation StatusStoriesViewController {
  NSArray *_mine, *_others;
  UIPopoverController *_pop;
}

- (id)init {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) self.title = WAT(@"Updates");
  return self;
}

// WhatsApp's Updates header: ⋯, the big title, "Status" with camera and pencil buttons, and the "Add status" card.
- (void)buildHeader {
  CGFloat w = self.view.bounds.size.width;
  UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 56 + 64 + 20)]; box.backgroundColor = [UIColor clearColor];
  UILabel *st = [[UILabel alloc] initWithFrame:CGRectMake(16, 20, w - 120, 24)];
  st.text = WAT(@"Status"); st.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold]; st.textColor = [UIColor whiteColor]; st.backgroundColor = [UIColor clearColor];
  [box addSubview:st];
  UIControl *card = [[UIControl alloc] initWithFrame:CGRectMake(16, 56, w - 32, 64)];
  card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  card.layer.backgroundColor = [WA_RGB(30, 30, 32) CGColor]; card.layer.cornerRadius = 22;
  [card addTarget:self action:@selector(cardTap) forControlEvents:UIControlEventTouchUpInside];
  [card addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(cardHold:)]];
  BOOL has = [_mine count] > 0;
  WAStatus *last = [_mine lastObject];
  UIImage *me = [WASettings profilePhoto];
  UIImage *pic = has ? last.image : (me ? me : [WAUI avatarForName:[WASettings string:@"wa_myname" def:@"?"] size:52]);
  UIImageView *av = [[UIImageView alloc] initWithImage:StatusRing(pic, NO, !has)];
  av.frame = CGRectMake(10, 9, 46, 46); [card addSubview:av];
  UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(66, 13, w - 32 - 78, 20)];
  t.text = has ? WAT(@"My status") : WAT(@"Add status"); t.font = [UIFont systemFontOfSize:15.5f weight:UIFontWeightSemibold]; t.textColor = [UIColor whiteColor]; t.backgroundColor = [UIColor clearColor];
  UILabel *d = [[UILabel alloc] initWithFrame:CGRectMake(66, 33, w - 32 - 78, 18)];
  d.text = has ? [NSString stringWithFormat:@"%@ \u00b7 %@", ([_mine count] == 1 ? WAT(@"1 update") : [NSString stringWithFormat:WAT(@"%lu updates"), (unsigned long)[_mine count]]), StatusAgo(last.date)] : WAT(@"Disappears after 24 hours");
  d.font = [UIFont systemFontOfSize:13.5f]; d.textColor = WASecondaryText(); d.backgroundColor = [UIColor clearColor];
  t.userInteractionEnabled = d.userInteractionEnabled = av.userInteractionEnabled = NO;
  [card addSubview:t]; [card addSubview:d];
  [box addSubview:card];
  UIView *hd = WATitleHeader(WAT(@"Updates"), box, w);
  WAHeaderCircle(hd, @"more", -1, NO, self, @selector(moreMenu:));
  self.tableView.tableHeaderView = hd;
}
- (void)cardTap {
  if ([_mine count]) { StatusPlayerViewController *pv = [[StatusPlayerViewController alloc] initWithStatuses:_mine startIndex:0]; [self presentViewController:pv animated:YES completion:nil]; return; }
  [self addFromCamera];
}
- (void)cardHold:(UILongPressGestureRecognizer *)g {
  if (g.state != UIGestureRecognizerStateBegan || ![_mine count]) return;
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect a = [host convertRect:g.view.frame fromView:g.view.superview];
  __weak StatusStoriesViewController *ws = self;
  WAShowGlassMenu(host, CGRectMake(CGRectGetMidX(a), CGRectGetMaxY(a) - 20, 10, 20), [NSArray arrayWithObjects:WAT(@"Add status"), WAT(@"Delete my status"), nil], ^(NSInteger i) {
    StatusStoriesViewController *ss = ws; if (!ss) return;
    if (i == 0) { [ss addFromCamera]; return; }
    for (WAStatus *x in [ss->_mine copy]) [[WAStatusStore shared] deleteStatus:x];
    [ss rebuildStatuses];
  });
}
- (void)moreMenu:(UIButton *)sender {
  UIView *host = self.tabBarController.view ? self.tabBarController.view : self.view;
  CGRect a = [host convertRect:sender.frame fromView:sender.superview];
  __weak StatusStoriesViewController *ws = self;
  WAShowGlassMenu(host, a, [NSArray arrayWithObjects:WAT(@"Add status"), WAT(@"Choose from library"), nil], ^(NSInteger i) {
    StatusStoriesViewController *ss = ws; if (!ss) return;
    if (i == 0) [ss addFromCamera]; else [ss addFromLibrary];
  });
}
- (void)addFromCamera { [self pickFrom:[UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera] ? UIImagePickerControllerSourceTypeCamera : UIImagePickerControllerSourceTypePhotoLibrary]; }
- (void)addFromLibrary { [self pickFrom:UIImagePickerControllerSourceTypePhotoLibrary]; }

- (void)viewDidLoad {
  [super viewDidLoad];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(rebuildStatuses) name:WAStoreChanged object:nil];   // new statuses show up while the screen is open
  self.tableView.rowHeight = 72; self.tableView.backgroundColor = [UIColor blackColor]; self.tableView.separatorInset = UIEdgeInsetsMake(0, 84, 0, 0);
  self.tableView.tableFooterView = [[UIView alloc] init];
  [self buildHeader];                                                                       // the big title scrolls away: no bar
  if (@available(iOS 11.0, *)) { self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever; self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways; }
  // no pull-to-refresh (removed on request)
}
- (void)pullRefresh:(UIRefreshControl *)rc {
  WAPairing *p = [WAPairing live];
  if (p) [p resyncNow];
  [self pullPoll:[NSNumber numberWithInt:0]];
}
- (void)pullPoll:(NSNumber *)n {
  WAPairing *p = [WAPairing live];
  if (!p || [p resyncDone] || [n intValue] >= 24) {
    [self rebuildStatuses];
    [self.refreshControl endRefreshing];
    return;
  }
  [self performSelector:@selector(pullPoll:) withObject:[NSNumber numberWithInt:[n intValue] + 1] afterDelay:0.5];
}
- (void)dealloc { [NSObject cancelPreviousPerformRequestsWithTarget:self]; [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self rebuildStatuses];
  [self.navigationController setNavigationBarHidden:YES animated:animated]; WATopShade(self, YES);
}
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; WATopShade(self, NO); if (self.navigationController.topViewController != self) [self.navigationController setNavigationBarHidden:NO animated:animated]; }
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; if (self.view.window && self.navigationController.topViewController == self) WATopShade(self, YES); }
- (void)rebuildStatuses {
  [[WAStatusStore shared] purgeExpired];
  NSMutableArray *a = [NSMutableArray array], *b = [NSMutableArray array];
  NSMutableDictionary *by = [NSMutableDictionary dictionary];
  NSMutableArray *kept = [NSMutableArray array];
  NSMutableSet *seen = [NSMutableSet set];                      // across ALL rows: the same status saved twice (other id / other name) shows once
  for (WAStatus *s in [WAStatusStore shared].items) {          // items are newest first
    if ([s.sid length] && [seen containsObject:s.sid]) continue;
    if ([s.sid length]) [seen addObject:s.sid];
    { BOOL twin = NO;                                                // the same picture saved twice under another id / address (within 2 min, same caption)
      for (WAStatus *o in kept) if (o.mine == s.mine && o.date && s.date && fabs([o.date timeIntervalSinceDate:s.date]) < 120
                                    && [(o.caption ? o.caption : @"") isEqualToString:(s.caption ? s.caption : @"")]
                                    && (([o.videoPath length] > 0) == ([s.videoPath length] > 0)) && WAImageSimilar(o.image, s.image)) { twin = YES; break; }
      if (twin) continue; [kept addObject:s]; }
    if (s.mine) { [a insertObject:s atIndex:0]; continue; }     // mine: oldest first for playback
    if ([s.name hasPrefix:@"+"]) {                              // saved under a raw LID number: show the real name now that we may know it
      NSString *d = [s.name substringFromIndex:1], *real = [[WASignal shared] userForLid:d]; if ([real length]) d = real;
      NSString *cn = [WAContacts nameForPhone:d];
      if (![cn length]) { NSString *pn = [WAContacts pushNameForPhone:d]; if ([pn length]) cn = [pn hasPrefix:@"~"] ? pn : [@"~" stringByAppendingString:pn]; }
      if ([cn length]) s.name = cn; else if ([real length]) s.name = [@"+" stringByAppendingString:real];
      if (![s.phone length] && [real length]) s.phone = real;
    }
    // one row per PERSON: by phone number (a LID turned into its number), the name only when there is no number
    NSString *ph = [s.phone length] ? s.phone : nil;
    if (ph) { NSString *real = [[WASignal shared] userForLid:ph]; if ([real length]) ph = real; }
    if (!ph && [s.name hasPrefix:@"+"]) ph = [s.name substringFromIndex:1];
    NSString *k = ph ? [@"p:" stringByAppendingString:ph] : [@"n:" stringByAppendingString:(s.name ? s.name : @"?")];
    NSMutableArray *g = [by objectForKey:k];
    if (!g) {                                                    // a name-only group of the same person (saved before the number was known) joins in
      NSString *nk = [@"n:" stringByAppendingString:(s.name ? s.name : @"?")];
      if (ph && [by objectForKey:nk]) { g = [by objectForKey:nk]; [by setObject:g forKey:k]; }
    }
    if (!g) { g = [NSMutableArray array]; [by setObject:g forKey:k]; [by setObject:g forKey:[@"n:" stringByAppendingString:(s.name ? s.name : @"?")]]; [b addObject:g]; }   // groups ordered by newest status
    [g insertObject:s atIndex:0];
  }
  for (NSMutableArray *g in b) {                                 // the whole row under the best name: a saved contact before "~push name" before "+number"
    NSString *best = nil; int rank = -1;
    for (WAStatus *o in g) { NSString *n = o.name; int r = [n hasPrefix:@"+"] ? 0 : ([n hasPrefix:@"~"] ? 1 : 2); if ([n length] && r > rank) { rank = r; best = n; } }
    if (best) for (WAStatus *o in g) o.name = best;
  }
  _mine = a; _others = b;
  if ([self isViewLoaded]) [self buildHeader];
  [self.tableView reloadData];
}

static NSString *Ago(NSDate *d);
static NSString *StatusAgo(NSDate *d) { return Ago(d); }
static NSString *Ago(NSDate *d) {
  int m = (int)([[NSDate date] timeIntervalSinceDate:d] / 60);
  if (m < 1) return WAT(@"Adesso");
  if (m < 60) return [NSString stringWithFormat:WAT(@"%d min fa"), m];
  return [NSString stringWithFormat:WAT(@"%d h fa"), m / 60];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_others count]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  NSArray *grp = [_others objectAtIndex:ip.row];
  WAStatus *s = [grp lastObject];                                                  // newest of the person
  BOOL allSeen = YES; for (WAStatus *x in grp) if (!x.viewed) allSeen = NO;
  c.imageView.image = StatusRing(s.image, allSeen, NO);
  c.textLabel.text = [WAContacts decorate:s.name];
  c.textLabel.font = [UIFont systemFontOfSize:15.5f weight:UIFontWeightSemibold];
  { NSAttributedString *na = [WAUI emojiAttributed:c.textLabel.text font:c.textLabel.font color:[UIColor whiteColor]]; if (na) c.textLabel.attributedText = na; }   // new emoji in names as pictures
  c.detailTextLabel.font = [UIFont systemFontOfSize:13.5f];
  c.textLabel.textColor = [UIColor whiteColor]; c.detailTextLabel.textColor = WASecondaryText(); c.backgroundColor = [UIColor blackColor];
  c.detailTextLabel.text = [grp count] > 1 ? [NSString stringWithFormat:WAT(@"%lu status • %@"), (unsigned long)[grp count], Ago(s.date)] : Ago(s.date);
  { UIView *sel = [[UIView alloc] init]; sel.backgroundColor = WA_RGB(44, 44, 46); c.selectedBackgroundView = sel; }
  return c;
}

- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {                      // bold section title, like "Channels" in WhatsApp
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, t.bounds.size.width, 48)]; v.backgroundColor = [UIColor blackColor];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, 12, t.bounds.size.width - 32, 28)];
  l.text = WAT(@"Recent updates"); l.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold]; l.textColor = [UIColor whiteColor]; l.backgroundColor = [UIColor clearColor];
  [v addSubview:l];
  return v;
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return [_others count] ? 48 : 0.01f; }

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return NO; }

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (ip.row >= (NSInteger)[_others count]) return;
  NSArray *group = [_others objectAtIndex:ip.row];
  NSUInteger st = 0;
  for (NSUInteger q = 0; q < [group count]; q++) if (![[group objectAtIndex:q] viewed]) { st = q; break; }
  StatusPlayerViewController *pv = [[StatusPlayerViewController alloc] initWithStatuses:group startIndex:st];
  [self presentViewController:pv animated:YES completion:nil];
}

- (void)pickFrom:(UIImagePickerControllerSourceType)st {
  if (![UIImagePickerController isSourceTypeAvailable:st]) { [WAUI alert:WAT(@"Non disponibile su questo dispositivo.")]; return; }
  UIImagePickerController *p = [[UIImagePickerController alloc] init];
  p.sourceType = st; p.delegate = self;
  [self presentViewController:p animated:YES completion:nil];
}

- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)i {
  if (i == s.cancelButtonIndex) return;
  UIImagePickerControllerSourceType st = (i == 0) ? UIImagePickerControllerSourceTypeCamera : UIImagePickerControllerSourceTypePhotoLibrary;
  if (![UIImagePickerController isSourceTypeAvailable:st]) { [WAUI alert:WAT(@"Non disponibile su questo dispositivo.")]; return; }
  UIImagePickerController *p = [[UIImagePickerController alloc] init];
  p.sourceType = st; p.delegate = self;
  if (st == UIImagePickerControllerSourceTypePhotoLibrary && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
    _pop = [[UIPopoverController alloc] initWithContentViewController:p];
    [_pop presentPopoverFromRect:CGRectMake(self.view.bounds.size.width / 2, 100, 1, 1) inView:self.view permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
  } else [self presentViewController:p animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  UIImage *img = [info objectForKey:UIImagePickerControllerOriginalImage];
  p.delegate = nil;
  if (img) img = [WAUI scaled:img max:1280];
  void (^edit)(void) = ^{
    if (!img) return;
    StatusEditorViewController *ed = [[StatusEditorViewController alloc] initWithImage:img];
    ed.completion = ^(UIImage *fin) {
      if (fin) {
        fin = StatusFrame34(fin);
        NSString *stId = [WAPairing newMessageId];
        [[WAStatusStore shared] addMine:fin sid:stId];
        NSMutableArray *ph = [NSMutableArray array];
        for (WAChat *c in [WAStore shared].chats) if (!c.isGroup && [c.phone length] && [ph count] < 40) [ph addObject:c.phone];   // most recent 100 chats: encrypting for every contact takes too long on iOS 6
        NSData *jpg = UIImageJPEGRepresentation(fin, 0.8);
        BOOL sent = [[WAPairing live] publishStatusImage:jpg width:(int)fin.size.width height:(int)fin.size.height caption:nil msgId:stId recipients:ph];
        [WAUI alert:sent ? WAT(@"Stato pubblicato: lo vedranno i tuoi contatti per 24 ore.") : WAT(@"Non sei connesso: lo stato \u00e8 salvato solo su questo telefono.")];
      }
      [self viewWillAppear:NO]; [self.tableView reloadData];
    };
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:ed] animated:YES completion:nil];
  };
  if (_pop) { [_pop dismissPopoverAnimated:YES]; _pop = nil; dispatch_async(dispatch_get_main_queue(), edit); }
  else [self dismissViewControllerAnimated:YES completion:edit];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p {
  if (_pop) { [_pop dismissPopoverAnimated:YES]; _pop = nil; } else [self dismissViewControllerAnimated:YES completion:nil];
}
@end


#pragma mark - Status editor (draw + text over the photo)

@interface WAEditCanvas : UIView
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, assign) BOOL drawing;
- (void)undo;
- (BOOL)hasStrokes;
- (UIImage *)render;
@end

@implementation WAEditCanvas {
  NSMutableArray *_strokes;       // each: @{ @"color": UIColor, @"pts": NSMutableArray of NSValue(CGPoint) } in image-fit coordinates (0..1 of fit rect)
  NSMutableDictionary *_cur;
}
- (id)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f];
  if (self) { _strokes = [NSMutableArray array]; self.backgroundColor = [UIColor blackColor]; self.multipleTouchEnabled = NO; _color = [UIColor redColor]; self.contentMode = UIViewContentModeRedraw; }
  return self;
}
- (CGRect)fitRect {
  if (!_image) return self.bounds;
  CGSize is = _image.size, bs = self.bounds.size;
  if (is.width < 1 || is.height < 1) return self.bounds;
  CGFloat k = MIN(bs.width / is.width, bs.height / is.height);
  CGSize d = CGSizeMake(is.width * k, is.height * k);
  return CGRectMake((bs.width - d.width) / 2, (bs.height - d.height) / 2, d.width, d.height);
}
- (BOOL)hasStrokes { return [_strokes count] > 0; }
- (void)undo { if ([_strokes count]) { [_strokes removeLastObject]; [self setNeedsDisplay]; } }

- (void)paintStrokesInRect:(CGRect)r scale:(CGFloat)k {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSetLineCap(c, kCGLineCapRound); CGContextSetLineJoin(c, kCGLineJoinRound);
  for (NSDictionary *st in _strokes) {
    NSArray *pts = [st objectForKey:@"pts"];
    [(UIColor *)[st objectForKey:@"color"] setStroke];
    CGContextSetLineWidth(c, 6 * k);
    for (NSUInteger i = 0; i < [pts count]; i++) {
      CGPoint p = [[pts objectAtIndex:i] CGPointValue];
      CGPoint q = CGPointMake(r.origin.x + p.x * r.size.width, r.origin.y + p.y * r.size.height);
      if (i == 0) { CGContextMoveToPoint(c, q.x, q.y); CGContextAddLineToPoint(c, q.x + 0.1, q.y); }
      else CGContextAddLineToPoint(c, q.x, q.y);
    }
    CGContextStrokePath(c);
  }
}
- (void)drawRect:(CGRect)rect {
  CGRect fr = [self fitRect];
  [_image drawInRect:fr];
  [self paintStrokesInRect:fr scale:1];
}
- (CGPoint)norm:(UITouch *)t {
  CGRect fr = [self fitRect];
  CGPoint p = [t locationInView:self];
  CGFloat x = (p.x - fr.origin.x) / MAX(1, fr.size.width), y = (p.y - fr.origin.y) / MAX(1, fr.size.height);
  return CGPointMake(MIN(1, MAX(0, x)), MIN(1, MAX(0, y)));
}
- (void)touchesBegan:(NSSet *)ts withEvent:(UIEvent *)e {
  if (!_drawing) { [super touchesBegan:ts withEvent:e]; return; }
  _cur = [NSMutableDictionary dictionaryWithObjectsAndKeys:_color, @"color", [NSMutableArray arrayWithObject:[NSValue valueWithCGPoint:[self norm:[ts anyObject]]]], @"pts", nil];
  [_strokes addObject:_cur];
  [self setNeedsDisplay];
}
- (void)touchesMoved:(NSSet *)ts withEvent:(UIEvent *)e {
  if (!_drawing || !_cur) { [super touchesMoved:ts withEvent:e]; return; }
  [[_cur objectForKey:@"pts"] addObject:[NSValue valueWithCGPoint:[self norm:[ts anyObject]]]];
  [self setNeedsDisplay];
}
- (void)touchesEnded:(NSSet *)ts withEvent:(UIEvent *)e { _cur = nil; [super touchesEnded:ts withEvent:e]; }
- (void)touchesCancelled:(NSSet *)ts withEvent:(UIEvent *)e { _cur = nil; [super touchesCancelled:ts withEvent:e]; }

// Composite = photo + strokes + every text label (subviews tagged 500), at the photo's own resolution.
- (UIImage *)render {
  CGRect fr = [self fitRect];
  CGSize out = _image.size;
  if (out.width < 1) return nil;
  CGFloat k = out.width / MAX(1, fr.size.width);
  UIGraphicsBeginImageContextWithOptions(out, YES, 1);
  [_image drawInRect:CGRectMake(0, 0, out.width, out.height)];
  [self paintStrokesInRect:CGRectMake(0, 0, out.width, out.height) scale:k];
  CGContextRef c = UIGraphicsGetCurrentContext();
  for (UIView *v in self.subviews) {
    if (v.tag != 500 || ![v isKindOfClass:[UILabel class]]) continue;
    UILabel *l = (UILabel *)v;
    CGPoint ctr = CGPointMake((l.center.x - fr.origin.x) * k, (l.center.y - fr.origin.y) * k);
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, ctr.x, ctr.y);
    CGContextScaleCTM(c, k, k);
    CGContextTranslateCTM(c, -l.bounds.size.width / 2, -l.bounds.size.height / 2);
    [l.layer renderInContext:c];
    CGContextRestoreGState(c);
  }
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return img;
}
@end

@interface StatusEditorViewController () <UIAlertViewDelegate>
@end

@implementation StatusEditorViewController {
  UIImage *_image;
  WAEditCanvas *_canvas;
  UIView *_tools;
  UIButton *_penBtn;
  NSArray *_colors;
  NSUInteger _ci;
  UIView *_dragging;
}

- (id)initWithImage:(UIImage *)image {
  self = [super init];
  if (self) { _image = image; self.title = WAT(@"Nuovo status"); }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor blackColor];
  _colors = [NSArray arrayWithObjects:[UIColor redColor], [UIColor whiteColor], [UIColor yellowColor], [UIColor greenColor],
    [UIColor cyanColor], [UIColor magentaColor], [UIColor blackColor], nil];
  _canvas = [[WAEditCanvas alloc] initWithFrame:CGRectZero];
  _canvas.image = _image;
  [self.view addSubview:_canvas];
  _tools = [[UIView alloc] initWithFrame:CGRectZero];
  _tools.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
  [self.view addSubview:_tools];

  NSArray *titles = [NSArray arrayWithObjects:WAT(@"Penna"), WAT(@"Testo"), WAT(@"Colore"), WAT(@"Annulla"), nil];
  SEL sels[4] = { @selector(togglePen), @selector(addText), @selector(nextColor), @selector(undo) };
  for (int i = 0; i < 4; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.tag = 10 + i;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    [b setTitle:[titles objectAtIndex:i] forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.layer.cornerRadius = 6; b.layer.borderWidth = 1; b.layer.borderColor = [[UIColor colorWithWhite:1 alpha:0.6] CGColor];
    [b addTarget:self action:sels[i] forControlEvents:UIControlEventTouchUpInside];
    [_tools addSubview:b];
    if (i == 0) _penBtn = b;
  }
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Annulla") style:UIBarButtonItemStyleBordered target:self action:@selector(cancel)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Pubblica") style:UIBarButtonItemStyleDone target:self action:@selector(post)];
  [self refreshColor];
}

- (BOOL)shouldAutorotate { return NO; }
- (NSUInteger)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height, th = 52;
  _canvas.frame = CGRectMake(0, 0, w, h - th);
  _tools.frame = CGRectMake(0, h - th, w, th);
  CGFloat bw = (w - 10 * 5) / 4;
  for (int i = 0; i < 4; i++) [_tools viewWithTag:10 + i].frame = CGRectMake(10 + i * (bw + 10), 10, bw, 32);
  [_canvas setNeedsDisplay];
}

- (void)refreshColor {
  UIColor *c = [_colors objectAtIndex:_ci];
  _canvas.color = c;
  UIButton *cb = (UIButton *)[_tools viewWithTag:12];
  cb.backgroundColor = c;
  [cb setTitleColor:(_ci == 1 || _ci == 2 || _ci == 3 || _ci == 4) ? [UIColor blackColor] : [UIColor whiteColor] forState:UIControlStateNormal];
  _penBtn.backgroundColor = _canvas.drawing ? [UIColor colorWithRed:0.2 green:0.6 blue:0.3 alpha:1] : [UIColor clearColor];
}
- (void)togglePen { _canvas.drawing = !_canvas.drawing; [self refreshColor]; }
- (void)nextColor { _ci = (_ci + 1) % [_colors count]; [self refreshColor]; }
- (void)undo {
  // last added text label goes first if it is newer than the last stroke; keep it simple: strokes first, then labels
  if ([_canvas hasStrokes]) { [_canvas undo]; return; }
  for (NSInteger i = [_canvas.subviews count] - 1; i >= 0; i--) {
    UIView *v = [_canvas.subviews objectAtIndex:i];
    if (v.tag == 500) { [v removeFromSuperview]; return; }
  }
}

- (void)addText {
  _canvas.drawing = NO; [self refreshColor];
  UIAlertView *a = [[UIAlertView alloc] initWithTitle:WAT(@"Scrivi testo") message:nil delegate:self cancelButtonTitle:WAT(@"Annulla") otherButtonTitles:WAT(@"Aggiungi"), nil];
  a.alertViewStyle = UIAlertViewStylePlainTextInput;
  a.tag = 77;
  [a show];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)i {
  if (a.tag != 77 || i == a.cancelButtonIndex) return;
  NSString *t = [[a textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![t length]) return;
  UILabel *l = [[UILabel alloc] init];
  l.tag = 500;
  l.text = t; l.numberOfLines = 0;
  l.font = [UIFont boldSystemFontOfSize:28];
  l.textColor = [_colors objectAtIndex:_ci];
  l.backgroundColor = [UIColor clearColor];
  l.textAlignment = NSTextAlignmentCenter;
  l.shadowColor = (_ci == 6) ? [UIColor whiteColor] : [UIColor blackColor]; l.shadowOffset = CGSizeMake(0, 1);
  CGFloat maxW = _canvas.bounds.size.width - 40;
  CGSize sz = [t sizeWithFont:l.font constrainedToSize:CGSizeMake(maxW, 400) lineBreakMode:NSLineBreakByWordWrapping];
  l.frame = CGRectMake(0, 0, ceil(sz.width) + 8, ceil(sz.height) + 6);
  l.center = CGPointMake(_canvas.bounds.size.width / 2, _canvas.bounds.size.height / 2);
  l.userInteractionEnabled = YES;
  UIPanGestureRecognizer *pg = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panText:)];
  [l addGestureRecognizer:pg];
  [_canvas addSubview:l];
}
- (void)panText:(UIPanGestureRecognizer *)g {
  UIView *v = g.view;
  CGPoint d = [g translationInView:_canvas];
  v.center = CGPointMake(v.center.x + d.x, v.center.y + d.y);
  [g setTranslation:CGPointZero inView:_canvas];
}

- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)post {
  UIImage *img = [_canvas render];
  void (^cb)(UIImage *) = self.completion;
  [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(img); }];
}
@end

#pragma mark - Status story player

static const NSTimeInterval kStoryDuration = 5.0;

@interface StatusPlayerViewController () <UIAlertViewDelegate, UITextFieldDelegate>
@end

@implementation StatusPlayerViewController {
  NSArray *_items;
  NSInteger _idx;
  UIView *_stage;
  UIImageView *_cur;
  UIView *_bars;
  NSMutableArray *_fills;
  UILabel *_name, *_caption;
  UIButton *_close, *_trash;
  UIView *_rbar; UITextField *_rfield; CGFloat _kb;
  NSTimer *_timer;
  NSDate *_started;
  NSTimeInterval _elapsed;
  BOOL _paused, _animating, _closing, _isVideo;
  UIButton *_playBtn;
  AVPlayer *_vplayer; AVPlayerLayer *_vlayer; id _vobs;      // video statuses play right away, like the photos
  UIView *_rglass; UIButton *_rsend;
}

- (id)initWithStatuses:(NSArray *)statuses startIndex:(NSUInteger)start {
  self = [super init];
  if (self) { _items = statuses; _idx = (NSInteger)start; self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve; }
  return self;
}

- (BOOL)prefersStatusBarHidden { return YES; }

- (void)viewDidLoad {
  [super viewDidLoad];
  UIViewAutoresizing full = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  self.view.backgroundColor = [UIColor blackColor];
  _stage = [[UIView alloc] initWithFrame:self.view.bounds]; _stage.autoresizingMask = full; _stage.clipsToBounds = YES;
  [self.view addSubview:_stage];
  // soft dark shades at the top and bottom: bars, name, buttons and caption stay readable on a white picture (as in WhatsApp)
  { UIView *tg = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 120)]; tg.autoresizingMask = UIViewAutoresizingFlexibleWidth; tg.userInteractionEnabled = NO;
    CAGradientLayer *gl = [CAGradientLayer layer]; gl.frame = CGRectMake(0, 0, 2000, 120);
    gl.colors = [NSArray arrayWithObjects:(id)[UIColor colorWithWhite:0 alpha:0.55f].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.25f].CGColor, (id)[UIColor colorWithWhite:0 alpha:0].CGColor, nil];
    [tg.layer addSublayer:gl]; [self.view addSubview:tg];
    UIView *bg = [[UIView alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - 170, self.view.bounds.size.width, 170)];
    bg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin; bg.userInteractionEnabled = NO;
    CAGradientLayer *bl = [CAGradientLayer layer]; bl.frame = CGRectMake(0, 0, 2000, 170);
    bl.colors = [NSArray arrayWithObjects:(id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.5f].CGColor, nil];
    [bg.layer addSublayer:bl]; [self.view addSubview:bg]; }
  _bars = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 40)];
  _bars.autoresizingMask = UIViewAutoresizingFlexibleWidth; _bars.userInteractionEnabled = NO;
  [self.view addSubview:_bars];
  _name = [[UILabel alloc] initWithFrame:CGRectMake(14, 18, self.view.bounds.size.width - 70, 24)];
  _name.autoresizingMask = UIViewAutoresizingFlexibleWidth; _name.backgroundColor = [UIColor clearColor];
  _name.textColor = [UIColor whiteColor]; _name.font = [UIFont boldSystemFontOfSize:15];
  _name.layer.shadowColor = [UIColor blackColor].CGColor; _name.layer.shadowOpacity = 0.6f; _name.layer.shadowRadius = 3; _name.layer.shadowOffset = CGSizeZero;
  _bars.layer.shadowColor = [UIColor blackColor].CGColor; _bars.layer.shadowOpacity = 0.45f; _bars.layer.shadowRadius = 2; _bars.layer.shadowOffset = CGSizeZero;
  [self.view addSubview:_name];
  _caption = [[UILabel alloc] initWithFrame:CGRectZero]; _caption.numberOfLines = 0;
  _caption.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  _caption.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45]; _caption.textColor = [UIColor whiteColor];
  _caption.textAlignment = NSTextAlignmentCenter; _caption.font = [UIFont systemFontOfSize:16];
  [self.view addSubview:_caption];
  _close = [UIButton buttonWithType:UIButtonTypeCustom];
  _close.frame = CGRectMake(self.view.bounds.size.width - 50, 10, 44, 44); _close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  [_close setTitle:@"\u2715" forState:UIControlStateNormal]; _close.titleLabel.font = [UIFont boldSystemFontOfSize:20];
  [_close addTarget:self action:@selector(finish) forControlEvents:UIControlEventTouchUpInside];
  _close.layer.shadowColor = [UIColor blackColor].CGColor; _close.layer.shadowOpacity = 0.6f; _close.layer.shadowRadius = 3; _close.layer.shadowOffset = CGSizeZero;
  [self.view addSubview:_close];
  _trash = [UIButton buttonWithType:UIButtonTypeCustom];
  _trash.frame = CGRectMake(self.view.bounds.size.width - 100, 10, 44, 44); _trash.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  [_trash setImage:[WAUI trashIcon:24 color:[UIColor whiteColor]] forState:UIControlStateNormal];
  [_trash addTarget:self action:@selector(askDelete) forControlEvents:UIControlEventTouchUpInside];
  _trash.hidden = YES; _trash.layer.shadowColor = [UIColor blackColor].CGColor; _trash.layer.shadowOpacity = 0.6f; _trash.layer.shadowRadius = 3; _trash.layer.shadowOffset = CGSizeZero;
  [self.view addSubview:_trash];
  UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
  [_stage addGestureRecognizer:tap];
  UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
  lp.minimumPressDuration = 0.25; [_stage addGestureRecognizer:lp];
  [_stage addGestureRecognizer:[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)]];     // pinch: zoom into the picture
  // reply: a translucent capsule like the chat's input, the green send button appears once there is text
  _rbar = [[UIView alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - 52, self.view.bounds.size.width, 52)];
  _rbar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin; _rbar.backgroundColor = [UIColor clearColor];
  _rglass = WAGlassView(CGRectMake(12, 8, self.view.bounds.size.width - 24, 36), 18); _rglass.autoresizingMask = UIViewAutoresizingFlexibleWidth; [_rbar addSubview:_rglass];
  _rfield = [[UITextField alloc] initWithFrame:CGRectMake(28, 8, self.view.bounds.size.width - 56 - 34, 36)];
  _rfield.autoresizingMask = UIViewAutoresizingFlexibleWidth; _rfield.borderStyle = UITextBorderStyleNone; _rfield.textColor = [UIColor whiteColor];
  _rfield.keyboardAppearance = UIKeyboardAppearanceDark; _rfield.tintColor = WAGreen();
  _rfield.attributedPlaceholder = [[NSAttributedString alloc] initWithString:WAT(@"Rispondi allo stato\u2026") attributes:[NSDictionary dictionaryWithObject:[UIColor colorWithWhite:1 alpha:0.6f] forKey:NSForegroundColorAttributeName]];
  _rfield.font = [UIFont systemFontOfSize:16]; _rfield.returnKeyType = UIReturnKeySend; _rfield.delegate = self;
  [_rfield addTarget:self action:@selector(replyEdited) forControlEvents:UIControlEventEditingChanged];
  [_rbar addSubview:_rfield];
  _rsend = [UIButton buttonWithType:UIButtonTypeCustom]; _rsend.frame = CGRectMake(self.view.bounds.size.width - 12 - 32 - 2, 10, 32, 32); _rsend.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  { UIGraphicsBeginImageContextWithOptions(CGSizeMake(32, 32), NO, 0); [WAGreen() setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 32, 32)] fill];
    UIImage *disc = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); [_rsend setBackgroundImage:disc forState:UIControlStateNormal]; }
  [_rsend setImage:WASendGlyph(16) forState:UIControlStateNormal]; _rsend.hidden = YES;
  [_rsend addTarget:self action:@selector(sendReply) forControlEvents:UIControlEventTouchUpInside];
  [_rbar addSubview:_rsend]; _rbar.hidden = YES;
  [self.view addSubview:_rbar];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbChanged:) name:UIKeyboardWillHideNotification object:nil];
  [self buildBars];
}

// Zoom with two fingers while the status waits; let go and it springs back and goes on.
- (void)pinched:(UIPinchGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) [self pauseTimer];
  if (g.state == UIGestureRecognizerStateChanged) {
    CGFloat k = MAX(1, MIN(5, g.scale));
    CGPoint p = [g locationInView:_stage], c = CGPointMake(CGRectGetMidX(_stage.bounds), CGRectGetMidY(_stage.bounds));
    _cur.transform = CGAffineTransformTranslate(CGAffineTransformMakeScale(k, k), (c.x - p.x) * (1 - 1 / k), (c.y - p.y) * (1 - 1 / k));
  }
  if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
    [UIView animateWithDuration:0.25 animations:^{ _cur.transform = CGAffineTransformIdentity; }];
    if (![_rfield isFirstResponder]) [self resumeTimer];
  }
}

- (void)kbChanged:(NSNotification *)n {
  CGRect kf = [[[n userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
  kf = [self.view convertRect:[self.view.window convertRect:kf fromWindow:nil] fromView:nil];
  _kb = [[n name] isEqualToString:UIKeyboardWillHideNotification] ? 0 : MAX(0, self.view.bounds.size.height - kf.origin.y);
  [UIView animateWithDuration:0.25 animations:^{ [self layoutReply]; }];
}
- (void)layoutReply {
  CGFloat W = self.view.bounds.size.width, H = self.view.bounds.size.height, sb = 0;
  if (@available(iOS 11.0, *)) sb = _kb > 0 ? 0 : self.view.safeAreaInsets.bottom;
  _rbar.frame = CGRectMake(0, H - 52 - _kb - sb, W, 52);
  [self layoutCaption];
}
- (void)replyEdited { _rsend.hidden = ![[_rfield.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length]; }
- (void)pauseTimer { [_vplayer pause]; if (!_paused) { _elapsed += [[NSDate date] timeIntervalSinceDate:_started ? _started : [NSDate date]]; _paused = YES; } }
- (void)resumeTimer { [_vplayer play]; if (_paused) { _paused = NO; _started = [NSDate date]; } }
- (void)textFieldDidBeginEditing:(UITextField *)f { [self pauseTimer]; }
- (void)textFieldDidEndEditing:(UITextField *)f { if (![_rfield.text length]) [self resumeTimer]; }
- (BOOL)textFieldShouldReturn:(UITextField *)f { [self sendReply]; return NO; }
- (void)sendReply {
  NSString *t = [_rfield.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![t length] || _idx < 0 || _idx >= (NSInteger)[_items count]) return;
  WAStatus *s = [_items objectAtIndex:_idx];
  if (s.mine || ![s.phone length] || ![s.sid length]) { [WAUI alert:WAT(@"Questo stato non pu\u00f2 ricevere risposte (mancano i dati del mittente: ricevi uno stato nuovo).")]; return; }
  WAChat *c = [[WAStore shared] chatForPhone:s.phone create:YES];
  WAMessage *m = [WAMessage text:t outgoing:YES];
  m.replyName = WAT(@"Stato"); m.replyText = [s.caption length] ? s.caption : WAT(@"Foto"); m.replyId = s.sid; m.replyParticipant = s.phone; m.replyStatus = YES; m.replyFromMe = NO;
  [[WAConnection shared] sendMessage:m inChat:c];
  _rfield.text = @""; _rsend.hidden = YES; [_rfield resignFirstResponder]; [self resumeTimer];
  _rfield.placeholder = WAT(@"Risposta inviata \u2713");
}

- (void)buildBars {

  [[_bars subviews] makeObjectsPerformSelector:@selector(removeFromSuperview)];
  _fills = [NSMutableArray array];
  NSUInteger n = [_items count]; CGFloat W = _bars.bounds.size.width, gap = 4, m = 8;
  CGFloat bw = (W - 2 * m - gap * (n - 1)) / (n ? n : 1), y = 8;
  for (NSUInteger i = 0; i < n; i++) {
    UIView *track = [[UIView alloc] initWithFrame:CGRectMake(m + i * (bw + gap), y, bw, 3)];
    track.layer.backgroundColor = [UIColor colorWithWhite:1 alpha:0.45f].CGColor; track.layer.cornerRadius = 1.5; track.clipsToBounds = YES;   // layer colours: the dark theme leaves them alone
    track.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *fill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 3)]; fill.layer.backgroundColor = [UIColor whiteColor].CGColor;
    [track addSubview:fill]; [_bars addSubview:track]; [_fills addObject:fill];
  }
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGFloat W = _bars.bounds.size.width, gap = 4, m = 8; NSUInteger n = [_items count];
  CGFloat bw = (W - 2 * m - gap * (n - 1)) / (n ? n : 1);
  for (NSUInteger i = 0; i < n; i++) {
    UIView *fill = [_fills objectAtIndex:i]; UIView *track = [fill superview];
    track.frame = CGRectMake(m + i * (bw + gap), 8, bw, 3);
    CGFloat p = (NSInteger)i < _idx ? 1 : ((NSInteger)i == _idx ? [self progress] : 0);
    fill.frame = CGRectMake(0, 0, bw * p, 3);
  }
  [self layoutCaption];
  _cur.frame = _stage.bounds;
}

- (void)layoutCaption {
  CGFloat W = self.view.bounds.size.width, H = self.view.bounds.size.height;
  if (![_caption.text length]) { _caption.frame = CGRectMake(0, H, W, 0); return; }
  CGSize sz = [_caption.attributedText length] ? [_caption.attributedText boundingRectWithSize:CGSizeMake(W - 32, 200) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size : [_caption.text sizeWithFont:_caption.font constrainedToSize:CGSizeMake(W - 32, 200)];
  sz.height = ceilf(sz.height);
  CGFloat sbi = 0; if (@available(iOS 11.0, *)) sbi = _kb > 0 ? 0 : self.view.safeAreaInsets.bottom;
  CGFloat h = sz.height + 24, rb = _rbar.hidden ? sbi : 52 + _kb + sbi; _caption.frame = CGRectMake(0, H - h - rb, W, h);
}

- (CGFloat)progress {
  NSTimeInterval t = _elapsed + (_paused || !_started ? 0 : [[NSDate date] timeIntervalSinceDate:_started]);
  CGFloat p = (CGFloat)(t / kStoryDuration); return p < 0 ? 0 : (p > 1 ? 1 : p);
}

- (UIImageView *)imageViewFor:(WAStatus *)s {
  UIImageView *v = [[UIImageView alloc] initWithFrame:_stage.bounds];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  v.contentMode = UIViewContentModeScaleAspectFit; v.image = s.image; return v;
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [[UIApplication sharedApplication] setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade];   // full screen like WhatsApp (status bar is app-managed here)
}
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  [[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationFade];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (!_cur) [self showIndex:_idx direction:0];
}

// direction: 0 = first appearance, 1 = from the right (next), -1 = from the left (previous)
- (void)showIndex:(NSInteger)i direction:(int)dir {
  if (i < 0) i = 0;
  if (i >= (NSInteger)[_items count]) { [self finish]; return; }
  _idx = i;
  WAStatus *s = [_items objectAtIndex:i]; s.viewed = YES;
  _name.text = [NSString stringWithFormat:@"%@  \u2022  %@", s.mine ? WAT(@"Il tuo status") : [WAContacts decorate:s.name], [self ago:s.date]];
  { NSAttributedString *na = [WAUI emojiAttributed:_name.text font:_name.font color:[UIColor whiteColor]]; if (na) _name.attributedText = na; }   // new emoji in the name: pictures, not "?"
  _caption.text = s.caption;
  if ([s.caption length]) {                                                         // links underlined, as in the chat
    NSMutableAttributedString *ca = [[NSMutableAttributedString alloc] initWithString:s.caption attributes:[NSDictionary dictionaryWithObjectsAndKeys:_caption.font, NSFontAttributeName, [UIColor whiteColor], NSForegroundColorAttributeName, nil]];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init]; ps.alignment = NSTextAlignmentCenter; [ca addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, [ca length])];
    NSDataDetector *dd = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:NULL];
    for (NSTextCheckingResult *r in [dd matchesInString:s.caption options:0 range:NSMakeRange(0, [s.caption length])]) {
      [ca addAttribute:NSUnderlineStyleAttributeName value:[NSNumber numberWithInt:NSUnderlineStyleSingle] range:r.range];
      [ca addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold] range:r.range];
    }
    NSAttributedString *ea = [WAUI emojiAttributed:s.caption font:_caption.font color:[UIColor whiteColor]];   // emoji iOS 12 lacks: pictures instead of "?"
    if (ea) { ca = [ea mutableCopy]; [ca addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, [ca length])]; }
    _caption.attributedText = ca;
  }
  [self layoutCaption];
  _trash.hidden = !s.mine; _rbar.hidden = s.mine; _rfield.placeholder = WAT(@"Rispondi allo stato\u2026"); [self layoutCaption];
  _elapsed = 0; _started = nil; [_timer invalidate]; _timer = nil;
  _isVideo = [s.videoPath length] > 0;
  if (!_playBtn) {
    _playBtn = [UIButton buttonWithType:UIButtonTypeCustom]; _playBtn.frame = CGRectMake(0, 0, 84, 84);
    _playBtn.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55]; _playBtn.layer.cornerRadius = 42; _playBtn.layer.borderWidth = 2.5; _playBtn.layer.borderColor = [UIColor whiteColor].CGColor;
    CAShapeLayer *tri = [CAShapeLayer layer]; UIBezierPath *bp = [UIBezierPath bezierPath];
    [bp moveToPoint:CGPointMake(33, 24)]; [bp addLineToPoint:CGPointMake(33, 60)]; [bp addLineToPoint:CGPointMake(64, 42)]; [bp closePath];
    tri.path = bp.CGPath; tri.fillColor = [UIColor whiteColor].CGColor; [_playBtn.layer addSublayer:tri];
    _playBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [_playBtn addTarget:self action:@selector(playVideo) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_playBtn];
  }
  _playBtn.center = CGPointMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2); _playBtn.hidden = YES;   // videos start by themselves
  [self stopVideo];
  NSUInteger k;
  for (k = 0; k < [_fills count]; k++) { UIView *f = [_fills objectAtIndex:k]; CGRect fr = f.frame; fr.size.width = (NSInteger)k < i ? [f superview].bounds.size.width : 0; f.frame = fr; }
  UIImageView *next = [self imageViewFor:s]; UIImageView *old = _cur; CGFloat W = _stage.bounds.size.width;
  [_stage insertSubview:next atIndex:0]; _cur = next;
  if (_isVideo) [self startVideo:s inView:next];
  if (dir == 0 || !old) { [self startTimer]; return; }
  _animating = YES;
  CGRect nf = next.frame; nf.origin.x = dir * W; next.frame = nf;
  [UIView animateWithDuration:0.32 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
    next.frame = self->_stage.bounds;
    CGRect of = old.frame; of.origin.x = -dir * W * 0.4; old.frame = of; old.alpha = 0.3;
  } completion:^(BOOL f) { [old removeFromSuperview]; self->_animating = NO; [self startTimer]; }];
}

- (NSString *)ago:(NSDate *)d {
  int m = (int)([[NSDate date] timeIntervalSinceDate:d] / 60);
  if (m < 1) return WAT(@"Adesso"); if (m < 60) return [NSString stringWithFormat:WAT(@"%d min fa"), m];
  return [NSString stringWithFormat:WAT(@"%d h fa"), m / 60];
}

- (void)startTimer {
  [_timer invalidate]; _started = [NSDate date];
  _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30 target:self selector:@selector(tick) userInfo:nil repeats:YES];
}

// Plays the video status inside the viewer (no separate player); the bar on top follows the video, the end goes on to the next status.
- (void)startVideo:(WAStatus *)s inView:(UIView *)v {
  AVAudioSession *as = [AVAudioSession sharedInstance]; [as setCategory:AVAudioSessionCategoryPlayback error:NULL]; [as setActive:YES error:NULL];
  _vplayer = [AVPlayer playerWithURL:[NSURL fileURLWithPath:s.videoPath]];
  _vlayer = [AVPlayerLayer playerLayerWithPlayer:_vplayer]; _vlayer.frame = v.bounds; _vlayer.videoGravity = AVLayerVideoGravityResizeAspect;
  [v.layer addSublayer:_vlayer];
  __weak StatusPlayerViewController *ws = self;
  _vobs = [_vplayer addPeriodicTimeObserverForInterval:CMTimeMake(1, 30) queue:dispatch_get_main_queue() usingBlock:^(CMTime t) { [ws videoTick]; }];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(videoEnded:) name:AVPlayerItemDidPlayToEndTimeNotification object:_vplayer.currentItem];
  [_vplayer play];
}
- (void)videoTick {
  if (!_vplayer || _idx >= (NSInteger)[_fills count]) return;
  _vlayer.frame = _cur.bounds;
  double d = CMTimeGetSeconds(_vplayer.currentItem.duration), t = CMTimeGetSeconds(_vplayer.currentTime);
  if (!(d > 0)) return;
  UIView *f = [_fills objectAtIndex:_idx]; CGRect fr = f.frame; fr.size.width = [f superview].bounds.size.width * MIN(1, t / d); f.frame = fr;
}
- (void)videoEnded:(NSNotification *)n { if (n.object == _vplayer.currentItem && !_closing) [self showIndex:_idx + 1 direction:1]; }
- (void)stopVideo {
  if (!_vplayer) return;
  [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:_vplayer.currentItem];
  if (_vobs) [_vplayer removeTimeObserver:_vobs]; _vobs = nil;
  [_vplayer pause]; [_vlayer removeFromSuperlayer]; _vlayer = nil; _vplayer = nil;
}
- (void)playVideo {
  WAStatus *s = (_idx >= 0 && _idx < (NSInteger)[_items count]) ? [_items objectAtIndex:_idx] : nil;
  if (![s.videoPath length]) return;
  MPMoviePlayerViewController *mv = [[MPMoviePlayerViewController alloc] initWithContentURL:[NSURL fileURLWithPath:s.videoPath]];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(videoDone:) name:MPMoviePlayerPlaybackDidFinishNotification object:mv.moviePlayer];
  [self presentMoviePlayerViewControllerAnimated:mv];
}
- (void)videoDone:(NSNotification *)n {
  [[NSNotificationCenter defaultCenter] removeObserver:self name:MPMoviePlayerPlaybackDidFinishNotification object:n.object];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (!_closing) [self showIndex:_idx + 1 direction:1]; });
}

- (void)tick {
  if (_isVideo) return;
  if (_paused || _animating || _idx >= (NSInteger)[_fills count]) return;
  CGFloat p = [self progress]; UIView *f = [_fills objectAtIndex:_idx];
  CGRect fr = f.frame; fr.size.width = [f superview].bounds.size.width * p; f.frame = fr;
  if (p >= 1) { [_timer invalidate]; _timer = nil; [self showIndex:_idx + 1 direction:1]; }
}

- (void)tapped:(UITapGestureRecognizer *)g {
  if (_animating) return;
  CGPoint pt = [g locationInView:self.view];
  if ([_caption.text length] && CGRectContainsPoint(_caption.frame, pt)) {      // a link in the caption opens in Safari
    NSDataDetector *dd = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:NULL];
    NSTextCheckingResult *r = [dd firstMatchInString:_caption.text options:0 range:NSMakeRange(0, [_caption.text length])];
    if (r.URL) { [self pauseTimer]; [[UIApplication sharedApplication] openURL:r.URL]; return; }
  }
  if (pt.x > self.view.bounds.size.width * 0.33) [self showIndex:_idx + 1 direction:1];
  else if (_idx > 0) [self showIndex:_idx - 1 direction:-1];
  else [self showIndex:0 direction:0];
}

- (void)held:(UILongPressGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) [self pauseTimer];
  else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) [self resumeTimer];
}

- (void)askDelete {
  if (_idx < 0 || _idx >= (NSInteger)[_items count]) return;
  _paused = YES; _elapsed += [[NSDate date] timeIntervalSinceDate:_started ? _started : [NSDate date]];
  UIAlertView *a = [[UIAlertView alloc] initWithTitle:WAT(@"Eliminare questo status?") message:nil delegate:self cancelButtonTitle:WAT(@"Annulla") otherButtonTitles:WAT(@"Elimina"), nil];
  [a show];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)i {
  if (i == a.cancelButtonIndex) { _paused = NO; _started = [NSDate date]; return; }
  [[WAStatusStore shared] deleteStatus:[_items objectAtIndex:_idx]];
  [self finish];
}

- (void)finish {
  if (_closing) return; _closing = YES;
  [_timer invalidate]; _timer = nil; [self stopVideo];
  [[WAStatusStore shared] persist];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];     // the list greys the rings of what was seen
  [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)dealloc { [_timer invalidate]; [[NSNotificationCenter defaultCenter] removeObserver:self]; }
@end

#pragma mark - sticker tray

@implementation WAStickerPickerViewController {
  UIScrollView *_sv; NSMutableArray *_items; UILabel *_empty;
}
@synthesize completion;

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = WAT(@"Sticker");
  self.view.backgroundColor = [UIColor colorWithWhite:0.93f alpha:1];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Annulla") style:UIBarButtonItemStyleBordered target:self action:@selector(close)];
  _sv = [[UIScrollView alloc] initWithFrame:self.view.bounds]; _sv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; _sv.alwaysBounceVertical = YES;
  [self.view addSubview:_sv];
  _empty = [[UILabel alloc] initWithFrame:CGRectMake(24, 60, 272, 120)]; _empty.numberOfLines = 0; _empty.textAlignment = NSTextAlignmentCenter; _empty.backgroundColor = [UIColor clearColor];
  _empty.textColor = [UIColor grayColor]; _empty.font = [UIFont systemFontOfSize:15]; _empty.hidden = YES;
  _empty.text = WAT(@"Nessuno sticker salvato. Gli sticker che ricevi da ora compaiono qui e puoi inviarli.");
  [_sv addSubview:_empty];
  [self load];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)load {
  NSString *dir = [WASettings documentsPath]; NSFileManager *fm = [NSFileManager defaultManager];
  NSMutableDictionary *best = [NSMutableDictionary dictionary];                       // stem -> raw path (.stk preferred over .webp)
  for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
    NSString *ext = [f pathExtension];
    if (!([ext isEqualToString:@"stk"] || [ext isEqualToString:@"webp"])) continue;
    NSString *stem = [f stringByDeletingPathExtension];
    if ([best objectForKey:stem] && ![ext isEqualToString:@"stk"]) continue;
    [best setObject:[dir stringByAppendingPathComponent:f] forKey:stem];
  }
  NSMutableArray *rows = [NSMutableArray array];
  for (NSString *stem in best) {
    NSString *png = [dir stringByAppendingPathComponent:[stem stringByAppendingPathExtension:@"png"]];
    if (![fm fileExistsAtPath:png]) continue;
    NSDate *d = [[fm attributesOfItemAtPath:png error:nil] fileModificationDate]; if (!d) d = [NSDate distantPast];
    [rows addObject:[NSArray arrayWithObjects:d, [best objectForKey:stem], png, nil]];
  }
  [rows sortUsingComparator:^NSComparisonResult(id a, id b) { return [[b objectAtIndex:0] compare:[a objectAtIndex:0]]; }];
  { NSMutableSet *seen = [NSMutableSet set]; NSMutableArray *uniq = [NSMutableArray array];            // same sticker received or sent many times: show it once
    for (NSArray *r in rows) {
      NSData *raw = [NSData dataWithContentsOfFile:[r objectAtIndex:1]]; if (!raw) continue;
      unsigned char h[CC_MD5_DIGEST_LENGTH]; CC_MD5([raw bytes], (CC_LONG)[raw length], h);
      NSString *key = [[NSData dataWithBytes:h length:CC_MD5_DIGEST_LENGTH] description];
      if ([seen containsObject:key]) continue; [seen addObject:key]; [uniq addObject:r];
      if ([uniq count] >= 150) break;
    }
    rows = uniq; }
  if ([rows count] > 150) [rows removeObjectsInRange:NSMakeRange(150, [rows count] - 150)];
  _items = rows; _empty.hidden = [rows count] > 0;
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGFloat W = self.view.bounds.size.width; int cols = MAX(3, (int)(W / 90)); CGFloat gap = 8, cell = floorf((W - gap * (cols + 1)) / cols);
  for (UIView *v in [_sv.subviews copy]) if ([v isKindOfClass:[UIButton class]]) [v removeFromSuperview];
  NSUInteger i;
  for (i = 0; i < [_items count]; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = (NSInteger)i;
    b.frame = CGRectMake(gap + (i % cols) * (cell + gap), gap + (i / cols) * (cell + gap), cell, cell);
    b.backgroundColor = [UIColor whiteColor]; b.layer.cornerRadius = 8; b.clipsToBounds = YES;
    UIImage *im = [UIImage imageWithContentsOfFile:[[_items objectAtIndex:i] objectAtIndex:2]];
    [b setImage:im forState:UIControlStateNormal]; b.imageView.contentMode = UIViewContentModeScaleAspectFit; b.imageEdgeInsets = UIEdgeInsetsMake(4, 4, 4, 4);
    [b addTarget:self action:@selector(chose:) forControlEvents:UIControlEventTouchUpInside];
    [_sv addSubview:b];
  }
  _sv.contentSize = CGSizeMake(W, gap + ((_items.count + cols - 1) / cols) * (cell + gap));
}

- (void)chose:(UIButton *)b {
  if (b.tag < 0 || b.tag >= (NSInteger)[_items count]) return;
  NSArray *it = [_items objectAtIndex:b.tag]; NSString *raw = [it objectAtIndex:1], *png = [it objectAtIndex:2];
  void (^cb)(NSString *, NSString *) = self.completion;
  [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(raw, png); }];
}
@end

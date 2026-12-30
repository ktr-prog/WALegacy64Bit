#import "ChatViewController.h"
#import "WAUI.h"
#import "WAMedia.h"
#import "WAViews.h"
#import "AppDelegate.h"
#import "ListViewControllers.h"
#import "MediaViewControllers.h"
#import "ExtraViewControllers.h"
#import "WAEmoji.h"
#import "WAPairing.h"
#import "WAIcons.h"
#import <QuartzCore/QuartzCore.h>
#import "WAMultiPicker.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreLocation/CoreLocation.h>
#import <AddressBook/AddressBook.h>
#import <AddressBookUI/AddressBookUI.h>
#import <QuartzCore/QuartzCore.h>
#import <MobileCoreServices/MobileCoreServices.h>
#import <AssetsLibrary/AssetsLibrary.h>

enum { kSheetAttach = 1, kSheetMessage = 3, kSheetDelete = 4, kSheetLinks = 5, kSheetClear = 6 };

@interface WALinkPreview : NSObject
+ (NSArray *)linkResults:(NSString *)t;
@end

static NSArray *LinksIn(NSString *t) {
  if ([t length] < 4) return nil;
  NSMutableArray *a = [NSMutableArray array];
  for (NSTextCheckingResult *r in [WALinkPreview linkResults:t]) [a addObject:r.URL];
  return a;
}


// Opening a link: when more than one browser is installed, ask which one to use.
@interface WALinkOpener : NSObject <UIActionSheetDelegate> { NSURL *_url; NSMutableArray *_opts; }
+ (void)open:(NSURL *)url;
@end
@implementation WALinkOpener
static WALinkOpener *sOpener;
static NSArray *WAInstalledBrowsers(void) {          // [name, scheme prefix, mode]: scans /Applications and /var/mobile/Applications once
  static NSArray *res = nil; if (res) return res;
  NSMutableArray *out = [NSMutableArray array]; NSFileManager *fm = [NSFileManager defaultManager]; NSMutableArray *apps = [NSMutableArray array];
  for (NSString *n in [fm contentsOfDirectoryAtPath:@"/Applications" error:NULL]) if ([n hasSuffix:@".app"]) [apps addObject:[@"/Applications" stringByAppendingPathComponent:n]];
  for (NSString *d in [fm contentsOfDirectoryAtPath:@"/var/mobile/Applications" error:NULL]) {
    NSString *base = [@"/var/mobile/Applications" stringByAppendingPathComponent:d];
    for (NSString *n in [fm contentsOfDirectoryAtPath:base error:NULL]) if ([n hasSuffix:@".app"]) [apps addObject:[base stringByAppendingPathComponent:n]];
  }
  for (NSString *ap in apps) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[ap stringByAppendingPathComponent:@"Info.plist"]]; if (!info) continue;
    NSString *bid = [info objectForKey:@"CFBundleIdentifier"]; if (![bid length] || [bid hasPrefix:@"com.apple."] || [bid hasPrefix:@"com.googlecode"]) continue;
    NSString *nm = [info objectForKey:@"CFBundleDisplayName"]; if (![nm length]) nm = [info objectForKey:@"CFBundleName"]; if (![nm length]) continue;
    BOOL named = [[nm lowercaseString] rangeOfString:@"yozora"].location != NSNotFound || [[bid lowercaseString] rangeOfString:@"yozora"].location != NSNotFound;
    NSString *pre = nil, *mode = nil, *any = nil;
    for (NSDictionary *t in [info objectForKey:@"CFBundleURLTypes"]) for (NSString *s in [t objectForKey:@"CFBundleURLSchemes"]) {
      NSString *l = [s lowercaseString]; if (![l length]) continue; if (!any) any = s;
      if (([l hasSuffix:@"http"] || [l hasSuffix:@"-http"]) && ![l isEqualToString:@"http"]) { pre = s; mode = @"http"; }
    }
    if (!pre && named && any) { pre = any; mode = @"full"; }
    if (pre) [out addObject:[NSArray arrayWithObjects:nm, pre, mode, nil]];
  }
  res = out; return res;
}
static NSURL *WithScheme(NSURL *u, NSString *http, NSString *https) {
  NSString *s = [u absoluteString]; NSString *sc = [[u scheme] lowercaseString];
  if ([sc isEqualToString:@"https"]) return [NSURL URLWithString:[https stringByAppendingString:[s substringFromIndex:[@"https" length]]]];
  if ([sc isEqualToString:@"http"]) return [NSURL URLWithString:[http stringByAppendingString:[s substringFromIndex:[@"http" length]]]];
  return nil;
}
+ (void)open:(NSURL *)url {
  if (!url) return;
  UIApplication *app = [UIApplication sharedApplication];
  NSMutableArray *opts = [NSMutableArray array];      // each: @[title, NSURL]
  BOOL web = [[[url scheme] lowercaseString] isEqualToString:@"http"] || [[[url scheme] lowercaseString] isEqualToString:@"https"];
  if (web) {
    [opts addObject:[NSArray arrayWithObjects:@"Safari", url, nil]];
    NSURL *u;
    u = WithScheme(url, @"googlechrome", @"googlechromes"); if (u && [app canOpenURL:u]) [opts addObject:[NSArray arrayWithObjects:@"Chrome", u, nil]];
    NSString *enc = (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)[url absoluteString], NULL, CFSTR(":/?#[]@!$&'()*+,;="), kCFStringEncodingUTF8);
    u = [NSURL URLWithString:[@"firefox://open-url?url=" stringByAppendingString:enc ? enc : @""]]; if ([app canOpenURL:u]) [opts addObject:[NSArray arrayWithObjects:@"Firefox", u, nil]];
    u = WithScheme(url, @"opera-http", @"opera-https"); if (u && [app canOpenURL:u]) [opts addObject:[NSArray arrayWithObjects:@"Opera", u, nil]];
    u = [NSURL URLWithString:[@"dolphin://" stringByAppendingString:[url absoluteString]]]; if ([app canOpenURL:u]) [opts addObject:[NSArray arrayWithObjects:@"Dolphin", u, nil]];
    u = [NSURL URLWithString:[@"ucbrowser://" stringByAppendingString:[url absoluteString]]]; if ([app canOpenURL:u]) [opts addObject:[NSArray arrayWithObjects:@"UC Browser", u, nil]];
    u = [NSURL URLWithString:[@"mercury://" stringByAppendingString:[url absoluteString]]]; if ([app canOpenURL:u]) [opts addObject:[NSArray arrayWithObjects:@"Mercury", u, nil]];
  }
  if (web) {                                          // browsers found by reading the installed apps' Info.plist (they register schemes like "name-http")
    NSString *full = [url absoluteString], *sc = [[url scheme] lowercaseString]; NSMutableSet *have = [NSMutableSet set]; for (NSArray *o in opts) [have addObject:[o objectAtIndex:0]];
    for (NSArray *b in WAInstalledBrowsers()) {
      NSString *nm = [b objectAtIndex:0], *pre = [b objectAtIndex:1], *mode = [b objectAtIndex:2]; if ([have containsObject:nm]) continue;
      NSURL *u = nil;
      if ([mode isEqualToString:@"full"]) u = [NSURL URLWithString:[pre stringByAppendingString:[@"://" stringByAppendingString:full]]];
      else u = [NSURL URLWithString:[([sc isEqualToString:@"https"] ? [pre stringByAppendingString:@"s"] : pre) stringByAppendingString:[full substringFromIndex:[sc length]]]];
      if (u) { [opts addObject:[NSArray arrayWithObjects:nm, u, nil]]; [have addObject:nm]; }
    }
  }
  if ([opts count] <= 1) { [app openURL:url]; return; }
  sOpener = [[WALinkOpener alloc] init]; sOpener->_url = url; sOpener->_opts = opts;
  UIActionSheet *s = [[UIActionSheet alloc] initWithTitle:WAT(@"Apri con") delegate:sOpener cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
  for (NSArray *o in opts) [s addButtonWithTitle:[o objectAtIndex:0]];
  [s addButtonWithTitle:WAT(@"Copia link")];
  s.cancelButtonIndex = [s addButtonWithTitle:WAT(@"Cancel")];
  UIWindow *w = [UIApplication sharedApplication].keyWindow;
  [s showInView:w];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)i {
  NSURL *u = _url; NSArray *o = _opts; sOpener = nil;
  if (i == s.cancelButtonIndex || i < 0) return;
  if (i < (NSInteger)[o count]) [[UIApplication sharedApplication] openURL:[[o objectAtIndex:i] objectAtIndex:1]];
  else [UIPasteboard generalPasteboard].string = [u absoluteString];
}
@end

static NSString *WAVideoPreset(AVAsset *av);
static void WATranscodeVideo(NSURL *src, NSString *dst, void (^done)(BOOL ok));
static const CGFloat kBarH = 50;            // the floating input row, one line (it grows up to 5 lines)

// The message field: a text view (Return makes a new line, as in Messages) with a placeholder.
@interface WAGrowingField : UITextView { UILabel *_ph; UIFont *_baseFont; UIColor *_baseColor; }
@property (nonatomic, copy) NSString *placeholder;
- (NSString *)plainText;
- (void)renderNewEmoji;
@end
@implementation WAGrowingField
- (id)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f];
  if (self) {
    _ph = [[UILabel alloc] init]; _ph.textColor = [UIColor colorWithWhite:1 alpha:0.38f]; _ph.backgroundColor = [UIColor clearColor];
    [self addSubview:_ph];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshPlaceholder) name:UITextViewTextDidChangeNotification object:self];
  }
  return self;
}
- (void)setPlaceholder:(NSString *)p { _placeholder = [p copy]; _ph.text = p; [self setNeedsLayout]; }
- (void)setText:(NSString *)t {
  [super setText:t];
  if (_baseFont) { [super setFont:_baseFont]; if (_baseColor) [super setTextColor:_baseColor];      // after emoji pictures: plain text in the normal size again
    self.typingAttributes = [NSDictionary dictionaryWithObjectsAndKeys:_baseFont, NSFontAttributeName, (_baseColor ? _baseColor : [UIColor whiteColor]), NSForegroundColorAttributeName, nil]; }
  [self refreshPlaceholder];
}
- (UIFont *)font { return _baseFont ? _baseFont : [super font]; }
- (void)setFont:(UIFont *)f { [super setFont:f]; if (f) _baseFont = f; _ph.font = f; [self setNeedsLayout]; }
- (void)setTextColor:(UIColor *)c { [super setTextColor:c]; if (c) _baseColor = c; }
- (void)refreshPlaceholder { _ph.hidden = [self.text length] > 0; }
// The text with the emoji iOS 12 cannot draw shown as pictures inside the field; plainText gives the real text back.
- (NSString *)plainText { NSString *p = [WAUI plainFromEmojiAttributed:self.attributedText]; return p ? p : self.text; }
- (void)renderNewEmoji {
  if (self.markedTextRange) return;                                                // keyboard still composing (e.g. Chinese input)
  NSString *plain = [self plainText]; NSUInteger i, n = [plain length]; BOOL any = NO;
  for (i = 0; i < n; i++) { unichar ch = [plain characterAtIndex:i]; if (ch >= 0xD83C && ch <= 0xD83E) { any = YES; break; } }
  if (!any) return;
  // the field's own font, never self.font: with a picture first that reads back as the attachment's 12 pt default (text shrank)
  UIFont *f = _baseFont ? _baseFont : [UIFont systemFontOfSize:17]; UIColor *col = _baseColor ? _baseColor : [UIColor whiteColor];
  NSAttributedString *a = [WAUI emojiAttributed:plain font:f color:col];
  if (!a || [a isEqualToAttributedString:self.attributedText]) return;
  NSRange sel = self.selectedRange; NSUInteger len = [self.attributedText length];
  NSString *before = [WAUI plainFromEmojiAttributed:[self.attributedText attributedSubstringFromRange:NSMakeRange(0, MIN(sel.location, len))]];
  NSAttributedString *pb = [WAUI emojiAttributed:before font:f color:col];
  self.attributedText = a;
  self.typingAttributes = [NSDictionary dictionaryWithObjectsAndKeys:f, NSFontAttributeName, col, NSForegroundColorAttributeName, nil];
  self.selectedRange = NSMakeRange(MIN(pb ? [pb length] : [before length], [a length]), 0);
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _ph.frame = CGRectMake(self.textContainerInset.left + self.textContainer.lineFragmentPadding, self.textContainerInset.top, self.bounds.size.width - 10, ceilf((_baseFont ? _baseFont : self.font).lineHeight));
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
@end
static const CGFloat kReplyH = 44;
static const CGFloat kUnknownH = 96;
static const CGFloat kRightW = 124;       // video + call + picture container in the navigation bar

// Chat picker for forwarding: your chats (not the address book), most recent first, with a search field.
@interface WAChatPickerViewController : UITableViewController <UISearchBarDelegate> {
  NSArray *_all, *_shown; UISearchBar *_sb;
}
@property (nonatomic, copy) void (^chatHandler)(WAChat *chat);
@end
@implementation WAChatPickerViewController
- (id)init {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) {
    self.title = WAT(@"Inoltra a\u2026");
    NSMutableArray *a = [NSMutableArray array]; for (WAChat *ch in [WAStore shared].chats) if (![ch.chatId isEqualToString:@"welcome"]) [a addObject:ch];
    _all = [a sortedArrayUsingComparator:^NSComparisonResult(id x, id y) { return [[y lastDate] compare:[x lastDate]]; }]; _shown = _all;
  }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _sb = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)]; _sb.delegate = self; _sb.tintColor = [WAUI navTint]; self.tableView.tableHeaderView = _sb;
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Annulla") style:UIBarButtonItemStyleBordered target:self action:@selector(cancel)];
}
- (void)cancel { [self.presentingViewController dismissViewControllerAnimated:YES completion:nil]; }
- (void)searchBar:(UISearchBar *)b textDidChange:(NSString *)t {
  if (![t length]) _shown = _all;
  else { NSMutableArray *a = [NSMutableArray array]; for (WAChat *ch in _all) if ([ch.name rangeOfString:t options:NSCaseInsensitiveSearch].location != NSNotFound) [a addObject:ch]; _shown = a; }
  [self.tableView reloadData];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)b { [b resignFirstResponder]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_shown count]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"fc"];
  if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"fc"];
  WAChat *ch = [_shown objectAtIndex:ip.row];
  c.textLabel.text = ch.name; c.textLabel.font = [UIFont boldSystemFontOfSize:16];
  c.detailTextLabel.text = ch.isGroup ? WAT(@"Gruppo") : ch.phone;
  UIImage *ph = ch.groupPhoto; if (!ph && !ch.isGroup && [ch.phone length]) ph = [WAStore personPhotoForPhone:ch.phone];
  if (ph) {                                                   // square 40pt rounded thumbnail, drawn once per row
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0);
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 40, 40) cornerRadius:6] addClip];
    CGFloat k = MAX(40 / ph.size.width, 40 / ph.size.height);
    [ph drawInRect:CGRectMake((40 - ph.size.width * k) / 2, (40 - ph.size.height * k) / 2, ph.size.width * k, ph.size.height * k)];
    c.imageView.image = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  } else c.imageView.image = [WAUI avatarForName:ch.name size:40];
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  WAChat *ch = [_shown objectAtIndex:ip.row]; void (^h)(WAChat *) = self.chatHandler;
  [self.presentingViewController dismissViewControllerAnimated:YES completion:^{ if (h) h(ch); }];
}
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o { return YES; }
@end

// ---- File picker for sending documents: shortcuts first, then plain folder browsing (the app is installed as a system app, so it can read the whole /var/mobile).
@interface WAFilePickerViewController : UITableViewController {
  NSString *_dir; NSArray *_items;
}
@property (nonatomic, copy) void (^pickHandler)(NSString *path);
- (id)initWithPath:(NSString *)path;
@end
@implementation WAFilePickerViewController
- (id)initWithPath:(NSString *)path {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) {
    _dir = [path copy];
    if (!_dir) {
      self.title = WAT(@"Scegli un file");
      NSString *docs = [WASettings documentsPath];
      NSMutableArray *a = [NSMutableArray array]; NSFileManager *fm = [NSFileManager defaultManager];
      NSArray *cand = [NSArray arrayWithObjects:
        [NSArray arrayWithObjects:WAT(@"Scaricati da WALegacy"), [docs stringByAppendingPathComponent:@"WALegacy Downloads"], nil],
        [NSArray arrayWithObjects:WAT(@"Documenti dell\u2019app"), docs, nil],
        [NSArray arrayWithObjects:WAT(@"Download (Safari)"), @"/var/mobile/Media/Downloads", nil],
        [NSArray arrayWithObjects:WAT(@"Media e foto"), @"/var/mobile/Media", nil],
        [NSArray arrayWithObjects:WAT(@"Cartella utente"), @"/var/mobile", nil], nil];
      for (NSArray *c in cand) { BOOL d = NO; if ([fm fileExistsAtPath:[c objectAtIndex:1] isDirectory:&d] && d) [a addObject:c]; }
      _items = a;
    } else {
      self.title = [_dir lastPathComponent];
      NSFileManager *fm = [NSFileManager defaultManager];
      NSArray *names = [[fm contentsOfDirectoryAtPath:_dir error:NULL] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
      NSMutableArray *dirs = [NSMutableArray array], *files = [NSMutableArray array];
      for (NSString *n in names) {
        if ([n hasPrefix:@"."]) continue;
        NSString *full = [_dir stringByAppendingPathComponent:n]; BOOL d = NO; [fm fileExistsAtPath:full isDirectory:&d];
        [(d ? dirs : files) addObject:[NSArray arrayWithObjects:n, full, [NSNumber numberWithBool:d], nil]];
      }
      [dirs addObjectsFromArray:files]; _items = dirs;
    }
  }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  if (!_dir) self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Annulla") style:UIBarButtonItemStyleBordered target:self action:@selector(cancel)];
}
- (void)cancel { [self.presentingViewController dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_items count]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"fp"];
  if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"fp"];
  NSArray *it = [_items objectAtIndex:ip.row];
  BOOL isDir = !_dir || [[it objectAtIndex:2] boolValue];
  c.textLabel.text = [it objectAtIndex:0]; c.textLabel.font = [UIFont boldSystemFontOfSize:15];
  c.accessoryType = isDir ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
  if (isDir) c.detailTextLabel.text = nil;
  else { unsigned int sz = (unsigned int)MIN([[[[NSFileManager defaultManager] attributesOfItemAtPath:[it objectAtIndex:1] error:NULL] objectForKey:NSFileSize] unsignedLongLongValue], 4000000000ULL); c.detailTextLabel.text = sz >= 1048576 ? [NSString stringWithFormat:@"%.1f MB", sz / 1048576.0] : [NSString stringWithFormat:@"%.0f KB", sz / 1024.0]; }
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  NSArray *it = [_items objectAtIndex:ip.row];
  BOOL isDir = !_dir || [[it objectAtIndex:2] boolValue];
  NSString *path = [it objectAtIndex:1];
  if (isDir) {
    WAFilePickerViewController *v = [[WAFilePickerViewController alloc] initWithPath:path]; v.pickHandler = self.pickHandler;
    if (!_dir) v.title = [it objectAtIndex:0];
    [self.navigationController pushViewController:v animated:YES];
  } else {
    void (^h)(NSString *) = self.pickHandler;
    [self.navigationController.presentingViewController dismissViewControllerAnimated:YES completion:^{ if (h) h(path); }];
  }
}
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o { return YES; }
@end

static NSString *DocMimeFor(NSString *name) {
  NSString *e = [[name pathExtension] lowercaseString];
  NSDictionary *m = [NSDictionary dictionaryWithObjectsAndKeys:
    @"application/pdf", @"pdf", @"application/zip", @"zip", @"application/vnd.rar", @"rar", @"application/x-7z-compressed", @"7z",
    @"application/msword", @"doc", @"application/vnd.openxmlformats-officedocument.wordprocessingml.document", @"docx",
    @"application/vnd.ms-excel", @"xls", @"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", @"xlsx",
    @"application/vnd.ms-powerpoint", @"ppt", @"application/vnd.openxmlformats-officedocument.presentationml.presentation", @"pptx",
    @"text/plain", @"txt", @"text/csv", @"csv", @"audio/mpeg", @"mp3", @"image/jpeg", @"jpg", @"image/png", @"png", @"video/mp4", @"mp4", nil];
  NSString *r = [m objectForKey:e]; return r ? r : @"application/octet-stream";
}

@interface ChatViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UITextViewDelegate,
  UIActionSheetDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIPopoverControllerDelegate,
  MPMediaPickerControllerDelegate, CLLocationManagerDelegate, ABNewPersonViewControllerDelegate, WAEmojiPanelDelegate, UIGestureRecognizerDelegate, UIDocumentInteractionControllerDelegate, UISearchBarDelegate, UIAlertViewDelegate, UIDocumentPickerDelegate>
@end

@interface WAPollViewController : UITableViewController <UITextFieldDelegate>
@property (nonatomic, copy) void (^completion)(NSString *, NSArray *);
@end
@implementation WAPollViewController {
  NSMutableArray *_opts;           // option texts (2...8)
  NSString *_question;
}
- (id)init {
  self = [super initWithStyle:UITableViewStyleGrouped];
  if (self) { self.title = WAT(@"Nuovo sondaggio"); _opts = [NSMutableArray arrayWithObjects:@"", @"", nil]; _question = @""; }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Annulla") style:UIBarButtonItemStyleBordered target:self action:@selector(cancel)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Invia") style:UIBarButtonItemStyleDone target:self action:@selector(send)];
  self.tableView.rowHeight = 46;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : (NSInteger)[_opts count] + ([_opts count] < 8 ? 1 : 0); }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? WAT(@"Domanda") : WAT(@"Opzioni"); }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return s == 1 ? WAT(@"Chi riceve il sondaggio può votare toccando un'opzione. Servono almeno due opzioni.") : nil; }
- (UITextField *)fieldWithTag:(NSInteger)tag text:(NSString *)txt placeholder:(NSString *)ph {
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(14, 0, 270, 46)];
  f.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; f.font = [UIFont systemFontOfSize:17];
  f.placeholder = ph; f.text = txt; f.tag = tag; f.delegate = self; f.returnKeyType = UIReturnKeyNext; f.clearButtonMode = UITextFieldViewModeWhileEditing;
  f.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter; f.backgroundColor = [UIColor clearColor]; f.textColor = [UIColor blackColor];
  [f addTarget:self action:@selector(changed:) forControlEvents:UIControlEventEditingChanged];
  return f;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  BOOL add = (ip.section == 1 && (NSUInteger)ip.row >= [_opts count]);
  NSString *rid = add ? @"add" : (ip.section == 0 ? @"q" : @"o");
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:rid];
  if (!c) { c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid]; c.selectionStyle = add ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone; }
  for (UIView *v in [c.contentView.subviews copy]) if ([v isKindOfClass:[UITextField class]]) [v removeFromSuperview];
  if (add) { c.textLabel.text = WAT(@"Aggiungi opzione"); c.textLabel.textColor = [UIColor colorWithRed:0.22 green:0.33 blue:0.53 alpha:1]; c.textLabel.font = [UIFont boldSystemFontOfSize:16]; c.imageView.image = nil; return c; }
  c.textLabel.text = nil;
  UITextField *f = ip.section == 0 ? [self fieldWithTag:100 text:_question placeholder:WAT(@"Fai una domanda")] : [self fieldWithTag:200 + ip.row text:[_opts objectAtIndex:ip.row] placeholder:[NSString stringWithFormat:WAT(@"Opzione %d"), (int)ip.row + 1]];
  f.frame = c.contentView.bounds; f.frame = CGRectMake(14, 0, c.contentView.bounds.size.width - 20, c.contentView.bounds.size.height);
  [c.contentView addSubview:f];
  return c;
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1 && (NSUInteger)ip.row < [_opts count] && [_opts count] > 2; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)ip { return [self tableView:t canEditRowAtIndexPath:ip] ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)es forRowAtIndexPath:(NSIndexPath *)ip {
  if (es != UITableViewCellEditingStyleDelete) return;
  [self.view endEditing:YES]; [_opts removeObjectAtIndex:ip.row]; [t reloadData];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:YES];
  if (ip.section == 1 && (NSUInteger)ip.row >= [_opts count] && [_opts count] < 8) {
    [self.view endEditing:YES]; [_opts addObject:@""]; [t reloadData];
    UITableViewCell *c = [t cellForRowAtIndexPath:[NSIndexPath indexPathForRow:[_opts count] - 1 inSection:1]];
    for (UIView *v in c.contentView.subviews) if ([v isKindOfClass:[UITextField class]]) [v becomeFirstResponder];
  }
}
- (void)changed:(UITextField *)f {
  if (f.tag == 100) _question = f.text ? f.text : @"";
  else if (f.tag >= 200 && (NSUInteger)(f.tag - 200) < [_opts count]) [_opts replaceObjectAtIndex:f.tag - 200 withObject:f.text ? f.text : @""];
}
- (BOOL)textFieldShouldReturn:(UITextField *)f {
  UITableView *t = self.tableView; NSInteger nextTag = f.tag == 100 ? 200 : f.tag + 1;
  NSUInteger oi = (NSUInteger)(nextTag - 200);
  if (oi < [_opts count]) { UITableViewCell *c = [t cellForRowAtIndexPath:[NSIndexPath indexPathForRow:oi inSection:1]]; for (UIView *v in c.contentView.subviews) if ([v isKindOfClass:[UITextField class]]) { [v becomeFirstResponder]; return NO; } }
  [f resignFirstResponder]; return NO;
}
- (void)viewDidAppear:(BOOL)a {
  [super viewDidAppear:a];
  UITableViewCell *c = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
  for (UIView *v in c.contentView.subviews) if ([v isKindOfClass:[UITextField class]]) [v becomeFirstResponder];
}
- (void)cancel { [self.view endEditing:YES]; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)send {
  [self.view endEditing:YES];
  NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
  NSString *q = [_question stringByTrimmingCharactersInSet:ws];
  NSMutableArray *o = [NSMutableArray array];
  for (NSString *x in _opts) { NSString *tt = [x stringByTrimmingCharactersInSet:ws]; if ([tt length]) [o addObject:tt]; }
  if (![q length] || [o count] < 2) { [WAUI alert:WAT(@"Scrivi una domanda e almeno due opzioni.")]; return; }
  void (^cb)(NSString *, NSArray *) = self.completion;
  [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(q, o); }];
}
@end

static UIImage *WAPixel(UIColor *c) { UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 0); [c setFill]; UIRectFill(CGRectMake(0, 0, 1, 1)); UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return i; }

// A text field that opens straight on the emoji keyboard; the first emoji typed is handed back.
@interface WAEmojiField : UITextField <UITextFieldDelegate>
@property (copy, nonatomic) void (^picked)(NSString *e);
@end
@implementation WAEmojiField
- (id)initWithFrame:(CGRect)f { self = [super initWithFrame:f]; if (self) { self.delegate = self; } return self; }
- (UITextInputMode *)textInputMode {
  for (UITextInputMode *im in [UITextInputMode activeInputModes]) if ([im.primaryLanguage isEqualToString:@"emoji"]) return im;
  return [super textInputMode];
}
- (BOOL)textField:(UITextField *)tf shouldChangeCharactersInRange:(NSRange)r replacementString:(NSString *)s {
  if ([s length] && self.picked) { NSRange g = [s rangeOfComposedCharacterSequenceAtIndex:0]; void (^p)(NSString *) = self.picked; self.picked = nil; p([s substringWithRange:g]); }
  return NO;
}
- (void)textFieldDidEndEditing:(UITextField *)tf { self.picked = nil; [self removeFromSuperview]; }
@end

static NSString *UserOfDigits(NSString *s) {                                       // only the digits of a number or a JID user
  NSRange at = [s rangeOfString:@"@"]; if (at.location != NSNotFound) s = [s substringToIndex:at.location];
  NSRange co = [s rangeOfString:@":"]; if (co.location != NSNotFound) s = [s substringToIndex:co.location];
  NSMutableString *d = [NSMutableString string]; NSUInteger i;
  for (i = 0; i < [s length]; i++) { unichar c = [s characterAtIndex:i]; if (c >= '0' && c <= '9') [d appendFormat:@"%C", c]; }
  return d;
}

// The gallery of an album: all photos AND videos in order (a video shows its picture with a play button and plays full screen).
static PhotoPagerViewController *WAAlbumPager(NSArray *items, WAMessage *hit) {
  NSMutableArray *imgs = [NSMutableArray array], *vids = [NSMutableArray array]; NSUInteger start = 0;
  static UIImage *blank; if (!blank) { UIGraphicsBeginImageContextWithOptions(CGSizeMake(4, 4), YES, 1); [[UIColor blackColor] setFill]; UIRectFill(CGRectMake(0, 0, 4, 4)); blank = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); }
  for (WAMessage *it in items) {
    [it ensureImage];
    if (it == hit) start = [imgs count];
    [imgs addObject:it.image ? it.image : blank];
    if ([it isVideo]) { NSString *vp = WAFindFile(it.videoPath); [vids addObject:vp ? vp : @""]; } else [vids addObject:[NSNull null]];
  }
  return [[PhotoPagerViewController alloc] initWithImages:imgs index:start videos:vids autoplay:[hit isVideo]];
}

// Every item of a big album (the bubble shows 4 tiles, "+N" on the last): photos AND videos, each opens on its own.
@interface WAAlbumGridViewController : UICollectionViewController
@property (nonatomic, strong) NSArray *items;
@property (nonatomic, copy) void (^open)(WAMessage *m);
@end
@implementation WAAlbumGridViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = [NSString stringWithFormat:@"%lu", (unsigned long)[self.items count]];
  self.collectionView.backgroundColor = [UIColor blackColor];
  [self.collectionView registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"g"];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
  UICollectionViewFlowLayout *fl = (UICollectionViewFlowLayout *)self.collectionViewLayout;
  CGFloat side = floorf((self.view.bounds.size.width - 2 * 2) / 3);
  fl.itemSize = CGSizeMake(side, side); fl.minimumInteritemSpacing = 2; fl.minimumLineSpacing = 2;
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s { return [self.items count]; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
  UICollectionViewCell *c = [cv dequeueReusableCellWithReuseIdentifier:@"g" forIndexPath:ip];
  UIImageView *iv = (UIImageView *)[c.contentView viewWithTag:1];
  if (!iv) { iv = [[UIImageView alloc] initWithFrame:c.contentView.bounds]; iv.tag = 1; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; [c.contentView addSubview:iv];
    UIImageView *pl = [[UIImageView alloc] initWithImage:[WAUI playBadge]]; pl.tag = 2; pl.frame = CGRectMake(0, 0, 40, 40);   // the chat's play badge
    pl.center = CGPointMake(c.contentView.bounds.size.width / 2, c.contentView.bounds.size.height / 2); [c.contentView addSubview:pl]; }
  WAMessage *m = [self.items objectAtIndex:ip.item]; [m ensureImage];
  iv.image = m.image; [c.contentView viewWithTag:2].hidden = ![m isVideo];
  c.tag = ip.item;
  NSString *vp = [m isVideo] ? WAFindFile(m.videoPath) : nil;
  if (vp) { __weak UICollectionViewCell *wc = c; NSInteger want = ip.item; CGFloat side = c.contentView.bounds.size.width * [UIScreen mainScreen].scale;
    WAVideoPoster(vp, side, ^(UIImage *img) { if (wc.tag == want) iv.image = img; }); }    // sharp frame from the file (the sent preview is tiny)
  return c;
}
- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip {
  WAMessage *m = [self.items objectAtIndex:ip.item];
  [self.navigationController pushViewController:WAAlbumPager(self.items, m) animated:YES];   // swipe through everything; a video plays full screen
}
@end

@implementation ChatViewController {
  BOOL _typingOn; CFAbsoluteTime _typingSent; NSTimer *_typingStop;   // "typing…" state sent to the chat
  BOOL _shownOnce;
  NSDate *_openedAt;
  UIPanGestureRecognizer *_replyPan;                                              // back from a photo / profile: keep the reading position
  NSUInteger _winLimit, _winLastN; BOOL _winLoading;          // only the newest messages are laid out at first: opening a long chat was slow
  UIImageView *_wpView;
  WAMessage *_editTarget; UIView *_searchBox; UISearchBar *_sbar; NSArray *_hits; NSInteger _hitPos;
  UIDocumentInteractionController *_dic;                    // keeps the document preview / "Open in..." controller alive
  WAChat *_chat;
  UITableView *_table;
  NSArray *_items;             // messages interleaved with transient date-separator rows
  UIView *_bar, *_replyBar, *_unknownBar, *_blockBar;
  UIButton *_emojiBtn;
  WAEmojiPanel *_emojiPanel;
  BOOL _emojiOn;
  UILabel *_replyName, *_replyText, *_unknownLabel;
  WAGrowingField *_field;
  CGFloat _barH;                                   // the input row grows with the text
  UIButton *_micBtn, *_sendBtn, *_attachBtn, *_saveBtn, *_blockBtn;
  UIPopoverController *_pop;
  AVAudioRecorder *_rec;
  NSString *_recPath;
  NSDate *_recStart;
  CLLocationManager *_loc;
  UIControl *_overlay;
  UIView *_popup;
  WAMessage *_target;          // message the reaction popup / action menu refers to
  NSArray *_links;
  CGPoint _lastTap;            // last tap inside the table (to know which album tile was hit)
  NSMutableDictionary *_albums;   // first message pointer -> album bubble, so the same group keeps the same object
  WAMessage *_replyTo;         // message being quoted by the next send
  WAMessage *_savingCard;      // contact card whose number is being saved
  CGFloat _lastTableW, _kbOver;
  BOOL _inTyping, _unknownShown, _unknownChecked;
  // header
  UIView *_barBlur; CAGradientLayer *_barFade; CGFloat _dragStartY;
  UIView *_titleBox, *_head; CAGradientLayer *_headFade; UIButton *_backBtn; UIView *_rightGlass; UIView *_fieldGlass;
  CGFloat _headH;
  UILabel *_nameLabel, *_statusLabel;
  UIButton *_avatarBtn;
  NSTimer *_statusTimer;
}

- (id)initWithChat:(WAChat *)chat {
  self = [super init];
  if (self) { _chat = chat; self.hidesBottomBarWhenPushed = YES; self.title = chat.name; }
  return self;
}

#pragma mark - items (messages + date separators)

static BOOL SameDay(NSDate *a, NSDate *b) {
  NSCalendar *cal = [NSCalendar currentCalendar];
  unsigned u = NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit;
  NSDateComponents *x = [cal components:u fromDate:a], *y = [cal components:u fromDate:b];
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

static BOOL SameItem(WAMessage *a, WAMessage *b) {
  if (a.kind == WAKindDate && b.kind == WAKindDate) return [a.text isEqualToString:b.text];
  if (a.kind == WAKindAlbum && b.kind == WAKindAlbum) return [a.albumItems count] == [b.albumItems count] && [a.albumItems objectAtIndex:0] == [b.albumItems objectAtIndex:0];
  return a == b;
}

// Photos/videos that are not captions or stickers can be grouped into one album bubble.
static BOOL AlbumPiece(WAMessage *m) { return m.kind == WAKindImage && !m.sticker && m.image; }
static BOOL SameRun(WAMessage *a, WAMessage *b) {
  if (!AlbumPiece(a) || !AlbumPiece(b) || a.outgoing != b.outgoing) return NO;
  if (!a.outgoing && ((a.senderPhone || b.senderPhone) && ![a.senderPhone isEqual:b.senderPhone])) return NO;
  return a.date && b.date && fabs([b.date timeIntervalSinceDate:a.date]) < 120;
}

- (void)rebuildItems {
  NSMutableArray *a = [NSMutableArray array];
  NSDate *prev = nil;
  if (!_albums) _albums = [NSMutableDictionary dictionary];
  NSArray *msgs = [_chat.messages copy]; NSUInteger n = [msgs count], i = 0;
  if (!_winLimit) _winLimit = 50;
  else if (n > _winLastN && _winLastN) _winLimit += n - _winLastN;      // new messages must not push older ones out of the window
  _winLastN = n;
  if (n > _winLimit) { msgs = [msgs subarrayWithRange:NSMakeRange(n - _winLimit, _winLimit)]; n = _winLimit; }
  NSMutableSet *used = [NSMutableSet set], *seenIds = [NSMutableSet set]; NSMutableArray *mkSeen = [NSMutableArray array];
  { // a quote that only came with a number (or nothing): name it after the quoted message when that one is here
    NSMutableDictionary *byId = nil;                                                 // built only if a quote needs naming (was: every redraw, whole history)
    for (WAMessage *x in msgs) {
      if ([x.text length] && [x.text rangeOfString:@"@"].location != NSNotFound && x.kind == WAKindText) { NSString *rt = [WAPairing resolveMentions:x.text]; if (![rt isEqualToString:x.text]) x.text = rt; }   // @numbers -> @names
      if ([x.replyText length] && [x.replyText rangeOfString:@"@"].location != NSNotFound) x.replyText = [WAPairing resolveMentions:x.replyText];
      if (![x.replyId length] || x.replyStatus) continue;
      if ([x.replyName length] && ![x.replyName hasPrefix:@"+"] && ![x.replyName hasPrefix:@"~"]) continue;
      if (!byId) { byId = [NSMutableDictionary dictionary]; for (WAMessage *y in _chat.messages) if ([y.msgId length]) [byId setObject:y forKey:y.msgId]; }
      WAMessage *q = [byId objectForKey:x.replyId];
      NSString *byPart = [x.replyParticipant length] ? [WAContacts nameForPhone:x.replyParticipant] : nil;
      if (!q) { if ([byPart length]) x.replyName = byPart; continue; }
      NSString *nm = q.outgoing ? WAT(@"You") : ([q.senderPhone length] && [WAContacts nameForPhone:q.senderPhone] ? [WAContacts nameForPhone:q.senderPhone] : ([byPart length] ? byPart : ([q.senderName length] ? q.senderName : (_chat.isGroup ? nil : _chat.name))));
      if ([nm length]) x.replyName = nm;
      if (![x.replyText length] && [q.text length]) x.replyText = q.text;
    }
  }
  { // copies out BEFORE grouping (a copy inside a photo group showed the picture twice in the album)
    NSMutableArray *f = [NSMutableArray arrayWithCapacity:n];
    for (WAMessage *m in msgs) {
      if ([m.msgId length] && m.kind != WAKindSystem) {                            // the same message twice (history + live): shown once
        if ([seenIds containsObject:m.msgId]) continue;
        [seenIds addObject:m.msgId];
      }
      NSDictionary *od = m.pendingDl ? m.pendingDl : m.dlKeep; NSData *mk = [od objectForKey:@"mediaKey"];   // the same photo saved twice under two ids: once
      if ([mk length] && !m.sticker && m.date) {                                  // stickers / a photo forwarded again later reuse the key: only a copy within 2 min counts
        BOOL twin = NO; for (NSArray *pr in mkSeen) if ([[pr objectAtIndex:0] isEqual:mk] && fabs([[pr objectAtIndex:1] timeIntervalSinceDate:m.date]) < 120) { twin = YES; break; }
        if (twin) continue; [mkSeen addObject:[NSArray arrayWithObjects:mk, m.date, nil]];
      }
      [f addObject:m];
    }
    msgs = f; n = [f count];
  }
  while (i < n) {
    WAMessage *m = [msgs objectAtIndex:i];
    NSDate *d = m.date ? m.date : [NSDate date];
    if (!prev || !SameDay(prev, d)) [a addObject:[WAMessage dateSeparator:d]];
    if (!m.outgoing && !m.senderPhone && !_chat.isGroup && [_chat.phone length] && m.kind == WAKindAudio) m.senderPhone = _chat.phone;   // thumbnail of the voice note
    if (AlbumPiece(m)) {
      NSUInteger j = i + 1;
      while (j < n && SameRun([msgs objectAtIndex:j - 1], [msgs objectAtIndex:j])) j++;
      if (j - i >= 4) {
        NSArray *run = [msgs subarrayWithRange:NSMakeRange(i, j - i)];
        NSString *key = [NSString stringWithFormat:@"%p", m];
        WAMessage *al = [_albums objectForKey:key];
        if (!al) { al = [[WAMessage alloc] init]; al.kind = WAKindAlbum; [_albums setObject:al forKey:key]; }
        WAMessage *last = [run lastObject];
        al.albumItems = run; al.outgoing = m.outgoing; al.date = last.date; al.state = last.state; al.msgId = m.msgId;
        al.showSender = m.showSender; al.senderName = m.senderName; al.senderPhone = m.senderPhone;
        [used addObject:key]; [a addObject:al]; prev = last.date ? last.date : d; i = j; continue;
      }
    }
    [a addObject:m]; prev = d; i++;
  }
  for (NSString *k in [_albums allKeys]) if (![used containsObject:k]) [_albums removeObjectForKey:k];
  _items = a;
}

- (WAMessage *)itemAtRow:(NSInteger)row {
  if (row < 0 || (NSUInteger)row >= [_items count]) return nil;
  return [_items objectAtIndex:row];
}

#pragma mark - view setup

- (UIButton *)navButton:(int)icon action:(SEL)sel {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
  b.frame = CGRectMake(0, 0, 30, 28);
  [b setImage:[WAUI navIcon:icon] forState:UIControlStateNormal];
  b.imageView.contentMode = UIViewContentModeScaleAspectFit;
  b.showsTouchWhenHighlighted = YES;
  [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
  return b;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  CGRect b = self.view.bounds;
  self.view.backgroundColor = [WAUI chatWallpaper];         // fixed wallpaper behind the scrolling bubbles
  _wpView = [[UIImageView alloc] initWithFrame:b];          // optional per-chat custom wallpaper on top of the default one
  _wpView.contentMode = UIViewContentModeScaleAspectFill; _wpView.clipsToBounds = YES; _wpView.hidden = YES;
  _wpView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_wpView];
  [self rebuildItems];

  _table = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - kBarH) style:UITableViewStylePlain];
  _table.backgroundColor = [UIColor clearColor];
  _table.opaque = NO;
  _table.separatorStyle = UITableViewCellSeparatorStyleNone;
  if (@available(iOS 11.0, *)) _table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeNone;            // reading never closes it: only a downward drag that starts at the input row      // drag the chat down: the keyboard follows and closes   // layoutChat sets the insets: bubbles scroll under the glass
  _table.dataSource = self; _table.delegate = self;
  _table.estimatedRowHeight = 0; _table.estimatedSectionHeaderHeight = 0; _table.estimatedSectionFooterHeight = 0;   // exact heights: estimates made the chat jump while media loaded
  [self.view addSubview:_table];

  UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPress:)];
  lp.minimumPressDuration = 0.45;
  [_table addGestureRecognizer:lp];
  UIPanGestureRecognizer *sw = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(swipeReply:)];
  sw.delegate = self; [_table addGestureRecognizer:sw]; _replyPan = sw;
  UITapGestureRecognizer *spy = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapSpy:)];
  spy.cancelsTouchesInView = NO; [_table addGestureRecognizer:spy];

  [self buildUnknownBar];
  [self buildReplyBar];
  [self buildBar];
  [self buildHeader];

  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  [nc addObserver:self selector:@selector(storeChanged:) name:WAStoreChanged object:nil];
  [nc addObserver:self selector:@selector(typingChanged:) name:WATypingChanged object:nil];
  [nc addObserver:self selector:@selector(storeChanged:) name:@"WALinkPreviewReady" object:nil];
  [nc addObserver:self selector:@selector(themeChanged) name:@"WAThemeChanged" object:nil];
  [nc addObserver:self selector:@selector(kb:) name:UIKeyboardWillShowNotification object:nil];
  [nc addObserver:self selector:@selector(kb:) name:UIKeyboardWillHideNotification object:nil];
  [self layoutChat];
}

- (void)dealloc {
  [_statusTimer invalidate];
  _pop.delegate = nil;
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// Input row, Messages style: a glass (+) circle and a glass capsule with the field, the waveform (record) or the green send arrow.
// Nothing behind them: the bubbles scroll under the glass.
- (void)buildBar {
  CGFloat w = self.view.bounds.size.width;
  _bar = [[UIView alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - kBarH, w, kBarH)];
  _bar.backgroundColor = [UIColor clearColor];

  _attachBtn = WAGlassButton(CGRectMake(10, 7, 36, 36), WAGlyph(@"plus", 22, [UIColor whiteColor]));
  [_attachBtn addTarget:self action:@selector(attach) forControlEvents:UIControlEventTouchUpInside];
  UILongPressGestureRecognizer *stk = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(plusHeld:)];   // hold (+): stickers
  [_attachBtn addGestureRecognizer:stk];
  [_bar addSubview:_attachBtn];

  _fieldGlass = WAGlassView(CGRectMake(54, 7, w - 64, 36), 18);
  _fieldGlass.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [_bar addSubview:_fieldGlass];

  _barH = kBarH;
  _field = [[WAGrowingField alloc] initWithFrame:CGRectMake(62, 7, w - 64 - 8 - 40, 36)];
  _field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  _field.backgroundColor = [UIColor clearColor];
  _field.textColor = [UIColor whiteColor]; _field.tintColor = WAGreen();
  _field.keyboardAppearance = UIKeyboardAppearanceDark;
  _field.font = [UIFont systemFontOfSize:[WAUI fs:17]];
  _field.placeholder = WAT(@"WhatsApp");
  _field.delegate = self; _field.returnKeyType = UIReturnKeyDefault;            // Return: a new line; the green arrow sends
  _field.scrollEnabled = NO; _field.textContainerInset = UIEdgeInsetsMake(8, 2, 8, 2);
  [_bar addSubview:_field];
  _emojiBtn = [UIButton buttonWithType:UIButtonTypeCustom];                    // the iOS keyboard has its own emoji now; kept for the old panel code

  _micBtn = [UIButton buttonWithType:UIButtonTypeCustom];
  _micBtn.frame = CGRectMake(w - 10 - 38, 7, 36, 36);
  _micBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  [_micBtn setImage:WAGlyph(@"mic", 22, [UIColor colorWithWhite:1 alpha:0.55f]) forState:UIControlStateNormal];
  [_micBtn addTarget:self action:@selector(micTap) forControlEvents:UIControlEventTouchUpInside];
  [_bar addSubview:_micBtn];

  _sendBtn = [UIButton buttonWithType:UIButtonTypeCustom];
  _sendBtn.frame = CGRectMake(w - 10 - 36, 9, 32, 32);
  _sendBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  [_sendBtn setImage:WASendGlyph(30) forState:UIControlStateNormal];
  [_sendBtn addTarget:self action:@selector(sendText) forControlEvents:UIControlEventTouchUpInside];
  _sendBtn.hidden = YES;
  [_bar addSubview:_sendBtn];
  _barBlur = [[UIView alloc] init];                                             // the bubbles fade into black behind the input row (like the header)
  _barBlur.userInteractionEnabled = NO; _barBlur.backgroundColor = [UIColor clearColor];
  _barFade = [CAGradientLayer layer];
  _barFade.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:0 alpha:0] CGColor], (id)[[UIColor colorWithWhite:0 alpha:0.75f] CGColor], (id)[[UIColor colorWithWhite:0 alpha:0.96f] CGColor], nil];
  _barFade.locations = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0], [NSNumber numberWithFloat:0.5f], [NSNumber numberWithFloat:1], nil];
  [_barBlur.layer addSublayer:_barFade];
  [self.view addSubview:_barBlur];
  [self.view addSubview:_bar];
  [self buildBlockBar];
}
- (void)plusHeld:(UILongPressGestureRecognizer *)g { if (g.state == UIGestureRecognizerStateBegan) [self pickSticker]; }

- (void)buildReplyBar {
  _replyBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, kReplyH)];
  _replyBar.backgroundColor = [UIColor clearColor];
  { UIView *g = WAGlassView(CGRectMake(10, 2, self.view.bounds.size.width - 20, kReplyH - 4), 14); g.autoresizingMask = UIViewAutoresizingFlexibleWidth; [_replyBar addSubview:g]; }
  _replyBar.clipsToBounds = YES;
  _replyBar.hidden = YES;
  UIView *stripe = [[UIView alloc] initWithFrame:CGRectMake(20, 9, 3, kReplyH - 18)];
  stripe.backgroundColor = WAGreen(); stripe.layer.cornerRadius = 1.5f;
  [_replyBar addSubview:stripe];
  _replyName = [[UILabel alloc] initWithFrame:CGRectMake(30, 6, self.view.bounds.size.width - 70, 16)];
  _replyName.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  _replyName.font = [UIFont boldSystemFontOfSize:13]; _replyName.textColor = WAGreen(); _replyName.backgroundColor = [UIColor clearColor];
  [_replyBar addSubview:_replyName];
  _replyText = [[UILabel alloc] initWithFrame:CGRectMake(30, 22, self.view.bounds.size.width - 70, 16)];
  _replyText.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  _replyText.font = [UIFont systemFontOfSize:13]; _replyText.textColor = WASecondaryText(); _replyText.backgroundColor = [UIColor clearColor];
  _replyText.lineBreakMode = NSLineBreakByTruncatingTail;
  [_replyBar addSubview:_replyText];
  UIButton *x = [UIButton buttonWithType:UIButtonTypeCustom];
  x.frame = CGRectMake(self.view.bounds.size.width - 54, 0, 44, kReplyH);
  x.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  x.titleLabel.font = [UIFont boldSystemFontOfSize:18];
  [x setTitle:@"✕" forState:UIControlStateNormal];
  [x setTitleColor:[UIColor colorWithWhite:1 alpha:0.7f] forState:UIControlStateNormal];
  [x addTarget:self action:@selector(cancelReply) forControlEvents:UIControlEventTouchUpInside];
  [_replyBar addSubview:x];
  [self.view addSubview:_replyBar];
}

// Numbers that are not in the address book: a frosted card under the header, like current WhatsApp —
// the note, then two capsules [Block] (red) [Add] (green).
- (void)buildUnknownBar {
  CGFloat w = self.view.bounds.size.width;
  _unknownBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, kUnknownH)];
  _unknownBar.backgroundColor = [UIColor clearColor];
  _unknownBar.clipsToBounds = YES; _unknownBar.hidden = YES;
  _unknownBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  UIView *card = WAGlassView(CGRectMake(12, 6, w - 24, kUnknownH - 12), 20);
  card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [_unknownBar addSubview:card];
  _unknownLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, card.bounds.size.width - 32, 20)];
  _unknownLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  _unknownLabel.numberOfLines = 1; _unknownLabel.adjustsFontSizeToFitWidth = YES; _unknownLabel.minimumScaleFactor = 0.8f;
  _unknownLabel.font = [UIFont systemFontOfSize:13.5f]; _unknownLabel.textAlignment = NSTextAlignmentCenter;
  _unknownLabel.textColor = WA_RGB(174, 174, 178); _unknownLabel.backgroundColor = [UIColor clearColor];
  _unknownLabel.text = WAT(@"This number is not in your contacts.");
  [WAGlassContent(card) addSubview:_unknownLabel];                                 // (frosted view: into its content view)
  CGFloat bw = floorf((card.bounds.size.width - 16 * 2 - 10) / 2), by = 38, bh = 36;
  UIButton *(^pill)(NSString *, UIColor *, CGFloat, SEL) = ^UIButton *(NSString *t, UIColor *col, CGFloat x, SEL act) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(x, by, bw, bh);
    b.layer.backgroundColor = WA_RGB(58, 58, 60).CGColor; b.layer.cornerRadius = bh / 2;   // layer colour: the dark theme leaves it alone
    [b setTitle:t forState:UIControlStateNormal]; [b setTitleColor:col forState:UIControlStateNormal]; [b setTitleColor:[col colorWithAlphaComponent:0.5f] forState:UIControlStateHighlighted];
    b.titleLabel.font = [UIFont systemFontOfSize:15.5f weight:UIFontWeightSemibold];
    [b addTarget:self action:act forControlEvents:UIControlEventTouchUpInside];
    [WAGlassContent(card) addSubview:b]; return b;
  };
  _blockBtn = pill(WAT(@"Block"), WA_RGB(255, 69, 58), 16, @selector(blockUnknown));
  _blockBtn.autoresizingMask = UIViewAutoresizingFlexibleRightMargin;
  _saveBtn = pill(WAT(@"Add"), WABrandGreen(), card.bounds.size.width - 16 - bw, @selector(saveUnknown));
  _saveBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  [self.view addSubview:_unknownBar];
}

// White magnifier for the navigation bar.
static UIImage *SearchGlyph(void) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(28, 28), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSetShadowWithColor(c, CGSizeMake(0, -1), 1, [[UIColor colorWithWhite:0 alpha:0.5] CGColor]);
  CGContextSetStrokeColorWithColor(c, [[UIColor whiteColor] CGColor]); CGContextSetLineWidth(c, 2.6f); CGContextSetLineCap(c, kCGLineCapRound);
  CGContextStrokeEllipseInRect(c, CGRectMake(5, 5, 13, 13));
  CGContextMoveToPoint(c, 16.5f, 16.5f); CGContextAddLineToPoint(c, 23, 23); CGContextStrokePath(c);
  UIImage *im = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return im;
}

// Header, Messages style: no bar. A glass back circle on the left, the round picture in the middle with the name in a
// glass capsule under it (tap: contact info), a glass capsule with search and video on the right. The bubbles scroll
// under it and fade into the black at the top.
- (void)buildHeader {
  _head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 100)];
  _head.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  _head.backgroundColor = [UIColor clearColor];
  _headFade = [CAGradientLayer layer];
  _headFade.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:0 alpha:0.96f] CGColor], (id)[[UIColor colorWithWhite:0 alpha:0.75f] CGColor], (id)[[UIColor colorWithWhite:0 alpha:0] CGColor], nil];
  _headFade.locations = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0], [NSNumber numberWithFloat:0.6f], [NSNumber numberWithFloat:1], nil];
  [_head.layer addSublayer:_headFade];

  _backBtn = WAGlassButton(CGRectMake(12, 0, 44, 44), WAGlyph(@"back", 22, [UIColor whiteColor]));
  [_backBtn addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
  [_head addSubview:_backBtn];

  _rightGlass = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];          // just search (no video call button)
  _rightGlass.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  UIView *rg = WAGlassView(_rightGlass.bounds, 22); [_rightGlass addSubview:rg];
  UIButton *srch = [UIButton buttonWithType:UIButtonTypeCustom]; srch.frame = CGRectMake(0, 0, 44, 44);
  [srch setImage:WAGlyph(@"search", 21, [UIColor whiteColor]) forState:UIControlStateNormal];
  [srch addTarget:self action:@selector(toggleSearch) forControlEvents:UIControlEventTouchUpInside];
  UIButton *video = [UIButton buttonWithType:UIButtonTypeCustom]; video.frame = CGRectMake(44, 0, 42, 44);
  [video setImage:WAGlyph(@"video", 24, [UIColor whiteColor]) forState:UIControlStateNormal];
  [video addTarget:self action:@selector(videoCall) forControlEvents:UIControlEventTouchUpInside];
  [_rightGlass addSubview:srch]; (void)video;
  [_head addSubview:_rightGlass];

  _avatarBtn = [UIButton buttonWithType:UIButtonTypeCustom];
  _avatarBtn.frame = CGRectMake(0, 0, 52, 52);
  _avatarBtn.layer.cornerRadius = 26; _avatarBtn.clipsToBounds = YES;
  _avatarBtn.imageView.contentMode = UIViewContentModeScaleAspectFill;
  [_avatarBtn addTarget:self action:@selector(showInfo) forControlEvents:UIControlEventTouchUpInside];
  [_head addSubview:_avatarBtn];

  _titleBox = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 28)];          // the name capsule
  UIView *pill = WAGlassView(_titleBox.bounds, 14); pill.tag = 71; pill.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_titleBox addSubview:pill];
  _nameLabel = [[UILabel alloc] init];
  _nameLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; _nameLabel.textColor = [UIColor whiteColor];
  _nameLabel.backgroundColor = [UIColor clearColor]; _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  [_titleBox addSubview:_nameLabel];
  UIImageView *chev = [[UIImageView alloc] initWithImage:WAGlyph(@"chevron", 11, [UIColor colorWithWhite:1 alpha:0.55f])]; chev.tag = 72;
  [_titleBox addSubview:chev];
  [_titleBox addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(showInfo)]];
  [_head addSubview:_titleBox];

  _statusLabel = [[UILabel alloc] init];
  _statusLabel.font = [UIFont systemFontOfSize:11]; _statusLabel.textColor = WASecondaryText();
  _statusLabel.backgroundColor = [UIColor clearColor]; _statusLabel.textAlignment = NSTextAlignmentCenter;
  _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  [_head addSubview:_statusLabel];
  [self.view addSubview:_head];
  [self updateHeader];
}
- (void)goBack {
  if ([self.navigationController.viewControllers count] > 1) [self.navigationController popViewControllerAnimated:YES];
  else if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) [self toggleFull:nil];         // iPad: the chat is the root of its pane
}
- (CGFloat)safeTop { if (@available(iOS 11.0, *)) return self.view.safeAreaInsets.top; return [UIApplication sharedApplication].statusBarHidden ? 0 : 20; }
- (CGFloat)safeBottom { if (@available(iOS 11.0, *)) return self.view.safeAreaInsets.bottom; return 0; }
- (UIImage *)fullScreenIcon:(BOOL)on {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
  CGContextRef g = UIGraphicsGetCurrentContext();
  [[UIColor whiteColor] setStroke]; CGContextSetLineWidth(g, 2); CGContextSetLineCap(g, kCGLineCapSquare);
  CGFloat a = on ? 8 : 2, b = on ? 14 : 20, l = 6; int i;                       // corner brackets: outward when entering, inward when leaving
  for (i = 0; i < 4; i++) {
    CGFloat x = (i % 2) ? b : a, y = (i / 2) ? b : a, dx = (i % 2) ? -l : l, dy = (i / 2) ? -l : l;
    if (on) { dx = -dx; dy = -dy; }
    CGContextMoveToPoint(g, x + dx, y); CGContextAddLineToPoint(g, x, y); CGContextAddLineToPoint(g, x, y + dy);
  }
  CGContextStrokePath(g);
  UIImage *im = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return im;
}
- (void)toggleFull:(UIButton *)b {
  AppDelegate *ad = (AppDelegate *)[UIApplication sharedApplication].delegate;
  [ad toggleFullScreenChat];
  if (!b) return;
  [UIView transitionWithView:b duration:0.3 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{ [b setImage:[self fullScreenIcon:ad.fullChat] forState:UIControlStateNormal]; } completion:nil];
  b.transform = CGAffineTransformMakeScale(0.6, 0.6);
  [UIView animateWithDuration:0.15 animations:^{ b.transform = CGAffineTransformMakeScale(1.2, 1.2); } completion:^(BOOL f) { [UIView animateWithDuration:0.15 animations:^{ b.transform = CGAffineTransformIdentity; }]; }];
}

- (NSString *)statusLine {
  if (_inTyping) return @"typing...";
  if (_chat.isGroup) {                                                                // names as saved in your contacts now (the list was stored when the group was loaded)
    if (![_chat.members count]) return WAT(@"Group");
    NSMutableArray *out = [NSMutableArray array]; NSUInteger i;
    for (i = 0; i < [_chat.members count]; i++) {
      NSString *nm = [_chat.members objectAtIndex:i];
      NSString *ph = i < [_chat.memberPhones count] ? [_chat.memberPhones objectAtIndex:i] : nil;
      NSString *saved = [ph length] ? [WAContacts nameForPhone:UserOfDigits(ph)] : nil;
      if (!saved && [nm hasPrefix:@"+"]) { NSString *d = UserOfDigits(nm); if ([d length] > 5) saved = [WAContacts nameForPhone:d]; }
      [out addObject:[saved length] ? saved : [WAContacts decorate:nm]];
    }
    return [out componentsJoinedByString:@", "];
  }
  { NSString *ph = [_chat.phone length] ? _chat.phone : nil;
    NSDictionary *pr = [WAPairing presenceForPhone:ph];
    if (pr) { if ([[pr objectForKey:@"online"] boolValue]) return @"online"; if ([pr objectForKey:@"last"]) return [WAUI lastSeen:[pr objectForKey:@"last"]]; } }
  WAMessage *lastIn = nil;
  for (NSInteger i = [_chat.messages count] - 1; i >= 0; i--) {
    WAMessage *m = [_chat.messages objectAtIndex:i];
    if (!m.outgoing && m.kind != WAKindSystem && m.kind != WAKindDate) { lastIn = m; break; }
  }
  (void)lastIn;
  return WAT(@"tap here for contact info");                                      // only WhatsApp's real presence says "online" (no guessing from the last message)
}

// Places the header for the current width and safe area, and fills in name, status and picture.
- (void)updateHeader {
  if (!_head) return;
  CGFloat w = self.view.bounds.size.width, top = [self safeTop] + 4;
  _backBtn.hidden = [self.navigationController.viewControllers count] <= 1 && UI_USER_INTERFACE_IDIOM() != UIUserInterfaceIdiomPad;
  _backBtn.frame = CGRectMake(12, top + 4, 44, 44);
  _rightGlass.frame = CGRectMake(w - 12 - 44, top + 4, 44, 44);
  _avatarBtn.bounds = CGRectMake(0, 0, 52, 52); _avatarBtn.center = CGPointMake(w / 2, top + 26);    // exactly on the screen's middle line
  _nameLabel.text = [WAContacts decorate:_chat.name];
  { NSAttributedString *na = [WAUI emojiAttributed:_nameLabel.text font:_nameLabel.font color:[UIColor whiteColor]]; if (na) _nameLabel.attributedText = na; }
  CGFloat nw = MIN(ceilf(_nameLabel.attributedText ? [_nameLabel.attributedText size].width : [_nameLabel.text ? _nameLabel.text : @"" sizeWithFont:_nameLabel.font].width), w - 2 * 112 - 30);
  CGFloat pw = 14 + nw + 4 + 9 + 14;                                                // same padding left and right of name + chevron
  _titleBox.bounds = CGRectMake(0, 0, pw, 28); _titleBox.center = CGPointMake(w / 2, top + 52 - 6 + 14);
  _nameLabel.frame = CGRectMake(14, 0, nw, 28);
  [_titleBox viewWithTag:72].frame = CGRectMake(14 + nw + 4, 9.5f, 9, 9);
  _statusLabel.text = [self statusLine];
  _statusLabel.bounds = CGRectMake(0, 0, w - 120, 14); _statusLabel.center = CGPointMake(w / 2, top + 52 + 24 + 7);
  _headH = top + 52 + 24 + 16;
  _head.frame = CGRectMake(0, 0, w, _headH);
  [CATransaction begin]; [CATransaction setDisableActions:YES];
  _headFade.frame = CGRectMake(0, 0, w, _headH + 18);
  [CATransaction commit];
  UIImage *av = _chat.groupPhoto ? _chat.groupPhoto : nil;
  if (!av && [_chat.phone length]) av = [WAStore personPhotoForPhone:_chat.phone];
  if (!av) av = [WAUI avatarForName:_chat.name size:52];
  { // cut to a centred circle once, so the picture can never sit off-centre in the button
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(52, 52), NO, 0);
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 52, 52)] addClip];
    CGSize ps = av.size; CGFloat k = MAX(52 / MAX(ps.width, 1), 52 / MAX(ps.height, 1));
    [av drawInRect:CGRectMake((52 - ps.width * k) / 2, (52 - ps.height * k) / 2, ps.width * k, ps.height * k)];
    av = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); }
  [_avatarBtn setImage:nil forState:UIControlStateNormal];
  [_avatarBtn setBackgroundImage:av forState:UIControlStateNormal];
  self.title = _chat.name;
}

#pragma mark - lifecycle

- (void)themeChanged {                                           // colour / wallpaper changed while this chat is on screen (iPad): update in place
  UIImage *wp = [WASettings chatWallpaperForId:_chat.chatId]; _wpView.image = wp; _wpView.hidden = (wp == nil);
  self.view.backgroundColor = [WAUI chatWallpaper];
  self.navigationController.navigationBar.tintColor = [WAUI navTint];
  [UIView transitionWithView:_table duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction animations:^{ [_table reloadData]; } completion:nil];
}

- (void)decodeLazy:(WAMessage *)pm {
  static NSMutableSet *busy; static dispatch_queue_t q;
  if (!busy) { busy = [NSMutableSet set]; q = dispatch_queue_create("walegacy.visiblePhotos", DISPATCH_QUEUE_SERIAL); }
  NSValue *k = [NSValue valueWithNonretainedObject:pm];
  if ([busy containsObject:k]) return;
  [busy addObject:k];
  NSString *lp = pm.lazyImagePath;
  __weak ChatViewController *ws = self;
  dispatch_async(q, ^{
    UIImage *u = [WAStore loadPhotoFile:lp];
    dispatch_async(dispatch_get_main_queue(), ^{
      [busy removeObject:k];
      if (![pm.lazyImagePath length]) return;
      pm.lazyImagePath = nil; if (u) pm.image = u;
      [NSObject cancelPreviousPerformRequestsWithTarget:ws selector:@selector(inlineVideoChanged) object:nil];
      [ws performSelector:@selector(inlineVideoChanged) withObject:nil afterDelay:0.15];      // refresh the visible bubbles (same size, no jump)
    });
  });
}
- (void)inlineVideoChanged {
  NSArray *vis = [_table indexPathsForVisibleRows];
  if ([vis count]) { CGPoint o = _table.contentOffset; [_table reloadRowsAtIndexPaths:vis withRowAnimation:UITableViewRowAnimationNone]; _table.contentOffset = o; }
}
// The floating tabs fade out at once when a chat opens and back in after the way back: iOS 12 moves the tab bar into the
// leaving screen during the slide, which made the capsule jump up for a moment.
static void WAFadeTabCapsule(UIViewController *vc, BOOL show) {
  UIView *cap = [vc.tabBarController.tabBar viewWithTag:7320]; if (!cap) return;
  [cap.layer removeAllAnimations];
  if (!show) {                                                                       // out: fades with the first part of the slide (was cut off at once)
    id<UIViewControllerTransitionCoordinator> tc = vc.transitionCoordinator;
    if (tc && [tc isAnimated]) [UIView animateWithDuration:MIN(0.16, [tc transitionDuration] * 0.45) delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{ cap.alpha = 0; } completion:nil];
    else cap.alpha = 0;
    return; }
  [UIView animateWithDuration:0.18 animations:^{ cap.alpha = 1; }];
}
- (void)viewWillAppear:(BOOL)animated {
  WAFadeTabCapsule(self, NO);
  [WAUI setCurrentChat:_chat.chatId];
  static NSString *const kObs = @"inl"; (void)kObs;
  [[NSNotificationCenter defaultCenter] removeObserver:self name:WAInlineVideoChanged object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(inlineVideoChanged) name:WAInlineVideoChanged object:nil];
  [super viewWillAppear:animated];
  [self.navigationController setNavigationBarHidden:YES animated:animated];     // the chat draws its own glass header
  [WAStore shared].openChatId = _chat.chatId;
  { UIImage *wp = [WASettings chatWallpaperForId:_chat.chatId]; _wpView.image = wp; _wpView.hidden = (wp == nil); }
  [self sendReads:MAX(_chat.unread, 0)];                                          // what was unread is read now: tell the sender
  _chat.unread = 0;
  [self rebuildItems];
  [self updateHeader];
  [_statusTimer invalidate];
  _statusTimer = [NSTimer scheduledTimerWithTimeInterval:20 target:self selector:@selector(refreshStatus) userInfo:nil repeats:YES];
  { CGPoint keep = _table.contentOffset;
    [self layoutChat];
    [_table reloadData];
    if (!_shownOnce) [self scrollBottom:NO];                                      // only when the chat opens, not when coming back to it
    else { [_table layoutIfNeeded]; CGFloat maxY = MAX(-_table.contentInset.top, _table.contentSize.height + _table.contentInset.bottom - _table.bounds.size.height); keep.y = MIN(keep.y, maxY); _table.contentOffset = keep; }
    _shownOnce = YES; }
  if (self.navigationController.interactivePopGestureRecognizer && _replyPan) [_replyPan requireGestureRecognizerToFail:self.navigationController.interactivePopGestureRecognizer];   // the edge swipe always means back
  if ([_chat.draft length] && ![_field.text length]) { _field.text = _chat.draft; [self fieldChanged]; }   // the draft comes back
  [self checkUnknownContact];
  [self updateBlockedBar];
  [[NSNotificationCenter defaultCenter] removeObserver:self name:WAPresenceChanged object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshStatus) name:WAPresenceChanged object:nil];
  if (!_chat.isGroup && [_chat.phone length]) { [[WAPairing live] subscribePresenceOf:_chat.phone]; if (![WAPairing aboutForPhone:_chat.phone]) [[WAPairing live] fetchAboutOf:_chat.phone]; }
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  self.navigationController.interactivePopGestureRecognizer.delegate = nil;     // swipe from the edge still goes back without the bar
  self.navigationController.interactivePopGestureRecognizer.enabled = YES;
}

- (void)refreshStatus { _statusLabel.text = [self statusLine]; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (self.isMovingFromParentViewController && gInlineMsg && [_chat.messages containsObject:gInlineMsg]) WAStopInlineVideo();   // left the chat: its little video stops
  if (self.isMovingFromParentViewController) dispatch_async(dispatch_get_main_queue(), ^{ [[WAStore shared] trimMemory]; });
}
- (void)viewWillDisappear:(BOOL)animated {
  [_typingStop invalidate]; _typingStop = nil; [self typingPaused];
  { NSString *dr = [[_field plainText] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];   // keep what was typed as a draft
    NSString *keep = (_editTarget || ![dr length]) ? nil : [_field plainText];
    if (!((keep == nil && _chat.draft == nil) || [keep isEqualToString:_chat.draft])) { _chat.draft = keep; [[WAStore shared] scheduleSave]; [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil]; } }
  [self hidePopup];
  [self.view endEditing:YES];                                                  // the keyboard leaves with the chat (no keyboard sliding over the list)
  [_field resignFirstResponder];
  [super viewWillDisappear:animated];
  UIViewController *nextTop = self.navigationController.topViewController;       // the lists draw their own big title: no bar flashing in while swiping back
  if (![nextTop isKindOfClass:[ChatViewController class]] && ![nextTop respondsToSelector:@selector(waHidesNavBar)]) [self.navigationController setNavigationBarHidden:NO animated:animated];
  if (!nextTop.hidesBottomBarWhenPushed) {                                      // back to a list: the tabs return once the slide is over (not if the swipe is cancelled)
    UIView *cap = [self.tabBarController.tabBar viewWithTag:7320]; id<UIViewControllerTransitionCoordinator> tc = self.transitionCoordinator;
    if (tc && cap) [tc animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx) { if (![ctx isCancelled]) [UIView animateWithDuration:0.18 animations:^{ cap.alpha = 1; }]; }];
    else WAFadeTabCapsule(self, YES);
  }
  if ([[WAStore shared].openChatId isEqualToString:_chat.chatId]) [WAStore shared].openChatId = nil;
  [_statusTimer invalidate]; _statusTimer = nil;
  [[NSNotificationCenter defaultCenter] removeObserver:self name:WAPresenceChanged object:nil];
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [self hidePopup];
  [self stopRec:NO];
}

#pragma mark - unknown contact (Save / Block)

- (BOOL)isDismissedUnknown { return [WASettings flag:[@"unkDismiss_" stringByAppendingString:_chat.name ? _chat.name : @""] def:NO]; }

- (void)checkUnknownContact {
  if (_chat.isGroup || ![WAContacts looksLikePhoneNumber:_chat.name] || [WASettings isBlocked:_chat.name] || [self isDismissedUnknown]) {
    [self setUnknownVisible:NO]; return;
  }
  NSString *ident = _chat.name;
  [WAContacts checkSaved:ident completion:^(BOOL saved) {
    ChatViewController *s = self;   // no __weak: it would pull in SjLj unwind symbols on armv7
    if (!s || ![s->_chat.name isEqualToString:ident]) return;
    [s setUnknownVisible:!saved];
  }];
}

- (void)setUnknownVisible:(BOOL)v {
  if (_unknownShown == v) return;
  _unknownShown = v;
  _unknownBar.hidden = !v;
  [UIView animateWithDuration:0.2 animations:^{ [self layoutChat]; }];
}

- (void)saveUnknown {
  _savingCard = nil;
  [self presentNewPersonName:nil phone:_chat.name];
}

- (void)presentNewPersonName:(NSString *)name phone:(NSString *)phone {
  [_field resignFirstResponder];
  if (self.presentedViewController || ![phone length]) return;
  ABRecordRef person = ABPersonCreate();
  if ([name length]) ABRecordSetValue(person, kABPersonFirstNameProperty, (__bridge CFTypeRef)name, NULL);
  ABMutableMultiValueRef mv = ABMultiValueCreateMutable(kABMultiStringPropertyType);
  ABMultiValueAddValueAndLabel(mv, (__bridge CFTypeRef)phone, kABPersonPhoneMobileLabel, NULL);
  ABRecordSetValue(person, kABPersonPhoneProperty, mv, NULL);
  CFRelease(mv);
  ABNewPersonViewController *np = [[ABNewPersonViewController alloc] init];
  np.displayedPerson = person;
  np.newPersonViewDelegate = self;
  CFRelease(person);
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:np];
  [self presentViewController:nav animated:YES completion:nil];
}

- (void)newPersonViewController:(ABNewPersonViewController *)vc didCompleteWithNewPerson:(ABRecordRef)person {
  NSString *name = nil;
  if (person) name = (__bridge_transfer NSString *)ABRecordCopyCompositeName(person);
  [self dismissViewControllerAnimated:YES completion:^{
    if (![name length]) { _savingCard = nil; return; }       // cancelled
    if (_savingCard) {                                      // contact card: the button turns into "Scrivi"
      _savingCard.contactSaved = [NSNumber numberWithBool:YES];
      _savingCard = nil;
      [WAContacts load:^(NSArray *c) {}];
      [_table reloadData];
      return;
    }
    _chat.name = name;                                      // the chat now shows the saved contact name
    [WAContacts load:^(NSArray *c) {}];
    [self setUnknownVisible:NO];
    [self updateHeader];
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
  }];
}

#pragma mark - blocked contact (Unblock / Clear chat)

// Covers the input bar while the contact is blocked: you cannot write, only unblock or clear the chat.
- (void)buildBlockBar {
  _blockBar = [[UIView alloc] initWithFrame:_bar.bounds];
  _blockBar.backgroundColor = WA_RGB(212, 217, 225); _blockBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; _blockBar.hidden = YES;
  NSArray *tt = [NSArray arrayWithObjects:WAT(@"Sblocca"), WAT(@"Svuota chat"), nil];
  int i;
  for (i = 0; i < 2; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = i;
    b.frame = CGRectMake(8 + i * (_bar.bounds.size.width / 2 - 4), 6, _bar.bounds.size.width / 2 - 12, 32);
    b.autoresizingMask = UIViewAutoresizingFlexibleWidth | (i ? UIViewAutoresizingFlexibleLeftMargin : UIViewAutoresizingFlexibleRightMargin);
    [b setTitle:[tt objectAtIndex:i] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:15]; b.layer.cornerRadius = 7; b.clipsToBounds = YES;
    b.backgroundColor = i ? WA_RGB(196, 62, 52) : WA_RGB(62, 112, 190);
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(blockBarTap:) forControlEvents:UIControlEventTouchUpInside];
    [_blockBar addSubview:b];
  }
  [_bar addSubview:_blockBar];
}
- (void)updateBlockedBar {
  BOOL b = [WASettings isChatBlocked:_chat];
  if (_blockBar.hidden != !b) { _blockBar.hidden = !b; if (b) { [_field resignFirstResponder]; [self hidePopup]; } }
}
- (void)blockBarTap:(UIButton *)b {
  if (b.tag == 0) {
    [WASettings setBlocked:NO name:_chat.name phone:_chat.phone];
    [self updateBlockedBar];
  } else {
    UIActionSheet *s = [[UIActionSheet alloc] initWithTitle:WAT(@"Eliminare tutti i messaggi di questa chat?") delegate:self cancelButtonTitle:nil destructiveButtonTitle:WAT(@"Svuota chat") otherButtonTitles:nil];
    s.cancelButtonIndex = [s addButtonWithTitle:WAT(@"Annulla")]; s.tag = kSheetClear;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) [s showFromRect:_bar.frame inView:self.view animated:YES]; else [s showInView:self.view];
  }
}

- (void)blockUnknown {
  [WASettings setBlocked:YES name:_chat.name phone:_chat.phone];
  [self setUnknownVisible:NO];
  [self updateBlockedBar];
  [WAUI alert:[NSString stringWithFormat:WAT(@"%@ has been blocked."), _chat.name]];
}

#pragma mark - layout / rotation

- (void)layoutChat {
  if (!_table) return;
  CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
  CGFloat rh = _replyTo ? kReplyH : 0;
  CGFloat uh = _unknownShown ? kUnknownH : 0;
  CGFloat sh = _searchBox ? 44 : 0;
  CGFloat below = MAX(_kbOver, [self safeBottom]);
  if (!_barH) _barH = kBarH;
  CGFloat barY = h - _barH - below;
  if (!_headH) [self updateHeader];
  _bar.frame = CGRectMake(0, barY, w, _barH);
  _fieldGlass.frame = CGRectMake(54, 7, w - 64, _barH - 14); _field.frame = CGRectMake(62, 7, w - 64 - 8 - 40, _barH - 14);
  _attachBtn.frame = CGRectMake(10, _barH - 43, 36, 36);
  _micBtn.frame = CGRectMake(w - 10 - 38, _barH - 43, 36, 36); _sendBtn.frame = CGRectMake(w - 10 - 36, _barH - 41, 32, 32);
  _barBlur.frame = CGRectMake(0, barY - rh - 6, w, h - barY + rh + 6);
  [CATransaction begin]; [CATransaction setDisableActions:YES]; _barFade.frame = _barBlur.bounds; [CATransaction commit];
  _replyBar.frame = CGRectMake(0, barY - rh, w, rh);
  _unknownBar.frame = CGRectMake(0, _headH, w, uh);
  if (_searchBox) _searchBox.frame = CGRectMake(0, _headH + uh, w, 44);
  _table.frame = CGRectMake(0, 0, w, h);                                       // under the glass at both ends
  UIEdgeInsets ins = UIEdgeInsetsMake(_headH + uh + sh + 6, 0, h - barY + rh + 8, 0);
  if (!UIEdgeInsetsEqualToEdgeInsets(ins, _table.contentInset)) { _table.contentInset = ins; _table.scrollIndicatorInsets = ins; }
  [self.view bringSubviewToFront:_barBlur];                                       // order: blur, then the reply preview and the input row on it
  [self.view bringSubviewToFront:_replyBar];
  [self.view bringSubviewToFront:_bar];
  [self.view bringSubviewToFront:_head];
}

- (void)willRotateToInterfaceOrientation:(UIInterfaceOrientation)o duration:(NSTimeInterval)d {
  [self hidePopup];
}
- (void)willAnimateRotationToInterfaceOrientation:(UIInterfaceOrientation)o duration:(NSTimeInterval)d {
  [self updateHeader];
}
- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)from {
  _lastTableW = 0;                 // force bubble heights/frames to be recomputed for the new width
  [self updateHeader];
  [self.view setNeedsLayout];
}

- (void)viewSafeAreaInsetsDidChange {
  [super viewSafeAreaInsetsDidChange];
  [self updateHeader];
  [self layoutChat];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  [self layoutChat];
  CGFloat tw = _table.bounds.size.width;
  if (fabs(_lastTableW - tw) > 1) {
    _lastTableW = tw;
    [self updateHeader];
    [_table reloadData];
    [self updateFooter];
    [self scrollBottom:NO];
  }
}

#pragma mark - keyboard, store, typing

- (void)kb:(NSNotification *)n {
  if (!self.view.window) return;
  NSDictionary *u = [n userInfo];
  CGRect kf = [[u objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
  kf = [self.view.window convertRect:kf fromWindow:nil];
  kf = [self.view convertRect:kf fromView:nil];
  CGFloat newOver = [n.name isEqualToString:UIKeyboardWillHideNotification] ? 0 : MAX(0, self.view.bounds.size.height - kf.origin.y);
  if (fabs(newOver - _kbOver) < 0.5 && [n.name isEqualToString:UIKeyboardWillShowNotification]) return;
  _kbOver = newOver;
  NSTimeInterval d = [[u objectForKey:UIKeyboardAnimationDurationUserInfoKey] doubleValue];
  UIViewAnimationCurve cv = (UIViewAnimationCurve)[[u objectForKey:UIKeyboardAnimationCurveUserInfoKey] integerValue];
  // the messages move up with the keyboard by exactly its height, like Messages: no jump to the end
  CGFloat oldBottom = _table.contentInset.bottom; CGPoint o = _table.contentOffset;
  [UIView animateWithDuration:d delay:0 options:(UIViewAnimationOptions)(cv << 16) | UIViewAnimationOptionBeginFromCurrentState animations:^{
    [self layoutChat];
    CGFloat delta = self->_table.contentInset.bottom - oldBottom;
    CGFloat maxY = MAX(-self->_table.contentInset.top, self->_table.contentSize.height + self->_table.contentInset.bottom - self->_table.bounds.size.height);
    CGPoint no = CGPointMake(o.x, MAX(-self->_table.contentInset.top, MIN(maxY, o.y + delta)));
    self->_table.contentOffset = no;
  } completion:nil];
}

static BOOL sSwipeDeleting;
// Receipts and sync post many notifications in a burst: handle them once, a moment later.
- (void)storeChanged:(NSNotification *)n {
  if (sSwipeDeleting) return;
  if (n.object && n.object != _chat) return;
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(storeChangedNow) object:nil];
  [self performSelector:@selector(storeChangedNow) withObject:nil afterDelay:0.12];
}
- (void)storeChangedNow {
  if (sSwipeDeleting) return;
  [self updateBlockedBar];
  if (![[WAStore shared].chats containsObject:_chat]) {          // this chat was deleted from the list
    AppDelegate *ad = (AppDelegate *)[UIApplication sharedApplication].delegate;
    if (ad.split) [ad showEmptyDetail];
    else if (self.navigationController.topViewController == self) [self.navigationController popViewControllerAnimated:NO];
    return;
  }
  NSArray *old = _items;
  // where the reader is: near the bottom (new messages scroll into view), else the first message on screen stays put
  CGFloat fromBottom = _table.contentSize.height + _table.contentInset.bottom - _table.contentOffset.y - _table.bounds.size.height;
  BOOL atBottom = fromBottom < 140;
  NSIndexPath *anchorIp = [[_table indexPathsForVisibleRows] count] > 1 ? [[_table indexPathsForVisibleRows] objectAtIndex:1] : [[_table indexPathsForVisibleRows] firstObject];
  id anchor = (anchorIp && (NSUInteger)anchorIp.row < [old count]) ? [old objectAtIndex:anchorIp.row] : nil;
  CGFloat anchorY = anchorIp ? [_table rectForRowAtIndexPath:anchorIp].origin.y - _table.contentOffset.y : 0;
  [self rebuildItems];
  NSUInteger oc = [old count], nc = [_items count];
  BOOL visible = (self.view.window != nil);
  BOOL consistent = visible && ((NSUInteger)[_table numberOfRowsInSection:0] == nc || (NSUInteger)[_table numberOfRowsInSection:0] == oc);
  BOOL prefix = YES;
  for (NSUInteger i = 0; i < MIN(oc, nc) && prefix; i++) prefix = SameItem([old objectAtIndex:i], [_items objectAtIndex:i]);
  if (!consistent || !prefix || nc < oc) {
    [_table reloadData];
    if (atBottom) [self scrollBottom:NO];
    else if (anchor) {                                                            // keep the same message at the same place
      NSUInteger ni = [_items indexOfObjectIdenticalTo:anchor];
      if (ni != NSNotFound) { [_table layoutIfNeeded]; CGFloat y = [_table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:ni inSection:0]].origin.y - anchorY; [_table setContentOffset:CGPointMake(0, y) animated:NO]; }
    }
  } else if (nc > oc) {            // insert only the new rows: existing bubbles never reload, so none flicker
    if ((NSUInteger)[_table numberOfRowsInSection:0] == oc) {
      NSMutableArray *ips = [NSMutableArray array];
      for (NSUInteger i = oc; i < nc; i++) [ips addObject:[NSIndexPath indexPathForRow:i inSection:0]];
      [_table insertRowsAtIndexPaths:ips withRowAnimation:UITableViewRowAnimationNone];
    } else {
      [_table reloadData];
    }
    if (atBottom) [self scrollBottom:YES];                                         // reading further up: stay there
  } else {                         // same rows: delivery ticks / map preview changed, refresh the visible bubbles only
    NSArray *vis = [_table indexPathsForVisibleRows];
    if ([vis count]) { CGPoint ko = _table.contentOffset; [_table reloadRowsAtIndexPaths:vis withRowAnimation:UITableViewRowAnimationNone]; if (_table.contentOffset.y != ko.y) [_table setContentOffset:ko animated:NO]; }
  }
  if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive && self.view.window) [self sendReads:0];   // arrived while the chat is open
  _chat.unread = 0;
  [self refreshStatus];
}
// Read receipts for the newest incoming messages not reported yet (at most "count" older ones when the chat opens).
- (void)sendReads:(NSInteger)count {
  static NSMutableSet *sSent; if (!sSent) sSent = [NSMutableSet set];
  NSMutableArray *out = [NSMutableArray array]; NSInteger seen = 0;
  for (WAMessage *m in [_chat.messages reverseObjectEnumerator]) {
    if (m.outgoing || m.kind == WAKindSystem || m.kind == WAKindDate || ![m.msgId length]) continue;
    if ([sSent containsObject:m.msgId]) break;
    BOOL fresh = _openedAt && m.date && [m.date timeIntervalSinceDate:_openedAt] > -2;
    if (!fresh && seen >= count) break;
    seen++; [out addObject:m]; [sSent addObject:m.msgId];
    if ([out count] >= 200) break;
  }
  if (!_openedAt) _openedAt = [NSDate date];
  if ([out count]) [[WAPairing live] sendReadFor:_chat messages:out];
}

- (void)typingChanged:(NSNotification *)n {
  if (n.object != _chat) return;
  _inTyping = [[[n userInfo] objectForKey:@"typing"] boolValue];
  CGFloat fromBottom = _table.contentSize.height + _table.contentInset.bottom - _table.contentOffset.y - _table.bounds.size.height;
  [self updateFooter];
  [self refreshStatus];
  if (fromBottom < 140) [self scrollBottom:YES];                                // only when the reader is at the end
}

- (void)toggleEmoji {
  _emojiOn = !_emojiOn;
  if (_emojiOn && !_emojiPanel) { _emojiPanel = [[WAEmojiPanel alloc] initWithWidth:self.view.bounds.size.width]; _emojiPanel.delegate = self; }
  _field.inputView = _emojiOn ? _emojiPanel : nil;
  [_emojiBtn setImage:[WAIcons emojiButton:_emojiOn] forState:UIControlStateNormal];
  if ([_field isFirstResponder]) [_field reloadInputViews]; else [_field becomeFirstResponder];
}
- (void)emojiPanel:(id)panel didPick:(NSString *)emoji {
  UITextRange *r = [_field selectedTextRange];
  if (r) [_field replaceRange:r withText:emoji]; else _field.text = [[_field plainText] stringByAppendingString:emoji];
  [self fieldChanged];
}
- (void)emojiPanelDidDelete:(id)panel { [_field deleteBackward]; [self fieldChanged]; }

- (void)typingTick {
  [_field renderNewEmoji];
  BOOL has = [[[_field plainText] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0 && [_field isFirstResponder] && !_editTarget;
  CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
  if (has && (!_typingOn || now - _typingSent > 10)) { _typingOn = YES; _typingSent = now; [[WAPairing live] sendChatState:YES toChat:_chat]; }
  else if (!has && _typingOn) { _typingOn = NO; [[WAPairing live] sendChatState:NO toChat:_chat]; }
  [_typingStop invalidate]; _typingStop = nil;
  if (_typingOn) _typingStop = [NSTimer scheduledTimerWithTimeInterval:5 target:self selector:@selector(typingPaused) userInfo:nil repeats:NO];   // stopped typing for 5 s: "paused", like WhatsApp Web
}
- (void)typingPaused { _typingStop = nil; if (_typingOn) { _typingOn = NO; [[WAPairing live] sendChatState:NO toChat:_chat]; } }
- (void)fieldChanged {
  [self typingTick];
  CGFloat lh = _field.font.lineHeight, fh = MIN(ceilf([_field sizeThatFits:CGSizeMake(_field.bounds.size.width, 1000)].height), ceilf(lh * 5 + 16));
  fh = MAX(36, fh);
  _field.scrollEnabled = fh >= ceilf(lh * 5 + 16);
  if (fabs(fh + 14 - _barH) > 0.5f) { _barH = fh + 14; [self layoutChat]; }
  BOOL has = [_field.text length] > 0;
  _sendBtn.hidden = !has; _micBtn.hidden = has;
}   // our own typing is never shown in the conversation

- (void)updateFooter {
  CGFloat w = _table.bounds.size.width;
  CGFloat h = _inTyping ? 54 : 0;                              // "typing..." only when the OTHER person writes
  if (h == 0) { _table.tableFooterView = nil; return; }
  UIView *f = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
  CGFloat y = 0;
  if (_inTyping) { WATypingView *v = [[WATypingView alloc] initWithWidth:w outgoing:NO]; v.frame = CGRectMake(0, y, w, 54); [f addSubview:v]; }
  _table.tableFooterView = f;
}

- (void)scrollBottom:(BOOL)animated {
  NSInteger c = [_items count];
  if (_table.tableFooterView) {
    CGFloat y = _table.contentSize.height - _table.bounds.size.height + _table.contentInset.bottom;
    if (y > 0) [_table setContentOffset:CGPointMake(0, y) animated:animated];
  } else if (c > 0 && [_table numberOfRowsInSection:0] == c) {
    [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:c - 1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:animated];
  }
}

#pragma mark - table

- (void)scrollViewWillBeginDragging:(UIScrollView *)sv {
  if (sv == _table) _dragStartY = [sv.panGestureRecognizer locationInView:self.view].y;
}
- (void)scrollViewWillEndDragging:(UIScrollView *)sv withVelocity:(CGPoint)v targetContentOffset:(inout CGPoint *)target {
  if (sv != _table || !_kbOver) return;
  CGFloat moved = [sv.panGestureRecognizer translationInView:self.view].y;
  if (_dragStartY > _bar.frame.origin.y - 60 && moved > 50) [self.view endEditing:YES];   // a swipe down from just above the field closes the keyboard
}

- (void)scrollViewDidScroll:(UIScrollView *)sv {
  if (sv != _table || _winLoading || sv.contentOffset.y > 120 || _winLimit >= [_chat.messages count] || !sv.dragging) return;
  _winLoading = YES;
  CGFloat oldH = sv.contentSize.height, oldY = sv.contentOffset.y;
  _winLimit += 50;
  [self rebuildItems];
  [_table reloadData];
  CGFloat dh = _table.contentSize.height - oldH; if (dh > 0) _table.contentOffset = CGPointMake(0, oldY + dh);
  _winLoading = NO;
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_items count]; }

- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
  WAMessage *m = [self itemAtRow:ip.row];
  if (!m) return 44;
  return [WAMessageCell heightForMessage:m width:t.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  WAMessageCell *c = (WAMessageCell *)[t dequeueReusableCellWithIdentifier:@"m"];
  if (!c) c = [[WAMessageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"m"];
  WAMessage *m = [self itemAtRow:ip.row];
  if (m) [c configure:m width:t.bounds.size.width];
  // an old photo / video / voice note from the history: fetched now that it is on screen (or read from Documents/Media)
  NSArray *parts = (m.kind == WAKindAlbum) ? m.albumItems : (m ? [NSArray arrayWithObject:m] : nil);
  // also any photo whose earlier download stopped half-way (mine from the phone too): tried again on sight, at most every 30 s
  // photos sent back to their grey stand-in (memory, or beyond the first ones at start): decoded now, off the main thread
  for (WAMessage *pm in parts) if ([pm.lazyImagePath length]) [self decodeLazy:pm];
  static NSMutableDictionary *sTried; if (!sTried) sTried = [NSMutableDictionary dictionary];
  for (WAMessage *pm in parts)
    if (pm.pendingDl && !pm.dlBusy && ![pm.mediaFile length] && [WAPairing live]) {
      NSString *tk = [NSString stringWithFormat:@"%p", pm]; NSDate *last = [sTried objectForKey:tk];
      if (last && [[NSDate date] timeIntervalSinceDate:last] < 30) continue;
      [sTried setObject:[NSDate date] forKey:tk];
      NSMutableDictionary *md = [NSMutableDictionary dictionaryWithDictionary:pm.pendingDl]; [md removeObjectForKey:@"lazy"];
      [[WAPairing live] startMediaDownload:pm chat:_chat media:md];
    }
  return c;
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip {
  WAMessage *m = [self itemAtRow:ip.row];
  return NO;      // the built-in swipe (works in both directions) clashed with swipe-right-to-reply: handled by swipeReply:
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)ip { return UITableViewCellEditingStyleDelete; }
- (NSString *)tableView:(UITableView *)t titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip { return WAT(@"Elimina"); }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
  if (style != UITableViewCellEditingStyleDelete) return;
  WAMessage *m = [self itemAtRow:ip.row]; if (!m) return;
  NSArray *old = _items;
  sSwipeDeleting = YES;
  [[WAStore shared] removeMessage:m fromChat:_chat];                 // local delete ("elimina per me")
  sSwipeDeleting = NO;
  [self rebuildItems];
  NSMutableArray *gone = [NSMutableArray array]; NSUInteger i, j = 0;
  for (i = 0; i < [old count]; i++) {
    if (j < [_items count] && SameItem([old objectAtIndex:i], [_items objectAtIndex:j])) j++;
    else [gone addObject:[NSIndexPath indexPathForRow:i inSection:0]];
  }
  if ((NSUInteger)[t numberOfRowsInSection:0] != [old count] || ![gone count]) { [t reloadData]; return; }
  [t beginUpdates];
  [t deleteRowsAtIndexPaths:gone withRowAnimation:UITableViewRowAnimationLeft];     // slides out to the left
  [t endUpdates];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
  [t deselectRowAtIndexPath:ip animated:NO];
  [_field resignFirstResponder];
  WAMessage *m = [self itemAtRow:ip.row];
  if (!m || m.kind == WAKindDate || m.kind == WAKindSystem) return;
  // Slight delay so a double-tap (reaction) can cancel the single-tap action.
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [self performSelector:@selector(openMessage:) withObject:m afterDelay:0.3];
}

- (void)tapSpy:(UITapGestureRecognizer *)g { _lastTap = [g locationInView:_table]; }

static BOOL Owned(WAChat *c, WAMessage *m) { return m.kind == WAKindAlbum ? ([m.albumItems count] && [c.messages containsObject:[m.albumItems objectAtIndex:0]]) : [c.messages containsObject:m]; }


- (void)openAlbum:(WAMessage *)al {
  for (WAMessage *it in al.albumItems) if (it.pendingDl && !it.dlBusy && ![it.mediaFile length] && [WAPairing live]) {   // not loaded yet (waiting for sight / Wi-Fi): now
    NSMutableDictionary *md = [NSMutableDictionary dictionaryWithDictionary:it.pendingDl]; [md removeObjectForKey:@"lazy"];
    [[WAPairing live] startMediaDownload:it chat:_chat media:md];
  }
  NSIndexPath *ip = [_table indexPathForRowAtPoint:_lastTap];
  WAMessageCell *cell = ip ? (WAMessageCell *)[_table cellForRowAtIndexPath:ip] : nil;
  int tile = [cell respondsToSelector:@selector(tileIndexAtPoint:inView:)] ? [cell tileIndexAtPoint:_lastTap inView:_table] : 0;
  if (tile < 0) tile = 0;
  if ([al.albumItems count] > 4 && tile >= 3) {                                   // the "+N" tile: everything, videos included
    WAAlbumGridViewController *g = [[WAAlbumGridViewController alloc] initWithCollectionViewLayout:[[UICollectionViewFlowLayout alloc] init]];
    g.items = al.albumItems;
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:g] animated:YES completion:nil];
    return;
  }
  WAMessage *hit = [al.albumItems objectAtIndex:MIN((NSUInteger)tile, [al.albumItems count] - 1)];
  PhotoPagerViewController *v = WAAlbumPager(al.albumItems, hit);                   // photos and videos together; a tapped video plays full screen
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
}

- (void)openMessage:(WAMessage *)m {
  if (m.kind == WAKindAlbum) { if (Owned(_chat, m)) [self openAlbum:m]; return; }
  if (![_chat.messages containsObject:m]) return;
  if (!m.outgoing && m.replyStatus && [m.replyId length]) {         // status mention: tap opens that status
    WAStatus *hit = nil; for (WAStatus *ws in [WAStatusStore shared].items) if ([ws.sid isEqualToString:m.replyId]) { hit = ws; break; }
    if (hit) {
      NSMutableArray *grp = [NSMutableArray array]; NSUInteger st = 0;
      for (WAStatus *ws in [WAStatusStore shared].items) if (ws == hit || (!ws.mine && [ws.phone length] && [ws.phone isEqualToString:hit.phone])) { if (ws == hit) st = [grp count]; [grp addObject:ws]; }
      StatusPlayerViewController *pv = [[StatusPlayerViewController alloc] initWithStatuses:grp startIndex:st];
      [self presentViewController:pv animated:YES completion:nil];
    } else [WAUI alert:WAT(@"Lo stato non \u00e8 pi\u00f9 disponibile (dura 24 ore).")];
    return;
  }
  if (WAIsClipped(m)) {                                             // "Continua a leggere": expand the long text in place
    m.expanded = YES;
    NSIndexPath *eip = [_table indexPathForRowAtPoint:_lastTap];
    if (eip) [_table reloadRowsAtIndexPaths:[NSArray arrayWithObject:eip] withRowAnimation:UITableViewRowAnimationNone]; else [_table reloadData];
    return;
  }
  { NSIndexPath *rip = [_table indexPathForRowAtPoint:_lastTap]; WAMessageCell *rc = rip ? (WAMessageCell *)[_table cellForRowAtIndexPath:rip] : nil;
    if ([m.reactions count] && [rc respondsToSelector:@selector(reactionHitAtPoint:inView:)] && [rc reactionHitAtPoint:_lastTap inView:_table]) { [self showReactionsOf:m]; return; } }
  if (m.kind == WAKindText && [LinksIn(m.text) count]) { [self openLinksOf:m]; return; }
  if (m.kind == WAKindLocation) {
    // Real destination coordinates in the Apple Maps URL scheme.
    NSString *u = [NSString stringWithFormat:@"http://maps.apple.com/?daddr=%.6f,%.6f", m.latitude, m.longitude];
    NSURL *url = [NSURL URLWithString:u];
    if (url && ![[UIApplication sharedApplication] openURL:url]) [WAUI alert:WAT(@"Could not open Maps.")];
  } else if (m.kind == WAKindImage && [m.videoPath length]) {
    if (![[NSFileManager defaultManager] fileExistsAtPath:m.videoPath]) { [WAUI alert:WAT(@"Video non disponibile.")]; return; }
    if (m == gInlineMsg && gInlinePlayer) [WAVideoPlayer play:m.videoPath message:m title:_chat.name from:self];   // playing in the bubble: now full screen
    else WAStartInlineVideo(m, m.videoPath, _chat.name);                                                          // first tap: plays right in the chat
  } else if (m.kind == WAKindDocument) {
    NSString *fp = [m docFullPath];
    if (!fp) { [[WAPairing live] downloadDocument:m chat:_chat]; return; }
    _dic = [UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:fp]];
    _dic.delegate = self; _dic.name = m.docName;
    CGRect r = [_table convertRect:CGRectMake(_lastTap.x - 20, _lastTap.y - 20, 40, 40) toView:self.view];
    if (![_dic presentPreviewAnimated:YES]) {                           // no preview for this type (zip, rar...): offer "Open in..." with the installed apps
      if (![_dic presentOpenInMenuFromRect:r inView:self.view animated:YES]) [WAUI alert:[NSString stringWithFormat:WAT(@"Nessuna app per aprire questo file. Lo trovi in Documents/WALegacy Downloads: %@"), m.docName]];
    }
  } else if (m.kind == WAKindContact) {
    if ([m.contactSaved boolValue]) {                                   // "Scrivi"
      WAChat *dest = [[WAStore shared] chatNamed:m.contactName create:YES];
      dest.archived = NO;
      [(AppDelegate *)[UIApplication sharedApplication].delegate openChat:dest];
    } else {                                                            // "Salva contatto"
      _savingCard = m;
      [self presentNewPersonName:m.contactName phone:m.contactPhone];
    }
  } else if (m.kind == WAKindImage && ([m ensureImage], YES) && m.image) {
    // the chat's photos around this one: swipe left / right for the next and the previous
    NSMutableArray *pics = [NSMutableArray array]; for (WAMessage *x in _chat.messages) if (x.kind == WAKindImage && !x.sticker && ![x.videoPath length] && (x.image || [x.mediaFile length])) [pics addObject:x];
    NSUInteger at = [pics indexOfObject:m]; if (at == NSNotFound) { pics = [NSMutableArray arrayWithObject:m]; at = 0; }
    NSUInteger win = 10;                                                              // 10 photos either side, decoded at screen size: cheap on every iPhone
    NSUInteger from = at > win ? at - win : 0, to = MIN([pics count], at + win + 1);
    CGSize scr = [UIScreen mainScreen].bounds.size; int scrPx = (int)(MAX(scr.width, scr.height) * [UIScreen mainScreen].scale);   // decoded at screen size, not camera size
    NSMutableArray *imgs = [NSMutableArray array]; NSUInteger start = 0, k;
    for (k = from; k < to; k++) {
      WAMessage *x = [pics objectAtIndex:k]; UIImage *im = nil;
      if ([x.mediaFile length]) { NSString *fp = [[WASettings documentsPath] stringByAppendingPathComponent:x.mediaFile];
        im = (k == at || [[[fp pathExtension] lowercaseString] isEqualToString:@"png"]) ? [UIImage imageWithContentsOfFile:fp] : [WAMedia scaledImageAtPath:fp maxSide:scrPx]; }   // the one you tapped: full resolution
      if (!im) { [x ensureImage]; im = x.image; }
      if (!im) continue;
      if (k == at) start = [imgs count];
      [imgs addObject:im];
    }
    PhotoPagerViewController *v = [[PhotoPagerViewController alloc] initWithImages:imgs index:start];
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
  } else if ([m.reactions count]) {
    [self showReactionsOf:m];
  }
}

#pragma mark - search in chat

- (void)toggleSearch {
  if (_searchBox) { [self closeSearch]; return; }
  [_field resignFirstResponder];
  CGFloat w = self.view.bounds.size.width;
  _searchBox = [[UIView alloc] initWithFrame:CGRectMake(0, _headH, w, 44)];
  _searchBox.autoresizingMask = UIViewAutoresizingFlexibleWidth; _searchBox.backgroundColor = [UIColor blackColor];
  _sbar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, w - 100, 44)];
  _sbar.autoresizingMask = UIViewAutoresizingFlexibleWidth; _sbar.delegate = self; _sbar.barStyle = UIBarStyleBlack; _sbar.placeholder = WAT(@"Cerca nella chat");
  _sbar.autocapitalizationType = UITextAutocapitalizationTypeNone;
  [_searchBox addSubview:_sbar];
  NSArray *tt = [NSArray arrayWithObjects:@"\u25B2", @"\u25BC", @"\u2715", nil]; SEL sels[3] = {@selector(hitOlder), @selector(hitNewer), @selector(closeSearch)};
  for (int i = 0; i < 3; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(w - 98 + i * 32, 6, 30, 32); b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [b setTitle:[tt objectAtIndex:i] forState:UIControlStateNormal]; b.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [b addTarget:self action:sels[i] forControlEvents:UIControlEventTouchUpInside]; [_searchBox addSubview:b];
  }
  [self.view addSubview:_searchBox];
  [self layoutChat];
  [_sbar becomeFirstResponder];
}
- (void)closeSearch {
  [_sbar resignFirstResponder]; [_searchBox removeFromSuperview]; _searchBox = nil; _sbar = nil; _hits = nil;
  [self layoutChat];
}
- (void)runSearch:(NSString *)q {
  q = [q stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSMutableArray *h = [NSMutableArray array];
  if ([q length]) for (WAMessage *m in [_chat.messages copy]) {
    NSString *t = m.kind == WAKindPoll ? m.pollQuestion : (m.kind == WAKindDocument ? m.docName : m.text);
    if ([t length] && [t rangeOfString:q options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound) [h addObject:m];
  }
  _hits = h; _hitPos = (NSInteger)[h count] - 1;
  if ([h count]) [self showHit]; else if ([q length]) [self showToast:WAT(@"Nessun risultato")];
}
- (void)showToast:(NSString *)t {
  UILabel *l = (UILabel *)[self.view viewWithTag:7702];
  if (!l) {
    l = [[UILabel alloc] initWithFrame:CGRectMake(0, 50, 110, 26)]; l.tag = 7702; l.textAlignment = NSTextAlignmentCenter; l.font = [UIFont boldSystemFontOfSize:14]; l.textColor = [UIColor whiteColor];
    l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75]; l.layer.cornerRadius = 13; l.clipsToBounds = YES; l.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:l];
  }
  l.text = t; l.center = CGPointMake(self.view.bounds.size.width / 2, 63); l.alpha = 1; [self.view bringSubviewToFront:l];
  [UIView animateWithDuration:0.4 delay:1.6 options:0 animations:^{ l.alpha = 0; } completion:nil];
}
- (void)showHit {
  if (_hitPos < 0 || _hitPos >= (NSInteger)[_hits count]) return;
  WAMessage *m = [_hits objectAtIndex:_hitPos];
  NSUInteger n = [_chat.messages count], idx = [_chat.messages indexOfObject:m];
  if (idx == NSNotFound) return;
  if (n - idx > _winLimit) { _winLimit = n - idx + 10; [self rebuildItems]; [_table reloadData]; }
  NSUInteger row = [_items indexOfObject:m]; if (row == NSNotFound) return;
  NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)row inSection:0];
  [_table scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
  [self showToast:[NSString stringWithFormat:@"%ld / %lu", (long)(_hitPos + 1), (unsigned long)[_hits count]]];
  UITableViewCell *cell = [_table cellForRowAtIndexPath:ip];
  if (cell) {
    UIView *flash = [[UIView alloc] initWithFrame:cell.bounds]; flash.userInteractionEnabled = NO; flash.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    flash.backgroundColor = [UIColor colorWithRed:1 green:0.85 blue:0.2 alpha:0.35]; [cell addSubview:flash];
    [UIView animateWithDuration:1.4 animations:^{ flash.alpha = 0; } completion:^(BOOL f) { [flash removeFromSuperview]; }];
  }
}
- (void)hitOlder { if (![_hits count]) return; _hitPos = _hitPos <= 0 ? (NSInteger)[_hits count] - 1 : _hitPos - 1; [_sbar resignFirstResponder]; [self showHit]; }
- (void)hitNewer { if (![_hits count]) return; _hitPos = _hitPos >= (NSInteger)[_hits count] - 1 ? 0 : _hitPos + 1; [_sbar resignFirstResponder]; [self showHit]; }
- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)t { [self runSearch:t]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb { [sb resignFirstResponder]; }

#pragma mark - sending

- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)c { return self; }

static NSString *Snippet(WAMessage *m) {
  if (m.kind == WAKindDocument) return m.docName ? m.docName : WAT(@"Documento");
  if (m.kind == WAKindImage) return [m.videoPath length] ? WAT(@"Video") : WAT(@"Photo");
  if (m.kind == WAKindContact) return WAT(@"Contact");
  if (m.kind == WAKindPoll) return WAT(@"Poll");
  if (m.kind == WAKindLocation) return WAT(@"Location");
  if (m.kind == WAKindUnsupported) return WAT(@"Unsupported message");
  if (m.kind == WAKindAudio) return [m.audioTitle length] ? m.audioTitle : WAT(@"Voice message");
  NSString *t = [(m.text ? m.text : @"") stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
  return [t length] > 100 ? [t substringToIndex:100] : t;
}

- (void)deliver:(WAMessage *)m {
  if (!m) return;
  if (_replyTo) {
    m.replyName = _replyTo.outgoing ? WAT(@"You") : _chat.name;
    m.replyText = Snippet(_replyTo);
    m.replyId = _replyTo.msgId; m.replyFromMe = _replyTo.outgoing;
    m.replyParticipant = _replyTo.outgoing ? nil : ([_replyTo.senderPhone length] ? _replyTo.senderPhone : _chat.phone);
    [self cancelReply];
  }
  [[WAConnection shared] sendMessage:m inChat:_chat];
}

- (void)sendText {
  NSString *t = [[_field plainText] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![t length]) return;
  _field.text = @"";
  [self fieldChanged];
  if (_editTarget) { [self finishEdit:t]; return; }                               // the field was editing a sent message
  _typingOn = NO; [_typingStop invalidate]; _typingStop = nil;          // the message itself ends "typing…"
  [self deliver:[WAMessage text:t outgoing:YES]];
  _chat.draft = nil;
  if (@available(iOS 10.0, *)) { UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight]; [fb impactOccurred]; }   // a little tap when it goes out
  // (no send sound: removed on request)
}
- (void)textViewDidChange:(UITextView *)tv { if (tv == _field) [self fieldChanged]; }
- (void)sendText:(NSString *)t { if ([t length]) [self deliver:[WAMessage text:t outgoing:YES]]; }

- (void)showInfo {
  [_field resignFirstResponder];
  ContactInfoViewController *v = [[ContactInfoViewController alloc] initWithChat:_chat];
  [self.navigationController pushViewController:v animated:YES];
}

- (void)voiceCall { [WAUI alert:WAT(@"Le chiamate vocali e video non sono ancora supportate: rispondi o chiama dal telefono.")]; }
- (void)videoCall { [WAUI alert:WAT(@"Le chiamate vocali e video non sono ancora supportate: rispondi o chiama dal telefono.")]; }

#pragma mark - swipe right to reply

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (![g isKindOfClass:[UIPanGestureRecognizer class]]) return YES;
  CGPoint v = [(UIPanGestureRecognizer *)g velocityInView:_table];
  CGFloat startX = [g locationInView:self.view].x - [(UIPanGestureRecognizer *)g translationInView:self.view].x;   // where the finger came down
  if (v.x > 0 && startX < 70) return NO;                                       // from the left edge: that is "back", not "reply"
  if (!(fabsf((float)v.x) > fabsf((float)v.y) * 1.6f)) return NO;
  NSIndexPath *ip = [_table indexPathForRowAtPoint:[g locationInView:_table]];
  WAMessage *m = ip ? [self itemAtRow:ip.row] : nil;
  if (!m || m.kind == WAKindSystem || m.kind == WAKindDate) return NO;
  if (v.x > 0) return m.kind != WAKindUnsupported && m.kind != WAKindAlbum;    // right: reply
  return YES;                                                                  // left: delete
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b { return [a isKindOfClass:[UIPanGestureRecognizer class]]; }

- (void)swipeReply:(UIPanGestureRecognizer *)g {
  static UILabel *arrow = nil; static UIView *moving = nil; static NSIndexPath *sip = nil; static int dir = 0;
  CGFloat raw = [g translationInView:_table].x;
  if (g.state == UIGestureRecognizerStateBegan) {
    sip = [_table indexPathForRowAtPoint:[g locationInView:_table]];
    UITableViewCell *c = sip ? [_table cellForRowAtIndexPath:sip] : nil; moving = c ? c.contentView : nil;
    dir = raw >= 0 ? 1 : -1;
    if (!arrow) { arrow = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 32, 32)]; arrow.textAlignment = NSTextAlignmentCenter; arrow.font = [UIFont boldSystemFontOfSize:20]; arrow.textColor = [UIColor whiteColor]; arrow.layer.cornerRadius = 16; arrow.clipsToBounds = YES; }
    arrow.text = dir > 0 ? @"\u2190" : @"X"; arrow.backgroundColor = dir > 0 ? [UIColor colorWithWhite:0.55 alpha:1] : [UIColor colorWithRed:0.8 green:0.2 blue:0.2 alpha:1];
    if (c) { arrow.center = CGPointMake(dir > 0 ? 26 : c.bounds.size.width - 26, c.frame.size.height / 2); arrow.alpha = 0; [c insertSubview:arrow atIndex:0]; }
    return;
  }
  CGFloat dx = raw * dir; if (dx < 0) dx = 0; if (dx > 90) dx = 90 + (dx - 90) * 0.2f;
  if (g.state == UIGestureRecognizerStateChanged) {
    if (moving) { CGRect f = moving.frame; f.origin.x = dx * dir; moving.frame = f; arrow.alpha = MIN(1, dx / 60); }
  } else {
    BOOL fire = g.state == UIGestureRecognizerStateEnded && dx > 60 && sip;
    UIView *mv = moving; UIView *ar = arrow; NSIndexPath *ip = sip; int d = dir; moving = nil; sip = nil;
    [UIView animateWithDuration:0.2 animations:^{ if (mv) { CGRect f = mv.frame; f.origin.x = 0; mv.frame = f; } ar.alpha = 0; } completion:^(BOOL fin) { [ar removeFromSuperview]; }];
    if (fire) { WAMessage *m = [self itemAtRow:ip.row]; if (m) { if (d > 0) [self startReply:m]; else [self askDeleteScope:m]; } }
  }
}

#pragma mark - reply

- (void)startReply:(WAMessage *)m {
  if (!self.view.window || self.navigationController.topViewController != self || self.isMovingFromParentViewController) return;   // leaving: no keyboard over the list
  _replyTo = m;
  _replyName.text = m.outgoing ? WAT(@"You") : _chat.name;
  _replyText.text = Snippet(m);
  _replyBar.hidden = NO;
  [self layoutChat];
  [_field becomeFirstResponder];
  [self scrollBottom:NO];
}

- (void)cancelReply {
  _replyTo = nil;
  if (_editTarget) { _editTarget = nil; _field.text = @""; [self fieldChanged]; }   // stop editing: the field empties again
  _replyBar.hidden = YES;
  [self layoutChat];
}
// Editing happens in the input row, like WhatsApp: the bar above says what is being edited, send saves the change.
- (void)startEdit:(WAMessage *)m {
  if (!self.view.window) return;
  _replyTo = nil; _editTarget = m;
  _replyName.text = WAT(@"Edit message");
  _replyText.text = Snippet(m);
  _replyBar.hidden = NO;
  _field.text = m.text; [self fieldChanged];
  [self layoutChat];
  [_field becomeFirstResponder];
}
- (void)finishEdit:(NSString *)t {
  WAMessage *m = _editTarget; _editTarget = nil;
  _replyBar.hidden = YES; [self layoutChat];
  if (!m || !Owned(_chat, m) || ![t length] || [t isEqualToString:m.text]) return;
  NSString *gj = (_chat.isGroup && [_chat.groupJid length]) ? _chat.groupJid : nil;
  NSString *user = gj ? nil : ([_chat.phone length] ? _chat.phone : [WAPairing recipientUserForChatName:_chat.name]);
  if (![[WAPairing live] editMessageId:m.msgId text:t toUser:user group:gj]) { [WAUI alert:WAT(@"Non connesso: modifica non inviata.")]; return; }
  m.text = t; m.edited = YES;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:_chat];
}

#pragma mark - attachments

- (void)attach {
  [_field resignFirstResponder];
  NSArray *t = [NSArray arrayWithObjects:WAT(@"Acquisisci foto o video"), WAT(@"Foto o video"), WAT(@"Posizione"), WAT(@"Contatto"), WAT(@"Sondaggio"), WAT(@"Documento"), WAT(@"New emoji"), nil];
  UIView *host = self.navigationController.view ? self.navigationController.view : self.view;
  CGRect a = [host convertRect:_attachBtn.frame fromView:_attachBtn.superview];
  a = CGRectMake(a.origin.x, a.origin.y, 250, a.size.height);                         // the menu opens above the + button, flush left
  __weak ChatViewController *ws = self;
  WAShowGlassMenu(host, a, t, ^(NSInteger idx) {
    ChatViewController *ss = ws; if (!ss) return;
    if (idx == 0) [ss pick:UIImagePickerControllerSourceTypeCamera];
    else if (idx == 1) [ss pickMulti];
    else if (idx == 2) [ss sendLocation];                                          // (no "Audio": audio files go through Documents)
    else if (idx == 3) [ss sendContact];
    else if (idx == 4) [ss newPoll];
    else if (idx == 5) [ss pickDocument];
    else if (idx == 6) [ss showNewEmoji];
  });
}

// The emoji iOS 12's keyboard does not have (Unicode 12+), drawn from our downloaded pictures; a tap types it.
- (void)showNewEmoji {
  UIView *host = self.navigationController.view ? self.navigationController.view : self.view;
  NSArray *list = WANewEmoji();
  UIControl *o = [[UIControl alloc] initWithFrame:host.bounds]; o.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; o.tag = 8801;
  [o addTarget:self action:@selector(closeNewEmoji) forControlEvents:UIControlEventTouchUpInside];
  CGFloat W = host.bounds.size.width, sb = 0; if (@available(iOS 11.0, *)) sb = host.safeAreaInsets.bottom;
  CGFloat ph = 290, py = host.bounds.size.height - sb - ph - 8;
  UIView *panel = WAGlassView(CGRectMake(8, py, W - 16, ph), 20); panel.userInteractionEnabled = YES;
  UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, W - 16, ph)];
  [WAGlassContent(panel) addSubview:sv];
  if (![list count]) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectInset(sv.bounds, 20, 20)]; l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter;
    l.textColor = [UIColor colorWithWhite:1 alpha:0.7f]; l.font = [UIFont systemFontOfSize:15];
    l.text = WAT(@"Loading the list of new emoji\u2026 open this again in a moment.");
    [sv addSubview:l];
  } else {
    CGFloat cell = 44; NSUInteger cols = MAX(1, (NSUInteger)((W - 16 - 8) / cell)), i;
    CGFloat x0 = ((W - 16) - cols * cell) / 2;
    UIFont *ef = [UIFont systemFontOfSize:28];
    for (i = 0; i < [list count]; i++) {
      NSString *e = [list objectAtIndex:i];
      UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
      b.frame = CGRectMake(x0 + (i % cols) * cell, 6 + (i / cols) * cell, cell, cell);
      NSAttributedString *ea = [WAUI emojiAttributed:e font:ef color:[UIColor whiteColor]];
      if (ea) [b setAttributedTitle:ea forState:UIControlStateNormal]; else [b setTitle:e forState:UIControlStateNormal];
      b.accessibilityLabel = e;
      [b addTarget:self action:@selector(typeNewEmoji:) forControlEvents:UIControlEventTouchUpInside];
      [sv addSubview:b];
    }
    sv.contentSize = CGSizeMake(W - 16, 12 + (([list count] + cols - 1) / cols) * cell);
  }
  [o addSubview:panel]; [host addSubview:o];
  o.alpha = 0; [UIView animateWithDuration:0.2 animations:^{ o.alpha = 1; }];
}

- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)i {
  if (i == s.cancelButtonIndex) { if (s.tag == kSheetMessage || s.tag == kSheetDelete) _target = nil; return; }
  if (s.tag == kSheetLinks) { if (i >= 0 && i < (NSInteger)[_links count]) [WALinkOpener open:[_links objectAtIndex:i]]; return; }
  if (s.tag == kSheetMessage) { [self messageMenuChose:[s buttonTitleAtIndex:i]]; return; }
  if (s.tag == kSheetClear) { if (i == s.destructiveButtonIndex) [[WAStore shared] clearChat:_chat]; return; }
  if (s.tag == kSheetDelete) { [self deleteChose:[s buttonTitleAtIndex:i]]; return; }
  // Present from didDismiss so the action sheet is fully gone first (presenting while it animates out can crash on iOS 6).
  NSInteger idx = i;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (idx == 0) [self pick:UIImagePickerControllerSourceTypeCamera];
    else if (idx == 1) [self pickMulti];
    else if (idx == 2) [self pickAudio];
    else if (idx == 3) [self sendLocation];
    else if (idx == 4) [self sendContact];
    else if (idx == 5) [self newPoll];
    else if (idx == 6) [self pickDocument];
  });
}

// Sticker tray: the stickers received so far (their original WebP is kept), sent again as real stickers.
- (void)pickSticker {
  if (self.presentedViewController || _pop) return;
  WAStickerPickerViewController *sp = [[WAStickerPickerViewController alloc] init];
  __weak ChatViewController *ws = self;
  sp.completion = ^(NSString *rawPath, NSString *pngPath) {
    UIImage *img = [UIImage imageWithContentsOfFile:pngPath];
    if (!img) return;
    WAMessage *m = [[WAMessage alloc] init]; m.kind = WAKindImage; m.sticker = YES; m.outgoing = YES; m.image = img; m.stickerSrc = rawPath; m.date = [NSDate date];
    [ws deliver:m];
  };
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:sp];
  nav.navigationBar.barStyle = UIBarStyleBlack;
  if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) nav.modalPresentationStyle = UIModalPresentationFormSheet;
  [self presentViewController:nav animated:YES completion:nil];
}

// Library picker with multiple selection; photos and videos are then sent one after the other.
- (void)pickMulti {
  if (self.presentedViewController || _pop) return;
  WAMultiPickerViewController *mp = [[WAMultiPickerViewController alloc] initWithMax:30 completion:^(NSArray *assets) { [self sendAssets:assets index:0]; }];
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:mp];
  nav.navigationBar.barStyle = UIBarStyleBlack;
  if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) nav.modalPresentationStyle = UIModalPresentationFormSheet;
  [self presentViewController:nav animated:YES completion:nil];
}

- (void)sendAssets:(NSArray *)assets index:(NSUInteger)i {
  if (i >= [assets count]) return;
  ALAsset *a = [assets objectAtIndex:i];
  void (^next)(void) = ^{ dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{ [self sendAssets:assets index:i + 1]; }); };
  if (![[a valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo]) {
    @autoreleasepool {
      ALAssetRepresentation *rep = [a defaultRepresentation];
      CGImageRef ref = [rep fullResolutionImage];                                    // the full photo (fullScreenImage is only screen-sized)
      UIImage *raw = ref ? [UIImage imageWithCGImage:ref scale:1 orientation:(UIImageOrientation)[rep orientation]] : nil;
      if (!raw) { ref = [rep fullScreenImage]; raw = ref ? [UIImage imageWithCGImage:ref] : nil; }
      UIImage *img = raw ? [WAUI scaled:raw max:1600] : nil;                  // WhatsApp's own size: sharp on the other phone
      if (img) { WAMessage *m = [[WAMessage alloc] init]; m.kind = WAKindImage; m.outgoing = YES; m.image = img; m.date = [NSDate date]; [self deliver:m]; }
    }
    next();
    return;
  }
  // video: convert (bitrate from the length, up to 720p) into the chat's folder, then send
  NSURL *src = [[a defaultRepresentation] url];
  NSString *dst = WAPathInChat(_chat, [NSString stringWithFormat:@"vid_%.0f.mp4", [[NSDate date] timeIntervalSince1970] * 1000]);
  [[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
  WATranscodeVideo(src, dst, ^(BOOL ok) {
    if (ok) { [self sendVideoFileAtPath:dst]; next(); return; }
    AVURLAsset *av = [AVURLAsset URLAssetWithURL:src options:nil];                    // fallback: Apple's preset
    AVAssetExportSession *ex = [[AVAssetExportSession alloc] initWithAsset:av presetName:WAVideoPreset(av)];
    if (!ex) { next(); return; }
    ex.outputURL = [NSURL fileURLWithPath:dst]; ex.outputFileType = AVFileTypeMPEG4; ex.shouldOptimizeForNetworkUse = YES;
    [ex exportAsynchronouslyWithCompletionHandler:^{
      dispatch_async(dispatch_get_main_queue(), ^{
        if (ex.status == AVAssetExportSessionStatusCompleted) [self sendVideoFileAtPath:dst]; else [WAUI alert:WAT(@"Impossibile preparare uno dei video.")];
        next();
      });
    }];
  });
}

- (void)pick:(UIImagePickerControllerSourceType)t {
  if (self.presentedViewController || _pop) return;                         // never present two controllers at once
  if (![UIImagePickerController isSourceTypeAvailable:t]) { [WAUI alert:WAT(@"Non disponibile su questo dispositivo.")]; return; }
  UIImagePickerController *p = [[UIImagePickerController alloc] init];
  p.sourceType = t; p.delegate = self; p.allowsEditing = NO;
  NSArray *types = [UIImagePickerController availableMediaTypesForSourceType:t];     // public.image + public.movie
  if ([types count]) p.mediaTypes = types;
  p.videoQuality = UIImagePickerControllerQualityTypeHigh;                         // full quality from the picker; we convert to 960x540 ourselves
  p.videoMaximumDuration = 120;
  if (t == UIImagePickerControllerSourceTypePhotoLibrary && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
    _pop = [[UIPopoverController alloc] initWithContentViewController:p];
    _pop.delegate = self;
    [_pop presentPopoverFromRect:_attachBtn.frame inView:_bar permittedArrowDirections:UIPopoverArrowDirectionDown animated:YES];
  } else {
    [self presentViewController:p animated:YES completion:nil];
  }
}

- (void)popoverControllerDidDismissPopover:(UIPopoverController *)pc { if (pc == _pop) { _pop.delegate = nil; _pop = nil; } }

// Image handling: take the image, detach the delegate, dismiss, and only then do the (memory hungry) scaling + sending.
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  UIImage *raw = [info objectForKey:UIImagePickerControllerOriginalImage];
  NSString *mt = [info objectForKey:UIImagePickerControllerMediaType];
  NSURL *movie = [mt isEqualToString:@"public.movie"] ? [info objectForKey:UIImagePickerControllerMediaURL] : nil;
  p.delegate = nil;
  void (^send)(void) = ^{
    if (movie) { [self sendVideoAtURL:movie]; return; }
    if (!raw) return;
    @autoreleasepool {
      UIImage *img = [WAUI scaled:raw max:1600];
      if (!img) return;
      WAMessage *m = [[WAMessage alloc] init];
      m.kind = WAKindImage; m.outgoing = YES; m.image = img; m.date = [NSDate date];
      [self deliver:m];
    }
  };
  if (_pop) {
    _pop.delegate = nil;
    [_pop dismissPopoverAnimated:YES]; _pop = nil;
    dispatch_async(dispatch_get_main_queue(), send);
  } else {
    [self dismissViewControllerAnimated:YES completion:send];
  }
}
// The long-press preview in the chat list: the real chat, laid out off-screen at the given size and photographed
// (drawViewHierarchy, so the glass header and input row look as they do on screen). Nothing is marked read.
+ (UIImage *)peekImageForChat:(WAChat *)chat size:(CGSize)sz inView:(UIView *)host {
  if (!chat || !host || sz.width < 10 || sz.height < 10) return nil;
  ChatViewController *vc = [[ChatViewController alloc] initWithChat:chat];
  UIView *v = vc.view;
  v.frame = CGRectMake(-sz.width - 40, 0, sz.width, sz.height);
  [host addSubview:v];
  UIImage *img = nil;
  @try {
    [vc rebuildItems]; [vc updateHeader]; [vc layoutChat];
    [vc->_table reloadData]; [vc->_table layoutIfNeeded];
    [vc scrollBottom:NO]; [vc->_table layoutIfNeeded];
    UIGraphicsBeginImageContextWithOptions(sz, YES, 0);
    [v drawViewHierarchyInRect:CGRectMake(0, 0, sz.width, sz.height) afterScreenUpdates:YES];
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
  } @catch (NSException *e) { img = nil; }
  [v removeFromSuperview];
  [[NSNotificationCenter defaultCenter] removeObserver:vc];
  return img;
}
// A photo taken with the Chats list's camera button, sent once the chat is open.
- (void)sendImageNow:(UIImage *)raw {
  if (!raw) return;
  @autoreleasepool {
    UIImage *img = [WAUI scaled:raw max:1600]; if (!img) return;
    WAMessage *m = [[WAMessage alloc] init];
    m.kind = WAKindImage; m.outgoing = YES; m.image = img; m.date = [NSDate date];
    [self deliver:m];
  }
}
// Copies the picked video into Documents, grabs a poster frame and sends it as a video bubble.
// Sent videos, like WhatsApp: H.264 at a bitrate picked from the length so the file stays under the send limit
// (up to 720p and ~3 Mbit/s for short clips, smaller and leaner for long ones), AAC sound. NO = could not convert.
static const double kWAVideoMaxBytes = 14.0 * 1024 * 1024;
static void WATranscodeVideo(NSURL *src, NSString *dst, void (^done)(BOOL ok)) {
  AVURLAsset *as = [AVURLAsset URLAssetWithURL:src options:nil];
  AVAssetTrack *vt = [[as tracksWithMediaType:AVMediaTypeVideo] firstObject], *at = [[as tracksWithMediaType:AVMediaTypeAudio] firstObject];
  double dur = CMTimeGetSeconds(as.duration);
  if (!vt || !(dur > 0)) { done(NO); return; }
  double budget = kWAVideoMaxBytes * 8 * 0.9 / dur - (at ? 96000 : 0);               // bits per second left for the picture
  double vbr = MIN(3000000, MAX(350000, budget));
  CGFloat longSide = vbr >= 1800000 ? 1280 : (vbr >= 1000000 ? 960 : (vbr >= 600000 ? 848 : 640));
  CGSize ns = vt.naturalSize; CGFloat big = MAX(ns.width, ns.height), sc = MIN(1, longSide / MAX(big, 1));
  int w = ((int)roundf(ns.width * sc)) & ~1, h = ((int)roundf(ns.height * sc)) & ~1;    // even sizes for H.264
  if (w < 16 || h < 16) { done(NO); return; }
  NSError *err = nil;
  AVAssetReader *rd = [AVAssetReader assetReaderWithAsset:as error:&err];
  [[NSFileManager defaultManager] removeItemAtPath:dst error:NULL];
  AVAssetWriter *wr = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:dst] fileType:AVFileTypeMPEG4 error:&err];
  if (!rd || !wr) { done(NO); return; }
  wr.shouldOptimizeForNetworkUse = YES;
  AVAssetReaderTrackOutput *vo = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:vt outputSettings:[NSDictionary dictionaryWithObject:[NSNumber numberWithInt:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] forKey:(id)kCVPixelBufferPixelFormatTypeKey]];
  vo.alwaysCopiesSampleData = NO;
  NSDictionary *comp = [NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithDouble:vbr], AVVideoAverageBitRateKey, AVVideoProfileLevelH264HighAutoLevel, AVVideoProfileLevelKey, [NSNumber numberWithInt:60], AVVideoMaxKeyFrameIntervalKey, nil];
  AVAssetWriterInput *vi = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:[NSDictionary dictionaryWithObjectsAndKeys:AVVideoCodecH264, AVVideoCodecKey, [NSNumber numberWithInt:w], AVVideoWidthKey, [NSNumber numberWithInt:h], AVVideoHeightKey, AVVideoScalingModeResizeAspectFill, AVVideoScalingModeKey, comp, AVVideoCompressionPropertiesKey, nil]];
  vi.transform = vt.preferredTransform; vi.expectsMediaDataInRealTime = NO;            // portrait stays portrait
  if (![rd canAddOutput:vo] || ![wr canAddInput:vi]) { done(NO); return; }
  [rd addOutput:vo]; [wr addInput:vi];
  AVAssetReaderTrackOutput *ao = nil; AVAssetWriterInput *ai = nil;
  if (at) {
    int ch = 2; CMAudioFormatDescriptionRef fd = (__bridge CMAudioFormatDescriptionRef)[at.formatDescriptions firstObject];
    const AudioStreamBasicDescription *asbd = fd ? CMAudioFormatDescriptionGetStreamBasicDescription(fd) : NULL; if (asbd && asbd->mChannelsPerFrame == 1) ch = 1;
    AudioChannelLayout lay; memset(&lay, 0, sizeof lay); lay.mChannelLayoutTag = ch == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo;
    ao = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:at outputSettings:[NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithInt:kAudioFormatLinearPCM], AVFormatIDKey, [NSNumber numberWithInt:ch], AVNumberOfChannelsKey, [NSNumber numberWithInt:44100], AVSampleRateKey, nil]];
    ai = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:[NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithInt:kAudioFormatMPEG4AAC], AVFormatIDKey, [NSNumber numberWithInt:ch], AVNumberOfChannelsKey, [NSNumber numberWithInt:44100], AVSampleRateKey, [NSNumber numberWithInt:ch == 1 ? 64000 : 96000], AVEncoderBitRateKey, [NSData dataWithBytes:&lay length:sizeof lay], AVChannelLayoutKey, nil]];
    ai.expectsMediaDataInRealTime = NO;
    if ([rd canAddOutput:ao] && [wr canAddInput:ai]) { [rd addOutput:ao]; [wr addInput:ai]; } else { ao = nil; ai = nil; }
  }
  if (![rd startReading] || ![wr startWriting]) { done(NO); return; }
  [wr startSessionAtSourceTime:kCMTimeZero];
  dispatch_group_t g = dispatch_group_create();
  dispatch_queue_t vq = dispatch_queue_create("wa.vtx.v", DISPATCH_QUEUE_SERIAL), aq = dispatch_queue_create("wa.vtx.a", DISPATCH_QUEUE_SERIAL);
  void (^pump)(AVAssetReaderOutput *, AVAssetWriterInput *, dispatch_queue_t) = ^(AVAssetReaderOutput *o, AVAssetWriterInput *in, dispatch_queue_t q) {
    dispatch_group_enter(g);
    __block BOOL fin = NO;
    [in requestMediaDataWhenReadyOnQueue:q usingBlock:^{
      while (!fin && [in isReadyForMoreMediaData]) {
        @autoreleasepool {
          CMSampleBufferRef sb = [o copyNextSampleBuffer];
          if (!sb || rd.status != AVAssetReaderStatusReading) { if (sb) CFRelease(sb); fin = YES; [in markAsFinished]; dispatch_group_leave(g); break; }
          BOOL okA = [in appendSampleBuffer:sb]; CFRelease(sb);
          if (!okA) { fin = YES; [in markAsFinished]; dispatch_group_leave(g); break; }
        }
      }
    }];
  };
  pump(vo, vi, vq); if (ao) pump(ao, ai, aq);
  dispatch_group_notify(g, dispatch_get_main_queue(), ^{
    if (rd.status == AVAssetReaderStatusFailed || wr.status == AVAssetWriterStatusFailed) { [rd cancelReading]; [wr cancelWriting]; done(NO); return; }
    [wr finishWritingWithCompletionHandler:^{ dispatch_async(dispatch_get_main_queue(), ^{ done(wr.status == AVAssetWriterStatusCompleted); }); }];
  });
}
static NSString *WAVideoPreset(AVAsset *av) {
  NSArray *ok = [AVAssetExportSession exportPresetsCompatibleWithAsset:av];
  if ([ok containsObject:AVAssetExportPreset960x540]) return AVAssetExportPreset960x540;
  if ([ok containsObject:AVAssetExportPreset640x480]) return AVAssetExportPreset640x480;
  return AVAssetExportPresetMediumQuality;
}
- (void)sendVideoAtURL:(NSURL *)url {
  if (!url) return;
  NSString *dst = WAPathInChat(_chat, [NSString stringWithFormat:@"vid_%.0f.mp4", [[NSDate date] timeIntervalSince1970] * 1000]);
  [[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
  WATranscodeVideo(url, dst, ^(BOOL ok) {
    if (ok) { [self sendVideoFileAtPath:dst]; return; }
    [self sendVideoAtURLWithPreset:url to:dst];                                     // could not convert this one: Apple's preset as before
  });
}
- (void)sendVideoAtURLWithPreset:(NSURL *)url to:(NSString *)dst {
  AVURLAsset *av = [AVURLAsset URLAssetWithURL:url options:nil];
  AVAssetExportSession *ex = [[AVAssetExportSession alloc] initWithAsset:av presetName:WAVideoPreset(av)];
  if (!ex) {                                                                       // cannot convert: send the file as it is
    NSString *raw = [[dst stringByDeletingPathExtension] stringByAppendingPathExtension:@"mov"];
    if (![[NSFileManager defaultManager] copyItemAtURL:url toURL:[NSURL fileURLWithPath:raw] error:nil]) { [WAUI alert:WAT(@"Impossibile leggere il video.")]; return; }
    [self sendVideoFileAtPath:raw]; return;
  }
  ex.outputURL = [NSURL fileURLWithPath:dst]; ex.outputFileType = AVFileTypeMPEG4; ex.shouldOptimizeForNetworkUse = YES;
  [ex exportAsynchronouslyWithCompletionHandler:^{
    dispatch_async(dispatch_get_main_queue(), ^{
      if (ex.status == AVAssetExportSessionStatusCompleted) [self sendVideoFileAtPath:dst]; else [WAUI alert:WAT(@"Impossibile preparare uno dei video.")];
    });
  }];
}
- (void)sendVideoFileAtPath:(NSString *)dst {
  UIImage *poster = nil;
  @autoreleasepool {
    AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:dst] options:nil];
    AVAssetImageGenerator *g = [[AVAssetImageGenerator alloc] initWithAsset:as];
    g.appliesPreferredTrackTransform = YES;
    g.maximumSize = CGSizeMake(480, 480);
    CGImageRef ref = [g copyCGImageAtTime:CMTimeMake(1, 2) actualTime:NULL error:nil];
    if (ref) { poster = [UIImage imageWithCGImage:ref]; CGImageRelease(ref); }
  }
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindImage; m.outgoing = YES; m.date = [NSDate date];
  m.image = poster ? poster : [WAUI mediaPlaceholderSize:CGSizeMake(200, 150)];
  m.videoPath = dst;
  [self deliver:m];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)p {
  p.delegate = nil;
  if (_pop) { _pop.delegate = nil; [_pop dismissPopoverAnimated:YES]; _pop = nil; } else [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)pickAudio {
  if (self.presentedViewController) return;
  MPMediaPickerController *mp = [[MPMediaPickerController alloc] initWithMediaTypes:MPMediaTypeAnyAudio];
  mp.delegate = self; mp.allowsPickingMultipleItems = NO;
  [self presentViewController:mp animated:YES completion:nil];
}
- (void)mediaPickerDidCancel:(MPMediaPickerController *)mp { mp.delegate = nil; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)mediaPicker:(MPMediaPickerController *)mp didPickMediaItems:(MPMediaItemCollection *)col {
  mp.delegate = nil;
  [self dismissViewControllerAnimated:YES completion:nil];
  if (![col.items count]) return;
  MPMediaItem *it = [col.items objectAtIndex:0];
  NSURL *u = [it valueForProperty:MPMediaItemPropertyAssetURL];
  if (!u) { [WAUI alert:WAT(@"Brano non disponibile (protetto da DRM o solo in iCloud).")]; return; }
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindAudio; m.outgoing = YES; m.audioPath = [u absoluteString]; m.date = [NSDate date];
  m.duration = [[it valueForProperty:MPMediaItemPropertyPlaybackDuration] doubleValue];
  [WAAudioView extractMetadata:u intoMessage:m];
  if (![m.audioTitle length]) m.audioTitle = [it valueForProperty:MPMediaItemPropertyTitle];
  if (![m.audioArtist length]) m.audioArtist = [it valueForProperty:MPMediaItemPropertyArtist];
  if (![m.audioAlbum length]) m.audioAlbum = [it valueForProperty:MPMediaItemPropertyAlbumTitle];
  [self deliver:m];
}

- (void)sendLocation {
  if (_loc) return;
  if (![CLLocationManager locationServicesEnabled]) { [WAUI alert:WAT(@"Localizzazione non attiva.")]; return; }
  CLAuthorizationStatus st = [CLLocationManager authorizationStatus];
  if (st == kCLAuthorizationStatusDenied || st == kCLAuthorizationStatusRestricted) { [WAUI alert:WAT(@"WALegacy has no access to your location. Allow it in Settings > Privacy > Location Services.")]; return; }
  _loc = [[CLLocationManager alloc] init];
  _loc.delegate = self; _loc.desiredAccuracy = kCLLocationAccuracyBest;
  if (st == kCLAuthorizationStatusNotDetermined) { [_loc requestWhenInUseAuthorization]; return; }   // iOS 8+: nothing arrives without asking first; the answer comes in didChangeAuthorizationStatus
  [_loc startUpdatingLocation];
  [self performSelector:@selector(locationTimeout) withObject:nil afterDelay:12];
}
- (void)locationManager:(CLLocationManager *)m didChangeAuthorizationStatus:(CLAuthorizationStatus)st {
  if (m != _loc || st == kCLAuthorizationStatusNotDetermined) return;
  if (st == kCLAuthorizationStatusAuthorizedWhenInUse || st == kCLAuthorizationStatusAuthorizedAlways) { [m startUpdatingLocation]; [self performSelector:@selector(locationTimeout) withObject:nil afterDelay:12]; }
  else { m.delegate = nil; _loc = nil; }
}
// no precise fix after 12 s: send the last known one rather than nothing
- (void)locationTimeout {
  CLLocationManager *m = _loc; if (!m) return;
  CLLocation *l = m.location; [m stopUpdatingLocation]; m.delegate = nil; _loc = nil;
  if (l) [self deliver:[WAMessage location:l.coordinate.latitude lon:l.coordinate.longitude outgoing:YES]];
  else [WAUI alert:WAT(@"Impossibile ottenere la posizione.")];
}
- (void)locationManager:(CLLocationManager *)m didUpdateLocations:(NSArray *)locs {
  if (m != _loc) return;
  CLLocation *l = [locs lastObject];
  if (!l || l.horizontalAccuracy < 0) return;                                   // not a real fix yet
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(locationTimeout) object:nil];
  [m stopUpdatingLocation]; m.delegate = nil; _loc = nil;
  if (!l) return;
  [self deliver:[WAMessage location:l.coordinate.latitude lon:l.coordinate.longitude outgoing:YES]];
}
- (void)locationManager:(CLLocationManager *)m didFailWithError:(NSError *)e {
  [m stopUpdatingLocation]; m.delegate = nil; _loc = nil;
  [WAUI alert:WAT(@"Impossibile ottenere la posizione.")];
}

#pragma mark - polls
- (void)newPoll {
  WAPollViewController *pv = [[WAPollViewController alloc] init];
  pv.completion = ^(NSString *q, NSArray *opts) {
    uint8_t rs[32]; int ri; for (ri = 0; ri < 32; ri++) rs[ri] = (uint8_t)arc4random();
    WAMessage *m = [WAMessage pollQuestion:q options:opts secret:[NSData dataWithBytes:rs length:32] outgoing:YES];
    [self deliver:m];
  };
  UINavigationController *nv = [[UINavigationController alloc] initWithRootViewController:pv];
  nv.navigationBar.tintColor = [WAUI navTint];
  [self presentViewController:nv animated:YES completion:nil];
}

// Documents come from the Files app (iCloud Drive, On My iPhone, other apps' storage...).
- (void)typeNewEmoji:(UIButton *)b {
  NSString *e = b.accessibilityLabel; if (![e length]) return;
  [_field insertText:e]; [self fieldChanged];
}
- (void)closeNewEmoji {
  UIView *host = self.navigationController.view ? self.navigationController.view : self.view;
  UIView *o = [host viewWithTag:8801]; if (!o) return;
  [UIView animateWithDuration:0.18 animations:^{ o.alpha = 0; } completion:^(BOOL f) { [o removeFromSuperview]; }];
}
- (void)pickDocument {
  if (self.presentedViewController) return;
  UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:[NSArray arrayWithObjects:@"public.item", @"public.content", @"public.data", nil] inMode:UIDocumentPickerModeImport];
  p.delegate = self;
  [self presentViewController:p animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls { NSURL *u = [urls firstObject]; if (u) [self sendPickedDocument:u]; }
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentAtURL:(NSURL *)url { [self sendPickedDocument:url]; }
- (void)sendPickedDocument:(NSURL *)url {
  BOOL scoped = [url startAccessingSecurityScopedResource];
  NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[url lastPathComponent]];   // import mode already copied it; keep our own copy to send
  [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
  BOOL ok = [[NSFileManager defaultManager] copyItemAtURL:url toURL:[NSURL fileURLWithPath:tmp] error:NULL];
  if (scoped) [url stopAccessingSecurityScopedResource];
  if (ok) [self sendDocumentAtPath:tmp]; else [WAUI alert:WAT(@"File vuoto o non leggibile.")];
}
- (void)sendDocumentAtPath:(NSString *)src {
  NSFileManager *fm = [NSFileManager defaultManager];
  unsigned long long sz = [[[fm attributesOfItemAtPath:src error:NULL] objectForKey:NSFileSize] unsignedLongLongValue];
  if (sz == 0) { [WAUI alert:WAT(@"File vuoto o non leggibile.")]; return; }
  if (sz > 25ULL * 1024 * 1024) { [WAUI alert:WAT(@"File troppo grande (massimo 25 MB per ora).")]; return; }
  NSString *name = [src lastPathComponent];
  NSString *dir = [[WASettings documentsPath] stringByAppendingPathComponent:@"WALegacy Downloads"];
  [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
  NSString *dst = [dir stringByAppendingPathComponent:name]; int n = 1;
  while ([fm fileExistsAtPath:dst] && ![dst isEqualToString:src]) { dst = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ (%d).%@", [name stringByDeletingPathExtension], n++, [name pathExtension]]]; }
  if (![dst isEqualToString:src] && ![fm copyItemAtPath:src toPath:dst error:NULL]) { [WAUI alert:WAT(@"Impossibile leggere il file.")]; return; }
  WAMessage *m = [WAMessage document:name mime:DocMimeFor(name) size:(double)(unsigned int)sz outgoing:YES];
  m.docFile = [@"WALegacy Downloads" stringByAppendingPathComponent:[dst lastPathComponent]];
  [self deliver:m];
}
- (void)sendContact {
  if (self.presentedViewController) return;
  ContactsViewController *c = [[ContactsViewController alloc] init];
  c.pickHandler = ^(NSDictionary *d) {
    NSString *nm = [d objectForKey:@"name"], *ph = [d objectForKey:@"phone"];
    if (![nm length] && ![ph length]) return;
    WAMessage *cm = [WAMessage contact:nm phone:ph outgoing:YES];
    cm.contactSaved = [NSNumber numberWithBool:YES];        // it comes from the address book
    [self deliver:cm];
  };
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:c] animated:YES completion:nil];
}

#pragma mark - voice notes (hold to record)

// Tap = recording panel (trash / timer / pause / "1" listen-once / send); hold = push-to-talk with slide-left-to-cancel.
static UIView *sPanel; static UILabel *sTimeLbl; static UIButton *sPauseBtn, *sOnceBtn; static NSTimer *sTick; static BOOL sOnce, sPausedRec;

- (void)micTap {
  if (_rec) return;
  [self startRec];
  if (_rec) [self showRecPanel];
}

static UIImage *RecGlyph(BOOL pause) {                                            // pause bars / play triangle, white
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), NO, 0);
  [[UIColor whiteColor] setFill];
  if (pause) { [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3, 2, 3.6, 12) cornerRadius:1.2] fill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(9.4, 2, 3.6, 12) cornerRadius:1.2] fill]; }
  else { UIBezierPath *t = [UIBezierPath bezierPath]; [t moveToPoint:CGPointMake(4, 2)]; [t addLineToPoint:CGPointMake(4, 14)]; [t addLineToPoint:CGPointMake(14, 8)]; [t closePath]; [t fill]; }
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return i;
}
static NSMutableArray *sLevels;

// Recording panel in the Messages look: trash on the left, a glass capsule with the red dot, the time and the live
// sound level, then pause and the green send button.
- (void)showRecPanel {
  sOnce = NO; sPausedRec = NO; sLevels = [NSMutableArray array];
  CGFloat w = _bar.bounds.size.width, h = _bar.bounds.size.height, d = 36, cy = (h - d) / 2;
  sPanel = [[UIView alloc] initWithFrame:_bar.bounds]; sPanel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  sPanel.backgroundColor = [UIColor blackColor];
  UIButton *tr = WAGlassButton(CGRectMake(8, cy, d, d), [WAUI trashIcon:18 color:WA_RGB(255, 69, 58)]);
  [tr addTarget:self action:@selector(recTrash) forControlEvents:UIControlEventTouchUpInside]; [sPanel addSubview:tr];
  UIButton *sd = [UIButton buttonWithType:UIButtonTypeCustom]; sd.frame = CGRectMake(w - 8 - d, cy, d, d);
  { UIGraphicsBeginImageContextWithOptions(CGSizeMake(d, d), NO, 0); [WAGreen() setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, d, d)] fill];
    UIImage *disc = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); [sd setBackgroundImage:disc forState:UIControlStateNormal]; }
  [sd setImage:WASendGlyph(18) forState:UIControlStateNormal];
  sd.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; [sd addTarget:self action:@selector(recSend) forControlEvents:UIControlEventTouchUpInside]; [sPanel addSubview:sd];
  sPauseBtn = WAGlassButton(CGRectMake(w - 8 - d - 8 - d, cy, d, d), RecGlyph(YES));
  sPauseBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; [sPauseBtn addTarget:self action:@selector(recPause) forControlEvents:UIControlEventTouchUpInside]; [sPanel addSubview:sPauseBtn];
  CGFloat gx = 8 + d + 8, gw = w - gx - (8 + d + 8 + d + 8);
  UIView *cap = WAGlassView(CGRectMake(gx, cy, gw, d), d / 2); cap.autoresizingMask = UIViewAutoresizingFlexibleWidth; [sPanel addSubview:cap];
  UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(gx + 14, h / 2 - 4.5f, 9, 9)]; dot.layer.cornerRadius = 4.5f; dot.backgroundColor = WA_RGB(255, 69, 58); dot.tag = 77; [sPanel addSubview:dot];
  sTimeLbl = [[UILabel alloc] initWithFrame:CGRectMake(gx + 30, 0, 44, h)]; sTimeLbl.backgroundColor = [UIColor clearColor];
  sTimeLbl.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium]; sTimeLbl.textColor = [UIColor whiteColor]; sTimeLbl.text = @"0:00"; [sPanel addSubview:sTimeLbl];
  UIView *lv = [[UIView alloc] initWithFrame:CGRectMake(gx + 78, cy + 6, MAX(10, gw - 78 - 14), d - 12)]; lv.tag = 78; lv.clipsToBounds = YES; lv.userInteractionEnabled = NO;
  lv.autoresizingMask = UIViewAutoresizingFlexibleWidth; [sPanel addSubview:lv];
  sPanel.alpha = 0; [_bar addSubview:sPanel];
  [UIView animateWithDuration:0.18 animations:^{ sPanel.alpha = 1; }];
  [sTick invalidate]; sTick = [NSTimer scheduledTimerWithTimeInterval:0.08 target:self selector:@selector(recTick) userInfo:nil repeats:YES];
}

- (void)hideRecPanel {
  [sTick invalidate]; sTick = nil;
  UIView *p = sPanel; sPanel = nil;
  if (p) [UIView animateWithDuration:0.15 animations:^{ p.alpha = 0; } completion:^(BOOL f) { [p removeFromSuperview]; }];
}

- (void)recTick {
  if (!_rec) return;
  int s = (int)_rec.currentTime; sTimeLbl.text = [NSString stringWithFormat:@"%d:%02d", s / 60, s % 60];
  UIView *dot = [sPanel viewWithTag:77]; dot.alpha = sPausedRec ? 0.3 : ((int)(_rec.currentTime * 2) % 2 ? 1.0 : 0.4);
  UIView *lv = [sPanel viewWithTag:78]; if (!lv) return;
  float lvl = 0;
  if (!sPausedRec) { [_rec updateMeters]; float db = [_rec averagePowerForChannel:0]; lvl = MAX(0.0f, MIN(1.0f, (db + 50) / 45)); }
  if (sPausedRec) return;
  [sLevels addObject:[NSNumber numberWithFloat:lvl]];
  NSUInteger n = (NSUInteger)(lv.bounds.size.width / 4.5f);
  while ([sLevels count] > n) [sLevels removeObjectAtIndex:0];
  while ([lv.subviews count] < n) { UIView *b = [[UIView alloc] init]; b.backgroundColor = [UIColor whiteColor]; b.layer.cornerRadius = 1.25f; [lv addSubview:b]; }
  CGFloat H = lv.bounds.size.height; NSUInteger i, off = n - [sLevels count];             // newest on the right, scrolling left like Messages
  for (i = 0; i < [lv.subviews count]; i++) {
    UIView *b = [lv.subviews objectAtIndex:i];
    if (i < off || i >= n) { b.hidden = YES; continue; }
    CGFloat v = [[sLevels objectAtIndex:i - off] floatValue], bh = MAX(3, H * v);
    b.hidden = NO; b.frame = CGRectMake(i * 4.5f, (H - bh) / 2, 2.5f, bh);
  }
}

- (void)recPause {
  if (!_rec) return;
  if (sPausedRec) { [_rec record]; sPausedRec = NO; [sPauseBtn setImage:RecGlyph(YES) forState:UIControlStateNormal]; }
  else { [_rec pause]; sPausedRec = YES; [sPauseBtn setImage:RecGlyph(NO) forState:UIControlStateNormal]; }
}

- (void)recOnce {
  sOnce = !sOnce;
  [sOnceBtn setTitleColor:(sOnce ? WAGreen() : [UIColor blackColor]) forState:UIControlStateNormal];
  sOnceBtn.layer.borderWidth = sOnce ? 2 : 0; sOnceBtn.layer.borderColor = [WAGreen() CGColor];
  _field.placeholder = WAT(@"WhatsApp");
  AudioServicesPlaySystemSound(1104);
}

- (void)recSend { [self stopRec:YES]; }
- (void)recTrash { [self trashRecording]; }

static CGFloat sRecX = 0; static BOOL sRecCancel = NO; static UILabel *sRecHint = nil;

// Hold to record; slide the finger to the left to cancel: the recording is thrown into a little trash can.
- (void)micHold:(UILongPressGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) {
    sRecX = [g locationInView:_bar].x; sRecCancel = NO;
    [self startRec];
    if (_rec) {
      if (!sRecHint) { sRecHint = [[UILabel alloc] init]; sRecHint.backgroundColor = [UIColor clearColor]; sRecHint.font = [UIFont boldSystemFontOfSize:14]; sRecHint.textAlignment = NSTextAlignmentCenter; }
      sRecHint.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium]; sRecHint.frame = CGRectMake(14, 8, _bar.bounds.size.width - 70, 28); sRecHint.text = WAT(@"\u25C0  Scorri a sinistra per annullare"); sRecHint.textColor = [UIColor colorWithWhite:1 alpha:0.75f];
      sRecHint.transform = CGAffineTransformIdentity; sRecHint.alpha = 1; sRecHint.backgroundColor = WA_RGB(28, 28, 30); sRecHint.layer.cornerRadius = 14; sRecHint.clipsToBounds = YES;
      [_bar addSubview:sRecHint];
    }
  } else if (g.state == UIGestureRecognizerStateChanged) {
    if (!_rec) return;
    CGFloat dx = [g locationInView:_bar].x - sRecX;
    BOOL c = dx < -60;
    if (c != sRecCancel) {
      sRecCancel = c;
      sRecHint.text = c ? WAT(@"\U0001F5D1  Rilascia per eliminare") : WAT(@"\u25C0  Scorri a sinistra per annullare");
      sRecHint.textColor = c ? WA_RGB(255, 69, 58) : [UIColor colorWithWhite:1 alpha:0.75f];
    }
    CGFloat shift = MIN(0, MAX(-90, dx)); sRecHint.frame = CGRectMake(14 + shift * 0.4, 8, _bar.bounds.size.width - 70, 28);
  } else if (g.state == UIGestureRecognizerStateEnded) {
    if (sRecCancel && _rec) [self trashRecording]; else { [sRecHint removeFromSuperview]; [self stopRec:YES]; }
  } else if (g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
    [sRecHint removeFromSuperview]; [self stopRec:NO];
  }
}

// little animation: the can pops up, shakes, then the line shrinks away
- (void)trashRecording {
  [self stopRec:NO];
  AudioServicesPlaySystemSound(1105);
  UIImageView *h = [[UIImageView alloc] initWithImage:[WAUI trashIcon:30 color:WA_RGB(70, 76, 88)]];
  h.center = CGPointMake(30, _bar.bounds.size.height / 2); [_bar addSubview:h];
  h.transform = CGAffineTransformMakeScale(0.2, 0.2);
  [UIView animateWithDuration:0.18 animations:^{ h.transform = CGAffineTransformMakeScale(1.15, 1.15); } completion:^(BOOL f1) {
    [UIView animateWithDuration:0.08 animations:^{ h.transform = CGAffineTransformMakeRotation(0.35); } completion:^(BOOL f2) {
      [UIView animateWithDuration:0.08 animations:^{ h.transform = CGAffineTransformMakeRotation(-0.35); } completion:^(BOOL f3) {
        [UIView animateWithDuration:0.28 animations:^{ h.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.1, 0.1), CGAffineTransformMakeTranslation(0, 24)); h.alpha = 0; } completion:^(BOOL f4) { [h removeFromSuperview]; }];
      }];
    }];
  }];
}

- (void)startRec {
  if (_rec) return;
  [WAAudioView stopCurrent]; gWARecording = YES;
  AVAudioSession *s = [AVAudioSession sharedInstance];
  [s setCategory:AVAudioSessionCategoryPlayAndRecord error:nil];
  [s setActive:YES error:nil];
  _recPath = WAPathInChat(_chat, [NSString stringWithFormat:@"vn_%.0f.wav", [[NSDate date] timeIntervalSince1970]]);
  NSDictionary *set = [NSDictionary dictionaryWithObjectsAndKeys:
    [NSNumber numberWithInt:kAudioFormatLinearPCM], AVFormatIDKey,
    [NSNumber numberWithFloat:16000.0], AVSampleRateKey,
    [NSNumber numberWithInt:1], AVNumberOfChannelsKey,
    [NSNumber numberWithInt:16], AVLinearPCMBitDepthKey,
    [NSNumber numberWithBool:NO], AVLinearPCMIsBigEndianKey,
    [NSNumber numberWithBool:NO], AVLinearPCMIsFloatKey, nil];
  AVAudioRecorder *r = [[AVAudioRecorder alloc] initWithURL:[NSURL fileURLWithPath:_recPath] settings:set error:nil];
  r.meteringEnabled = YES;                                                          // the live level in the recording panel
  if (!r || ![r record]) { gWARecording = NO; [WAUI alert:WAT(@"Impossibile registrare (microfono non disponibile?).")]; return; }
  _rec = r; _recStart = [NSDate date];
  [_micBtn setImage:WAGlyph(@"mic", 22, WA_RGB(255, 69, 58)) forState:UIControlStateNormal];   // the same modern mic, red while recording
  CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];   // gentle pulse while recording
  pulse.fromValue = [NSNumber numberWithFloat:1.0]; pulse.toValue = [NSNumber numberWithFloat:0.35];
  pulse.duration = 0.6; pulse.autoreverses = YES; pulse.repeatCount = HUGE_VALF;
  pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
  [_micBtn.layer addAnimation:pulse forKey:@"rec"];
  _field.placeholder = WAT(@"Registrazione... rilascia per inviare");
  AudioServicesPlaySystemSound(1113);
}

- (void)stopRec:(BOOL)send {
  if (!_rec) return;
  NSTimeInterval d = _rec.currentTime; if (d < 0.05) d = [[NSDate date] timeIntervalSinceDate:_recStart];
  BOOL once = sOnce; sOnce = NO; sPausedRec = NO; gWARecording = NO;
  [_rec stop];
  [self hideRecPanel];
  NSString *path = _recPath;
  _rec = nil;
  [_micBtn.layer removeAnimationForKey:@"rec"];
  [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
  [_micBtn setImage:WAGlyph(@"mic", 22, [UIColor colorWithWhite:1 alpha:0.55f]) forState:UIControlStateNormal];
  _field.placeholder = WAT(@"WhatsApp");
  if (send && d >= 0.7) {
    WAMessage *m = [[WAMessage alloc] init];
    m.kind = WAKindAudio; m.outgoing = YES; m.audioPath = path; m.duration = d; m.date = [NSDate date]; m.viewOnce = once;
    [self deliver:m];
  } else if (path) {
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
  }
}

#pragma mark - message menu: Reply / Forward / Delete (long press)

static NSArray *Emojis(void) {
  return [NSArray arrayWithObjects:@"\U0001F44D", @"❤️", @"\U0001F602", @"\U0001F632", @"\U0001F622", @"\U0001F64F", nil];
}

- (void)longPress:(UILongPressGestureRecognizer *)g {
  if (g.state != UIGestureRecognizerStateBegan) return;
  NSIndexPath *ip = [_table indexPathForRowAtPoint:[g locationInView:_table]];
  WAMessage *m = ip ? [self itemAtRow:ip.row] : nil;
  if (!m || m.kind == WAKindSystem || m.kind == WAKindDate) return;
  [self showContextMenuFor:m row:ip.row];
}

// The menu entries for a message (titles double as the action keys of messageMenuChose:)
- (NSArray *)menuTitlesFor:(WAMessage *)m {
  NSMutableArray *t = [NSMutableArray array];
  if (m.kind != WAKindUnsupported && m.kind != WAKindAlbum) {
    [t addObject:WAT(@"Reply")];
    if (m.kind == WAKindText) [t addObject:WAT(@"Copy")];
    [t addObject:WAT(@"Forward")];
    if (m.kind == WAKindImage && !m.sticker && ([m.videoPath length] || m.image)) [t addObject:WAT(@"Salva nella galleria")];
    [t addObject:m.starred ? WAT(@"Togli stella") : WAT(@"Stella")];
    if (m.kind == WAKindText && m.outgoing && [m.msgId length] && m.date && [[NSDate date] timeIntervalSinceDate:m.date] < 900 && [WAPairing live]) [t addObject:WAT(@"Modifica")];
    if ([LinksIn(m.text) count]) [t addObject:WAT(@"Apri link")];
    if ([m.reactions count]) [t addObject:WAT(@"Reazioni")];
    if (_chat.isGroup && m.outgoing) [t addObject:WAT(@"Info")];
  }
  [t addObject:WAT(@"Elimina")];
  return t;
}

// Messages look: the chat blurs, the message lifts out, the tapback bar sits above it and the menu below.
- (void)showContextMenuFor:(WAMessage *)m row:(NSInteger)row {
  [_field resignFirstResponder];
  [self hidePopup];
  _target = m;
  UITableViewCell *cell = [_table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
  UIView *host = self.navigationController.view ? self.navigationController.view : self.view;     // above the header and the input row
  CGRect cr = [host convertRect:[_table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]] fromView:_table];
  CGFloat W = host.bounds.size.width, H = host.bounds.size.height, st = 20, sbm = 0;
  if (@available(iOS 11.0, *)) { st = host.safeAreaInsets.top; sbm = host.safeAreaInsets.bottom; }

  _overlay = [[UIControl alloc] initWithFrame:host.bounds];
  _overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_overlay addTarget:self action:@selector(hidePopup) forControlEvents:UIControlEventTouchUpInside];
  UIVisualEffectView *dim = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
  dim.frame = _overlay.bounds; dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; dim.userInteractionEnabled = NO;
  [_overlay addSubview:dim];
  [host addSubview:_overlay];

  UIView *snap = cell ? [cell snapshotViewAfterScreenUpdates:NO] : nil;
  // menu
  NSArray *titles = [self menuTitlesFor:m];
  CGFloat mw = 250, rh = 44, mh = rh * [titles count];
  UIView *menu = WAGlassView(CGRectMake(0, 0, mw, mh), 14); menu.userInteractionEnabled = YES;   // (glass views are passive by default)
  NSUInteger i;
  for (i = 0; i < [titles count]; i++) {
    NSString *t = [titles objectAtIndex:i];
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, i * rh, mw, rh);
    b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft; b.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
    b.titleLabel.font = [UIFont systemFontOfSize:17];
    [b setTitle:t forState:UIControlStateNormal];
    BOOL red = [t isEqualToString:WAT(@"Elimina")];
    [b setTitleColor:red ? WA_RGB(255, 69, 58) : [UIColor whiteColor] forState:UIControlStateNormal];
    [b setBackgroundImage:WAPixel([UIColor colorWithWhite:1 alpha:0.12f]) forState:UIControlStateHighlighted];
    [b addTarget:self action:@selector(menuPicked:) forControlEvents:UIControlEventTouchUpInside];
    if ([b respondsToSelector:@selector(contentView)]) {}
    [WAGlassContent(menu) addSubview:b];
    if (i) { UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(0, i * rh, mw, 0.5f)]; sep.backgroundColor = [UIColor colorWithWhite:1 alpha:0.15f]; [WAGlassContent(menu) addSubview:sep]; }
  }
  // tapback bar: six quick ones and + for every emoji
  NSArray *em = Emojis();
  NSString *mineE = nil; for (NSDictionary *r in m.reactions) if ([[r objectForKey:@"who"] isEqualToString:WAT(@"You")]) mineE = [r objectForKey:@"emoji"];
  CGFloat bwid = 7 * 42 + 12, bh = 50;
  UIView *bar = WAGlassView(CGRectMake(0, 0, bwid, bh), bh / 2); bar.userInteractionEnabled = YES;
  for (i = 0; i < 7; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(6 + i * 42, 4, 42, 42); b.tag = (NSInteger)i;
    if (i < 6) {
      NSString *e = [em objectAtIndex:i];
      b.titleLabel.font = [UIFont systemFontOfSize:27]; [b setTitle:e forState:UIControlStateNormal];
      if ([mineE isEqualToString:e]) { b.backgroundColor = WAGreen(); b.layer.cornerRadius = 21; }
      [b addTarget:self action:@selector(react:) forControlEvents:UIControlEventTouchUpInside];
    } else {
      [b setImage:WAGlyph(@"plus", 20, [UIColor colorWithWhite:1 alpha:0.8f]) forState:UIControlStateNormal];
      b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12f]; b.layer.cornerRadius = 21;
      [b addTarget:self action:@selector(reactAny) forControlEvents:UIControlEventTouchUpInside];
    }
    [WAGlassContent(bar) addSubview:b];
  }
  // places: bar above the message, menu below; everything moves up if the menu would leave the screen
  CGFloat top = st + 8, bottom = H - sbm - 8;
  CGFloat sy = cr.origin.y, sh = cr.size.height;
  if (sh > bottom - top - bh - mh - 16) sh = MAX(60, bottom - top - bh - mh - 16);       // very tall message: shown cut
  if (sy < top + bh + 8) sy = top + bh + 8;
  if (sy + sh + 8 + mh > bottom) sy = bottom - mh - 8 - sh;
  CGFloat bubbleSide = m.outgoing ? W - 12 : 12;
  UIView *snapHolder = [[UIView alloc] initWithFrame:CGRectMake(0, sy, W, sh)]; snapHolder.clipsToBounds = YES; snapHolder.userInteractionEnabled = NO;
  if (snap) { snap.frame = CGRectMake(0, 0, W, cr.size.height); [snapHolder addSubview:snap]; }
  [_overlay addSubview:snapHolder];
  bar.frame = CGRectMake(m.outgoing ? bubbleSide - bwid : bubbleSide, sy - bh - 6, bwid, bh);
  if (bar.frame.origin.x < 8) { CGRect f = bar.frame; f.origin.x = 8; bar.frame = f; }
  if (CGRectGetMaxX(bar.frame) > W - 8) { CGRect f = bar.frame; f.origin.x = W - 8 - bwid; bar.frame = f; }
  menu.frame = CGRectMake(m.outgoing ? bubbleSide - mw : bubbleSide, sy + sh + 8, mw, mh);
  [_overlay addSubview:bar]; [_overlay addSubview:menu];
  _popup = bar;
  // in: the message slides from its place, bar and menu grow out of it
  CGFloat dy = cr.origin.y - sy;
  snapHolder.transform = CGAffineTransformMakeTranslation(0, dy);
  dim.alpha = 0; bar.alpha = 0; menu.alpha = 0;
  bar.transform = CGAffineTransformMakeScale(0.6f, 0.6f); menu.transform = CGAffineTransformMakeScale(0.6f, 0.6f);
  [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.82f initialSpringVelocity:0.4f options:0 animations:^{
    dim.alpha = 1; snapHolder.transform = CGAffineTransformIdentity;
    bar.alpha = 1; bar.transform = CGAffineTransformIdentity; menu.alpha = 1; menu.transform = CGAffineTransformIdentity;
  } completion:nil];
  if (@available(iOS 10.0, *)) { UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium]; [fb impactOccurred]; }
}

- (void)menuPicked:(UIButton *)b {
  NSString *t = [b titleForState:UIControlStateNormal];
  [self hidePopup];
  [self messageMenuChose:t];
}

// "+": any emoji from the emoji keyboard becomes the reaction
- (void)reactAny {
  WAMessage *m = _target;
  [self hidePopup];
  if (!m) return;
  _target = m;
  WAEmojiField *f = [[WAEmojiField alloc] initWithFrame:CGRectMake(-200, -200, 10, 10)];
  f.keyboardAppearance = UIKeyboardAppearanceDark;
  __weak ChatViewController *ws = self; __weak WAEmojiField *wf = f;
  f.picked = ^(NSString *e) {
    ChatViewController *ss = ws; if (!ss) return;
    WAMessage *t = ss->_target; ss->_target = nil;
    [wf resignFirstResponder]; [wf removeFromSuperview];
    if (t && [e length]) { BOOL added = [ss setReaction:e onMessage:t]; if (added) [ss floatEmoji:e from:CGPointMake(ss.view.bounds.size.width / 2, ss.view.bounds.size.height / 2)]; }
  };
  [self.view addSubview:f];
  [f becomeFirstResponder];
}

// Saves a received/sent video or photo into the iPhone's Camera Roll.
- (void)saveToGallery:(WAMessage *)m {
  if ([m.videoPath length]) {
    if (![[NSFileManager defaultManager] fileExistsAtPath:m.videoPath]) { [WAUI alert:WAT(@"Video non disponibile.")]; return; }
    if (!UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(m.videoPath)) { [WAUI alert:WAT(@"Questo video non pu\u00f2 essere salvato nella galleria.")]; return; }
    UISaveVideoAtPathToSavedPhotosAlbum(m.videoPath, self, @selector(savedItem:didFinishSavingWithError:contextInfo:), NULL);
    return;
  }
  UIImage *full = nil;
  if ([m.mediaFile length]) full = [UIImage imageWithContentsOfFile:[[WASettings documentsPath] stringByAppendingPathComponent:m.mediaFile]];
  if (!full) { [m ensureImage]; full = m.image; }
  if (full) UIImageWriteToSavedPhotosAlbum(full, self, @selector(savedItem:didFinishSavingWithError:contextInfo:), NULL);
}
- (void)savedItem:(id)item didFinishSavingWithError:(NSError *)e contextInfo:(void *)c {
  [WAUI alert:e ? WAT(@"Non salvato. Consenti l'accesso alle foto in Impostazioni \u2192 Privacy.") : WAT(@"Salvato nella galleria.")];
}

- (void)openLinksOf:(WAMessage *)m {
  NSArray *l = LinksIn(m.text);
  if (![l count]) return;
  if ([l count] == 1) { [WALinkOpener open:[l objectAtIndex:0]]; return; }
  _links = l;
  UIActionSheet *s = [[UIActionSheet alloc] initWithTitle:WAT(@"Apri link") delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
  for (NSURL *u in l) [s addButtonWithTitle:[[u absoluteString] length] > 40 ? [[[u absoluteString] substringToIndex:38] stringByAppendingString:@"\u2026"] : [u absoluteString]];
  s.cancelButtonIndex = [s addButtonWithTitle:WAT(@"Annulla")]; s.tag = kSheetLinks;
  if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) [s showFromRect:_bar.frame inView:self.view animated:YES]; else [s showInView:self.view];
}
- (void)showReactionsOf:(WAMessage *)m {
  if (self.presentedViewController || ![m.reactions count]) return;
  ReactionsViewController *r = [[ReactionsViewController alloc] initWithMessage:m];
  __weak ChatViewController *ws = self;
  r.removeMine = ^{                                                                  // setting the same emoji again takes it back
    for (NSDictionary *x in [m.reactions copy]) if ([[x objectForKey:@"who"] isEqualToString:WAT(@"You")]) { [ws setReaction:[x objectForKey:@"emoji"] onMessage:m]; break; }
  };
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:r] animated:YES completion:nil];
}

- (void)messageMenuChose:(NSString *)title {
  WAMessage *m = _target;
  if (!m || !Owned(_chat, m)) { _target = nil; return; }
  if ([title isEqualToString:WAT(@"Elimina")]) {
    dispatch_async(dispatch_get_main_queue(), ^{ [self askDeleteScope:m]; });   // after the first sheet is gone
  } else if ([title isEqualToString:WAT(@"Reply")]) {
    _target = nil;
    [self startReply:m];
  } else if ([title isEqualToString:WAT(@"Forward")]) {
    _target = nil;
    dispatch_async(dispatch_get_main_queue(), ^{ [self forward:m]; });
  } else if ([title isEqualToString:WAT(@"Copy")]) {
    _target = nil;
    if ([m.text length]) [UIPasteboard generalPasteboard].string = m.text;
  } else if ([title isEqualToString:WAT(@"Salva nella galleria")]) {
    _target = nil; [self saveToGallery:m];
  } else if ([title isEqualToString:WAT(@"Apri link")]) {
    _target = nil; [self openLinksOf:m];
  } else if ([title isEqualToString:WAT(@"Reazioni")]) {
    _target = nil; [self showReactionsOf:m];
  } else if ([title isEqualToString:WAT(@"Info")]) {
    _target = nil;
    MessageInfoViewController *v = [[MessageInfoViewController alloc] initWithMessage:m];
    dispatch_async(dispatch_get_main_queue(), ^{ [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil]; });
  } else if ([title isEqualToString:WAT(@"Stella")] || [title isEqualToString:WAT(@"Togli stella")]) {
    _target = nil; m.starred = !m.starred;
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:_chat];
    [self showToast:m.starred ? WAT(@"\u2605 Messaggio con stella") : WAT(@"Stella tolta")];
  } else if ([title isEqualToString:WAT(@"Modifica")]) {
    _target = nil;
    [self startEdit:m];
  } else if ([title isEqualToString:WAT(@"React...")]) {
    NSInteger idx = [_items indexOfObject:m];
    if (idx != NSNotFound) [self showContextMenuFor:m row:idx];
  }
}

- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)i {
  if (a.tag != 7701) return;
  WAMessage *m = _editTarget; _editTarget = nil;
  if (i == a.cancelButtonIndex || !m || !Owned(_chat, m)) return;
  NSString *t = [[a textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![t length] || [t isEqualToString:m.text]) return;
  NSString *gj = (_chat.isGroup && [_chat.groupJid length]) ? _chat.groupJid : nil;
  NSString *user = gj ? nil : ([_chat.phone length] ? _chat.phone : [WAPairing recipientUserForChatName:_chat.name]);
  if (![[WAPairing live] editMessageId:m.msgId text:t toUser:user group:gj]) { [WAUI alert:WAT(@"Non connesso: modifica non inviata.")]; return; }
  m.text = t; m.edited = YES;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:_chat];
}

// Second step of "Elimina": for me (local only) or for everyone (own messages only, like WhatsApp).
- (void)askDeleteScope:(WAMessage *)m {
  if (!Owned(_chat, m)) { _target = nil; return; }
  _target = m;
  NSArray *t = m.outgoing ? [NSArray arrayWithObjects:WAT(@"Elimina per tutti"), WAT(@"Elimina per me"), nil] : [NSArray arrayWithObject:WAT(@"Elimina per me")];
  UIView *host = self.navigationController.view ? self.navigationController.view : self.view;
  CGRect a = [host convertRect:_bar.frame fromView:self.view]; a = CGRectMake(CGRectGetMaxX(a) - 60, a.origin.y, 50, 10);
  __weak ChatViewController *ws = self;
  WAShowGlassMenu(host, a, t, ^(NSInteger i) { [ws deleteChose:[t objectAtIndex:i]]; });
}

- (void)deleteChose:(NSString *)title {
  WAMessage *m = _target; _target = nil;
  if (!m || !Owned(_chat, m)) return;
  if (m.kind == WAKindAlbum) {                                 // every photo/video of the album
    for (WAMessage *it in [m.albumItems copy]) {
      if ([title isEqualToString:WAT(@"Elimina per tutti")] && [it.msgId length]) {
        NSString *gj = (_chat.isGroup && [_chat.groupJid length]) ? _chat.groupJid : nil;
        NSString *user = gj ? nil : ([_chat.phone length] ? _chat.phone : [WAPairing recipientUserForChatName:_chat.name]);
        [[WAPairing live] revokeMessageId:it.msgId toUser:user group:gj];
        [[WAStore shared] revokeMessage:it inChat:_chat];
      } else [[WAStore shared] removeMessage:it fromChat:_chat];
    }
    return;
  }
  if ([title isEqualToString:WAT(@"Elimina per tutti")]) {
    if ([m.msgId length]) {                                    // tell WhatsApp (and the other person) to delete it
      NSString *gj = (_chat.isGroup && [_chat.groupJid length]) ? _chat.groupJid : nil;
      NSString *user = gj ? nil : ([_chat.phone length] ? _chat.phone : [WAPairing recipientUserForChatName:_chat.name]);
      [[WAPairing live] revokeMessageId:m.msgId toUser:user group:gj];
    }
    [[WAStore shared] revokeMessage:m inChat:_chat];
    [self toast:WAT(@"Messaggio eliminato per tutti")];
  } else {
    [[WAStore shared] removeMessage:m fromChat:_chat];
  }
}

- (void)toast:(NSString *)text {
  UILabel *t = [[UILabel alloc] init];
  t.text = text; t.font = [UIFont boldSystemFontOfSize:14]; t.textColor = [UIColor whiteColor]; t.textAlignment = NSTextAlignmentCenter;
  t.backgroundColor = [UIColor colorWithRed:0.1 green:0.12 blue:0.16 alpha:0.88];
  t.layer.cornerRadius = 8; t.clipsToBounds = YES; t.numberOfLines = 2;
  CGFloat w = MIN(self.view.bounds.size.width - 40, 260);
  t.frame = CGRectMake((self.view.bounds.size.width - w) / 2, self.view.bounds.size.height - _barH - _kbOver - 70, w, 40);
  t.alpha = 0;
  [self.view addSubview:t];
  [UIView animateWithDuration:0.2 animations:^{ t.alpha = 1; } completion:^(BOOL f) {
    [UIView animateWithDuration:0.4 delay:1.6 options:0 animations:^{ t.alpha = 0; } completion:^(BOOL f2) { [t removeFromSuperview]; }];
  }];
}

- (void)forward:(WAMessage *)m {
  if (self.presentedViewController) return;
  WAChatPickerViewController *p = [[WAChatPickerViewController alloc] init];
  p.chatHandler = ^(WAChat *dest) {
    dest.archived = NO;
    WAMessage *cp = [[WAMessage alloc] init];
    [m ensureImage]; cp.kind = m.kind; cp.text = m.text; cp.image = m.image; cp.audioPath = m.audioPath;
    cp.audioTitle = m.audioTitle; cp.audioArtist = m.audioArtist; cp.audioAlbum = m.audioAlbum; cp.duration = m.duration;
    cp.latitude = m.latitude; cp.longitude = m.longitude;
    cp.videoPath = m.videoPath; cp.contactName = m.contactName; cp.contactPhone = m.contactPhone; cp.contactSaved = m.contactSaved;
    cp.docName = m.docName; cp.docMime = m.docMime; cp.docFile = m.docFile; cp.docSize = m.docSize;
    cp.outgoing = YES; cp.date = [NSDate date];
    [[WAConnection shared] sendMessage:cp inChat:dest];
  };
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:p] animated:YES completion:nil];
}

#pragma mark - reactions (double-tap = heart, long press > React... = picker)

- (void)doubleTap:(UITapGestureRecognizer *)g {
  if (g.state != UIGestureRecognizerStateRecognized) return;
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  CGPoint p = [g locationInView:_table];
  NSIndexPath *ip = [_table indexPathForRowAtPoint:p];
  WAMessage *m = ip ? [self itemAtRow:ip.row] : nil;
  if (!m || m.kind == WAKindSystem || m.kind == WAKindDate || m.kind == WAKindUnsupported) return;
  NSString *heart = [Emojis() objectAtIndex:1];
  BOOL added = [self setReaction:heart onMessage:m];
  if (added) [self floatEmoji:heart from:[self.view convertPoint:p fromView:_table]];
}

// Toggles the user's reaction. Returns YES if a reaction was added.
- (BOOL)setReaction:(NSString *)e onMessage:(WAMessage *)m {
  NSMutableArray *keep = [NSMutableArray array];
  NSString *had = nil;
  for (NSDictionary *r in m.reactions) {
    if ([[r objectForKey:@"who"] isEqualToString:WAT(@"You")]) had = [r objectForKey:@"emoji"]; else [keep addObject:r];
  }
  BOOL adding = (!had || ![had isEqualToString:e]);
  if (adding) [keep addObject:[NSDictionary dictionaryWithObjectsAndKeys:WAT(@"You"), @"who", e, @"emoji", nil]];
  m.reactions = keep;
  if (adding) { [_chat noteReaction:e by:nil to:m]; [[WAStore shared] scheduleSave]; }
  else if ([_chat showsReaction] && [_chat.reactPreview rangeOfString:had ? had : @"\uFFFF"].location != NSNotFound) _chat.reactPreview = nil;   // taken back: not in the list any more
  if (![m.msgId length]) [WAPairing appendLog:@"reaction: this message has no ID, cannot send it (local only)"];
  if ([m.msgId length]) {                                                 // tell the other side
    NSString *gj = (_chat.isGroup && [_chat.groupJid length]) ? _chat.groupJid : nil;
    NSString *user = gj ? nil : ([_chat.phone length] ? _chat.phone : [WAPairing recipientUserForChatName:_chat.name]);
    [[WAPairing live] sendReaction:(adding ? e : @"") toMessageId:m.msgId fromMe:m.outgoing participant:m.senderPhone toUser:user group:gj];
  }
  NSInteger idx = [_items indexOfObject:m];
  if (idx != NSNotFound && idx < [_table numberOfRowsInSection:0]) {            // reload just this row, no flicker
    CGPoint keepOff = _table.contentOffset;
    [_table reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:idx inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
    if (_table.contentOffset.y != keepOff.y) [_table setContentOffset:keepOff animated:NO];     // iOS 6 may jump after a row changes height
  }
  return adding;
}

- (void)floatEmoji:(NSString *)e from:(CGPoint)c {
  UILabel *fl = [[UILabel alloc] initWithFrame:CGRectMake(c.x - 25, c.y - 25, 50, 50)];
  fl.text = e; fl.font = [UIFont systemFontOfSize:34]; fl.textAlignment = NSTextAlignmentCenter;
  fl.backgroundColor = [UIColor clearColor];
  fl.transform = CGAffineTransformMakeScale(0.3, 0.3);
  [self.view addSubview:fl];
  [UIView animateWithDuration:0.18 animations:^{ fl.transform = CGAffineTransformMakeScale(1.3, 1.3); } completion:^(BOOL f) {
    [UIView animateWithDuration:0.6 delay:0.1 options:UIViewAnimationOptionCurveEaseIn animations:^{
      fl.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(1.8, 1.8), CGAffineTransformMakeTranslation(0, -60));
      fl.alpha = 0;
    } completion:^(BOOL f2) { [fl removeFromSuperview]; }];
  }];
}

- (void)showReactionPopupForRow:(NSInteger)row {
  WAMessage *m = [self itemAtRow:row];
  if (!m) return;
  [self hidePopup];
  _target = m;
  CGRect r = [self.view convertRect:[_table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]] fromView:_table];
  _overlay = [[UIControl alloc] initWithFrame:self.view.bounds];
  _overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_overlay addTarget:self action:@selector(hidePopup) forControlEvents:UIControlEventTouchDown];
  [self.view addSubview:_overlay];
  CGFloat pw = 6 * 44 + 16, ph = 52;
  CGFloat y = r.origin.y - ph; if (y < 4) y = r.origin.y + r.size.height;
  CGFloat x = m.outgoing ? self.view.bounds.size.width - pw - 10 : 10;
  _popup = [[UIView alloc] initWithFrame:CGRectMake(MAX(4, x), y, pw, ph)];
  _popup.backgroundColor = WA_RGB(39, 73, 124);
  _popup.layer.cornerRadius = 26; _popup.layer.borderWidth = 2; _popup.layer.borderColor = [WA_RGB(232, 237, 245) CGColor];
  NSArray *em = Emojis();
  for (int i = 0; i < 6; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(8 + i * 44, 4, 44, 44); b.tag = i;
    b.titleLabel.font = [UIFont systemFontOfSize:28];
    [b setTitle:[em objectAtIndex:i] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(react:) forControlEvents:UIControlEventTouchUpInside];
    [_popup addSubview:b];
  }
  [self.view addSubview:_popup];
  _popup.alpha = 0;
  _popup.transform = CGAffineTransformMakeScale(0.4, 0.4);
  UIView *pp = _popup;
  [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
    pp.alpha = 1; pp.transform = CGAffineTransformMakeScale(1.1, 1.1);
  } completion:^(BOOL f) {
    [UIView animateWithDuration:0.1 animations:^{ pp.transform = CGAffineTransformIdentity; }];
  }];
}

- (void)hidePopup {
  UIView *o = _overlay; _popup = nil; _overlay = nil;
  if (!o) return;
  o.userInteractionEnabled = NO;
  [UIView animateWithDuration:0.18 animations:^{ o.alpha = 0; } completion:^(BOOL f) { [o removeFromSuperview]; }];
}

- (void)react:(UIButton *)b {
  NSArray *em = Emojis();
  WAMessage *m = _target;
  if (!m || b.tag < 0 || b.tag >= (NSInteger)[em count]) { [self hidePopup]; return; }
  NSString *e = [em objectAtIndex:b.tag];
  CGPoint c = [self.view convertPoint:b.center fromView:b.superview];
  BOOL added = [self setReaction:e onMessage:m];
  [self hidePopup];
  _target = nil;
  if (added) [self floatEmoji:e from:c];
}
@end

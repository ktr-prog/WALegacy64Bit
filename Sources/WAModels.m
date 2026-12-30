#import <objc/runtime.h>
#import "WAModels.h"
#import "WAPairing.h"
#import "WAMedia.h"
#import "WASignal.h"
#import "WAKeychain.h"
#import "WAUI.h"
#import <AddressBook/AddressBook.h>
#import <ImageIO/ImageIO.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Security/Security.h>

@implementation WAMessage
unsigned long gWAMsgIdGen;                                                          // bumped when any message gets / changes its id (index below)
- (void)setMsgId:(NSString *)v { if (v == _msgId || [v isEqualToString:_msgId]) return; _msgId = [v copy]; gWAMsgIdGen++; }
- (BOOL)isVideo {
  if ([self.videoPath length]) return YES;
  NSDictionary *d = self.pendingDl ? self.pendingDl : self.dlKeep;
  return [[d objectForKey:@"kind"] isEqualToString:@"video"];
}
@synthesize lazyImagePath;
static UIImage *LoadPhotoFile(NSString *fp) {
  int px = (int)MIN(1024, 260 * [UIScreen mainScreen].scale);               // as big as a bubble shows it (a photo in the chat is at most ~260 pt)
  return [[[fp pathExtension] lowercaseString] isEqualToString:@"png"] ? [UIImage imageWithContentsOfFile:fp] : [WAMedia scaledImageAtPath:fp maxSide:px];
}
static UIImage *PhotoPlaceholder(NSString *fp) {          // flat grey image that reports the real size (tiny bitmap + scale), so bubbles lay out correctly before the photo is decoded
  CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:fp], NULL); if (!src) return nil;
  CFDictionaryRef pr = CGImageSourceCopyPropertiesAtIndex(src, 0, NULL); CFRelease(src); if (!pr) return nil;
  int w = [[(__bridge NSDictionary *)pr objectForKey:(id)kCGImagePropertyPixelWidth] intValue], h = [[(__bridge NSDictionary *)pr objectForKey:(id)kCGImagePropertyPixelHeight] intValue];
  int o = [[(__bridge NSDictionary *)pr objectForKey:(id)kCGImagePropertyOrientation] intValue]; CFRelease(pr);
  if (w < 1 || h < 1) return nil;
  if (o >= 5 && o <= 8) { int t = w; w = h; h = t; }
  if (MAX(w, h) > 1024) { float k = 1024.0f / (float)MAX(w, h); w = (int)(w * k); h = (int)(h * k); if (w < 1) w = 1; if (h < 1) h = 1; }
  int pw = w >= h ? 16 : MAX(1, 16 * w / h), ph = h > w ? 16 : MAX(1, 16 * h / w);
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(pw, ph), YES, 1.0f);
  [[UIColor colorWithRed:38 / 255.0f green:38 / 255.0f blue:41 / 255.0f alpha:1] setFill]; UIRectFill(CGRectMake(0, 0, pw, ph));     // dark until the photo is decoded (no white flash)
  UIImage *flat = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return [UIImage imageWithCGImage:flat.CGImage scale:(CGFloat)pw / (CGFloat)w orientation:UIImageOrientationUp];
}
- (void)ensureImage {
  NSString *p = self.lazyImagePath; if (![p length]) return;
  UIImage *u = LoadPhotoFile(p); self.lazyImagePath = nil; if (u) self.image = u;
}
+ (WAMessage *)text:(NSString *)t outgoing:(BOOL)o {
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindText; m.text = t; m.outgoing = o; m.date = [NSDate date];
  m.state = o ? WAMsgSending : WAMsgRead;
  return m;
}
+ (WAMessage *)document:(NSString *)name mime:(NSString *)mime size:(double)size outgoing:(BOOL)o {
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindDocument; m.docName = ([name length] ? name : @"file"); m.docMime = mime; m.docSize = size; m.outgoing = o; m.date = [NSDate date];
  m.state = o ? WAMsgSending : WAMsgRead;
  return m;
}
- (NSString *)docKindLabel {
  NSString *e = [[self.docName pathExtension] lowercaseString];
  if (![e length]) { NSString *mt = [self.docMime lowercaseString]; if ([mt rangeOfString:@"pdf"].location != NSNotFound) e = @"pdf"; else if ([mt rangeOfString:@"zip"].location != NSNotFound) e = @"zip"; }
  if ([e isEqualToString:@"doc"] || [e isEqualToString:@"docx"]) return @"Word";
  if ([e isEqualToString:@"xls"] || [e isEqualToString:@"xlsx"]) return @"Excel";
  if ([e isEqualToString:@"ppt"] || [e isEqualToString:@"pptx"]) return @"PowerPoint";
  return [e length] ? [e uppercaseString] : WAT(@"File");
}
- (NSString *)docFullPath {
  if (![self.docFile length]) return nil;
  NSString *p = [[WASettings documentsPath] stringByAppendingPathComponent:self.docFile];
  return [[NSFileManager defaultManager] fileExistsAtPath:p] ? p : nil;
}
+ (WAMessage *)contact:(NSString *)name phone:(NSString *)phone outgoing:(BOOL)o {
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindContact; m.contactName = name; m.contactPhone = phone; m.outgoing = o; m.date = [NSDate date];
  m.state = o ? WAMsgSending : WAMsgRead;
  return m;
}
+ (WAMessage *)system:(NSString *)t {
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindSystem; m.text = t; m.date = [NSDate date];
  return m;
}
+ (WAMessage *)pollQuestion:(NSString *)q options:(NSArray *)opts secret:(NSData *)sec outgoing:(BOOL)o {
  NSMutableString *show = [NSMutableString stringWithFormat:@"[Sondaggio] %@", q ? q : @""];
  for (NSString *on in opts) [show appendFormat:@"\n\u2022 %@", on];
  WAMessage *m = [WAMessage text:show outgoing:o];
  m.kind = WAKindPoll; m.pollQuestion = q; m.pollOptions = opts; m.pollSecret = sec; m.pollVotes = [NSMutableDictionary dictionary];
  return m;
}
+ (WAMessage *)location:(double)lat lon:(double)lon outgoing:(BOOL)o {
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindLocation; m.latitude = lat; m.longitude = lon; m.outgoing = o; m.date = [NSDate date];
  m.state = o ? WAMsgSending : WAMsgRead;
  return m;
}
+ (WAMessage *)unsupportedIncoming {
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindUnsupported; m.outgoing = NO; m.date = [NSDate date];
  m.text = WAT(@"This message is not compatible with this WhatsApp version.");
  return m;
}
+ (WAMessage *)dateSeparator:(NSDate *)d {
  static NSDateFormatter *f = nil;
  if (!f) { f = [[NSDateFormatter alloc] init]; [f setDateStyle:NSDateFormatterLongStyle]; [f setTimeStyle:NSDateFormatterNoStyle]; }   // long date style follows the iPhone language
  WAMessage *m = [[WAMessage alloc] init];
  m.kind = WAKindDate; m.date = d; m.text = [f stringFromDate:d];
  return m;
}
@end

@implementation WAChat
// Muting is also remembered by number / group id / name, so a second copy of the same chat (number vs. LID) stays silent too.
static NSString *const kMutedKeys = @"wa_mutedKeys";
- (NSArray *)muteKeys {
  NSMutableArray *k = [NSMutableArray array];
  if ([self.phone length]) [k addObject:[@"p:" stringByAppendingString:self.phone]];
  if ([self.groupJid length]) [k addObject:[@"g:" stringByAppendingString:self.groupJid]];
  if ([self.name length]) [k addObject:[@"n:" stringByAppendingString:self.name]];
  return k;
}
- (void)setMuted:(BOOL)m {
  _muted = m;
  NSMutableSet *s = [NSMutableSet setWithArray:[[NSUserDefaults standardUserDefaults] arrayForKey:kMutedKeys] ? [[NSUserDefaults standardUserDefaults] arrayForKey:kMutedKeys] : [NSArray array]];
  NSArray *k = [self muteKeys]; if (![k count]) return;
  if (m) [s addObjectsFromArray:k]; else for (NSString *x in k) [s removeObject:x];
  [[NSUserDefaults standardUserDefaults] setObject:[s allObjects] forKey:kMutedKeys];
}
- (BOOL)isSilenced {
  if (_muted) return YES;
  NSArray *all = [[NSUserDefaults standardUserDefaults] arrayForKey:kMutedKeys]; if (![all count]) return NO;
  for (NSString *x in [self muteKeys]) if ([all containsObject:x]) return YES;
  return NO;
}
- (WAMessage *)lastMessage { return [self.messages lastObject]; }
- (NSDate *)lastDate { WAMessage *m = [self lastMessage]; return m ? m.date : [NSDate distantPast]; }
// "Max reacted 😂 to: “…”" / "You reacted 😂 to: “…”" in the chat list, until something newer arrives.
- (void)noteReaction:(NSString *)emoji by:(NSString *)who to:(WAMessage *)m {
  if (![emoji length] || !m) return;
  NSString *what = [m.text length] ? m.text : (m.kind == WAKindImage ? ([m isVideo] ? WAT(@"Video") : (m.sticker ? WAT(@"Sticker") : WAT(@"Foto"))) : (m.kind == WAKindAudio ? WAT(@"Messaggio vocale") : WAT(@"Messaggio")));
  what = [[what componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
  if ([what length] > 50) { NSRange r = [what rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 50)]; what = [[what substringToIndex:NSMaxRange(r)] stringByAppendingString:@"\u2026"]; }
  BOOL mine = !who || [who isEqualToString:WAT(@"You")];
  self.reactPreview = mine ? [NSString stringWithFormat:WAT(@"You reacted %@ to: \u201C%@\u201D"), emoji, what]
                           : [NSString stringWithFormat:WAT(@"%@ reacted %@ to: \u201C%@\u201D"), [WAContacts decorate:who], emoji, what];
  NSDate *now = [NSDate date], *lm = [self lastMessage].date;                       // later than the last message even if the phone's clock is behind the server's
  self.reactDate = (lm && [lm compare:now] != NSOrderedAscending) ? [lm dateByAddingTimeInterval:1] : now;
}
- (BOOL)showsReaction {
  WAMessage *m = [self lastMessage];
  return [self.reactPreview length] && self.reactDate && (!m || !m.date || [self.reactDate compare:m.date] == NSOrderedDescending);
}
- (NSString *)preview {
  WAMessage *m = [self lastMessage];
  if ([self.reactPreview length] && self.reactDate && (!m || !m.date || [self.reactDate compare:m.date] == NSOrderedDescending)) return self.reactPreview;   // a reaction came after the last message
  if (!m) return @"";
  switch (m.kind) {
    case WAKindImage: return [m isVideo] ? WAT(@"Video") : (m.sticker ? WAT(@"Sticker") : WAT(@"Foto"));
    case WAKindLocation: return WAT(@"Location");
    case WAKindPoll: return [WAT(@"Sondaggio: ") stringByAppendingString:m.pollQuestion ? m.pollQuestion : @""];
    case WAKindContact: return [WAT(@"Contatto: ") stringByAppendingString:m.contactName ? m.contactName : @""];
    case WAKindDocument: return [WAT(@"Documento: ") stringByAppendingString:m.docName ? m.docName : @""];
    case WAKindUnsupported: return WAT(@"Unsupported message");
    case WAKindAudio: return [m.audioTitle length] ? m.audioTitle : WAT(@"Messaggio vocale");
    default: {
      NSString *t = m.text; if (!t) return @"";
      if ([t length] > 160) { NSRange r = [t rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 160)]; t = [t substringToIndex:NSMaxRange(r)]; }     // the list shows one line: never process a huge message for it
      // every kind of line break and run of spaces becomes one space, nothing in front: the preview always starts on the first line
      NSArray *parts = [t componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      NSMutableArray *keep = [NSMutableArray array]; for (NSString *p in parts) if ([p length]) [keep addObject:p];
      t = [keep componentsJoinedByString:@" "];
      t = [t stringByReplacingOccurrencesOfString:@"\u2028" withString:@" "]; t = [t stringByReplacingOccurrencesOfString:@"\u2029" withString:@" "];
      return [WAUI emojiFix:t];
    }
  }
}
@end

NSString *const WAStoreChanged = @"WAStoreChanged";
NSString *const WATypingChanged = @"WATypingChanged";

static dispatch_queue_t WAPhotoIOQueue(void) { static dispatch_queue_t q; static dispatch_once_t o; dispatch_once(&o, ^{ q = dispatch_queue_create("walegacy.photoio", DISPATCH_QUEUE_SERIAL); }); return q; }
@implementation WAStore
+ (WAStore *)shared {
  static WAStore *s = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    s = [[WAStore alloc] init];
    s.chats = [NSMutableArray array];
    [[NSNotificationCenter defaultCenter] addObserver:s selector:@selector(scheduleSave) name:WAStoreChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:s selector:@selector(lidLearned) name:@"WALidLearned" object:nil];
    [s loadSaved];
  });
  return s;
}

#pragma mark persistence (real accounts only)

// A linked-device login counts as the real session even when the small "session" record was lost (seen on iPad): the login itself is what matters.
static BOOL IsRealSession(void) {
  if ([[[WASession load] objectForKey:@"mode"] isEqualToString:@"md"]) return YES;
  return [WAPairing hasStoredLogin];
}
static BOOL sAllowEmptySave = NO;       // set when the user really deleted the last chat
static NSString *ChatsPath(void) { return [[WASettings documentsPath] stringByAppendingPathComponent:@"walegacy_chats.plist"]; }

- (void)loadSaved {
  if (!IsRealSession()) return;
  WAChat *w = [self chatWithId:@"welcome"]; if (w) [self.chats removeObject:w];       // no demo chat on a real account
  if ([self.chats count]) return;                                           // already loaded
  NSMutableArray *lazyList = [NSMutableArray array];
  NSArray *a = [NSArray arrayWithContentsOfFile:ChatsPath()];
  BOOL fromBak = NO; if (![a count]) { a = [NSArray arrayWithContentsOfFile:[ChatsPath() stringByAppendingString:@".bak"]]; fromBak = [a count] > 0; }
  if (!a) { NSData *raw = [NSData dataWithContentsOfFile:ChatsPath()]; if ([raw length]) a = [NSPropertyListSerialization propertyListFromData:raw mutabilityOption:NSPropertyListImmutable format:NULL errorDescription:NULL]; }   // last try: parse the bytes ourselves
  [WAPairing appendLog:[NSString stringWithFormat:@"chats saved: %lu read%@ (file %@)", (unsigned long)[a count], fromBak ? @" from the .bak copy" : @"", [[NSFileManager defaultManager] fileExistsAtPath:ChatsPath()] ? @"present" : @"ASSENTE"]];   // main file lost/empty: use the last good copy
  for (NSDictionary *d in a) {
    if (![d isKindOfClass:[NSDictionary class]]) continue;
    WAChat *c = [[WAChat alloc] init];
    c.chatId = [d objectForKey:@"id"]; c.name = [d objectForKey:@"name"]; if ([[d objectForKey:@"phone"] length]) c.phone = [d objectForKey:@"phone"];
    c.isGroup = [[d objectForKey:@"group"] boolValue]; if ([[d objectForKey:@"gjid"] length]) c.groupJid = [d objectForKey:@"gjid"]; if ([[d objectForKey:@"members"] count]) c.members = [NSMutableArray arrayWithArray:[d objectForKey:@"members"]]; if ([[d objectForKey:@"mphones"] count]) c.memberPhones = [NSMutableArray arrayWithArray:[d objectForKey:@"mphones"]]; c.archived = [[d objectForKey:@"arch"] boolValue]; c.pinned = [[d objectForKey:@"pin"] doubleValue]; c.favorite = [[d objectForKey:@"fav"] boolValue]; if ([[d objectForKey:@"draft"] isKindOfClass:[NSString class]] && [[d objectForKey:@"draft"] length]) c.draft = [d objectForKey:@"draft"];
    c.reactPreview = [d objectForKey:@"rxp"]; { NSNumber *rd = [d objectForKey:@"rxd"]; if (rd) c.reactDate = [NSDate dateWithTimeIntervalSince1970:[rd doubleValue]]; }
    if ([[d objectForKey:@"muted"] boolValue]) c.muted = YES; c.unread = [[d objectForKey:@"unread"] integerValue];
    c.messages = [NSMutableArray array];
    for (NSDictionary *md in [d objectForKey:@"msgs"]) {
      WAMessage *m = [md objectForKey:@"sys"] ? [WAMessage system:[md objectForKey:@"text"]] : [WAMessage text:[md objectForKey:@"text"] outgoing:[[md objectForKey:@"out"] boolValue]];
      m.date = [md objectForKey:@"date"]; m.state = (WAMsgState)[[md objectForKey:@"state"] intValue]; m.mediaTag = [[md objectForKey:@"tag"] intValue];
      if ([[md objectForKey:@"mid"] length]) m.msgId = [md objectForKey:@"mid"];
      if ([[md objectForKey:@"from"] length]) m.senderName = [md objectForKey:@"from"]; m.showSender = [[md objectForKey:@"ss"] boolValue]; m.senderPhone = [md objectForKey:@"sp"]; m.viewOnce = [[md objectForKey:@"vo"] boolValue]; m.sticker = [[md objectForKey:@"stk"] boolValue]; m.edited = [[md objectForKey:@"ed"] boolValue]; m.deletedByOther = [[md objectForKey:@"dbo"] boolValue]; m.prevText = [md objectForKey:@"pvt"]; m.starred = [[md objectForKey:@"st"] boolValue]; m.replyName = [md objectForKey:@"rn"]; m.replyText = [md objectForKey:@"rq"]; m.replyId = [md objectForKey:@"ri"]; m.replyParticipant = [md objectForKey:@"rp"]; m.replyStatus = [[md objectForKey:@"rs"] boolValue]; m.replyFromMe = [[md objectForKey:@"rf"] boolValue]; { NSArray *rx = [md objectForKey:@"rx"]; if ([rx count]) m.reactions = [rx mutableCopy]; NSArray *rb = [md objectForKey:@"rb"]; if ([rb count]) m.readBy = [rb mutableCopy]; NSArray *db = [md objectForKey:@"db"]; if ([db count]) m.deliveredTo = [db mutableCopy]; }
      int mk = [[md objectForKey:@"kind"] intValue];
      if (mk == WAKindAudio && [md objectForKey:@"dl"] && ![[md objectForKey:@"file"] length]) {    // voice note not downloaded yet
        m.kind = WAKindAudio; m.text = nil; m.pendingDl = [md objectForKey:@"dl"]; m.duration = [[md objectForKey:@"dur"] doubleValue];
        [c.messages addObject:m]; continue;
      }
      if (mk == WAKindImage && [md objectForKey:@"dl"] && ![[md objectForKey:@"file"] length]) {
        NSDictionary *dl = [md objectForKey:@"dl"]; m.kind = WAKindImage; m.text = nil; m.pendingDl = dl; m.sticker = [[md objectForKey:@"stk"] boolValue];
        UIImage *th = [[dl objectForKey:@"thumb"] length] ? [UIImage imageWithData:[dl objectForKey:@"thumb"]] : nil;
        m.image = th ? th : [WAUI mediaPlaceholderSize:CGSizeMake(200, 150)];
        [c.messages addObject:m]; continue;
      }
      if (mk == WAKindDocument) {
        WAMessage *dm = [WAMessage document:[md objectForKey:@"dn"] mime:[md objectForKey:@"dm"] size:[[md objectForKey:@"ds"] doubleValue] outgoing:[[md objectForKey:@"out"] boolValue]];
        dm.docFile = [md objectForKey:@"df"]; dm.pendingDl = [md objectForKey:@"dl"]; dm.date = [md objectForKey:@"date"]; dm.state = (WAMsgState)[[md objectForKey:@"state"] intValue];
        if ([md objectForKey:@"mid"]) dm.msgId = [md objectForKey:@"mid"]; if ([md objectForKey:@"from"]) dm.senderName = [md objectForKey:@"from"];
        if ([[md objectForKey:@"ss"] boolValue]) dm.showSender = YES; if ([md objectForKey:@"sp"]) dm.senderPhone = [md objectForKey:@"sp"];
        [c.messages addObject:dm]; continue;
      }
      if (mk == WAKindPoll) {
        m.kind = WAKindPoll; m.pollQuestion = [md objectForKey:@"pq"]; m.pollOptions = [md objectForKey:@"po"]; m.pollSecret = [md objectForKey:@"ps"]; m.pollCreator = [md objectForKey:@"pc"];
        NSDictionary *pv = [md objectForKey:@"pv"]; m.pollVotes = pv ? [NSMutableDictionary dictionaryWithDictionary:pv] : [NSMutableDictionary dictionary];
        [c.messages addObject:m]; continue;
      }
      if (mk == WAKindLocation || mk == WAKindContact) {
        BOOL out = [[md objectForKey:@"out"] boolValue];
        WAMessage *cm = (mk == WAKindLocation) ? [WAMessage location:[[md objectForKey:@"lat"] doubleValue] lon:[[md objectForKey:@"lon"] doubleValue] outgoing:out] : [WAMessage contact:[md objectForKey:@"cname"] phone:[md objectForKey:@"cphone"] outgoing:out];
        cm.date = [md objectForKey:@"date"]; cm.state = (WAMsgState)[[md objectForKey:@"state"] intValue];
        [c.messages addObject:cm]; continue;
      }
      if ((mk == WAKindImage || mk == WAKindAudio) && [[md objectForKey:@"file"] length]) {
        m.kind = (WAKind)mk; m.mediaFile = [md objectForKey:@"file"]; m.text = nil; m.duration = [[md objectForKey:@"dur"] doubleValue]; m.senderName = [md objectForKey:@"from"];
        NSString *fp = [[WASettings documentsPath] stringByAppendingPathComponent:m.mediaFile];
        if (![[NSFileManager defaultManager] fileExistsAtPath:fp]) { NSString *moved = WAFindFile(m.mediaFile);           // tidied into a sub-folder
          if (moved) { fp = moved; m.mediaFile = [moved substringFromIndex:[[WASettings documentsPath] length] + 1]; } }
        NSDictionary *dlk = [md objectForKey:@"dlk"]; if ([dlk isKindOfClass:[NSDictionary class]]) m.dlKeep = dlk;
        if (![[NSFileManager defaultManager] fileExistsAtPath:fp] && m.dlKeep) {           // the file is gone: back to "to download", it is fetched again on sight
          m.mediaFile = nil; m.pendingDl = m.dlKeep; m.kind = (WAKind)mk;
          UIImage *th = [[dlk objectForKey:@"thumb"] length] ? [UIImage imageWithData:[dlk objectForKey:@"thumb"]] : nil;
          if (mk == WAKindImage) m.image = th ? th : [WAUI mediaPlaceholderSize:CGSizeMake(200, 150)];
          [c.messages addObject:m]; continue;
        }
        if (mk == WAKindImage) {
          NSString *ext = [[m.mediaFile pathExtension] lowercaseString];
          if ([ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"]) { m.videoPath = fp; m.image = [UIImage imageWithContentsOfFile:[fp stringByAppendingString:@".jpg"]]; if (!m.image) m.image = [WAUI mediaPlaceholderSize:CGSizeMake(200, 150)]; }
          else { if ([ext isEqualToString:@"png"] && [[NSFileManager defaultManager] fileExistsAtPath:[[fp stringByDeletingPathExtension] stringByAppendingPathExtension:@"stk"]]) m.sticker = YES;   // saved stickers are PNGs with the original WebP next to them
          UIImage *ph = PhotoPlaceholder(fp); if (!ph) continue; m.image = ph; m.lazyImagePath = fp; [lazyList addObject:m]; }       // decoded later in the background: opening the app must not wait for every photo
        } else m.audioPath = fp;
        [c.messages addObject:m]; continue;
      }
      if (m.text) [c.messages addObject:m];
    }
    { NSString *pp = PicPath(c); if (pp && [[NSFileManager defaultManager] fileExistsAtPath:pp]) c.groupPhoto = [WAMedia scaledImageAtPath:pp maxSide:(int)(112 * [UIScreen mainScreen].scale)]; }
    if ([c.chatId length] && [c.name length]) [self.chats addObject:c];
  }
  [self mergeDuplicateChats];
  if ([lazyList count]) {                                                    // newest photos first, one at a time, low priority
    static dispatch_queue_t lq = NULL; if (!lq) { lq = dispatch_queue_create("walegacy.photos", DISPATCH_QUEUE_SERIAL); dispatch_set_target_queue(lq, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0)); }
    NSArray *todo = [[lazyList reverseObjectEnumerator] allObjects];
    NSUInteger pre = 8;                                                         // the rest decode as they come on screen
    if ([todo count] > pre) todo = [todo subarrayWithRange:NSMakeRange(0, pre)];     // only the newest photos are prefetched (decoding all of them used hundreds of MB); the rest load when their chat is opened
    for (WAMessage *lm in todo) {
      NSString *lp = lm.lazyImagePath;
      dispatch_async(lq, ^{
        if (![lm.lazyImagePath length]) return;
        UIImage *u = LoadPhotoFile(lp);
        dispatch_async(dispatch_get_main_queue(), ^{
          if (![lm.lazyImagePath length]) return;
          lm.lazyImagePath = nil; if (u) lm.image = u;
          [NSObject cancelPreviousPerformRequestsWithTarget:[WAStore shared] selector:@selector(photosReady) object:nil];
          [[WAStore shared] performSelector:@selector(photosReady) withObject:nil afterDelay:0.6];
        });
        [NSThread sleepForTimeInterval:0.03];
      });
    }
  }
}
// Low memory / app goes to the background: photos of chats that are not open go back to their tiny placeholder (reloaded on demand).
+ (UIImage *)loadPhotoFile:(NSString *)path { return LoadPhotoFile(path); }
- (void)trimMemory {
  NSString *open = self.openChatId;
  for (WAChat *c in self.chats) {
    if (open && [c.chatId isEqualToString:open]) continue;
    for (WAMessage *m in c.messages) {
      if (m.kind != WAKindImage || ![m.mediaFile length] || [m.videoPath length] || [m.lazyImagePath length] || !m.image) continue;
      NSString *fp = [[WASettings documentsPath] stringByAppendingPathComponent:m.mediaFile];
      UIImage *ph = PhotoPlaceholder(fp); if (!ph) continue;
      m.image = ph; m.lazyImagePath = fp;
    }
  }
}
- (void)lidLearned { [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshNames) object:nil]; [self performSelector:@selector(refreshNames) withObject:nil afterDelay:1.5]; }
- (void)photosReady { [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil]; }
- (void)reloadSavedIfEmpty { if (![self.chats count]) [self loadSaved]; }
- (void)scheduleSave {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveNow) object:nil];
  [self performSelector:@selector(saveNow) withObject:nil afterDelay:8.0];     // serialising the store is the heaviest main-thread job: do it rarely (and on backgrounding)
}
- (NSDictionary *)saveDictForChat:(WAChat *)c keep:(NSInteger)keepN {
    NSMutableArray *ms = [NSMutableArray array];
    NSInteger i, from = MAX(0, (NSInteger)[c.messages count] - keepN);
    for (i = from; i < (NSInteger)[c.messages count]; i++) {
      WAMessage *m = [c.messages objectAtIndex:i];
      BOOL isMedia = (m.kind == WAKindImage || m.kind == WAKindAudio) && [m.mediaFile length];
      BOOL isCard = (m.kind == WAKindLocation || m.kind == WAKindContact || m.kind == WAKindPoll || m.kind == WAKindDocument);
      BOOL isPending = ((m.kind == WAKindImage || m.kind == WAKindAudio) && m.pendingDl && ![m.mediaFile length]);
      if (!isMedia && !isCard && !isPending && (!m.text || (m.kind != WAKindText && m.kind != WAKindSystem))) continue;
      NSMutableDictionary *md = [NSMutableDictionary dictionaryWithObjectsAndKeys:(m.text ? m.text : @""), @"text", [NSNumber numberWithBool:m.outgoing], @"out", [NSNumber numberWithInt:(int)m.state], @"state", [NSNumber numberWithInt:m.mediaTag], @"tag", nil];
      if (m.date) [md setObject:m.date forKey:@"date"];
      if ([m.msgId length]) [md setObject:m.msgId forKey:@"mid"];
      if (m.senderName) [md setObject:m.senderName forKey:@"from"]; if (m.showSender) [md setObject:[NSNumber numberWithBool:YES] forKey:@"ss"]; if (m.senderPhone) [md setObject:m.senderPhone forKey:@"sp"]; if (m.viewOnce) [md setObject:[NSNumber numberWithBool:YES] forKey:@"vo"]; if (m.sticker) [md setObject:[NSNumber numberWithBool:YES] forKey:@"stk"]; if (m.edited) [md setObject:[NSNumber numberWithBool:YES] forKey:@"ed"]; if (m.deletedByOther) [md setObject:[NSNumber numberWithBool:YES] forKey:@"dbo"]; if ([m.prevText length]) [md setObject:m.prevText forKey:@"pvt"]; if (m.starred) [md setObject:[NSNumber numberWithBool:YES] forKey:@"st"]; if ([m.replyText length]) { [md setObject:m.replyText forKey:@"rq"]; if (m.replyName) [md setObject:m.replyName forKey:@"rn"]; if (m.replyId) [md setObject:m.replyId forKey:@"ri"]; if (m.replyParticipant) [md setObject:m.replyParticipant forKey:@"rp"]; if (m.replyStatus) [md setObject:[NSNumber numberWithBool:YES] forKey:@"rs"]; if (m.replyFromMe) [md setObject:[NSNumber numberWithBool:YES] forKey:@"rf"]; } if ([m.reactions count]) [md setObject:m.reactions forKey:@"rx"]; if ([m.readBy count]) [md setObject:m.readBy forKey:@"rb"]; if ([m.deliveredTo count]) [md setObject:m.deliveredTo forKey:@"db"];
      if (m.kind == WAKindSystem) [md setObject:[NSNumber numberWithBool:YES] forKey:@"sys"];
      if (isPending) { [md setObject:[NSNumber numberWithInt:(int)m.kind] forKey:@"kind"]; [md setObject:[NSNumber numberWithDouble:m.duration] forKey:@"dur"]; [md setObject:m.pendingDl forKey:@"dl"]; if (m.sticker) [md setObject:[NSNumber numberWithBool:YES] forKey:@"stk"]; }
      if (m.kind == WAKindPoll) { [md setObject:(m.pollQuestion ? m.pollQuestion : @"") forKey:@"pq"]; [md setObject:(m.pollOptions ? m.pollOptions : [NSArray array]) forKey:@"po"]; if (m.pollSecret) [md setObject:m.pollSecret forKey:@"ps"]; if (m.pollCreator) [md setObject:m.pollCreator forKey:@"pc"]; [md setObject:(m.pollVotes ? m.pollVotes : [NSDictionary dictionary]) forKey:@"pv"]; }
      if (isCard) { [md setObject:[NSNumber numberWithInt:(int)m.kind] forKey:@"kind"]; [md setObject:[NSNumber numberWithDouble:m.latitude] forKey:@"lat"]; [md setObject:[NSNumber numberWithDouble:m.longitude] forKey:@"lon"]; [md setObject:(m.contactName ? m.contactName : @"") forKey:@"cname"]; [md setObject:(m.contactPhone ? m.contactPhone : @"") forKey:@"cphone"]; }
      if (m.kind == WAKindDocument) { [md setObject:(m.docName ? m.docName : @"file") forKey:@"dn"]; if (m.docMime) [md setObject:m.docMime forKey:@"dm"]; [md setObject:[NSNumber numberWithDouble:m.docSize] forKey:@"ds"]; if (m.docFile) [md setObject:m.docFile forKey:@"df"]; if (m.pendingDl && !m.docFile) [md setObject:m.pendingDl forKey:@"dl"]; }
      if (isMedia && m.dlKeep) [md setObject:m.dlKeep forKey:@"dlk"];
      if (isMedia) { [md setObject:[NSNumber numberWithInt:(int)m.kind] forKey:@"kind"]; [md setObject:m.mediaFile forKey:@"file"]; [md setObject:[NSNumber numberWithDouble:m.duration] forKey:@"dur"]; if (m.senderName) [md setObject:m.senderName forKey:@"from"]; }
      [ms addObject:md];
    }
    return [NSDictionary dictionaryWithObjectsAndKeys:(c.phone ? c.phone : @""), @"phone", (c.chatId ? c.chatId : @""), @"id", (c.name ? c.name : @""), @"name", [NSNumber numberWithBool:c.isGroup], @"group", (c.groupJid ? c.groupJid : @""), @"gjid", (c.members ? [NSArray arrayWithArray:c.members] : [NSArray array]), @"members", (c.memberPhones ? [NSArray arrayWithArray:c.memberPhones] : [NSArray array]), @"mphones", [NSNumber numberWithBool:c.archived], @"arch", [NSNumber numberWithDouble:c.pinned], @"pin", [NSNumber numberWithBool:c.favorite], @"fav", (c.draft ? c.draft : @""), @"draft", (c.reactPreview ? c.reactPreview : @""), @"rxp", [NSNumber numberWithDouble:c.reactDate ? [c.reactDate timeIntervalSince1970] : 0], @"rxd", [NSNumber numberWithBool:c.muted], @"muted", [NSNumber numberWithInteger:c.unread], @"unread", ms, @"msgs", nil];
}
- (void)finishSave:(NSMutableArray *)out {
  NSString *path = ChatsPath();
  if (![out count] && !sAllowEmptySave) return;        // never wipe the saved chats with an empty list (login not known yet / sync not finished)
  sAllowEmptySave = NO;
  static dispatch_queue_t wq = NULL; if (!wq) wq = dispatch_queue_create("walegacy.save", DISPATCH_QUEUE_SERIAL);
  BOOL inactive = ([UIApplication sharedApplication].applicationState != UIApplicationStateActive);   // leaving the app: finish the write before iOS suspends or kills us
  void (^doWrite)(void) = ^{            // keep a last-good copy (at most every 5 min) then serialising + writing the whole store happens off the main thread
    NSData *data = [NSPropertyListSerialization dataFromPropertyList:out format:NSPropertyListBinaryFormat_v1_0 errorDescription:NULL];
    static NSTimeInterval lastBak = 0; NSTimeInterval nowT = [[NSDate date] timeIntervalSince1970];
    if (data && [data length] > 400 && nowT - lastBak > 300) { lastBak = nowT; NSFileManager *fm = [NSFileManager defaultManager]; NSString *bak = [path stringByAppendingString:@".bak"]; if ([fm fileExistsAtPath:path]) { [fm removeItemAtPath:bak error:NULL]; [fm copyItemAtPath:path toPath:bak error:NULL]; } }
    if (data) {                                                       // some devices (older iPads) refuse the file-protection flag: fall back to a plain write, then check the file really is there
      NSError *we = nil; BOOL okw = [data writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:&we];
      if (!okw) okw = [data writeToFile:path options:NSDataWritingAtomic error:&we];
      if (!okw) okw = [data writeToFile:path atomically:NO];
      static BOOL logged = NO; BOOL fileOk = [[NSFileManager defaultManager] fileExistsAtPath:path];
      if (!okw || !fileOk || !logged) { logged = YES; [WAPairing appendLog:[NSString stringWithFormat:@"saving chats: %lu chats, %lu bytes, %@", (unsigned long)[out count], (unsigned long)[data length], (okw && fileOk) ? @"ok" : [NSString stringWithFormat:@"ERRORE (%@)", we ? [we localizedDescription] : @"write failed"]]]; }
    }
  };
  if (inactive) dispatch_sync(wq, doWrite); else dispatch_async(wq, doWrite);
}
static int sSaveGen = 0; static BOOL sSaveBusy = NO, sSaveAgain = NO;
- (void)saveChunk:(NSArray *)chats from:(NSUInteger)from out:(NSMutableArray *)out gen:(int)gen {      // builds a few chats per run-loop turn so the UI never freezes
  if (gen != sSaveGen) return;
  NSUInteger k = from, lim = MIN([chats count], from + 3);
  for (; k < lim; k++) [out addObject:[self saveDictForChat:[chats objectAtIndex:k] keep:(k < 8) ? 300 : 120]];
  if (k < [chats count]) { dispatch_async(dispatch_get_main_queue(), ^{ [self saveChunk:chats from:k out:out gen:gen]; }); return; }
  sSaveBusy = NO; [self finishSave:out];
  if (sSaveAgain) { sSaveAgain = NO; [self performSelector:@selector(saveNow) withObject:nil afterDelay:2.0]; }
}
- (void)saveNow {
  if (!IsRealSession()) return;
  WAChat *w = [self chatWithId:@"welcome"]; if (w) { [self.chats removeObject:w]; [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil]; }
  BOOL inactiveNow = ([UIApplication sharedApplication].applicationState != UIApplicationStateActive);
  if (!inactiveNow) {
    if (sSaveBusy) { sSaveAgain = YES; return; }
    sSaveBusy = YES; sSaveGen++;
    [self saveChunk:[self.chats copy] from:0 out:[NSMutableArray array] gen:sSaveGen];
    return;
  }
  sSaveGen++; sSaveBusy = NO;                                                     // leaving the app: cancel any slow save in progress and do it all now
  NSMutableArray *out = [NSMutableArray array]; NSInteger ci = 0;
  for (WAChat *c in [self.chats copy]) [out addObject:[self saveDictForChat:c keep:(ci++ < 8) ? 300 : 120]];
  [self finishSave:out];
}
- (void)updateState:(WAMsgState)st forMsgId:(NSString *)mid {
  if (![mid length]) return;
  WAChat *c = nil; WAMessage *m = [self messageWithId:mid chat:&c];
  if (m && c && m.outgoing) { if ((int)st > (int)m.state) [[WAConnection shared] setState:st forMessage:m inChat:c]; return; }
  if (m && !m.outgoing) for (WAChat *c2 in self.chats) for (WAMessage *m2 in c2.messages) {   // rare: an incoming copy with the same id came first
    if (m2.outgoing && [m2.msgId isEqualToString:mid]) { if ((int)st > (int)m2.state) [[WAConnection shared] setState:st forMessage:m2 inChat:c2]; return; }
  }
}
- (void)resetForLogout {
  [[NSFileManager defaultManager] removeItemAtPath:ChatsPath() error:NULL]; [[NSFileManager defaultManager] removeItemAtPath:[ChatsPath() stringByAppendingString:@".bak"] error:NULL];
  [self.chats removeAllObjects];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}
- (WAChat *)chatWithId:(NSString *)cid {
  for (WAChat *c in self.chats) if ([c.chatId isEqualToString:cid]) return c;
  return nil;
}
- (WAChat *)chatForPhone:(NSString *)digits create:(BOOL)create {
  if (![digits length]) return nil;
  { NSString *rp = [[WASignal shared] userForLid:digits]; if ([rp length]) digits = rp; }
  NSString *cn = [WAContacts nameForPhone:digits]; if (!cn) { NSString *pnn = [WAContacts pushNameForPhone:digits]; if ([pnn length]) cn = [pnn hasPrefix:@"~"] ? pnn : [@"~" stringByAppendingString:pnn]; }
  for (WAChat *c in self.chats) if (!c.isGroup && [c.phone isEqualToString:digits]) { if (cn && ![c.name isEqualToString:cn]) { c.name = cn; } return c; }
  if (cn) for (WAChat *c in self.chats) if (!c.isGroup && !c.phone && [c.name isEqualToString:cn]) { c.phone = digits; return c; }     // chat started from the address book
  for (WAChat *c in self.chats) if (!c.isGroup && !c.phone && [c.name isEqualToString:[@"+" stringByAppendingString:digits]]) { c.phone = digits; if (cn) c.name = cn; return c; }
  if (!create) return nil;
  NSString *nm = cn ? cn : [@"+" stringByAppendingString:digits];
  WAChat *c = [self chatNamed:nm create:NO];
  if (c && [c.phone length] && ![c.phone isEqualToString:digits]) c = nil;      // two different people with the same name (e.g. two "~Omar"): never merge them
  if (!c) {
    c = [[WAChat alloc] init];
    c.chatId = [NSString stringWithFormat:@"c%.0f", [[NSDate date] timeIntervalSince1970] * 1000];
    c.name = nm; c.messages = [NSMutableArray array];
    for (WAChat *o in self.chats) if ([o.chatId isEqualToString:c.chatId]) { c.chatId = [c.chatId stringByAppendingString:@"x"]; break; }
    [self.chats insertObject:c atIndex:0];
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
  }
  c.phone = digits;
  return c;
}
- (WAChat *)chatForGroupJid:(NSString *)jid create:(BOOL)create {
  if (![jid length]) return nil;
  for (WAChat *c in self.chats) if (c.isGroup && [c.groupJid isEqualToString:jid]) return c;
  if (!create) return nil;
  WAChat *c = [[WAChat alloc] init];
  c.name = WAT(@"Gruppo"); c.messages = [NSMutableArray array];
  c.isGroup = YES; c.groupJid = jid; c.chatId = [@"g" stringByAppendingString:jid]; c.members = [NSMutableArray array];
  [self.chats insertObject:c atIndex:0];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
  return c;
}
static NSString *WAPicDir(void);
static NSString *PicPath(WAChat *c) {
  NSString *k = c.isGroup ? c.groupJid : c.phone; if (![k length]) return nil;
  NSMutableString *s = [NSMutableString string]; NSUInteger i;
  for (i = 0; i < [k length]; i++) { unichar ch = [k characterAtIndex:i]; if ((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')) [s appendFormat:@"%C", ch]; }
  return [WAPicDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"pp_%@.jpg", s]];
}
static NSMutableDictionary *gPeople;
// Profile pictures live in Documents/Profile Pictures (moved there from the top folder on first use).
static NSString *WAPicDir(void) {
  NSString *d = [[WASettings documentsPath] stringByAppendingPathComponent:@"Profile Pictures"];
  static BOOL made = NO; if (!made) { made = YES; [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[WASettings documentsPath] error:NULL])
      if ([f hasPrefix:@"pp_"] && [f hasSuffix:@".jpg"]) [[NSFileManager defaultManager] moveItemAtPath:[[WASettings documentsPath] stringByAppendingPathComponent:f] toPath:[d stringByAppendingPathComponent:f] error:NULL]; }
  return d;
}
// Pictures in memory are kept at the largest size they are drawn at (the 112 pt card in the profile = 336 px on 3x).
// The files keep the full picture; full screen reads the file. Same look, a fraction of the memory.
static UIImage *WAAvatarMem(UIImage *im) {
  if (!im) return nil;
  CGFloat px = 112 * [UIScreen mainScreen].scale, side = MAX(im.size.width * im.scale, im.size.height * im.scale);
  if (side <= px * 1.05f) return im;
  UIImage *s = [WAUI scaled:im max:(int)px]; return s ? s : im;
}
static NSString *PersonPath(NSString *d) { return [WAPicDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"pp_%@.jpg", d]]; }
+ (UIImage *)fullPhotoForChat:(WAChat *)c phone:(NSString *)digits {       // the full picture, read from its file (full screen view)
  NSString *p = c ? PicPath(c) : nil; UIImage *im = p ? [UIImage imageWithContentsOfFile:p] : nil;
  if (!im && [digits length]) im = [UIImage imageWithContentsOfFile:PersonPath(digits)];
  return im;
}
+ (UIImage *)personPhotoForPhone:(NSString *)digits {
  if (![digits length]) return nil;
  if (!gPeople) gPeople = [NSMutableDictionary dictionary];
  UIImage *im = [gPeople objectForKey:digits];
  if (!im) {
    static NSMutableSet *miss = nil; if (!miss) miss = [NSMutableSet set];
    NSString *key = [NSString stringWithFormat:@"%@|%d", digits, (int)([[NSDate date] timeIntervalSince1970] / 20)];   // look on disk at most every 20 s for a missing photo (scrolling asked every time)
    if ([miss containsObject:key]) return nil;
    im = [WAMedia scaledImageAtPath:PersonPath(digits) maxSide:(int)(112 * [UIScreen mainScreen].scale)];
    if (im) [gPeople setObject:im forKey:digits]; else { if ([miss count] > 400) [miss removeAllObjects]; [miss addObject:key]; }
  }
  return im;
}
+ (void)setPersonPhoto:(UIImage *)img forPhone:(NSString *)digits {
  if (!img || ![digits length]) return;
  if (!gPeople) gPeople = [NSMutableDictionary dictionary];
  UIImage *sc = (img.size.width <= 640 && img.size.height <= 640) ? img : [WAUI scaled:img max:640]; if (!sc) sc = img;     // the full picture
  [gPeople setObject:WAAvatarMem(sc) forKey:digits];
  NSString *pp = PersonPath(digits);
  dispatch_async(WAPhotoIOQueue(), ^{ @autoreleasepool { [UIImageJPEGRepresentation(sc, 0.8) writeToFile:pp atomically:YES]; } });     // encoding + writing on the main thread made the app stutter after a sync
}
- (void)clearPhotoForPhone:(NSString *)digits {
  if (![digits length]) return;
  if (!gPeople) gPeople = [NSMutableDictionary dictionary];
  BOOL had = [gPeople objectForKey:digits] != nil || [[NSFileManager defaultManager] fileExistsAtPath:PersonPath(digits)];
  [gPeople removeObjectForKey:digits];
  [[NSFileManager defaultManager] removeItemAtPath:PersonPath(digits) error:NULL];
  for (WAChat *c in self.chats) {
    if (c.isGroup || ![c.phone isEqualToString:digits]) continue;
    if (c.groupPhoto) had = YES;
    c.groupPhoto = nil;
    NSString *p = PicPath(c); if (p) [[NSFileManager defaultManager] removeItemAtPath:p error:NULL];
  }
  if (had) [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}
- (void)clearChat:(WAChat *)c {
  if (!c) return;
  [c.messages removeAllObjects];
  c.unread = 0;
  [self saveNow];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
}
- (void)setPhoto:(UIImage *)img forChat:(WAChat *)c {
  if (!img || !c) return;
  UIImage *sc = (img.size.width <= 640 && img.size.height <= 640) ? img : [WAUI scaled:img max:640]; if (!sc) sc = img;
  c.groupPhoto = WAAvatarMem(sc);
  NSString *p = PicPath(c); if (p) dispatch_async(WAPhotoIOQueue(), ^{ @autoreleasepool { [UIImageJPEGRepresentation(sc, 0.8) writeToFile:p atomically:YES]; } });
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
}
- (BOOL)mergeDuplicateChats {            // the same person can show up twice (phone number vs LID address, or the same saved name): fold the copies into one chat
  BOOL any = NO; NSUInteger i, j, cnt = [self.chats count];
  if (cnt < 2) return NO;
  NSMutableDictionary *seenP = [NSMutableDictionary dictionary], *seenN = [NSMutableDictionary dictionary];      // quick pre-check: nothing to do when no phone / name repeats
  BOOL dup = NO;
  for (WAChat *c in self.chats) {
    if (c.isGroup || [c.chatId isEqualToString:@"welcome"]) continue;
    NSString *p = c.phone; if ([p length]) { NSString *r = [[WASignal shared] userForLid:p]; if ([r length]) p = r; }
    if ([p length]) { if ([seenP objectForKey:p]) { dup = YES; break; } [seenP setObject:@"1" forKey:p]; }
    if ([c.name length] && ![c.name hasPrefix:@"+"]) { if ([seenN objectForKey:c.name]) { dup = YES; break; } [seenN setObject:@"1" forKey:c.name]; }
  }
  if (!dup) return NO;
  for (i = 0; i < [self.chats count]; i++) {
    WAChat *a = [self.chats objectAtIndex:i]; if (a.isGroup || [a.chatId isEqualToString:@"welcome"]) continue;
    NSString *pa = a.phone; if ([pa length]) { NSString *r = [[WASignal shared] userForLid:pa]; if ([r length]) pa = r; }
    for (j = i + 1; j < [self.chats count]; j++) {
      WAChat *b = [self.chats objectAtIndex:j]; if (b.isGroup || b == a || [b.chatId isEqualToString:@"welcome"]) continue;
      NSString *pb = b.phone; if ([pb length]) { NSString *r = [[WASignal shared] userForLid:pb]; if ([r length]) pb = r; }
      BOOL same = ([pa length] && [pb length] && [pa isEqualToString:pb]) || ([a.name length] && ![a.name hasPrefix:@"+"] && [a.name isEqualToString:b.name]);
      if (!same) continue;
      NSMutableSet *ids = [NSMutableSet set]; for (WAMessage *m in a.messages) if ([m.msgId length]) [ids addObject:m.msgId];
      NSMutableArray *bm = [NSMutableArray array]; for (WAMessage *m in b.messages) if (!([m.msgId length] && [ids containsObject:m.msgId])) [bm addObject:m];
      NSMutableArray *out = [NSMutableArray arrayWithCapacity:[a.messages count] + [bm count]]; NSUInteger x = 0, y = 0;
      while (x < [a.messages count] || y < [bm count]) {
        if (x >= [a.messages count]) { [out addObject:[bm objectAtIndex:y++]]; continue; }
        if (y >= [bm count]) { [out addObject:[a.messages objectAtIndex:x++]]; continue; }
        WAMessage *ma = [a.messages objectAtIndex:x], *mb = [bm objectAtIndex:y];
        if (ma.date && mb.date && [mb.date compare:ma.date] == NSOrderedAscending) [out addObject:mb], y++; else [out addObject:ma], x++;
      }
      a.messages = out;
      if ([pb length] && (![a.phone length] || [[WASignal shared] userForLid:a.phone])) a.phone = pb;
      a.unread += b.unread; if (b.muted) a.muted = YES;
      [self.chats removeObjectAtIndex:j]; j--; any = YES;
    }
  }
  return any;
}
- (void)refreshNames {
  BOOL changed = [self mergeDuplicateChats];
  for (WAChat *c in self.chats) {
    if (c.isGroup) continue;
    NSString *ph = c.phone;
    if (![ph length] && [c.name hasPrefix:@"+"]) { ph = [c.name substringFromIndex:1]; c.phone = ph; }
    { NSString *rp = [ph length] ? [[WASignal shared] userForLid:ph] : nil; if ([rp length]) { ph = rp; c.phone = rp; } }
    if (![ph length]) continue;
    NSString *cn = [WAContacts nameForPhone:ph]; if (!cn) { NSString *pnn = [WAContacts pushNameForPhone:ph]; if ([pnn length]) cn = [pnn hasPrefix:@"~"] ? pnn : [@"~" stringByAppendingString:pnn]; } NSString *want = cn ? cn : [@"+" stringByAppendingString:ph];
    if (![c.name isEqualToString:want]) { c.name = want; changed = YES; }
  }
  if (changed) [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}
- (WAChat *)chatNamed:(NSString *)name create:(BOOL)create {
  for (WAChat *c in self.chats) if (!c.isGroup && [c.name isEqualToString:name]) return c;
  if (!create) return nil;
  WAChat *c = [[WAChat alloc] init];
  c.chatId = [NSString stringWithFormat:@"c%.0f", [[NSDate date] timeIntervalSince1970] * 1000];
  c.name = name; c.messages = [NSMutableArray array];
  [self.chats insertObject:c atIndex:0];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
  return c;
}
- (WAChat *)createGroup:(NSString *)name members:(NSArray *)members photo:(UIImage *)photo description:(NSString *)desc {
  WAChat *c = [self createGroup:name members:members];
  c.groupPhoto = photo; c.groupDescription = desc;
  if (IsRealSession()) {
    NSMutableArray *phones = [NSMutableArray array];
    for (NSString *mn in members) { NSString *ph = [WAPairing recipientUserForChatName:mn]; if ([ph length]) [phones addObject:ph]; }
    [[WAPairing live] createGroupNamed:name phones:phones chatId:c.chatId];
  }
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
  return c;
}
- (void)noteReceiptFor:(NSString *)mid phone:(NSString *)phone read:(BOOL)read {
  { NSString *me = [WASettings string:@"wa_myphone" def:@""];                     // my own devices (phone, other Web clients) are not "read by"
    NSString *pl = [[WASignal shared] userForLid:phone];
    if ([phone length] && [me length] && ([phone isEqualToString:me] || [pl isEqualToString:me] || [[[WASignal shared] lidAliasForUser:me] isEqualToString:phone])) return; }
  if (![mid length] || ![phone length]) return;
  WAChat *ic = nil; [self messageWithId:mid chat:&ic];                               // only the chat that has it (index), not all of them
  for (WAChat *c in (ic ? [NSArray arrayWithObject:ic] : [NSArray array])) { if (!c.isGroup) continue; for (NSInteger i = (NSInteger)[c.messages count] - 1; i >= 0; i--) {
    WAMessage *m = [c.messages objectAtIndex:i];
    if (![m.msgId isEqualToString:mid]) continue;
    if (!m.deliveredTo) m.deliveredTo = [NSMutableArray array];
    if (!m.readBy) m.readBy = [NSMutableArray array];
    if (![m.deliveredTo containsObject:phone]) [m.deliveredTo addObject:phone];
    if (read && ![m.readBy containsObject:phone]) [m.readBy addObject:phone];
    // like WhatsApp: two grey ticks once EVERY member has it, blue once every member has read it
    NSUInteger need = 0; for (NSString *mp in c.memberPhones) if ([mp length]) need++;
    WAMsgState st = WAMsgSent;
    if (!need) st = read ? WAMsgRead : WAMsgDelivered;                                // members not known yet: as before
    else if ([m.readBy count] >= need) st = WAMsgRead;
    else if ([m.deliveredTo count] >= need) st = WAMsgDelivered;
    if (m.outgoing && (int)st > (int)m.state) [[WAConnection shared] setState:st forMessage:m inChat:c];
    [self scheduleSave];
    return;
  } }
}
- (void)applyEditToMessageId:(NSString *)mid text:(NSString *)text {
  if (![mid length] || ![text length]) return;
  WAChat *c0 = nil; WAMessage *m0 = [self messageWithId:mid chat:&c0];
  for (WAChat *c in (c0 ? [NSArray arrayWithObject:c0] : [NSArray array])) for (WAMessage *m in [NSArray arrayWithObject:m0]) {
    if (![m.msgId isEqualToString:mid] || m.kind == WAKindSystem) continue;
    if (!m.outgoing && [m.text length] && ![m.text isEqualToString:text] && ![m.prevText length]) m.prevText = m.text;   // the first version stays visible, struck through
    m.text = text;
    m.edited = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
    [self scheduleSave];
    return;
  }
}
- (void)applyReaction:(NSString *)emoji toMessageId:(NSString *)mid who:(NSString *)who { [self applyReaction:emoji toMessageId:mid who:who phone:nil]; }
- (WAMessage *)pollMessageWithId:(NSString *)mid {
  WAMessage *m = [self messageWithId:mid chat:NULL];
  return m.kind == WAKindPoll ? m : nil;
}
- (void)applyPollVote:(NSArray *)idxs voter:(NSString *)key name:(NSString *)name toMessageId:(NSString *)mid {
  WAChat *c0 = nil; WAMessage *m0 = [self messageWithId:mid chat:&c0];
  for (WAChat *c in (c0 ? [NSArray arrayWithObject:c0] : [NSArray array])) for (WAMessage *m in [NSArray arrayWithObject:m0]) {
    if (m.kind != WAKindPoll || ![m.msgId isEqualToString:mid]) continue;
    if (!m.pollVotes) m.pollVotes = [NSMutableDictionary dictionary];
    [m.pollVotes setObject:[NSDictionary dictionaryWithObjectsAndKeys:(name ? name : @""), @"name", (idxs ? idxs : [NSArray array]), @"opts", nil] forKey:key];
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
    [self scheduleSave];
    return;
  }
}
- (void)voteOnPoll:(WAMessage *)m option:(int)idx {
  if (!m || m.kind != WAKindPoll || ![m.msgId length]) return;
  if (!m.pollVotes) m.pollVotes = [NSMutableDictionary dictionary];
  NSArray *had = [[m.pollVotes objectForKey:@"me"] objectForKey:@"opts"];
  NSArray *now = ([had count] == 1 && [[had objectAtIndex:0] intValue] == idx) ? [NSArray array] : [NSArray arrayWithObject:[NSNumber numberWithInt:idx]];
  [m.pollVotes setObject:[NSDictionary dictionaryWithObjectsAndKeys:WAT(@"You"), @"name", now, @"opts", nil] forKey:@"me"];
  WAChat *chat = nil; for (WAChat *c in self.chats) if ([c.messages containsObject:m]) { chat = c; break; }
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:chat];
  [self scheduleSave];
  if (!chat) return;
  NSString *gj = chat.isGroup ? chat.groupJid : nil, *user = nil;
  if (!chat.isGroup) user = [chat.phone length] ? chat.phone : [WAPairing recipientUserForChatName:chat.name];
  BOOL ok = [[WAPairing live] sendPollVote:now forPoll:m toUser:user group:gj];
  if (!ok) [WAUI alert:WAT(@"Non sei connesso: il voto \u00e8 salvato solo su questo telefono.")];
}
// id -> (message, chat): receipts, reactions, edits and votes find their message at once instead of scanning every chat
// (a reconnect brings hundreds of receipts; each used to walk all messages on the main thread). Rebuilt when messages come
// or go or an id changes.
extern unsigned long gWAMsgIdGen;
static NSMutableDictionary *sIdIdx; static NSUInteger sIdIdxSig; static unsigned long sIdIdxGen;
- (WAMessage *)messageWithId:(NSString *)mid chat:(WAChat **)oc {
  if (oc) *oc = nil;
  if (![mid length]) return nil;
  NSUInteger sig = [self.chats count]; for (WAChat *c in self.chats) sig = sig * 31 + [c.messages count];
  if (!sIdIdx || sig != sIdIdxSig || gWAMsgIdGen != sIdIdxGen) {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:sIdIdx ? [sIdIdx count] + 64 : 4096];
    for (WAChat *c in self.chats) for (WAMessage *m in c.messages) if ([m.msgId length] && m.kind != WAKindSystem && ![d objectForKey:m.msgId]) [d setObject:[NSArray arrayWithObjects:m, c, nil] forKey:m.msgId];   // the first one, as before
    sIdIdx = d; sIdIdxSig = sig; sIdIdxGen = gWAMsgIdGen;
  }
  NSArray *e = [sIdIdx objectForKey:mid]; if (!e) return nil;
  if (oc) *oc = [e objectAtIndex:1];
  return [e objectAtIndex:0];
}
- (BOOL)hasMessageId:(NSString *)mid {
  if ([self messageWithId:mid chat:NULL]) return YES;
  for (WAChat *c in self.chats) for (WAMessage *m in c.messages) if (m.kind == WAKindSystem && [m.msgId isEqualToString:mid]) return YES;   // (notices are not in the index)
  return NO;
}
- (void)applyReaction:(NSString *)emoji toMessageId:(NSString *)mid who:(NSString *)who phone:(NSString *)phone {
  if (![mid length]) return;
  WAChat *c0 = nil; WAMessage *m0 = [self messageWithId:mid chat:&c0];
  for (WAChat *c in (c0 ? [NSArray arrayWithObject:c0] : [NSArray array])) for (WAMessage *m in [NSArray arrayWithObject:m0]) {
    if (![m.msgId isEqualToString:mid]) continue;
    NSMutableArray *keep = [NSMutableArray array];
    for (NSDictionary *r in m.reactions) if (![[r objectForKey:@"who"] isEqualToString:who]) [keep addObject:r];
    if ([emoji length]) [keep addObject:[NSDictionary dictionaryWithObjectsAndKeys:who, @"who", emoji, @"emoji", ([phone length] ? phone : @""), @"phone", nil]];
    m.reactions = keep;
    if ([emoji length]) {                                                             // the chat list shows it until the next message, under the saved name
      NSString *nw = who, *rp = phone; { NSString *real = [[WASignal shared] userForLid:rp]; if ([real length]) rp = real; }
      if (![who isEqualToString:WAT(@"You")] && [rp length]) { NSString *cn = [WAContacts nameForPhone:rp]; if ([cn length]) nw = cn; }
      if (![who isEqualToString:WAT(@"You")] && !c.isGroup && ([nw hasPrefix:@"+"] || ![nw length]) && [c.name length] && ![c.name hasPrefix:@"+"]) nw = c.name;   // 1:1: the chat's name
      [c noteReaction:emoji by:nw to:m];
    }
    // someone reacted to one of my messages: tell me, like WhatsApp ("Max reacted 😂 to: …")
    if ([emoji length] && m.outgoing && ![who isEqualToString:WAT(@"You")] && ![c isSilenced]) {
      NSString *what = [m.text length] ? m.text : (m.kind == WAKindImage ? ([m isVideo] ? WAT(@"Video") : WAT(@"Foto")) : (m.kind == WAKindAudio ? WAT(@"Messaggio vocale") : WAT(@"Messaggio")));
      if ([what length] > 60) what = [[what substringToIndex:60] stringByAppendingString:@"\u2026"];
      NSString *nm = [WAContacts decorate:who];                                       // saved contact name ("Max"), not the number
      { NSString *rp = phone; NSString *real = [[WASignal shared] userForLid:rp]; if ([real length]) rp = real;
        if (![rp length] && [who hasPrefix:@"+"]) rp = [who substringFromIndex:1];
        if (![rp length] && !c.isGroup) rp = c.phone;                                   // 1:1: it can only be that person
        NSString *cn = [rp length] ? [WAContacts nameForPhone:rp] : nil;
        if (![cn length] && !c.isGroup && [c.name length] && ![c.name hasPrefix:@"+"]) cn = c.name;
        if ([cn length]) nm = [WAContacts decorate:cn]; }
      NSString *body = [NSString stringWithFormat:WAT(@"%@ reacted %@ to: \u201C%@\u201D"), nm, emoji, what];
      if (c.isGroup) body = [NSString stringWithFormat:@"%@: %@", c.name, body];
      UIApplication *app = [UIApplication sharedApplication];
      if (app.applicationState != UIApplicationStateActive) {
        UILocalNotification *n = [[UILocalNotification alloc] init];
        n.alertBody = [WAUI emojiNamed:body]; n.soundName = @"aero_notify.wav";
        n.userInfo = [NSDictionary dictionaryWithObject:c.chatId forKey:@"chatId"];
        [app presentLocalNotificationNow:n];
      } else if (![[WAStore shared].openChatId isEqualToString:c.chatId]) {
        [WABanner showForChat:c message:nil text:body];
      }
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
    [self scheduleSave];
    return;
  }
  // the message may not have been stored yet (reaction raced with it): try again shortly
  static NSMutableDictionary *tries = nil; if (!tries) tries = [NSMutableDictionary dictionary];
  int n = [[tries objectForKey:mid] intValue];
  if (n < 4) { [tries setObject:[NSNumber numberWithInt:n + 1] forKey:mid]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self applyReaction:emoji toMessageId:mid who:who phone:phone]; }); }
}
- (void)markRevokedId:(NSString *)mid {
  if (![mid length]) return;
  for (WAChat *c in self.chats) for (NSUInteger i = 0; i < [c.messages count]; i++) {
    WAMessage *m = [c.messages objectAtIndex:i];
    if ([m.msgId isEqualToString:mid] && m.kind != WAKindSystem) {
      if (!m.outgoing && m.kind == WAKindText && [m.text length]) {                // already here: stays, red and struck through, so you still know what it said
        m.deletedByOther = YES; [self scheduleSave];
        [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
        return;
      }
      if ([m.audioView respondsToSelector:@selector(stop)]) [m.audioView performSelector:@selector(stop)];
      WAMessage *n = [WAMessage system:m.outgoing ? WAT(@"\U0001F6AB Hai eliminato questo messaggio") : WAT(@"\U0001F6AB Questo messaggio \u00e8 stato eliminato")];
      n.date = m.date; [c.messages replaceObjectAtIndex:i withObject:n];
      [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
      return;
    }
  }
}
- (void)revokeMessage:(WAMessage *)m inChat:(WAChat *)c {
  if (!m || !c) return;
  if ([m.audioView respondsToSelector:@selector(stop)]) [m.audioView performSelector:@selector(stop)];
  NSUInteger i = [c.messages indexOfObject:m];
  if (i == NSNotFound) return;
  WAMessage *n = [WAMessage system:WAT(@"\U0001F6AB Hai eliminato questo messaggio")];
  n.date = m.date;
  [c.messages replaceObjectAtIndex:i withObject:n];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
}
- (WAChat *)createGroup:(NSString *)name members:(NSArray *)members {
  WAChat *c = [[WAChat alloc] init];
  c.chatId = [NSString stringWithFormat:@"g%.0f", [[NSDate date] timeIntervalSince1970] * 1000];
  c.name = name; c.isGroup = YES; c.members = [NSMutableArray arrayWithArray:members];
  c.messages = [NSMutableArray array];
  [c.messages addObject:[WAMessage system:[NSString stringWithFormat:WAT(@"Hai creato \u201c%@\u201d (%lu partecipanti)"), name, (unsigned long)[members count]]]];
  [self.chats insertObject:c atIndex:0];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
  return c;
}
- (void)mergeAliasChats {
  BOOL changed = NO;
  for (WAChat *c in [self.chats copy]) {
    if (c.isGroup || ![c.phone length]) continue;
    NSString *rp = [[WASignal shared] userForLid:c.phone]; if (![rp length] || [rp isEqualToString:c.phone]) continue;
    WAChat *t = nil; for (WAChat *x in self.chats) if (x != c && !x.isGroup && [x.phone isEqualToString:rp]) { t = x; break; }
    if (!t) { c.phone = rp; NSString *cn = [WAContacts nameForPhone:rp]; if (!cn) { NSString *pnn = [WAContacts pushNameForPhone:rp]; if ([pnn length]) cn = [pnn hasPrefix:@"~"] ? pnn : [@"~" stringByAppendingString:pnn]; } c.name = cn ? cn : [@"+" stringByAppendingString:rp]; changed = YES; continue; }
    NSMutableSet *have = [NSMutableSet set];
    for (WAMessage *x in t.messages) { if ([x.msgId length]) [have addObject:x.msgId]; if (x.text) [have addObject:[NSString stringWithFormat:@"%d|%@", (int)(uint32_t)[x.date timeIntervalSince1970], x.text]]; }
    for (WAMessage *m in c.messages) {
      if ([m.msgId length] && [have containsObject:m.msgId]) continue;
      if (m.text && [have containsObject:[NSString stringWithFormat:@"%d|%@", (int)(uint32_t)[m.date timeIntervalSince1970], m.text]]) continue;
      [t.messages addObject:m];
    }
    [t.messages sortUsingComparator:^NSComparisonResult(WAMessage *a, WAMessage *b) { return [a.date compare:b.date]; }];
    t.unread += c.unread; [self.chats removeObject:c]; changed = YES;
  }
  if (changed) { [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil]; [self scheduleSave]; }
}
- (void)removeChat:(WAChat *)c {
  if (!c) return;
  for (WAMessage *m in c.messages) { if ([m.audioView respondsToSelector:@selector(stop)]) [m.audioView performSelector:@selector(stop)]; }
  [self.chats removeObject:c];
  if (![self.chats count]) sAllowEmptySave = YES;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}
- (void)removeMessage:(WAMessage *)m fromChat:(WAChat *)c {
  if (!m || !c) return;
  if (m.kind == WAKindAlbum) { for (WAMessage *it in m.albumItems) [c.messages removeObject:it]; [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c]; return; }
  if ([m.audioView respondsToSelector:@selector(stop)]) [m.audioView performSelector:@selector(stop)];
  [c.messages removeObject:m];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
}
- (void)addMessage:(WAMessage *)m toChat:(WAChat *)c {
  if (!m || !c) return;
  if ([m.msgId length] && m.kind != WAKindSystem) {                                   // the same message delivered twice (live + after a reconnect / history): once only
    NSUInteger n = [c.messages count], i, stop = n > 400 ? n - 400 : 0;
    for (i = n; i > stop; i--) { WAMessage *o = [c.messages objectAtIndex:i - 1]; if ([o.msgId isEqualToString:m.msgId]) { if (!o.image && m.image) o.image = m.image; return; } }
  }
  if (!m.date) m.date = [NSDate date];
  [c.messages addObject:m];
  if (!m.outgoing && m.kind != WAKindSystem && ![c.chatId isEqualToString:self.openChatId]) c.unread++;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
}
- (NSInteger)totalUnread {
  NSInteger n = 0;
  for (WAChat *c in self.chats) n += c.unread;
  return n;
}
@end

@implementation WASettings
+ (BOOL)flag:(NSString *)key def:(BOOL)def {
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
  return [d objectForKey:key] ? [d boolForKey:key] : def;
}
+ (void)setFlag:(BOOL)v key:(NSString *)key {
  [[NSUserDefaults standardUserDefaults] setBool:v forKey:key];
  [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (NSString *)string:(NSString *)key def:(NSString *)def {
  NSString *s = [[NSUserDefaults standardUserDefaults] stringForKey:key];
  return s ? s : def;
}
+ (void)setString:(NSString *)s key:(NSString *)key {
  [[NSUserDefaults standardUserDefaults] setObject:s forKey:key];
  [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (BOOL)isBlocked:(NSString *)name {
  NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:@"blocked"];
  return [a containsObject:name];
}
+ (BOOL)isBlockedPhone:(NSString *)d {
  if (![d length]) return NO;
  return [[[NSUserDefaults standardUserDefaults] arrayForKey:@"blockedPhones"] containsObject:d];
}
+ (BOOL)isChatBlocked:(WAChat *)c {
  if (!c || c.isGroup) return NO;
  return [self isBlocked:c.name] || [self isBlockedPhone:c.phone];
}
+ (void)setBlocked:(BOOL)b name:(NSString *)name phone:(NSString *)phone {
  if ([name length]) [self setBlocked:b name:name];
  { NSMutableString *dg = [NSMutableString string]; NSUInteger i;                  // digits only; prefer the normalised number of the contact
    for (i = 0; i < [phone length]; i++) { unichar ch = [phone characterAtIndex:i]; if (ch >= '0' && ch <= '9') [dg appendFormat:@"%C", ch]; }
    NSString *ru = [name length] ? [WAPairing recipientUserForChatName:name] : nil;
    phone = [ru length] ? ru : dg; }
  if ([phone length]) {
    NSMutableArray *a = [NSMutableArray arrayWithArray:[[NSUserDefaults standardUserDefaults] arrayForKey:@"blockedPhones"]];
    if (b && ![a containsObject:phone]) [a addObject:phone];
    if (!b) [a removeObject:phone];
    [[NSUserDefaults standardUserDefaults] setObject:a forKey:@"blockedPhones"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    if (IsRealSession()) [[WAPairing live] blockUser:phone block:b];
  }
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}
+ (void)replaceBlockedPhones:(NSArray *)digits {
  NSArray *old = [[NSUserDefaults standardUserDefaults] arrayForKey:@"blockedPhones"];
  for (WAChat *c in [WAStore shared].chats) {                            // names follow the phone list (unblocked on the main phone = unblocked here)
    if (c.isGroup || ![c.phone length]) continue;
    if ([digits containsObject:c.phone]) [self setBlocked:YES name:c.name];
    else if ([old containsObject:c.phone]) [self setBlocked:NO name:c.name];
  }
  [[NSUserDefaults standardUserDefaults] setObject:digits forKey:@"blockedPhones"];
  [[NSUserDefaults standardUserDefaults] synchronize];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}
+ (void)setBlocked:(BOOL)b name:(NSString *)name {
  NSMutableArray *a = [NSMutableArray arrayWithArray:[[NSUserDefaults standardUserDefaults] arrayForKey:@"blocked"]];
  if (b && ![a containsObject:name]) [a addObject:name];
  if (!b) [a removeObject:name];
  [[NSUserDefaults standardUserDefaults] setObject:a forKey:@"blocked"];
  [[NSUserDefaults standardUserDefaults] synchronize];
}
static NSString *WPPath(NSString *cid) {
  NSMutableString *safe = [NSMutableString string]; NSUInteger i;
  for (i = 0; i < [cid length]; i++) { unichar ch = [cid characterAtIndex:i]; if ((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')) [safe appendFormat:@"%C", ch]; }
  return WAPathForFile([NSString stringWithFormat:@"wp_%@.jpg", safe]);
}
+ (UIImage *)chatWallpaperForId:(NSString *)cid {
  if (![cid length]) return nil;
  UIImage *u = [UIImage imageWithContentsOfFile:WPPath(cid)];
  return u ? u : [UIImage imageWithContentsOfFile:WPPath(@"globaldefault")];
}
+ (void)setChatWallpaper:(UIImage *)img forId:(NSString *)cid {
  if (![cid length]) return;
  if (!img) [[NSFileManager defaultManager] removeItemAtPath:WPPath(cid) error:NULL];
  else [UIImageJPEGRepresentation(img, 0.85) writeToFile:WPPath(cid) options:NSDataWritingAtomic error:NULL];
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WAThemeChanged" object:nil];       // an open chat swaps its wallpaper immediately (iPad: chat and settings are on screen together)
}
+ (NSString *)documentsPath {
  return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
}
// ---- tidy app folder: loose files go into sub-folders by kind -------------------------------------------------------
NSString *WAFolderForFile(NSString *name) {
  if ([name hasPrefix:@"rx_"]) return @"Media/Received";                           // (old layout: only for finding files; new ones go into the chat's folder)
  if ([name hasPrefix:@"tx_"] || [name hasPrefix:@"vid_"]) return @"Media/Sent";
  if ([name hasPrefix:@"vn_"]) return @"Media/Voice Notes";
  if ([name hasPrefix:@"status_"]) return @"Media/Status";
  if ([name hasPrefix:@"wp_"]) return @"Wallpapers";
  return nil;
}
// Path relative to Documents for a new file of this name (its folder is created).
NSString *WARelPathForFile(NSString *name) {
  NSString *f = WAFolderForFile(name); if (!f) return name;
  [[NSFileManager defaultManager] createDirectoryAtPath:[[WASettings documentsPath] stringByAppendingPathComponent:f] withIntermediateDirectories:YES attributes:nil error:NULL];
  return [f stringByAppendingPathComponent:name];
}
NSString *WAPathForFile(NSString *name) { return [[WASettings documentsPath] stringByAppendingPathComponent:WARelPathForFile(name)]; }
// Media of a chat in ONE folder named after the chat: Documents/Media/<chat name>/ (photos, videos, voice notes together).
NSString *WAChatFolder(WAChat *c) {
  NSString *n = [c.name length] ? c.name : ([c.phone length] ? [@"+" stringByAppendingString:c.phone] : @"Chat");
  NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|\n\r\t"];
  n = [[[n componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"-"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  while ([n hasPrefix:@"."]) n = [n substringFromIndex:1];
  if ([n length] > 60) n = [n substringToIndex:[n rangeOfComposedCharacterSequenceAtIndex:60].location];
  if (![n length]) n = @"Chat";
  return [@"Media" stringByAppendingPathComponent:n];
}
NSString *WARelPathInChat(WAChat *c, NSString *name) {
  if (!c) return WARelPathForFile(name);
  NSString *f = WAChatFolder(c);
  [[NSFileManager defaultManager] createDirectoryAtPath:[[WASettings documentsPath] stringByAppendingPathComponent:f] withIntermediateDirectories:YES attributes:nil error:NULL];
  return [f stringByAppendingPathComponent:name];
}
NSString *WAPathInChat(WAChat *c, NSString *name) { return [[WASettings documentsPath] stringByAppendingPathComponent:WARelPathInChat(c, name)]; }
// Once: files of the old Media/Received, Media/Sent and Media/Voice Notes folders into their chat's folder (paths updated).
void WAMoveMediaIntoChatFolders(void) {
  if ([[NSUserDefaults standardUserDefaults] boolForKey:@"wa_media_perchat"]) return;
  NSFileManager *fm = [NSFileManager defaultManager]; NSString *docs = [WASettings documentsPath];
  NSArray *old = [NSArray arrayWithObjects:@"Media/Received/", @"Media/Sent/", @"Media/Voice Notes/", nil];
  NSUInteger moved = 0;
  NSString *(^move)(NSString *, WAChat *) = ^NSString *(NSString *p, WAChat *c) {      // returns the new path in the same form (absolute / relative)
    if (![p length]) return p;
    BOOL rel = ![p isAbsolutePath]; NSString *abs = rel ? [docs stringByAppendingPathComponent:p] : p;
    NSString *r = [abs hasPrefix:docs] ? [abs substringFromIndex:[docs length] + 1] : nil; if (!r) return p;
    BOOL inOld = NO; for (NSString *o in old) if ([r hasPrefix:o]) { inOld = YES; break; }
    if (!inOld && [r hasPrefix:@"Media/"] && [r rangeOfString:@"/Sent/"].location != NSNotFound) inOld = YES;   // Media/<chat>/Sent/Photos|Videos|Audio
    if (!inOld || ![fm fileExistsAtPath:abs]) return p;
    NSString *nr = WARelPathInChat(c, [abs lastPathComponent]), *na = [docs stringByAppendingPathComponent:nr];
    if ([fm fileExistsAtPath:na] || [fm moveItemAtPath:abs toPath:na error:NULL]) {
      for (NSString *side in [NSArray arrayWithObjects:[abs stringByAppendingString:@".jpg"], [[abs stringByDeletingPathExtension] stringByAppendingPathExtension:@"stk"], [[abs stringByDeletingPathExtension] stringByAppendingPathExtension:@"webp"], nil])   // thumbnails / sticker originals go along
        if ([fm fileExistsAtPath:side]) [fm moveItemAtPath:side toPath:[[na stringByDeletingLastPathComponent] stringByAppendingPathComponent:[side lastPathComponent]] error:NULL];
      return rel ? nr : na;
    }
    return p;
  };
  for (WAChat *c in [WAStore shared].chats) for (WAMessage *m in c.messages) {
    NSString *a = m.mediaFile, *b = m.videoPath, *d = m.audioPath;
    if ([a length]) { NSString *x = move(a, c); if (![x isEqualToString:a]) { m.mediaFile = x; moved++; } }
    if ([b length]) { NSString *x = move(b, c); if (![x isEqualToString:b]) { m.videoPath = x; moved++; } }
    if ([d length] && ![d hasPrefix:@"ipod-library:"]) { NSString *x = move(d, c); if (![x isEqualToString:d]) { m.audioPath = x; moved++; } }
  }
  [[WAStore shared] saveNow];
  { NSString *media = [docs stringByAppendingPathComponent:@"Media"];             // the old folders, once empty, go away
    NSMutableArray *dirs = [NSMutableArray arrayWithObjects:@"Received", @"Sent", @"Voice Notes", nil];
    for (NSString *chatDir in [fm contentsOfDirectoryAtPath:media error:NULL]) for (NSString *k in [NSArray arrayWithObjects:@"Sent/Photos", @"Sent/Videos", @"Sent/Audio", @"Sent", nil]) [dirs addObject:[chatDir stringByAppendingPathComponent:k]];
    for (NSString *d in dirs) { NSString *full = [media stringByAppendingPathComponent:d]; NSArray *left = [fm contentsOfDirectoryAtPath:full error:NULL];
      if (left && ![[left filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT (SELF BEGINSWITH '.')"]] count]) [fm removeItemAtPath:full error:NULL]; } }
  [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"wa_media_perchat"]; [[NSUserDefaults standardUserDefaults] synchronize];
  NSLog(@"media: %lu files moved into chat folders", (unsigned long)moved);
}
// An existing file for a stored path (absolute, or relative to Documents): as stored, else where tidying moved it. nil if gone.
NSString *WAFindFile(NSString *p) {
  if (![p length]) return nil;
  NSFileManager *fm = [NSFileManager defaultManager]; NSString *docs = [WASettings documentsPath];
  NSString *abs = [p isAbsolutePath] ? p : [docs stringByAppendingPathComponent:p];
  if ([fm fileExistsAtPath:abs]) return abs;
  NSString *n = [p lastPathComponent], *f = WAFolderForFile(n);
  NSString *alt = f ? [[docs stringByAppendingPathComponent:f] stringByAppendingPathComponent:n] : [docs stringByAppendingPathComponent:n];
  return [fm fileExistsAtPath:alt] ? alt : nil;
}
// Once per launch, before the chats are loaded: move loose files of the Documents root into their folders.
void WATidyDocuments(void) {
  NSFileManager *fm = [NSFileManager defaultManager]; NSString *docs = [WASettings documentsPath];
  for (NSString *n in [fm contentsOfDirectoryAtPath:docs error:NULL]) {
    NSString *f = WAFolderForFile(n); if (!f) continue;
    BOOL dir = NO; if (![fm fileExistsAtPath:[docs stringByAppendingPathComponent:n] isDirectory:&dir] || dir) continue;
    NSString *to = [docs stringByAppendingPathComponent:WARelPathForFile(n)];
    if (![fm fileExistsAtPath:to]) [fm moveItemAtPath:[docs stringByAppendingPathComponent:n] toPath:to error:NULL];
  }
}
+ (UIImage *)profilePhoto {
  return [UIImage imageWithContentsOfFile:[[self documentsPath] stringByAppendingPathComponent:@"profile.jpg"]];
}
+ (void)setProfilePhoto:(UIImage *)img {
  [UIImageJPEGRepresentation(img, 0.85) writeToFile:[[self documentsPath] stringByAppendingPathComponent:@"profile.jpg"] atomically:YES];
}
@end

static NSArray *gContacts = nil;

// Last 9 digits of a phone number: tolerant to country prefix, spaces and punctuation.
static NSString *DigitsTail(NSString *s) {
  NSUInteger n = [s length]; if (!n) return @"";
  unichar buf[64]; NSUInteger k = 0, i;
  if (n > 400) n = 400;
  unichar *all = (unichar *)malloc(n * sizeof(unichar)); [s getCharacters:all range:NSMakeRange(0, n)];
  for (i = 0; i < n; i++) if (all[i] >= '0' && all[i] <= '9') { if (k < 64) buf[k++] = all[i]; else { memmove(buf, buf + 1, 63 * sizeof(unichar)); buf[63] = all[i]; } }
  free(all);
  return [NSString stringWithCharacters:(k > 9 ? buf + (k - 9) : buf) length:(k > 9 ? 9 : k)];
}
static NSDictionary *TailIndex(void) {          // last-9-digits -> contact name, rebuilt only when the address book was reloaded
  static NSDictionary *idx = nil; static NSArray *forC = nil;
  if (forC != gContacts || !idx) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSDictionary *d in gContacts) { NSString *t = DigitsTail([d objectForKey:@"phone"]); if ([t length] >= 7 && ![m objectForKey:t]) [m setObject:[d objectForKey:@"name"] forKey:t]; }
    idx = m; forC = gContacts;
  }
  return idx;
}

@implementation WAContacts
+ (BOOL)looksLikePhoneNumber:(NSString *)s {
  NSUInteger digits = 0;
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar ch = [s characterAtIndex:i];
    if (ch >= '0' && ch <= '9') digits++;
    else if (ch != '+' && ch != ' ' && ch != '-' && ch != '(' && ch != ')') return NO;
  }
  return digits >= 6;
}

// Looks the number up in the real address book (all phone numbers of all people).
+ (void)checkSaved:(NSString *)identifier completion:(void (^)(BOOL saved))done {
  NSString *want = DigitsTail(identifier);
  if (!done) return;
  if ([want length] < 6) { done(YES); return; }
  CFErrorRef err = NULL;
  ABAddressBookRef ab = ABAddressBookCreateWithOptions(NULL, &err);
  if (!ab) { done(YES); return; }                       // cannot verify: do not nag
  ABAddressBookRequestAccessWithCompletion(ab, ^(bool granted, CFErrorRef e) {
    BOOL found = NO;
    if (granted) {
      CFArrayRef all = ABAddressBookCopyArrayOfAllPeople(ab);
      CFIndex n = all ? CFArrayGetCount(all) : 0;
      for (CFIndex i = 0; i < n && !found; i++) {
        ABRecordRef r = CFArrayGetValueAtIndex(all, i);
        ABMultiValueRef pv = ABRecordCopyValue(r, kABPersonPhoneProperty);
        if (pv) {
          for (CFIndex k = 0; k < ABMultiValueGetCount(pv); k++) {
            NSString *p = (__bridge_transfer NSString *)ABMultiValueCopyValueAtIndex(pv, k);
            if (p && [DigitsTail(p) isEqualToString:want]) { found = YES; break; }
          }
          CFRelease(pv);
        }
      }
      if (all) CFRelease(all);
    }
    CFRelease(ab);
    BOOL saved = granted ? found : YES;                 // no permission: cannot verify, assume saved
    dispatch_async(dispatch_get_main_queue(), ^{ done(saved); });
  });
}

+ (NSArray *)cached { return gContacts ? gContacts : [NSArray array]; }
static NSMutableDictionary *gPush;
+ (NSString *)pushNameForPhone:(NSString *)digits {
  if (![digits length]) return nil;
  if (!gPush) gPush = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"wa_push"]];
  return [gPush objectForKey:digits];
}
+ (void)setPushName:(NSString *)n forPhone:(NSString *)digits {
  if (![digits length] || ![n length]) return;
  if (!gPush) gPush = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"wa_push"]];
  if ([[gPush objectForKey:digits] isEqualToString:n]) return;
  [gPush setObject:n forKey:digits];
  [[NSUserDefaults standardUserDefaults] setObject:gPush forKey:@"wa_push"];
}
static NSMutableDictionary *gWAName;
// The name the phone's WhatsApp shows for a number (from the chat history it sends): used when the address book here has none.
+ (NSString *)waNameForPhone:(NSString *)digits {
  if (![digits length]) return nil;
  if (!gWAName) gWAName = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"wa_names"]];
  return [gWAName objectForKey:digits];
}
+ (void)setWAName:(NSString *)n forPhone:(NSString *)digits {
  if (![digits length] || ![n length] || [n hasPrefix:@"+"]) return;
  if (!gWAName) gWAName = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"wa_names"]];
  if ([[gWAName objectForKey:digits] isEqualToString:n]) return;
  [gWAName setObject:n forKey:digits];
  [[NSUserDefaults standardUserDefaults] setObject:gWAName forKey:@"wa_names"];
  [NSObject cancelPreviousPerformRequestsWithTarget:[WAStore shared] selector:@selector(refreshNames) object:nil];
  [[WAStore shared] performSelector:@selector(refreshNames) withObject:nil afterDelay:1.0];
}
// A bare number gets the name the person gave themselves on WhatsApp in brackets behind it.
+ (NSString *)decorate:(NSString *)shown {
  if (![shown isKindOfClass:[NSString class]] || [shown length] < 5 || [shown rangeOfString:@"("].location != NSNotFound) return shown;
  NSString *t = [shown stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  unichar c0 = [t characterAtIndex:0];
  if (c0 != '+' && !(c0 >= '0' && c0 <= '9')) return shown;
  NSMutableString *d = [NSMutableString string]; NSUInteger i;
  for (i = 0; i < [t length]; i++) { unichar c = [t characterAtIndex:i]; if (c >= '0' && c <= '9') [d appendFormat:@"%C", c]; else if (c != '+' && c != ' ' && c != '-' && c != '(' && c != ')' && c != 0xA0) return shown; }
  if ([d length] < 6) return shown;
  NSString *p = [self pushNameForPhone:d];
  if (![p length]) { NSString *ph = [[WASignal shared] userForLid:d]; if ([ph length]) p = [self pushNameForPhone:ph]; }
  if (![p length]) return shown;
  if ([p hasPrefix:@"~"]) p = [[p substringFromIndex:1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  return [p length] ? [NSString stringWithFormat:@"%@ (%@)", shown, p] : shown;
}
+ (NSString *)nameForPhone:(NSString *)digits {
  NSString *want = DigitsTail(digits);
  NSString *ab = [want length] >= 7 ? [TailIndex() objectForKey:want] : nil;
  return ab ? ab : [self waNameForPhone:digits];
}
+ (void)load:(WAContactsBlock)done {
  CFErrorRef err = NULL;
  ABAddressBookRef ab = ABAddressBookCreateWithOptions(NULL, &err);
  if (!ab) {
    dispatch_async(dispatch_get_main_queue(), ^{ done([NSArray array]); });
    return;
  }
  ABAddressBookRequestAccessWithCompletion(ab, ^(bool granted, CFErrorRef e) {
    NSMutableArray *out = [NSMutableArray array];
    if (granted) {
      CFArrayRef all = ABAddressBookCopyArrayOfAllPeople(ab);
      CFIndex n = all ? CFArrayGetCount(all) : 0;
      for (CFIndex i = 0; i < n; i++) {
        ABRecordRef r = CFArrayGetValueAtIndex(all, i);
        NSString *first = (__bridge_transfer NSString *)ABRecordCopyValue(r, kABPersonFirstNameProperty);
        NSString *last = (__bridge_transfer NSString *)ABRecordCopyValue(r, kABPersonLastNameProperty);
        NSMutableString *nm = [NSMutableString string];
        if (first) [nm appendString:first];
        if (first && last) [nm appendString:@" "];
        if (last) [nm appendString:last];
        if (![nm length]) {
          NSString *org = (__bridge_transfer NSString *)ABRecordCopyValue(r, kABPersonOrganizationProperty);
          if (org) [nm appendString:org];
        }
        if (![nm length]) continue;
        NSString *phone = @"";
        ABMultiValueRef pv = ABRecordCopyValue(r, kABPersonPhoneProperty);
        if (pv) {
          if (ABMultiValueGetCount(pv) > 0) {
            NSString *p = (__bridge_transfer NSString *)ABMultiValueCopyValueAtIndex(pv, 0);
            if (p) phone = p;
          }
          CFRelease(pv);
        }
        [out addObject:[NSDictionary dictionaryWithObjectsAndKeys:nm, @"name", phone, @"phone", nil]];
      }
      if (all) CFRelease(all);
    }
    [out sortUsingComparator:^NSComparisonResult(id a, id b) {
      return [[a objectForKey:@"name"] caseInsensitiveCompare:[b objectForKey:@"name"]];
    }];
    CFRelease(ab);
    dispatch_async(dispatch_get_main_queue(), ^{ gContacts = out; done(out); });
  });
}
@end

@implementation WASession
static NSString *const kWASessionService = @"com.andylabs.walegacy.session";
static NSString *const kWASessionAccount = @"session";
static NSString *const kWASessionOldFallback = @"waSessionFallback";   // plaintext copy written by earlier builds

// The session dictionary (tokens, encKey, macKey, ...) is stored only in the Keychain, as a binary property list.
// There is deliberately no fallback to NSUserDefaults for it: key material must never land in a plain plist.
+ (BOOL)save:(NSDictionary *)d {
  NSError *err = nil;
  NSData *data = [NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:&err];
  if (!data) { NSLog(@"WASession: serializzazione fallita: %@", err); return NO; }
  if (![WAKeychain setData:data account:kWASessionAccount service:kWASessionService error:&err]) {
    NSLog(@"WASession: %@", err);
    return NO;
  }
  [[NSUserDefaults standardUserDefaults] removeObjectForKey:kWASessionOldFallback];
  return YES;
}

+ (NSDictionary *)decode:(NSData *)data {
  if (!data) return nil;
  NSPropertyListFormat fmt;
  id obj = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:&fmt error:NULL];
  // Sessions written by earlier builds are NSKeyedArchiver blobs, which are themselves binary plists.
  if (!obj || ([obj isKindOfClass:[NSDictionary class]] && [obj objectForKey:@"$archiver"]))
    obj = [NSKeyedUnarchiver unarchiveObjectWithData:data];
  return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
}

+ (NSDictionary *)load {
  NSDictionary *s = [self decode:[WAKeychain dataForAccount:kWASessionAccount service:kWASessionService error:NULL]];
  if (s) return s;
  return nil;
}

+ (void)clear {
  [WAKeychain removeAccount:kWASessionAccount service:kWASessionService error:NULL];
  [[NSUserDefaults standardUserDefaults] removeObjectForKey:kWASessionOldFallback];
  [[NSUserDefaults standardUserDefaults] synchronize];
}
@end

@implementation WAStatus
@end

// A tiny fingerprint of a picture (8x8 grey, coarse): the same photo saved twice matches, two different photos almost never do.
NSString *WAImagePrint(UIImage *im) {
  if (!im.CGImage) return @"-";
  static char kPrint; NSString *cached = objc_getAssociatedObject(im, &kPrint); if (cached) return cached;
  unsigned char px[64]; memset(px, 0, sizeof px);
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
  CGContextRef c = CGBitmapContextCreate(px, 8, 8, 8, 8, cs, kCGImageAlphaNone); CGColorSpaceRelease(cs);
  if (!c) return @"-";
  CGContextSetInterpolationQuality(c, kCGInterpolationMedium);
  CGContextDrawImage(c, CGRectMake(0, 0, 8, 8), im.CGImage); CGContextRelease(c);
  NSMutableString *o = [NSMutableString stringWithCapacity:64]; int i;
  for (i = 0; i < 64; i++) [o appendFormat:@"%c", '0' + px[i] / 4];         // 64 levels; compare with WAImageSimilar (tolerant: JPEG vs fresh copy)
  objc_setAssociatedObject(im, &kPrint, o, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return o;
}
// The same picture (re-encoded, rescaled): the 8x8 grey prints differ only a little on average.
BOOL WAImageSimilar(UIImage *a, UIImage *b) {
  NSString *pa = WAImagePrint(a), *pb = WAImagePrint(b);
  if ([pa length] != 64 || [pb length] != 64) return [pa isEqualToString:pb];
  int sum = 0, i; for (i = 0; i < 64; i++) sum += abs((int)[pa characterAtIndex:i] - (int)[pb characterAtIndex:i]);
  return sum <= 64 * 2;                                                             // mean difference of 2 of 64 levels
}
@implementation WAStatusStore
+ (WAStatusStore *)shared {
  static WAStatusStore *s = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ s = [[WAStatusStore alloc] init]; [s load]; });
  return s;
}
+ (UIImage *)sampleImage:(int)i caption:(NSString *)cap {
  static const CGFloat pal[3][6] = {{255,179,107, 196,80,107}, {142,197,255, 63,127,184}, {168,217,138, 74,122,58}};
  CGSize sz = CGSizeMake(480, 480);
  UIGraphicsBeginImageContextWithOptions(sz, YES, 1.0);
  const CGFloat *q = pal[i % 3];
  [WAUI fillRect:CGRectMake(0, 0, sz.width, sz.height) top:WA_RGB(q[0], q[1], q[2]) bottom:WA_RGB(q[3], q[4], q[5])];
  [[UIColor whiteColor] set];
  [cap drawInRect:CGRectMake(30, 180, 420, 140) withFont:[UIFont boldSystemFontOfSize:44] lineBreakMode:NSLineBreakByWordWrapping alignment:NSTextAlignmentCenter];
  UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return img;
}
- (void)load {
  self.items = [NSMutableArray array];
  NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:@"myStatuses"];
  for (NSDictionary *d in saved) {
    NSDate *dt = [d objectForKey:@"date"];
    NSString *p = [d objectForKey:@"path"]; { NSString *fp2 = WAFindFile(p); if (fp2) p = fp2; }
    if (!dt || [[NSDate date] timeIntervalSinceDate:dt] > 86400) { if (p) [[NSFileManager defaultManager] removeItemAtPath:p error:nil]; continue; }
    UIImage *img = [UIImage imageWithContentsOfFile:p];
    if (!img) continue;
    WAStatus *s = [[WAStatus alloc] init];
    s.name = [d objectForKey:@"name"] ? [d objectForKey:@"name"] : WAT(@"Tu"); s.caption = [d objectForKey:@"cap"];
    s.mine = [[d objectForKey:@"mine"] boolValue] || [s.name isEqualToString:WAT(@"Tu")]; s.date = dt; s.path = p; s.image = img; s.viewed = s.mine || [[d objectForKey:@"viewed"] boolValue];
    s.sid = [d objectForKey:@"sid"]; s.phone = [d objectForKey:@"ph"];
    if ([[d objectForKey:@"vp"] length]) { s.videoPath = WAFindFile([d objectForKey:@"vp"]); if (!s.videoPath) s.videoPath = [[WASettings documentsPath] stringByAppendingPathComponent:[d objectForKey:@"vp"]]; }
    [self.items addObject:s];
  }
  [self sort];
}
- (void)sort {
  [self.items sortUsingComparator:^NSComparisonResult(id a, id b) { return [[(WAStatus *)b date] compare:[(WAStatus *)a date]]; }];
}
- (void)persist {
  NSMutableArray *a = [NSMutableArray array];
  for (WAStatus *s in self.items) if (s.path) [a addObject:[NSDictionary dictionaryWithObjectsAndKeys:s.path, @"path", s.date, @"date", (s.name ? s.name : WAT(@"Tu")), @"name", (s.caption ? s.caption : @""), @"cap", [NSNumber numberWithBool:s.mine], @"mine", [NSNumber numberWithBool:s.viewed], @"viewed", (s.sid ? s.sid : @""), @"sid", (s.phone ? s.phone : @""), @"ph", (s.videoPath ? [s.videoPath lastPathComponent] : @""), @"vp", nil]];
  [[NSUserDefaults standardUserDefaults] setObject:a forKey:@"myStatuses"];
  [[NSUserDefaults standardUserDefaults] synchronize];
}
- (void)purgeExpired {
  NSMutableArray *keep = [NSMutableArray array];
  for (WAStatus *s in self.items) {
    if ([[NSDate date] timeIntervalSinceDate:s.date] > 86400) { if (s.path) [[NSFileManager defaultManager] removeItemAtPath:s.path error:nil]; if (s.videoPath) [[NSFileManager defaultManager] removeItemAtPath:s.videoPath error:nil]; }
    else [keep addObject:s];
  }
  self.items = keep;
  [self persist];
}
- (void)addFromName:(NSString *)name image:(UIImage *)img caption:(NSString *)cap date:(NSDate *)d {
  [self addFromName:name image:img caption:cap date:d sid:nil phone:nil];
}
- (void)addFromName:(NSString *)name image:(UIImage *)img caption:(NSString *)cap date:(NSDate *)d sid:(NSString *)sid phone:(NSString *)phone {
  [self addFromName:name image:img caption:cap date:d sid:sid phone:phone video:nil];
}
- (void)addFromName:(NSString *)name image:(UIImage *)img caption:(NSString *)cap date:(NSDate *)d sid:(NSString *)sid phone:(NSString *)phone video:(NSString *)videoPath {
  if (!img) return;
  for (WAStatus *e in self.items) {                                                 // the same status twice (history sync + live, or under another name): once only
    if ([sid length] && [e.sid isEqualToString:sid]) return;
    if (!e.mine && [e.name isEqualToString:name] && [e.date isEqualToDate:d]) return;
    if (!e.mine && [phone length] && [e.phone isEqualToString:phone] && d && e.date && fabs([e.date timeIntervalSinceDate:d]) < 2) return;
    if (!e.mine && d && e.date && fabs([e.date timeIntervalSinceDate:d]) < 120 && [(e.caption ? e.caption : @"") isEqualToString:(cap ? cap : @"")]
        && (([videoPath length] > 0) == ([e.videoPath length] > 0)) && WAImageSimilar(e.image, img)) {   // the same picture again (another id / address): once
      NSLog(@"status %@ is a copy of %@: not added", sid, e.sid); return; }
  }
  WAStatus *s = [[WAStatus alloc] init];
  s.name = name; s.caption = cap; s.image = img; s.date = d ? d : [NSDate date]; s.mine = [name isEqualToString:WAT(@"Tu")]; s.viewed = s.mine; s.sid = sid; s.phone = phone; s.videoPath = videoPath;
  // in the contact's media folder: Media/<name>/Status
  NSString *who = [[[name ? name : @"?" stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByReplacingOccurrencesOfString:@":" withString:@"-"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![who length] || [who hasPrefix:@"."]) who = @"Status";
  NSString *sdir = [[[[WASettings documentsPath] stringByAppendingPathComponent:@"Media"] stringByAppendingPathComponent:who] stringByAppendingPathComponent:@"Status"];
  [[NSFileManager defaultManager] createDirectoryAtPath:sdir withIntermediateDirectories:YES attributes:nil error:NULL];
  NSString *p = [sdir stringByAppendingPathComponent:[NSString stringWithFormat:@"status_%.0f_%u.jpg", [[NSDate date] timeIntervalSince1970] * 1000, arc4random() % 1000]];
  [UIImageJPEGRepresentation(img, 0.8) writeToFile:p atomically:YES]; s.path = p;
  [self.items addObject:s]; [self sort]; [self persist];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}
// phone -> that person's statuses (oldest first, copies left out); rebuilt at most every 2 s, so a scrolling chat list stays cheap
- (NSDictionary *)statusIndex {
  static NSDictionary *idx; static NSDate *built; static NSUInteger builtCount;
  if (idx && built && [[NSDate date] timeIntervalSinceDate:built] < 2 && builtCount == [self.items count]) return idx;
  NSMutableDictionary *d = [NSMutableDictionary dictionary]; NSMutableSet *sids = [NSMutableSet set];
  for (WAStatus *st in [self.items reverseObjectEnumerator]) {                       // items are newest first
    if (st.mine || [[NSDate date] timeIntervalSinceDate:st.date] > 86400) continue;
    if ([st.sid length]) { if ([sids containsObject:st.sid]) continue; [sids addObject:st.sid]; }
    NSString *ph = st.phone; { NSString *real = [[WASignal shared] userForLid:ph]; if ([real length]) ph = real; }
    if (![ph length] && [st.name hasPrefix:@"+"]) ph = [st.name substringFromIndex:1];
    if (![ph length]) continue;
    NSMutableArray *a = [d objectForKey:ph]; if (!a) { a = [NSMutableArray array]; [d setObject:a forKey:ph]; }
    BOOL twin = NO; for (WAStatus *o in a) if (fabs([o.date timeIntervalSinceDate:st.date]) < 120 && [(o.caption ? o.caption : @"") isEqualToString:(st.caption ? st.caption : @"")] && WAImageSimilar(o.image, st.image)) { twin = YES; break; }
    if (!twin) [a addObject:st];
  }
  idx = d; built = [NSDate date]; builtCount = [self.items count];
  return idx;
}
- (NSArray *)statusesForPhone:(NSString *)phone {
  if (![phone length]) return nil;
  NSString *real = [[WASignal shared] userForLid:phone]; if ([real length]) phone = real;
  return [[self statusIndex] objectForKey:phone];
}
- (int)ringForPhone:(NSString *)phone {
  NSArray *a = [self statusesForPhone:phone]; if (![a count]) return 0;
  for (WAStatus *st in a) if (!st.viewed) return 2;
  return 1;
}
- (void)deleteStatus:(WAStatus *)s {
  if (!s) return;
  if (s.mine && [s.sid length]) [[WAPairing live] revokeStatusId:s.sid];       // really remove it from the contacts too
  if (s.path) [[NSFileManager defaultManager] removeItemAtPath:s.path error:nil];
  if (s.videoPath) [[NSFileManager defaultManager] removeItemAtPath:s.videoPath error:nil];
  [self.items removeObject:s]; [self persist];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
}
- (void)addMine:(UIImage *)img { [self addMine:img sid:nil]; }
- (void)addMine:(UIImage *)img sid:(NSString *)sid {
  UIImage *sc = img;
  CGFloat m = MAX(img.size.width, img.size.height);
  if (m > 800) {
    CGFloat k = 800.0 / m;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(floorf(img.size.width * k), floorf(img.size.height * k)), NO, 1.0);
    [img drawInRect:CGRectMake(0, 0, floorf(img.size.width * k), floorf(img.size.height * k))];
    sc = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
  }
  NSString *p = WAPathForFile([NSString stringWithFormat:@"status_%.0f.jpg", [[NSDate date] timeIntervalSince1970] * 1000]);
  [UIImageJPEGRepresentation(sc, 0.85) writeToFile:p atomically:YES];
  WAStatus *s = [[WAStatus alloc] init];
  s.name = WAT(@"Tu"); s.mine = YES; s.date = [NSDate date]; s.path = p; s.image = sc; s.viewed = YES; s.sid = sid;
  [self.items insertObject:s atIndex:0];
  [self sort];
  [self persist];
}
@end

@implementation WAConnection

- (void)deliverIncomingCallFrom:(NSString *)name video:(BOOL)video { [self deliverIncomingCallFrom:name video:video callId:nil creator:nil]; }
- (void)deliverIncomingCallFrom:(NSString *)name video:(BOOL)video callId:(NSString *)cid creator:(NSString *)creator {
  if ([WASettings isBlocked:name]) return;
  NSMutableDictionary *u = [NSMutableDictionary dictionaryWithObjectsAndKeys:name ? name : @"", @"name", [NSNumber numberWithBool:video], @"video", nil];
  if (cid) [u setObject:cid forKey:@"callId"]; if (creator) [u setObject:creator forKey:@"creator"];
  dispatch_async(dispatch_get_main_queue(), ^{
    [[NSNotificationCenter defaultCenter] postNotificationName:@"WAIncomingCall" object:nil userInfo:u];
  });
}
+ (WAConnection *)shared {
  static WAConnection *c = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ c = [[WAConnection alloc] init]; });
  return c;
}
- (BOOL)paired { return [WASession load] != nil || [WAPairing hasStoredLogin]; }
- (void)setState:(WAMsgState)st forMessage:(WAMessage *)m inChat:(WAChat *)c {
  if (!m || !c || m.state >= st) return;       // states only move forward
  m.state = st;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
}
// What I send is kept apart from what I receive: Documents/Media/<chat>/Sent/<Photos|Videos|Audio> (returns a path relative to Documents)
static NSString *WASentRel(WAChat *c, NSString *kind, NSString *file) {
  NSString *who = [[[c.name length] ? c.name : @"Chat" stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByReplacingOccurrencesOfString:@":" withString:@"-"];
  who = [who stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; if (![who length] || [who hasPrefix:@"."]) who = @"Chat";
  (void)who; (void)kind;
  return WARelPathInChat(c, file);                                                 // everything of a chat in its one folder (no Sent/Photos, Sent/Videos…)
}
- (void)sendMessage:(WAMessage *)m inChat:(WAChat *)c {
  if (!m || !c) return;
  if ([WASettings isChatBlocked:c]) { [WAUI alert:WAT(@"Hai bloccato questo contatto. Sbloccalo per scrivergli.")]; return; }
  m.outgoing = YES; m.state = WAMsgSending;
  [[WAStore shared] addMessage:m toChat:c];
  if (IsRealSession()) {
    // Real account: genuine WhatsApp delivery. The clock turns into the ticks when the server / the recipient confirm.
    NSString *gj = c.isGroup ? c.groupJid : nil, *user = nil;
    if (c.isGroup && ![gj length]) { [WAUI alert:WAT(@"Questo gruppo non \u00e8 ancora sincronizzato con WhatsApp.")]; return; }
    if (!c.isGroup) {
      user = [c.phone length] ? c.phone : [WAPairing recipientUserForChatName:c.name];
      if (!user) { [WAUI alert:WAT(@"Numero di telefono non valido per questa chat.")]; return; }
    }
    m.msgId = [WAPairing newMessageId];
    BOOL queued = NO;
    if (m.kind == WAKindPoll) {
      queued = [[WAPairing live] sendMedia:[NSDictionary dictionaryWithObjectsAndKeys:@"poll", @"kind", (m.pollQuestion ? m.pollQuestion : @""), @"name", m.pollOptions, @"options", m.pollSecret, @"secret", nil] toUser:user group:gj msgId:m.msgId];
    } else if (m.kind == WAKindText) {
      NSDictionary *qt = nil;
      if ([m.replyId length]) qt = [NSDictionary dictionaryWithObjectsAndKeys:m.replyId, @"id", (m.replyParticipant ? m.replyParticipant : @""), @"part", [NSNumber numberWithBool:m.replyFromMe], @"fromMe", [NSNumber numberWithBool:m.replyStatus], @"status", (m.replyText ? m.replyText : @""), @"text", nil];
      queued = gj ? [[WAPairing live] sendText:m.text toGroup:gj msgId:m.msgId quote:qt] : [[WAPairing live] sendText:m.text toUser:user msgId:m.msgId quote:qt];
    } else if (m.kind == WAKindImage && m.sticker && [m.stickerSrc length]) {
      NSData *raw = [NSData dataWithContentsOfFile:m.stickerSrc];
      if (!raw || [raw length] > 1000 * 1024) { [WAUI alert:[WAT(@"Sticker non leggibile.") stringByAppendingFormat:@" (%@)", raw ? [NSString stringWithFormat:@"%lu KB", (unsigned long)([raw length] / 1024)] : @"file mancante"]]; return; }
      BOOL anim = memmem([raw bytes], [raw length], "ANMF", 4) != NULL;
      NSString *base = WAPathInChat(c, [NSString stringWithFormat:@"tx_%@", m.msgId]);
      if (m.image) [UIImagePNGRepresentation(m.image) writeToFile:[base stringByAppendingPathExtension:@"png"] atomically:YES];
      [raw writeToFile:[base stringByAppendingPathExtension:@"stk"] atomically:YES];
      if (anim) [raw writeToFile:[base stringByAppendingPathExtension:@"webp"] atomically:YES];
      m.mediaFile = WARelPathInChat(c, [NSString stringWithFormat:@"tx_%@.png", m.msgId]);
      float sc = m.image ? 512.0f / MAX(m.image.size.width, m.image.size.height) : 1.0f;
      NSMutableDictionary *md = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"sticker", @"kind", raw, @"data", @"image/webp", @"mime", [NSNumber numberWithInt:(int)(m.image.size.width * sc)], @"width", [NSNumber numberWithInt:(int)(m.image.size.height * sc)], @"height", [NSNumber numberWithBool:anim], @"animated", nil];
      queued = [[WAPairing live] sendMedia:md toUser:user group:gj msgId:m.msgId];
    } else if (m.kind == WAKindImage && ![m.videoPath length] && m.image) {
      NSData *jpg = UIImageJPEGRepresentation(m.image, 0.8);
      UIImage *th = [WAUI scaled:m.image max:90]; NSData *tj = th ? UIImageJPEGRepresentation(th, 0.6) : nil;
      NSString *fn = WASentRel(c, @"Photos", [NSString stringWithFormat:@"WA-%@.jpg", m.msgId]);
      if ([jpg writeToFile:[[WASettings documentsPath] stringByAppendingPathComponent:fn] atomically:YES]) m.mediaFile = fn;
      NSMutableDictionary *md = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"image", @"kind", jpg, @"data", @"image/jpeg", @"mime", [NSNumber numberWithInt:(int)m.image.size.width], @"width", [NSNumber numberWithInt:(int)m.image.size.height], @"height", nil];
      if (tj) [md setObject:tj forKey:@"thumb"];
      queued = [[WAPairing live] sendMedia:md toUser:user group:gj msgId:m.msgId];
    } else if (m.kind == WAKindImage && [m.videoPath length]) {
      NSData *vd = [NSData dataWithContentsOfFile:m.videoPath options:NSDataReadingMappedIfSafe error:NULL];
      if (!vd) { [WAUI alert:WAT(@"Video non leggibile.")]; return; }
      if ([vd length] > 14 * 1024 * 1024) { [WAUI alert:WAT(@"Video troppo grande (massimo 14 MB per ora).")]; return; }
      double secs = 0; { AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:m.videoPath] options:nil]; secs = CMTimeGetSeconds(as.duration); if (secs != secs || secs < 0) secs = 0; }
      m.mediaFile = [m.videoPath hasPrefix:[[WASettings documentsPath] stringByAppendingString:@"/"]] ? [m.videoPath substringFromIndex:[[WASettings documentsPath] length] + 1] : [m.videoPath lastPathComponent];
      // (the video already lies in the chat's folder: no second copy)
      if (m.image) [UIImageJPEGRepresentation(m.image, 0.7) writeToFile:[m.videoPath stringByAppendingString:@".jpg"] atomically:YES];
      UIImage *th = [WAUI scaled:m.image max:90]; NSData *tj = th ? UIImageJPEGRepresentation(th, 0.6) : nil;
      NSMutableDictionary *md = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"video", @"kind", vd, @"data", @"video/mp4", @"mime", [NSNumber numberWithInt:(int)(secs + 0.5)], @"seconds", [NSNumber numberWithInt:(int)m.image.size.width], @"width", [NSNumber numberWithInt:(int)m.image.size.height], @"height", nil];
      if (tj) [md setObject:tj forKey:@"thumb"];
      queued = [[WAPairing live] sendMedia:md toUser:user group:gj msgId:m.msgId];
    } else if (m.kind == WAKindDocument && [m.docFile length]) {
      NSString *full = [m docFullPath];
      NSData *dd = full ? [NSData dataWithContentsOfFile:full options:NSDataReadingMappedIfSafe error:NULL] : nil;
      if (!dd) { [WAUI alert:WAT(@"Impossibile leggere il file.")]; return; }
      queued = [[WAPairing live] sendMedia:[NSDictionary dictionaryWithObjectsAndKeys:@"document", @"kind", dd, @"data", (m.docMime ? m.docMime : @"application/octet-stream"), @"mime", (m.docName ? m.docName : @"file"), @"name", nil] toUser:user group:gj msgId:m.msgId];
    } else if (m.kind == WAKindLocation) {
      queued = [[WAPairing live] sendMedia:[NSDictionary dictionaryWithObjectsAndKeys:@"location", @"kind", [NSNumber numberWithDouble:m.latitude], @"lat", [NSNumber numberWithDouble:m.longitude], @"lon", nil] toUser:user group:gj msgId:m.msgId];
    } else if (m.kind == WAKindContact) {
      queued = [[WAPairing live] sendMedia:[NSDictionary dictionaryWithObjectsAndKeys:@"contact", @"kind", (m.contactName ? m.contactName : @""), @"name", (m.contactPhone ? m.contactPhone : @""), @"phone", nil] toUser:user group:gj msgId:m.msgId];
    } else if (m.kind == WAKindAudio && [m.audioPath hasPrefix:@"/"]) {
      m.mediaFile = [m.audioPath hasPrefix:[[WASettings documentsPath] stringByAppendingString:@"/"]] ? [m.audioPath substringFromIndex:[[WASettings documentsPath] length] + 1] : [m.audioPath lastPathComponent];
      { NSString *keep = [[WASettings documentsPath] stringByAppendingPathComponent:WASentRel(c, @"Audio", [NSString stringWithFormat:@"WA-%@.wav", m.msgId])];
        if (![[keep stringByDeletingLastPathComponent] isEqualToString:[m.audioPath stringByDeletingLastPathComponent]] && ![[NSFileManager defaultManager] fileExistsAtPath:keep]) [[NSFileManager defaultManager] copyItemAtPath:m.audioPath toPath:keep error:NULL]; }   // already in the chat's folder: no copy
      NSString *ap = m.audioPath, *mid = m.msgId; int secs = (int)(m.duration + 0.5); BOOL vo = m.viewOnce;    // Opus encoding takes a while: never on the main thread
      dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSData *au = [NSData dataWithContentsOfFile:ap];
        NSData *ogg = au ? [WAMedia opusFromWav:au] : nil;                // WhatsApp voice notes are Ogg/Opus
        dispatch_async(dispatch_get_main_queue(), ^{
          if (!ogg) { [WAUI alert:WAT(@"Impossibile codificare il vocale.")]; return; }
          BOOL q = [[WAPairing live] sendMedia:[NSDictionary dictionaryWithObjectsAndKeys:@"audio", @"kind", ogg, @"data", @"audio/ogg; codecs=opus", @"mime", [NSNumber numberWithInt:secs], @"seconds", [NSNumber numberWithBool:vo], @"viewOnce", nil] toUser:user group:gj msgId:mid];
          if (!q) [WAUI alert:WAT(@"Non sei connesso a WhatsApp. Controlla il Registro connessione.")];
        });
      });
      return;
    } else { [WAUI alert:WAT(@"Questo tipo di messaggio non \u00e8 ancora inviabile.")]; return; }
    if (!queued) [WAUI alert:WAT(@"Non sei connesso a WhatsApp. Controlla il Registro connessione.")];
    return;
  }
  [WAUI alert:WAT(@"Non sei collegato a WhatsApp: collega il dispositivo con il QR.")];
}
- (void)setTyping:(BOOL)t inChat:(WAChat *)c {
  [[NSNotificationCenter defaultCenter] postNotificationName:WATypingChanged object:c
    userInfo:[NSDictionary dictionaryWithObject:[NSNumber numberWithBool:t] forKey:@"typing"]];
}
- (void)deliverIncoming:(WAMessage *)m inChat:(WAChat *)c {
  if (!m || !c) return;
  if (!m.outgoing && !m.senderName) m.senderName = c.name;
  if (!m.outgoing && !c.isGroup) {                                              // (groups: one reply says nothing about the others)
    for (WAMessage *o in c.messages) if (o.outgoing && o.state >= WAMsgDelivered) o.state = WAMsgRead;   // a reply means the contact read our messages
  }
  [[WAStore shared] addMessage:m toChat:c];
  if (m.kind == WAKindUnsupported) return;              // a stand-in (the phone often sends the real message right after): no alert, no notification
  if ([c isSilenced]) return;                           // muted chats: no sound, no notification, no banner
  UIApplication *app = [UIApplication sharedApplication];
  if (app.applicationState != UIApplicationStateActive) {
    // Many messages at once (phone idle for hours, offline backlog): collect them and show ONE summary instead of hundreds of alerts.
    static NSMutableArray *pend; static NSMutableSet *pendChats; static int gen = 0;
    if (!pend) { pend = [NSMutableArray array]; pendChats = [NSMutableSet set]; }
    BOOL pv = [WASettings flag:@"showPreview" def:YES];
    [pend addObject:[NSArray arrayWithObjects:c.chatId, (pv ? [WAUI emojiNamed:[NSString stringWithFormat:@"%@: %@", c.name, [WAPairing resolveMentions:[c preview]]]] : [NSString stringWithFormat:WAT(@"Nuovo messaggio da %@"), c.name]), nil]];
    [pendChats addObject:c.chatId];
    int myGen = ++gen;
    // keep the process alive long enough to finish decrypting / saving what just arrived while the app is in the background
    static UIBackgroundTaskIdentifier bgt; static BOOL bgtInit;
    if (!bgtInit) { bgt = UIBackgroundTaskInvalid; bgtInit = YES; }
    if (bgt == UIBackgroundTaskInvalid) bgt = [app beginBackgroundTaskWithExpirationHandler:^{ [[WAStore shared] saveNow]; [[UIApplication sharedApplication] endBackgroundTask:bgt]; bgt = UIBackgroundTaskInvalid; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      if (myGen != gen || ![pend count]) return;                    // newer message arrived: wait for the burst to end
      UIApplication *ap = [UIApplication sharedApplication];
      NSArray *items = [pend copy]; NSUInteger nChats = [pendChats count]; [pend removeAllObjects]; [pendChats removeAllObjects];
      UILocalNotification *n = [[UILocalNotification alloc] init];
      if ([items count] <= 2) { NSArray *last = [items lastObject]; n.alertBody = [last objectAtIndex:1]; n.userInfo = [NSDictionary dictionaryWithObject:[last objectAtIndex:0] forKey:@"chatId"]; }
      else n.alertBody = [NSString stringWithFormat:WAT(@"%lu nuovi messaggi da %lu chat"), (unsigned long)[items count], (unsigned long)nChats];
      n.soundName = @"aero_notify.wav";
      n.applicationIconBadgeNumber = [[WAStore shared] totalUnread];
      [ap presentLocalNotificationNow:n];
      [[WAStore shared] saveNow];                                   // chats are already on disk when the user opens the app
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (myGen == gen && bgt != UIBackgroundTaskInvalid) { [[WAStore shared] saveNow]; [[UIApplication sharedApplication] endBackgroundTask:bgt]; bgt = UIBackgroundTaskInvalid; }
      });
    });
  } else {
    NSString *oc = [WAStore shared].openChatId;
    if ([oc length] && ![oc isEqualToString:c.chatId]) [WABanner showForChat:c message:m];     // a different chat wrote while you are inside a conversation: pop-up on top
  }
  if (app.applicationState == UIApplicationStateActive && [WASettings flag:@"inAppSounds" def:YES]) {
    static NSDate *lastSnd; if (!lastSnd || [[NSDate date] timeIntervalSinceDate:lastSnd] > 0.6) {
      lastSnd = [NSDate date];
      [WASounds playIncomingInOpenChat:[[WAStore shared].openChatId isEqualToString:c.chatId]];
    }
  }
}
@end

// In-app banner (like a notification) shown on top of the current screen when another chat writes while a conversation is open.
@interface WAQuickReply : NSObject <UIAlertViewDelegate> { WAChat *_chat; }
+ (WAQuickReply *)shared;
- (void)askFor:(WAChat *)c;
@end
@implementation WAQuickReply
+ (WAQuickReply *)shared { static WAQuickReply *q; if (!q) q = [[WAQuickReply alloc] init]; return q; }
- (void)askFor:(WAChat *)c {
  if (!c) return;
  _chat = c;
  UIAlertView *a = [[UIAlertView alloc] initWithTitle:[NSString stringWithFormat:WAT(@"Rispondi a %@"), c.name] message:[c preview] delegate:self cancelButtonTitle:WAT(@"Annulla") otherButtonTitles:WAT(@"Invia"), nil];
  a.alertViewStyle = UIAlertViewStylePlainTextInput;
  [a show];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)i {
  WAChat *c = _chat; _chat = nil;
  if (i == a.cancelButtonIndex || !c) return;
  NSString *t = [[a textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![t length]) return;
  [[WAConnection shared] sendMessage:[WAMessage text:t outgoing:YES] inChat:c];
}
@end

@interface WABannerView : UIView { @public WAChat *chat; }
@end
@implementation WABannerView
- (void)replyTapped { WAChat *c = chat; [WABanner dismissNow]; [[WAQuickReply shared] askFor:c]; }
- (void)tapped { WAChat *c = chat; [WABanner dismissNow]; if (c) [[UIApplication sharedApplication].delegate performSelector:@selector(openChat:) withObject:c]; }
- (void)panned:(UIPanGestureRecognizer *)g {                                     // up: away; down: answer
  CGFloat dy = [g translationInView:self.superview].y;
  if (g.state == UIGestureRecognizerStateChanged) self.transform = CGAffineTransformMakeTranslation(0, dy < 0 ? dy : dy * 0.3f);
  else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
    if (dy < -25) { [UIView animateWithDuration:0.2 animations:^{ self.transform = CGAffineTransformMakeTranslation(0, -200); } completion:^(BOOL f) { [WABanner dismissNow]; }]; }
    else if (dy > 40) [self replyTapped];
    else [UIView animateWithDuration:0.2 animations:^{ self.transform = CGAffineTransformIdentity; }];
  }
}
@end
@implementation WABanner
static WABannerView *sBanner; static int sBannerGen;
+ (UIView *)hostView {
  UIViewController *v = [UIApplication sharedApplication].keyWindow.rootViewController;
  while (v.presentedViewController) v = v.presentedViewController;
  return v.view;
}
static UIWindow *sBannerWin;
+ (void)dismissNow { sBannerGen++; [sBanner removeFromSuperview]; sBanner = nil; sBannerWin.hidden = YES; sBannerWin = nil; }
// iOS-style banner card: translucent, round picture, name, time, two lines of preview.
// Tap opens the chat, swipe up hides it, pull it down to answer right away.
+ (void)showForChat:(WAChat *)c message:(WAMessage *)m { [self showForChat:c message:m text:nil]; }
+ (void)showForChat:(WAChat *)c message:(WAMessage *)m text:(NSString *)custom {
  if (!c) return;
  CGFloat W = [UIScreen mainScreen].bounds.size.width, st = 20;
  if (@available(iOS 11.0, *)) st = MAX(20, [UIApplication sharedApplication].keyWindow.safeAreaInsets.top);
  BOOL notch = st > 24;
  CGFloat cardY = notch ? st - 4 : 6, cardH = 76, cardW = MIN(W - 16, 420);
  [self dismissNow];
  sBannerWin = [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, W, cardY + cardH + 12)];
  sBannerWin.windowLevel = UIWindowLevelStatusBar + 100; sBannerWin.backgroundColor = [UIColor clearColor]; sBannerWin.opaque = NO; sBannerWin.hidden = NO;
  UIView *host = sBannerWin;
  WABannerView *b = [[WABannerView alloc] initWithFrame:CGRectMake((W - cardW) / 2, cardY, cardW, cardH)];
  b->chat = c;
  b.layer.shadowColor = [UIColor blackColor].CGColor; b.layer.shadowOpacity = 0.45f; b.layer.shadowRadius = 14; b.layer.shadowOffset = CGSizeMake(0, 4);
  b.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:b.bounds cornerRadius:18].CGPath;
  UIView *glass = WAGlassView(b.bounds, 18); glass.userInteractionEnabled = NO; [b addSubview:glass];
  UIImage *ph = c.groupPhoto; if (!ph && [c.phone length]) ph = [WAStore personPhotoForPhone:c.phone];
  if (!ph) ph = [WAUI avatarForName:c.name size:40];
  UIImageView *av = [[UIImageView alloc] initWithFrame:CGRectMake(14, (cardH - 40) / 2, 40, 40)]; av.image = ph; av.contentMode = UIViewContentModeScaleAspectFill;
  av.layer.cornerRadius = 20; av.clipsToBounds = YES; [b addSubview:av];
  UILabel *when = [[UILabel alloc] initWithFrame:CGRectMake(cardW - 14 - 60, 14, 60, 18)]; when.textAlignment = NSTextAlignmentRight;
  when.font = [UIFont systemFontOfSize:13]; when.textColor = [UIColor colorWithWhite:1 alpha:0.55f]; when.text = WAT(@"now"); [b addSubview:when];
  UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(66, 13, cardW - 66 - 80, 20)];
  t.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; t.textColor = [UIColor whiteColor]; t.text = c.name; [b addSubview:t];
  UILabel *p = [[UILabel alloc] initWithFrame:CGRectMake(66, 33, cardW - 66 - 14, 36)]; p.numberOfLines = 2;
  p.font = [UIFont systemFontOfSize:14]; p.textColor = [UIColor colorWithWhite:1 alpha:0.85f];
  NSString *pv = [custom length] ? custom : ([WASettings flag:@"showPreview" def:YES] ? [c preview] : WAT(@"Nuovo messaggio"));
  NSAttributedString *pa = [WAUI emojiAttributed:pv font:p.font color:p.textColor];
  if (pa) p.attributedText = pa; else p.text = pv;
  [p sizeToFit]; CGRect pf = p.frame; pf.size.width = cardW - 66 - 14; pf.size.height = MIN(36, pf.size.height); p.frame = pf;
  [b addSubview:p];
  [b addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:b action:@selector(tapped)]];
  [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:b action:@selector(panned:)]];
  [host addSubview:b]; sBanner = b; int g = ++sBannerGen;
  b.transform = CGAffineTransformMakeTranslation(0, -(cardY + cardH + 20));
  [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.8f initialSpringVelocity:0.3f options:0 animations:^{ b.transform = CGAffineTransformIdentity; } completion:nil];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (g != sBannerGen || sBanner != b) return;
    [UIView animateWithDuration:0.3 animations:^{ b.transform = CGAffineTransformMakeTranslation(0, -(cardY + cardH + 20)); } completion:^(BOOL f) { if (g == sBannerGen) [WABanner dismissNow]; }];
  });
}
@end

// In-app message sounds, synthesised in code (16-bit mono WAV written once to the caches folder): a soft "pop" when the message lands in the chat you are looking at,
// a two-note chime when it comes from another chat.
@implementation WASounds
static SystemSoundID SoundFor(NSString *name, const float *notes, int count, float noteLen, float decay) {
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
  if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
    const int rate = 44100; int per = (int)(noteLen * rate), total = per * count + rate / 20, i, k;
    NSMutableData *pcm = [NSMutableData dataWithLength:total * 2]; int16_t *p = [pcm mutableBytes];
    for (k = 0; k < count; k++) for (i = 0; i < per; i++) {
      float t = (float)i / rate, env = expf(-t * decay) * (i < 90 ? (float)i / 90 : 1);                  // fast attack, exponential decay
      float s = sinf(2 * (float)M_PI * notes[k] * t) * 0.8f + sinf(4 * (float)M_PI * notes[k] * t) * 0.15f;
      int v = (int)(s * env * 26000); p[k * per + i] += (int16_t)(v > 32000 ? 32000 : (v < -32000 ? -32000 : v));
    }
    uint32_t dl = (uint32_t)[pcm length], rl = 36 + dl, sr = rate, br = rate * 2; uint16_t fmt = 1, ch = 1, ba = 2, bits = 16; uint32_t fl = 16;
    NSMutableData *w = [NSMutableData data];
    [w appendBytes:"RIFF" length:4]; [w appendBytes:&rl length:4]; [w appendBytes:"WAVEfmt " length:8]; [w appendBytes:&fl length:4];
    [w appendBytes:&fmt length:2]; [w appendBytes:&ch length:2]; [w appendBytes:&sr length:4]; [w appendBytes:&br length:4]; [w appendBytes:&ba length:2]; [w appendBytes:&bits length:2];
    [w appendBytes:"data" length:4]; [w appendBytes:&dl length:4]; [w appendData:pcm];                       // armv7 is little-endian, as WAV wants
    [w writeToFile:path atomically:YES];
  }
  SystemSoundID sid = 0; AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:path], &sid);
  return sid;
}
static SystemSoundID BundleSound(NSString *name) {           // the Frutiger Aero set shipped in the app (glass chimes, water droplets)
  NSString *p = [[NSBundle mainBundle] pathForResource:name ofType:@"wav"]; if (!p) return 0;
  SystemSoundID sid = 0; AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:p], &sid); return sid;
}
+ (void)playSent {
  if (gWARecording) return;
  static SystemSoundID s; static BOOL ready; if (!ready) { s = BundleSound(@"aero_send"); ready = YES; }
  if (s) AudioServicesPlaySystemSound(s);
}
+ (void)playIncomingInOpenChat:(BOOL)open {
  if (gWARecording) return;                                  // never a sound while a voice note is being recorded
  static SystemSoundID pop, chime; static BOOL ready;
  if (!ready) {
    pop = BundleSound(@"aero_in"); chime = BundleSound(@"aero_chime");
    static const float popN[1] = {1046.5f}; static const float chimeN[2] = {784.0f, 1174.7f};
    if (!pop) pop = SoundFor(@"wa_snd_pop1.wav", popN, 1, 0.14f, 26.0f);
    if (!chime) chime = SoundFor(@"wa_snd_chime1.wav", chimeN, 2, 0.16f, 14.0f);
    ready = YES;
  }
  SystemSoundID s = open ? pop : chime;
  if (s) AudioServicesPlaySystemSound(s); else AudioServicesPlaySystemSound(1007);
}
@end

@implementation WACallLog
static NSString *const kCallLogKey = @"callLog";
+ (NSArray *)entries {
  NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:kCallLogKey];
  return a ? a : [NSArray array];
}
+ (void)addName:(NSString *)name video:(BOOL)video duration:(NSTimeInterval)d {
  [self addName:name video:video incoming:NO missed:NO duration:d];
}
+ (void)addName:(NSString *)name video:(BOOL)video incoming:(BOOL)incoming missed:(BOOL)missed duration:(NSTimeInterval)d {
  if (![name length]) return;
  NSMutableArray *a = [NSMutableArray arrayWithArray:[self entries]];
  [a insertObject:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name", [NSNumber numberWithBool:video], @"video",
    [NSNumber numberWithBool:incoming], @"incoming", [NSNumber numberWithBool:missed], @"missed",
    [NSDate date], @"date", [NSNumber numberWithDouble:d], @"duration", nil] atIndex:0];
  while ([a count] > 100) [a removeLastObject];
  [[NSUserDefaults standardUserDefaults] setObject:a forKey:kCallLogKey];
  [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (void)clear {
  [[NSUserDefaults standardUserDefaults] removeObjectForKey:kCallLogKey];
  [[NSUserDefaults standardUserDefaults] synchronize];
}
@end

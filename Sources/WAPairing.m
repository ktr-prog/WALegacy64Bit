#import "WAPairing.h"
#import <AVFoundation/AVFoundation.h>
#import "WAReachability.h"
#import "WABinary.h"
#import "WANoise.h"
#import "WAXed.h"
#import "WAKeychain.h"
#import "Curve25519.h"
#import "WACryptoCore.h"
#import "WASignal.h"
#import "WAMedia.h"
#import <zlib.h>
#import <mach/mach.h>
#import "WAUI.h"
#import "WAModels.h"
#import "WAViews.h"
#import <Security/Security.h>
#import <Security/SecureTransport.h>
#import <CommonCrypto/CommonDigest.h>
#import <sys/socket.h>
#import <sys/time.h>
#import <netdb.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <unistd.h>
#import <errno.h>

static NSString *const kHost = @"web.whatsapp.com";
static NSString *const kPath = @"/ws/chat";
// WhatsApp refuses (405) clients whose web version is too old: the revision is refreshed from web.whatsapp.com/sw.js at start, kept in NSUserDefaults, and rotated on a 405.
#ifndef WA_TECH
#define WA_TECH 0
#endif
static void LiveLog(NSString *s);
static volatile CFAbsoluteTime sTick;           // last time the connection loop made progress (read by the watchdog)
static BOOL sWatchOn;
static int kWAVer[3] = {2, 3000, 1056658690};
// Fallbacks only (the live revision is read from web.whatsapp.com/sw.js at start). Since 2026-12-01 the server refuses
// 2.3000.1043857760 and older with 405, so nothing below 1.0566e9 is kept.
static const int kWARevs[3] = {1056658690, 1056616254, 1056653580};
static void WALoadRevision(void) {
  NSInteger r = [[NSUserDefaults standardUserDefaults] integerForKey:@"WAVerRev"];
  if (r >= 1056000000) kWAVer[2] = (int)r;            // a remembered revision older than the December 2026 cutoff is ignored            // the revision last announced by the site / found live wins
}
static void WARefreshRevision(void) {
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://web.whatsapp.com/sw.js"] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12];
    [rq setValue:@"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36" forHTTPHeaderField:@"User-Agent"];
    NSData *d = [NSURLConnection sendSynchronousRequest:rq returningResponse:nil error:nil];
    if (![d length]) return;
    NSString *t = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]; if (!t) return;
    NSRange k = [t rangeOfString:@"client_revision"]; if (k.location == NSNotFound) return;
    NSUInteger i = k.location + k.length, n = [t length]; long long v = 0; int digits = 0;
    while (i < n) { unichar ch = [t characterAtIndex:i++]; if (ch >= '0' && ch <= '9') { v = v * 10 + (ch - '0'); digits++; } else if (digits) break; }
    if (digits >= 9 && v > 1000000000LL && v < 2000000000LL) { kWAVer[2] = (int)v; [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)v forKey:@"WAVerRev"]; LiveLog([NSString stringWithFormat:@"WhatsApp Web version updated: %lld", v]); }
  });
}
void WASetRevision(int rev) {
  if (rev < 1000000000) return;
  kWAVer[2] = rev; [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)rev forKey:@"WAVerRev"];
}
static void WANextRevision(void) {              // after a 405: try the next known revision (and remember it)
  int i, cur = kWAVer[2], idx = -1;
  for (i = 0; i < 3; i++) if (kWARevs[i] == cur) idx = i;
  kWAVer[2] = idx >= 0 ? kWARevs[(idx + 1) % 3] : kWARevs[0];
  [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)kWAVer[2] forKey:@"WAVerRev"];
}
// ---- Connection discipline ----------------------------------------------------------------------------------------
// WhatsApp's own advice: temporary bans come from unofficial apps and from "harvesting information" (scraping). We cannot
// change that this is an unofficial client, but we can make sure it never behaves like a scraper or a bot: few logins,
// no reconnect storms, no mass queries, receipts spaced out, not "online" while the phone is in the pocket.
static BOOL sAuthRefusedNow = NO;               // the last session ended with a refused login
static BOOL sAppActive = YES;                    // the app is on screen (presence "available" only then, like WhatsApp Web with a focused tab)
static NSMutableArray *sLoginTimes;              // when the last logins were attempted (at most kMaxLoginsPerHour per hour)
static NSTimeInterval sHoldUntil = 0;            // no login before this moment (after refusals / a 403)
static const int kMaxLoginsPerHour = 8;
// Device lists, like Baileys' userDevicesCache / whatsmeow's device cache: the usync answer for a chat is reused for
// 10 minutes instead of asking the server again for every single message (and for every member of a group).
static NSMutableDictionary *sDevCache;           // "u:<user>" or "g:<group jid>" -> {node, t}
static NSDictionary *WADevCached(NSString *k) {
  NSDictionary *e = [sDevCache objectForKey:k]; if (!e) return nil;
  if ([[NSDate date] timeIntervalSince1970] - [[e objectForKey:@"t"] doubleValue] > 600) { [sDevCache removeObjectForKey:k]; return nil; }
  return [e objectForKey:@"node"];
}
static void WADevStore(NSString *k, NSDictionary *node) {
  if (![k length] || !node) return;
  if (!sDevCache) sDevCache = [NSMutableDictionary dictionary];
  if ([sDevCache count] > 300) [sDevCache removeAllObjects];
  [sDevCache setObject:[NSDictionary dictionaryWithObjectsAndKeys:node, @"node", [NSNumber numberWithDouble:[[NSDate date] timeIntervalSince1970]], @"t", nil] forKey:k];
}
static BOOL WAOnceEvery(NSString *key, NSTimeInterval secs) {       // YES at most once per secs (remembered across launches)
  NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
  if (now - [u doubleForKey:key] < secs) return NO;
  [u setDouble:now forKey:key]; return YES;
}
static NSString *const kKCService = @"WALegacy.md";
static NSString *const kKCAccount = @"creds";

#pragma mark - protobuf writer (only what the payloads need)

@interface PBW : NSObject { @public NSMutableData *d; } @end
@implementation PBW
- (id)init { if ((self = [super init])) d = [NSMutableData data]; return self; }
- (void)varint:(uint64_t)v { while (v > 0x7f) { uint8_t b = (uint8_t)((v & 0x7f) | 0x80); [d appendBytes:&b length:1]; v >>= 7; } uint8_t b = (uint8_t)v; [d appendBytes:&b length:1]; }
- (void)key:(int)f wire:(int)w { [self varint:((uint64_t)f << 3) | w]; }
- (void)uint:(int)f value:(uint64_t)v { [self key:f wire:0]; [self varint:v]; }
- (void)bool:(int)f value:(BOOL)v { [self uint:f value:v ? 1 : 0]; }
- (void)bytes:(int)f data:(NSData *)v { [self key:f wire:2]; [self varint:[v length]]; [d appendData:v]; }
- (void)string:(int)f value:(NSString *)s { [self bytes:f data:[s dataUsingEncoding:NSUTF8StringEncoding]]; }
- (void)message:(int)f msg:(PBW *)m { [self bytes:f data:m->d]; }
- (void)double:(int)f value:(double)v { [self key:f wire:1]; uint64_t u; memcpy(&u, &v, 8); uint8_t b[8]; int i; for (i = 0; i < 8; i++) b[i] = (uint8_t)(u >> (8 * i)); [d appendBytes:b length:8]; }
@end

#pragma mark - protobuf reader

static BOOL PBVarint(const uint8_t *p, size_t n, size_t *pos, uint64_t *out) {
  uint64_t v = 0; int shift = 0;
  while (*pos < n && shift < 64) { uint8_t b = p[(*pos)++]; v |= (uint64_t)(b & 0x7f) << shift; if (!(b & 0x80)) { *out = v; return YES; } shift += 7; }
  return NO;
}
// Returns the bytes of a length-delimited field (or the varint value through `num`).
static NSData *PBGetBytes(NSData *msg, uint32_t want) {
  const uint8_t *p = [msg bytes]; size_t n = [msg length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) return nil;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) return nil; }
    else if (wt == 2) { uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) return nil; if (f == want) return [NSData dataWithBytes:p + pos length:(NSUInteger)l]; pos += (size_t)l; }
    else if (wt == 1) { if (n - pos < 8) return nil; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) return nil; pos += 4; }
    else return nil;
  }
  return nil;
}
static BOOL PBGetUInt(NSData *msg, uint32_t want, uint64_t *out) {
  const uint8_t *p = [msg bytes]; size_t n = [msg length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) return NO;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) return NO; if (f == want) { *out = d; return YES; } }
    else if (wt == 2) { uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) return NO; pos += (size_t)l; }
    else if (wt == 1) { if (n - pos < 8) return NO; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) return NO; pos += 4; }
    else return NO;
  }
  return NO;
}

// YES when the decrypted message carries content we do not understand (sound stickers, special message types...): it is shown as "not supported".
// YES when the message is a "view once" placeholder: WhatsApp only lets you open those on the phone.
static BOOL HasViewOnceWrapper(NSData *m, int depth) {
  if (!m || depth > 4) return NO;
  NSData *d;
  if ((d = PBGetBytes(m, 31))) return HasViewOnceWrapper(PBGetBytes(d, 2), depth + 1);
  if ((d = PBGetBytes(m, 91))) return HasViewOnceWrapper(PBGetBytes(d, 1), depth + 1);
  if (PBGetBytes(m, 37) || PBGetBytes(m, 55) || PBGetBytes(m, 59)) return YES;
  if ((d = PBGetBytes(m, 40))) return HasViewOnceWrapper(PBGetBytes(d, 1), depth + 1);
  return NO;
}
static BOOL HasUnknownContent(NSData *pt) {
  const uint8_t *p = [pt bytes]; size_t n = [pt length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) return NO;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) return NO; }
    else if (wt == 2) {
      uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) return NO; pos += (size_t)l;
      if (f != 1 && f != 2 && f != 12 && f != 35 && f != 46 && f != 49 && f != 64 && f != 87 && f != 92) return YES;
    }
    else if (wt == 1) { if (n - pos < 8) return NO; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) return NO; pos += 4; }
    else return NO;
  }
  return NO;
}

// Field numbers present at the top level of a message (for the log when something arrives that we do not understand).
static NSString *TopFields(NSData *pt) {
  NSMutableString *s = [NSMutableString string];
  const uint8_t *p = [pt bytes]; size_t n = [pt length], pos = 0;
  while (pos < n && [s length] < 120) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) break;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    [s appendFormat:@"%u ", f];
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) break; }
    else if (wt == 2) { uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) break; pos += (size_t)l; }
    else if (wt == 1) { if (n - pos < 8) break; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) break; pos += 4; }
    else break;
  }
  return s;
}
// A ProtocolMessage of type MESSAGE_EDIT (14) can sit inside any wrapper WhatsApp invents: look for it at any depth.
static NSData *FindEditPM(NSData *m, int depth) {
  if (!m || depth > 5) return nil;
  const uint8_t *p = [m bytes]; size_t n = [m length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) return nil;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) return nil; }
    else if (wt == 2) {
      uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) return nil;
      if (l > 8 && l < 60000) {
        NSData *d = [NSData dataWithBytes:p + pos length:(NSUInteger)l];
        if (f == 12) { NSData *rk = PBGetBytes(d, 1); uint64_t ty = 0; PBGetUInt(d, 2, &ty); if (ty == 14 && rk && [PBGetBytes(rk, 3) length] && PBGetBytes(d, 14)) return d; }
        NSData *r = FindEditPM(d, depth + 1); if (r) return r;
      }
      pos += (size_t)l;
    }
    else if (wt == 1) { if (n - pos < 8) return nil; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) return nil; pos += 4; }
    else return nil;
  }
  return nil;
}

#pragma mark - TLS / WebSocket plumbing (blocking, runs on a private queue)

static OSStatus WAReadCb(SSLConnectionRef c, void *data, size_t *len) {
  int fd = (int)(intptr_t)c; size_t want = *len, got = 0;
  while (got < want) {
    ssize_t r = read(fd, (char *)data + got, want - got);
    if (r > 0) got += (size_t)r;
    else if (r == 0) { *len = got; return errSSLClosedGraceful; }
    else { if (errno == EINTR) continue; *len = got; return (errno == EAGAIN || errno == EWOULDBLOCK) ? errSSLWouldBlock : errSSLClosedAbort; }
  }
  *len = got; return noErr;
}
static OSStatus WAWriteCb(SSLConnectionRef c, const void *data, size_t *len) {
  int fd = (int)(intptr_t)c; size_t want = *len, put = 0;
  while (put < want) {
    ssize_t r = write(fd, (const char *)data + put, want - put);
    if (r > 0) put += (size_t)r;
    else { if (r < 0 && errno == EINTR) continue; *len = put; return (r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) ? errSSLWouldBlock : errSSLClosedAbort; }
  }
  *len = put; return noErr;
}

#pragma mark - live log / singleton

NSString *const WALiveLogChanged = @"WALiveLogChanged";
NSString *const WAPresenceChanged = @"WAPresenceChanged";
static NSMutableDictionary *sPresence;   // digits -> {online, last}
static NSMutableArray *sLog;
static NSLock *sLogLock;
static WAPairing *sLive;
static NSString *sMyUserForNumbers;
static NSMutableSet *sLidGroups;      // groups addressed by LID (guarded by _outLock): polls and reactions there must use LIDs
static NSArray *sStatusParts;      // recipients of the status being published (status@broadcast has no group info on the server)
static NSString *sCurAddr;
static BOOL sCurUnsupported;
static NSDictionary *ParseMedia(NSData *m, int depth);
static NSString *UserOf(NSString *jid);
static NSString *BareJid(NSString *j);
static NSData *UnwrapMsg(NSData *pt);
static NSString *DevJid(NSString *user, int dev, NSString *server);
static NSString *GroupJid(NSString *id_);
static NSString *PartName(NSString *jid, NSString *pnHint);
static NSArray *PBAll(NSData *msg, uint32_t want);

static void LiveLog(NSString *s) {
  static dispatch_once_t once; dispatch_once(&once, ^{ sLog = [NSMutableArray array]; sLogLock = [[NSLock alloc] init]; });
  time_t t = time(NULL); struct tm tmv; localtime_r(&t, &tmv); char b[16]; strftime(b, sizeof b, "%H:%M:%S", &tmv);
  NSString *line = [NSString stringWithFormat:@"%s %@", b, s];
  [sLogLock lock]; [sLog addObject:line]; while ([sLog count] > (WA_TECH ? 4000 : 300)) [sLog removeObjectAtIndex:0]; [sLogLock unlock];
  { static dispatch_queue_t lq = NULL; static dispatch_once_t o2; dispatch_once(&o2, ^{ lq = dispatch_queue_create("walegacy.log", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(lq, ^{
      NSString *lp = [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0] stringByAppendingPathComponent:@"wa_live.log"];
      NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:lp];
      if (!fh) { [@"" writeToFile:lp atomically:YES encoding:NSUTF8StringEncoding error:NULL]; fh = [NSFileHandle fileHandleForWritingAtPath:lp]; }
      if (fh) { if ([fh seekToEndOfFile] > (WA_TECH ? 900000 : 60000)) { [fh truncateFileAtOffset:0]; } [fh writeData:[[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]]; [fh closeFile]; } }); }
  NSLog(@"WALive %@", s);
  { static BOOL pend = NO; if (!pend) { pend = YES; dispatch_async(dispatch_get_main_queue(), ^{ dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ pend = NO; [[NSNotificationCenter defaultCenter] postNotificationName:WALiveLogChanged object:nil]; }); }); } }
}

#pragma mark - technical log (WALegacyTechnicalPreview)

static BOOL TechOn(void) { return WA_TECH || [[NSUserDefaults standardUserDefaults] boolForKey:@"techLog"]; }
static NSString *HexHead(NSData *d, NSUInteger n) {
  const uint8_t *b = [d bytes]; NSMutableString *s = [NSMutableString string]; NSUInteger i;
  for (i = 0; i < [d length] && i < n; i++) [s appendFormat:@"%02x", b[i]];
  if ([d length] > n) [s appendFormat:@"...(%lu B)", (unsigned long)[d length]];
  return s;
}
// One-line description of a stanza: tag, attributes, children. Ciphertext and media bytes are only counted, never printed.
static NSString *NodeBrief(NSDictionary *n, int depth) {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@", [n objectForKey:@"tag"]];
  NSDictionary *at = [n objectForKey:@"attrs"];
  for (NSString *k in [[at allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
    NSString *v = [at objectForKey:k]; if ([v length] > 44) v = [[v substringToIndex:44] stringByAppendingString:@"~"];
    [s appendFormat:@" %@=%@", k, v];
  }
  id c = [n objectForKey:@"content"];
  if ([c isKindOfClass:[NSArray class]]) {
    [s appendString:@">"]; NSUInteger i = 0;
    for (NSDictionary *ch in c) { if (i++ >= 8 || depth >= 3) { [s appendString:@"..."]; break; } [s appendString:NodeBrief(ch, depth + 1)]; }
    [s appendFormat:@"</%@>", [n objectForKey:@"tag"]];
  } else if ([c isKindOfClass:[NSData class]]) [s appendFormat:@">[%lu B]", (unsigned long)[c length]];
  else if ([c isKindOfClass:[NSString class]]) [s appendFormat:@">%@", c];
  else [s appendString:@"/>"];
  return s;
}

#pragma mark - session

static NSString *sCurSender = nil;
static NSDictionary *sCurQuote = nil;      // quoted message of the stanza being posted (name, text, id)
static NSDictionary *ParseQuote(NSData *pt);
static NSString *ResolvePhone(NSString *jid, NSString *pn) {          // phone digits for any address (@s.whatsapp.net or @lid)
  if ([pn length]) return UserOf(pn);
  NSString *u = UserOf(jid);
  if ([jid rangeOfString:@"@lid"].location != NSNotFound) { NSString *r = [[WASignal shared] userForLid:u]; if (r) return r; }
  return u;
}
static NSString *sCurIid;     // id of the stanza being processed (stamped on the messages it creates)
@implementation WAPairing {
  volatile BOOL _stop;
  NSDictionary *_loginAttrs;
  NSDate *_lastHist, *_syncStart;
  dispatch_queue_t _q;
  BOOL _running;
  // credentials
  uint8_t _noisePriv[32], _noisePub[32];
  uint8_t _idPriv[32], _idPub[32];
  uint8_t _spkPriv[32], _spkPub[32], _spkSig[64];
  uint8_t _adv[32];
  uint32_t _regId;
  NSString *_jid, *_lid, *_platform;
  NSData *_accountEnc;      // stored ADVSignedDeviceIdentity (for completeness)
  // connection
  int _fd; SSLContextRef _ctx;
  wa_noise_cipher_t _wr, _rd;
  NSMutableData *_inbuf;
  BOOL _sentHeader;
  BOOL _loginMode;
  NSMutableArray *_refs; NSLock *_lock; int _shown;
  // live connection
  BOOL _loggedIn, _authRejected;
  volatile BOOL _kick;
  volatile BOOL _forceReconnect;   // sync button: drop the connection and log in again at once
  int _offlineSeen;                // stored stanzas received since the last offline_preview
  volatile BOOL _offlineDone;      // the server finished delivering the messages queued while we were away
  NSDate *_loginAt;
  volatile BOOL _probe;   // app came back to the foreground: check at once that the connection still answers
  unsigned _iqCounter, _bootTag;
  NSMutableDictionary *_pending;     // iq id -> kind
  NSData *_accKey;                   // account signature key (needed to send pre-key messages)
  NSMutableArray *_outbox; NSLock *_outLock; NSMutableDictionary *_jobs;
  NSMutableDictionary *_groupParts;      // group jid -> array of participant jids (connection thread)
  NSMutableSet *_groupAsked;
  NSMutableArray *_tasks;                // blocks queued from other threads, run on the connection thread
  NSMutableDictionary *_sent;            // recently sent messages (for retry requests)
  NSMutableDictionary *_calls;           // call-id -> info
  NSMutableArray *_picQueue;             // jids waiting for their profile picture
  NSMutableSet *_retried;            // message ids we already asked to be re-sent
  int _statOK, _statFail;
}
@synthesize delegate;

+ (BOOL)hasStoredLogin { NSData *d = [WAKeychain dataForAccount:kKCAccount service:kKCService error:NULL]; return [d length] > 0; }
+ (void)clearStoredLogin { [WAKeychain removeAccount:kKCAccount service:kKCService error:NULL]; [WASignal dropKeychainCopy]; }
+ (WAPairing *)live { return sLive; }
+ (void)pushMyAbout:(NSString *)text {
  WAPairing *p = sLive; if (!p) return;
  NSData *d = [(text ? text : @"") dataUsingEncoding:NSUTF8StringEncoding];
  [p onConn:^{
    NSString *iid = [p newId]; [p->_pending setObject:@"set:info (testo)" forKey:iid];
    [p sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"set", @"type", @"status", @"xmlns", nil] content:[NSArray arrayWithObject:[WABinary node:@"status" attrs:nil content:d]]]];
    LiveLog(@"about: published");
  }];
}
+ (void)pushMyPhoto:(UIImage *)img {
  WAPairing *p = sLive; if (!p || !img) return;
  NSData *jpg = UIImageJPEGRepresentation(img, 0.88f); if (![jpg length]) return;
  [p onConn:^{
    NSString *iid = [p newId]; [p->_pending setObject:@"set:foto profilo" forKey:iid];
    [p sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"set", @"type", @"w:profile:picture", @"xmlns", nil] content:[NSArray arrayWithObject:[WABinary node:@"picture" attrs:[NSDictionary dictionaryWithObject:@"image" forKey:@"type"] content:jpg]]]];
    LiveLog([NSString stringWithFormat:@"profile photo: sent (%lu bytes)", (unsigned long)[jpg length]]);
  }];
}
+ (void)appendLog:(NSString *)s { LiveLog(s); }
+ (NSString *)resolveMentions:(NSString *)text {
  if (![text isKindOfClass:[NSString class]] || ![text length] || [text rangeOfString:@"@"].location == NSNotFound) return text;
  static NSRegularExpression *re; if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"@(\\d{5,20})" options:0 error:NULL];
  NSArray *ms = [re matchesInString:text options:0 range:NSMakeRange(0, [text length])];
  if (![ms count]) return text;
  NSMutableString *out = [text mutableCopy];
  for (NSTextCheckingResult *r in [ms reverseObjectEnumerator]) {
    NSString *u = [text substringWithRange:[r rangeAtIndex:1]], *nm = nil;
    NSString *myLid = [sMyUserForNumbers length] ? [[WASignal shared] lidAliasForUser:sMyUserForNumbers] : nil;
    if ([u isEqualToString:sMyUserForNumbers] || ([myLid length] && [u isEqualToString:UserOf(myLid)])) nm = WAT(@"You");
    if (!nm) {
      NSString *ph = [[WASignal shared] userForLid:u]; if (![ph length]) ph = u;        // a LID number: the phone behind it
      nm = [WAContacts nameForPhone:ph];
      if (!nm) { NSString *pn = [WAContacts pushNameForPhone:ph]; if ([pn length]) nm = [pn hasPrefix:@"~"] ? [pn substringFromIndex:1] : pn; }
    }
    if ([nm length]) [out replaceCharactersInRange:r.range withString:[@"@" stringByAppendingString:nm]];
  }
  return out;
}
+ (NSDictionary *)presenceForPhone:(NSString *)d { return [d length] ? [sPresence objectForKey:d] : nil; }
+ (NSString *)aboutForPhone:(NSString *)d { return [d length] ? [[NSUserDefaults standardUserDefaults] stringForKey:[@"wa_about_" stringByAppendingString:d]] : nil; }
+ (BOOL)notifyOnlineForPhone:(NSString *)d { return NO; }   // removed: watching when people come online is "last seen" tracking
+ (void)setNotifyOnline:(BOOL)on forPhone:(NSString *)d {
  if (![d length]) return;
  [[NSUserDefaults standardUserDefaults] setBool:on forKey:[@"wa_online_" stringByAppendingString:d]]; [[NSUserDefaults standardUserDefaults] synchronize];
  (void)on;                                                                     // the feature is gone: nothing is subscribed
}
- (void)subscribePresenceOf:(NSString *)d {
  if (![d length]) return;
  [self onConn:^{
    // one subscription per chat, like WhatsApp Web / Baileys' presenceSubscribe: the LID address when known, else the number
    static NSMutableDictionary *last; if (!last) last = [NSMutableDictionary dictionary];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - [[last objectForKey:d] doubleValue] < 60) return;           // re-opening the same chat within a minute: already subscribed
    [last setObject:[NSNumber numberWithDouble:now] forKey:d];
    NSString *lid = [[WASignal shared] lidAliasForUser:d];
    NSString *to = [lid length] ? [lid stringByAppendingString:@"@lid"] : [d stringByAppendingString:@"@s.whatsapp.net"];
    [self sendNode:[WABinary node:@"presence" attrs:[NSDictionary dictionaryWithObjectsAndKeys:@"subscribe", @"type", to, @"to", nil] content:nil]];
  }];
}
- (void)fetchAboutOf:(NSString *)d {
  if (![d length] || !WAOnceEvery([@"wa_t_about_" stringByAppendingString:d], 86400)) return;
  [self onConn:^{
    NSString *iid = [self newId];
    [_pending setObject:[@"about:" stringByAppendingString:d] forKey:iid];
    NSDictionary *us = [WABinary node:@"usync" attrs:[NSDictionary dictionaryWithObjectsAndKeys:[self newId], @"sid", @"query", @"mode", @"true", @"last", @"0", @"index", @"interactive", @"context", nil]
      content:[NSArray arrayWithObjects:[WABinary node:@"query" attrs:nil content:[NSArray arrayWithObject:[WABinary node:@"status" attrs:nil content:nil]]],
               [WABinary node:@"list" attrs:nil content:[NSArray arrayWithObject:[WABinary node:@"user" attrs:[NSDictionary dictionaryWithObject:[d stringByAppendingString:@"@s.whatsapp.net"] forKey:@"jid"] content:nil]]], nil]];
    [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"usync", @"xmlns", nil] content:[NSArray arrayWithObject:us]]];
  }];
}
+ (void)setLive:(WAPairing *)p { if (sLive && sLive != p) { sLive.delegate = nil; [sLive stop]; } sLive = p; }
+ (NSString *)recentLog:(int)n {
  [sLogLock lock]; NSArray *a = [sLog copy]; [sLogLock unlock];
  NSUInteger from = [a count] > (NSUInteger)n ? [a count] - n : 0;
  return [[a subarrayWithRange:NSMakeRange(from, [a count] - from)] componentsJoinedByString:@"\n"];
}
- (BOOL)isConnected { return _loggedIn; }
// "typing…" like WhatsApp Web / Baileys' sendPresenceUpdate: <chatstate from=me to=chat><composing/></chatstate>, <paused/> when it stops.
- (void)sendChatState:(BOOL)typing toChat:(WAChat *)c {
  if (!c || !_loggedIn || !sAppActive || !_jid) return;
  NSString *to = nil;
  if (c.isGroup) { to = c.groupJid; if ([to length] && [to rangeOfString:@"@"].location == NSNotFound) to = [to stringByAppendingString:@"@g.us"]; }
  else if ([c.phone length]) to = [UserOf(c.phone) stringByAppendingString:@"@s.whatsapp.net"];
  if (![to length]) return;
  NSDictionary *n = [WABinary node:@"chatstate" attrs:[NSDictionary dictionaryWithObjectsAndKeys:_jid, @"from", to, @"to", nil]
                           content:[NSArray arrayWithObject:[WABinary node:(typing ? @"composing" : @"paused") attrs:nil content:nil]]];
  [self onConn:^{ [self sendNode:n]; }];
}
// Read receipts: one <receipt type="read"> per sender (groups: per participant), the first id on the node, the rest in a list.
- (void)sendReadFor:(WAChat *)c messages:(NSArray *)msgs {
  if (!c || ![msgs count] || ![WASettings flag:@"sendReadReceipts" def:YES]) return;
  NSString *to = nil;
  if (c.isGroup) { to = c.groupJid; if ([to length] && [to rangeOfString:@"@"].location == NSNotFound) to = [to stringByAppendingString:@"@g.us"]; }
  else if ([c.phone length]) to = [UserOf(c.phone) stringByAppendingString:@"@s.whatsapp.net"];
  if (![to length]) return;
  NSMutableDictionary *bySender = [NSMutableDictionary dictionary];
  for (WAMessage *m in msgs) {
    if (m.outgoing || ![m.msgId length]) continue;
    if (m.date && [m.date timeIntervalSinceNow] < -3 * 86400) continue;      // old history: the sender does not need it, and bursts of receipts make the server drop us
    NSString *k = c.isGroup ? ([m.senderPhone length] ? [UserOf(m.senderPhone) stringByAppendingString:@"@s.whatsapp.net"] : nil) : @"";
    if (!k) continue;
    NSMutableArray *a = [bySender objectForKey:k]; if (!a) { a = [NSMutableArray array]; [bySender setObject:a forKey:k]; }
    [a addObject:m.msgId];
  }
  NSString *t = [NSString stringWithFormat:@"%.0f", [[NSDate date] timeIntervalSince1970]];
  NSUInteger slot = 0;
  for (NSString *k in bySender) {
    NSArray *ids = [bySender objectForKey:k];
    NSMutableDictionary *ra = [NSMutableDictionary dictionaryWithObjectsAndKeys:[ids objectAtIndex:0], @"id", to, @"to", @"read", @"type", t, @"t", nil];
    if ([k length]) [ra setObject:k forKey:@"participant"];
    NSMutableArray *items = [NSMutableArray array]; NSUInteger i;
    for (i = 1; i < [ids count]; i++) [items addObject:[WABinary node:@"item" attrs:[NSDictionary dictionaryWithObject:[ids objectAtIndex:i] forKey:@"id"] content:nil]];
    NSDictionary *n = [WABinary node:@"receipt" attrs:ra content:[items count] ? [NSArray arrayWithObject:[WABinary node:@"list" attrs:nil content:items]] : nil];
    if (slot == 0) [self onConn:^{ [self sendNode:n]; }];                    // one receipt node every 0.8 s, never a burst
    else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(slot * 800) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self onConn:^{ [self sendNode:n]; }]; });
    slot++;
  }
  LiveLog([NSString stringWithFormat:@"read receipts sent: %lu messages in %@", (unsigned long)[msgs count], c.isGroup ? @"a group" : @"a chat"]);
}
- (void)resyncNow {                                           // sync button: reconnect now; the server then delivers everything we missed
  _offlineDone = NO; _loginAt = nil;
  LiveLog(@"manual sync requested");
  if (_running) { if (_loggedIn) _forceReconnect = YES; else _kick = YES; }
  else if ([WAPairing hasStoredLogin]) [self start];
}
- (BOOL)resyncDone { return _loggedIn && (_offlineDone || (_loginAt && [[NSDate date] timeIntervalSinceDate:_loginAt] > 10)); }
- (void)kick { if (_running) { _kick = YES; if (_loggedIn) _probe = YES; } else if ([WAPairing hasStoredLogin]) [self start]; }

- (id)init { if ((self = [super init])) { _q = dispatch_queue_create("walegacy.pairing", DISPATCH_QUEUE_SERIAL); _fd = -1; _lock = [[NSLock alloc] init]; _refs = [NSMutableArray array]; _pending = [NSMutableDictionary dictionary]; _retried = [NSMutableSet set]; _outbox = [NSMutableArray array]; _outLock = [[NSLock alloc] init]; _jobs = [NSMutableDictionary dictionary]; _groupParts = [NSMutableDictionary dictionary]; _groupAsked = [NSMutableSet set]; _tasks = [NSMutableArray array]; _sent = [NSMutableDictionary dictionary]; _calls = [NSMutableDictionary dictionary]; _picQueue = [NSMutableArray array]; _bootTag = arc4random(); } return self; }

#pragma mark helpers (UI callbacks)

- (void)ui:(void (^)(id<WAPairingDelegate> d))blk { dispatch_async(dispatch_get_main_queue(), ^{ if (self.delegate) blk(self.delegate); }); }
- (void)say:(NSString *)s { [self ui:^(id<WAPairingDelegate> d) { [d pairing:self status:s]; }]; }
- (void)fail:(NSString *)s { [self ui:^(id<WAPairingDelegate> d) { [d pairing:self failed:s]; }]; }

#pragma mark credentials

static void RandBytes(uint8_t *p, size_t n) { SecRandomCopyBytes(kSecRandomDefault, n, p); }

- (void)generateCreds {
  RandBytes(_noisePriv, 32); wa_curve25519_base(_noisePub, _noisePriv);
  RandBytes(_idPriv, 32); wa_curve25519_base(_idPub, _idPriv);
  RandBytes(_spkPriv, 32); wa_curve25519_base(_spkPub, _spkPriv);
  uint8_t m[33]; m[0] = 5; memcpy(m + 1, _spkPub, 32);                 // signal "djb" key prefix
  uint8_t rnd[64]; RandBytes(rnd, 64);
  wa_xed_sign(_spkSig, _idPriv, m, 33, rnd);
  RandBytes(_adv, 32);
  uint8_t r[2]; RandBytes(r, 2); _regId = (((uint32_t)r[0] << 8) | r[1]) & 16383;
  _jid = nil; _lid = nil; _platform = nil;
}
- (void)saveCreds {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  [d setObject:[NSData dataWithBytes:_noisePriv length:32] forKey:@"noisePriv"];
  [d setObject:[NSData dataWithBytes:_idPriv length:32] forKey:@"idPriv"];
  [d setObject:[NSData dataWithBytes:_spkPriv length:32] forKey:@"spkPriv"];
  [d setObject:[NSData dataWithBytes:_adv length:32] forKey:@"adv"];
  [d setObject:[NSNumber numberWithUnsignedInt:_regId] forKey:@"regId"];
  if (_jid) [d setObject:_jid forKey:@"jid"];
  if (_lid) [d setObject:_lid forKey:@"lid"];
  if (_platform) [d setObject:_platform forKey:@"platform"];
  if (_accountEnc) [d setObject:_accountEnc forKey:@"account"];
  if (_accKey) [d setObject:_accKey forKey:@"accKey"];
  NSData *blob = [NSPropertyListSerialization dataFromPropertyList:d format:NSPropertyListBinaryFormat_v1_0 errorDescription:NULL];
  NSError *kerr = nil; BOOL kok = blob ? [WAKeychain setData:blob account:kKCAccount service:kKCService error:&kerr] : NO;
  LiveLog([NSString stringWithFormat:@"credentials saved: %@ (%lu bytes)%@, readable now: %@", blob ? (kok ? @"Keychain ok" : @"Keychain NO (copy in a file)") : @"serialization FAILED", (unsigned long)[blob length], kerr ? [@" - " stringByAppendingString:[kerr localizedDescription]] : @"", [WAPairing hasStoredLogin] ? @"YES" : @"NO"]);
}
- (BOOL)loadCreds {
  NSData *blob = [WAKeychain dataForAccount:kKCAccount service:kKCService error:NULL];
  if (![blob length]) return NO;
  NSDictionary *d = [NSPropertyListSerialization propertyListWithData:blob options:0 format:NULL error:NULL];
  if (![d isKindOfClass:[NSDictionary class]]) return NO;
  NSData *a = [d objectForKey:@"noisePriv"], *b = [d objectForKey:@"idPriv"], *c = [d objectForKey:@"spkPriv"], *e = [d objectForKey:@"adv"];
  if ([a length] != 32 || [b length] != 32 || [c length] != 32 || [e length] != 32) return NO;
  memcpy(_noisePriv, [a bytes], 32); wa_curve25519_base(_noisePub, _noisePriv);
  memcpy(_idPriv, [b bytes], 32); wa_curve25519_base(_idPub, _idPriv);
  memcpy(_spkPriv, [c bytes], 32); wa_curve25519_base(_spkPub, _spkPriv);
  uint8_t m[33]; m[0] = 5; memcpy(m + 1, _spkPub, 32); uint8_t rnd[64]; RandBytes(rnd, 64); wa_xed_sign(_spkSig, _idPriv, m, 33, rnd);
  memcpy(_adv, [e bytes], 32);
  _regId = [[d objectForKey:@"regId"] unsignedIntValue];
  _jid = [d objectForKey:@"jid"]; _lid = [d objectForKey:@"lid"]; _platform = [d objectForKey:@"platform"]; _accountEnc = [d objectForKey:@"account"]; _accKey = [d objectForKey:@"accKey"];
  return YES;
}

#pragma mark payloads

static PBW *UserAgent(void) {
  PBW *av = [PBW new]; [av uint:1 value:kWAVer[0]]; [av uint:2 value:kWAVer[1]]; [av uint:3 value:(uint32_t)kWAVer[2]];
  PBW *ua = [PBW new];
  [ua uint:1 value:14];                       // Platform.WEB
  [ua message:2 msg:av];
  [ua string:3 value:@"000"]; [ua string:4 value:@"000"];
  [ua string:5 value:@"0.1"]; [ua string:7 value:@"Desktop"]; [ua string:8 value:@"0.1"];
  [ua uint:10 value:0];                       // ReleaseChannel.RELEASE
  { NSString *lang = [[[NSLocale preferredLanguages] firstObject] substringToIndex:MIN((NSUInteger)2, [[[NSLocale preferredLanguages] firstObject] length])];   // the phone's real language and region
    NSString *cc = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode];
    [ua string:11 value:[lang length] == 2 ? [lang lowercaseString] : @"en"]; [ua string:12 value:[cc length] == 2 ? [cc uppercaseString] : @"US"]; }
  return ua;
}
- (NSData *)deviceProps {
  PBW *ver = [PBW new]; [ver uint:1 value:10]; [ver uint:2 value:15]; [ver uint:3 value:7];
  PBW *h = [PBW new];
  [h uint:3 value:10240]; [h bool:4 value:YES];        // exactly Baileys' historySyncConfig: storage quota only, no full-sync day/size limits [h bool:6 value:NO]; [h bool:7 value:YES]; [h bool:8 value:YES];
  [h bool:9 value:YES]; [h bool:10 value:YES]; [h bool:11 value:YES]; [h bool:12 value:YES]; [h bool:14 value:YES]; [h bool:15 value:NO];
  PBW *p = [PBW new];
  [p string:1 value:@"Mac OS"]; /* shows up in Linked devices like an ordinary desktop browser */ [p message:2 msg:ver]; [p uint:3 value:7 /* DESKTOP: phone sends the full history */]; [p bool:4 value:NO /* requireFullSync off, like Baileys syncFullHistory:false (the configuration that gets a QR) */]; [p message:5 msg:h];
  return p->d;
}
static NSData *BE(uint32_t v, int n) { uint8_t b[4]; int i; for (i = 0; i < n; i++) b[i] = (uint8_t)(v >> (8 * (n - 1 - i))); return [NSData dataWithBytes:b length:n]; }

- (NSData *)registrationPayload {
  uint8_t md[16]; NSString *vs = [NSString stringWithFormat:@"%d.%d.%d", kWAVer[0], kWAVer[1], kWAVer[2]];
  CC_MD5([vs UTF8String], (CC_LONG)[vs length], md);
  uint8_t kt = 5;
  PBW *dp = [PBW new];
  [dp bytes:1 data:BE(_regId, 4)]; [dp bytes:2 data:[NSData dataWithBytes:&kt length:1]]; [dp bytes:3 data:[NSData dataWithBytes:_idPub length:32]];
  [dp bytes:4 data:BE(1, 3)]; [dp bytes:5 data:[NSData dataWithBytes:_spkPub length:32]]; [dp bytes:6 data:[NSData dataWithBytes:_spkSig length:64]];
  [dp bytes:7 data:[NSData dataWithBytes:md length:16]]; [dp bytes:8 data:[self deviceProps]];
  PBW *web = [PBW new]; [web uint:4 value:0];   // WebSubPlatform.WEB_BROWSER: Baileys with syncFullHistory off. (DARWIN + full sync = Baileys' syncFullHistory:true, which the server has been closing before the QR since Dec 2026)
  PBW *cp = [PBW new];
  [cp bool:3 value:NO];                       // passive
  [cp message:5 msg:UserAgent()];
  [cp message:6 msg:web];
  [cp uint:12 value:1];                       // ConnectType.WIFI_UNKNOWN
  [cp uint:13 value:1];                       // ConnectReason.USER_ACTIVATED
  [cp message:19 msg:dp];
  [cp bool:33 value:NO];                      // pull
  return cp->d;
}
- (NSData *)loginPayload {
  // jid looks like  <user>:<device>@s.whatsapp.net
  NSString *u = _jid; NSRange at = [u rangeOfString:@"@"]; if (at.location != NSNotFound) u = [u substringToIndex:at.location];
  NSString *dev = @"0"; NSRange co = [u rangeOfString:@":"]; if (co.location != NSNotFound) { dev = [u substringFromIndex:co.location + 1]; u = [u substringToIndex:co.location]; }
  PBW *web = [PBW new]; [web uint:4 value:0];   // WebSubPlatform.WEB_BROWSER: Baileys with syncFullHistory off. (DARWIN + full sync = Baileys' syncFullHistory:true, which the server has been closing before the QR since Dec 2026)
  PBW *cp = [PBW new];
  [cp uint:1 value:strtoull([u UTF8String], NULL, 10)];
  [cp bool:3 value:YES];
  [cp message:5 msg:UserAgent()];
  [cp message:6 msg:web];
  [cp uint:12 value:1]; [cp uint:13 value:1];
  [cp uint:18 value:(uint32_t)[dev intValue]];
  [cp bool:33 value:YES];
  [cp bool:41 value:NO];
  return cp->d;
}

#pragma mark socket

static BOOL TLSWriteAll(SSLContextRef ctx, const uint8_t *d, size_t n) {
  size_t off = 0;
  while (off < n) { size_t w = 0; OSStatus s = SSLWrite(ctx, d + off, n - off, &w); off += w; if (s != noErr && s != errSSLWouldBlock) return NO; if (s == errSSLWouldBlock && w == 0) return NO; }
  return YES;
}
// Reads n bytes; returns 1 ok, 0 timeout with nothing read (caller may retry), -1 closed/error.
static int TLSReadExact(SSLContextRef ctx, uint8_t *d, size_t n, volatile BOOL *stop) {
  size_t off = 0; int stalls = 0;
  while (off < n) {
    if (*stop) return -1;
    size_t r = 0; OSStatus s = SSLRead(ctx, d + off, n - off, &r); off += r;
    if (r) stalls = 0;
    if (s == noErr) continue;
    if (s == errSSLWouldBlock) { if (off == 0) return 0; if (++stalls > 30) return -1; continue; }   // a frame stuck half-way for ~30 s: the connection is dead, reconnect (it used to wait forever)
    return -1;
  }
  return 1;
}
// One WebSocket message payload. Handles ping (answers pong) and fragments are not used by the server.
- (NSData *)wsRead:(int *)state {
  for (;;) {
    uint8_t h[2]; int r = TLSReadExact(_ctx, h, 2, &_stop); if (r <= 0) { *state = r; return nil; }
    int op = h[0] & 0x0f; uint64_t len = h[1] & 0x7f;
    if (len == 126) { uint8_t e[2]; if (TLSReadExact(_ctx, e, 2, &_stop) != 1) { *state = -1; return nil; } len = ((uint64_t)e[0] << 8) | e[1]; }
    else if (len == 127) { uint8_t e[8]; if (TLSReadExact(_ctx, e, 8, &_stop) != 1) { *state = -1; return nil; } len = 0; int i; for (i = 0; i < 8; i++) len = (len << 8) | e[i]; }
    if (len > (1u << 24)) { *state = -1; return nil; }
    NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)len];
    if (len && TLSReadExact(_ctx, [d mutableBytes], (size_t)len, &_stop) != 1) { *state = -1; return nil; }
    if (op == 9) { [self wsWrite:d opcode:0x0a]; continue; }
    if (op == 0x0a) continue;
    if (op == 8) { *state = -1; return nil; }
    *state = 1; return d;
  }
}
- (BOOL)wsWrite:(NSData *)p opcode:(int)op {
  size_t n = [p length]; NSMutableData *f = [NSMutableData data];
  uint8_t b0 = (uint8_t)(0x80 | op); [f appendBytes:&b0 length:1];
  if (n < 126) { uint8_t l = (uint8_t)(0x80 | n); [f appendBytes:&l length:1]; }
  else if (n < 65536) { uint8_t l[3] = {0x80 | 126, (uint8_t)(n >> 8), (uint8_t)n}; [f appendBytes:l length:3]; }
  else { uint8_t l[9]; l[0] = 0x80 | 127; int i; for (i = 0; i < 8; i++) l[1 + i] = (uint8_t)((uint64_t)n >> (56 - 8 * i)); [f appendBytes:l length:9]; }
  uint8_t mask[4]; RandBytes(mask, 4); [f appendBytes:mask length:4];
  NSMutableData *body = [NSMutableData dataWithData:p]; uint8_t *bp = [body mutableBytes]; size_t i; for (i = 0; i < n; i++) bp[i] ^= mask[i & 3];
  [f appendData:body];
  return TLSWriteAll(_ctx, [f bytes], [f length]);
}

- (void)closeSocket {
  if (_ctx) { SSLClose(_ctx); CFRelease(_ctx); _ctx = NULL; }
  if (_fd >= 0) { close(_fd); _fd = -1; }
}

// Opens TCP + TLS + WebSocket. Returns nil on success or an error text.
- (NSString *)openSocket {
  struct addrinfo hints, *res = NULL; memset(&hints, 0, sizeof hints); hints.ai_socktype = SOCK_STREAM;
  int gai = getaddrinfo([kHost UTF8String], "443", &hints, &res);
  if (gai != 0 || !res) return WAT(@"DNS non risolto: controlla la connessione.");
  struct addrinfo *a;
  for (a = res; a; a = a->ai_next) {
    int fd = socket(a->ai_family, a->ai_socktype, a->ai_protocol); if (fd < 0) continue;
    struct timeval tv = {5, 0}; setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv); setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
    int one = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one); setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
    if (connect(fd, a->ai_addr, a->ai_addrlen) == 0) { _fd = fd; break; }
    close(fd);
  }
  freeaddrinfo(res);
  if (_fd < 0) return WAT(@"Connessione TCP non riuscita (rete assente o bloccata).");
  _ctx = SSLCreateContext(NULL, kSSLClientSide, kSSLStreamType);
  if (!_ctx) return WAT(@"TLS: contesto non creato.");
  SSLSetIOFuncs(_ctx, WAReadCb, WAWriteCb); SSLSetConnection(_ctx, (SSLConnectionRef)(intptr_t)_fd);
  SSLSetPeerDomainName(_ctx, [kHost UTF8String], [kHost length]);
  SSLSetProtocolVersionMax(_ctx, kTLSProtocol12);
  OSStatus hs; int tries = 0; do { hs = SSLHandshake(_ctx); } while (hs == errSSLWouldBlock && ++tries < 3);
  if (hs != noErr) return [NSString stringWithFormat:WAT(@"TLS: handshake fallito (OSStatus %d)."), (int)hs];
  uint8_t kraw[16]; RandBytes(kraw, 16); char k64[40]; size_t kl = wa_base64_encode(kraw, 16, k64); k64[kl] = 0;
  NSString *req = [NSString stringWithFormat:@"GET %@ HTTP/1.1\r\nHost: %@\r\nOrigin: https://web.whatsapp.com\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n", kPath, kHost, k64];
  NSData *rd = [req dataUsingEncoding:NSUTF8StringEncoding];
  if (!TLSWriteAll(_ctx, [rd bytes], [rd length])) return WAT(@"WebSocket: invio richiesta fallito.");
  NSMutableData *resp = [NSMutableData data];
  while ([resp length] < 8192) {
    uint8_t ch; size_t got = 0; OSStatus s = SSLRead(_ctx, &ch, 1, &got);
    if (got) { [resp appendBytes:&ch length:1]; if ([resp length] >= 4 && memcmp((const char *)[resp bytes] + [resp length] - 4, "\r\n\r\n", 4) == 0) break; }
    else if (s != noErr) break;
  }
  NSString *head = [[NSString alloc] initWithData:resp encoding:NSISOLatin1StringEncoding];
  NSArray *lines = [head componentsSeparatedByString:@"\r\n"]; NSString *first = [lines count] ? [lines objectAtIndex:0] : nil;
  if (![first hasPrefix:@"HTTP/1.1 101"]) return [NSString stringWithFormat:WAT(@"WebSocket rifiutato: %@"), [first length] ? first : WAT(@"nessuna risposta")];
  return nil;
}

#pragma mark noise framing

- (BOOL)sendRaw:(NSData *)body {                      // 3-byte length frame (+ "WA" header the first time)
  NSMutableData *m = [NSMutableData data];
  if (!_sentHeader) { uint8_t h[4] = {'W', 'A', 6, 3}; [m appendBytes:h length:4]; _sentHeader = YES; }
  uint8_t l[3] = {(uint8_t)([body length] >> 16), (uint8_t)([body length] >> 8), (uint8_t)[body length]};
  [m appendBytes:l length:3]; [m appendData:body];
  return [self wsWrite:m opcode:2];
}
- (BOOL)sendNode:(NSDictionary *)node {
  if (TechOn()) { NSString *tg = [node objectForKey:@"tag"]; if (![tg isEqualToString:@"ack"]) LiveLog([@">> " stringByAppendingString:NodeBrief(node, 0)]); }
  NSData *plain = [WABinary encodeNode:node];
  NSMutableData *enc = [NSMutableData dataWithLength:[plain length] + 16];
  wa_noise_seal(&_wr, [plain bytes], [plain length], [enc mutableBytes]);
  return [self sendRaw:enc];
}
// Next complete 3-byte-length frame from the buffer (reading WS messages as needed). nil + *state<=0 on timeout/closed.
- (NSData *)nextFrame:(int *)state {
  for (;;) {
    if ([_inbuf length] >= 3) {
      const uint8_t *p = [_inbuf bytes]; NSUInteger l = ((NSUInteger)p[0] << 16) | ((NSUInteger)p[1] << 8) | p[2];
      if ([_inbuf length] >= 3 + l) { NSData *f = [_inbuf subdataWithRange:NSMakeRange(3, l)]; [_inbuf replaceBytesInRange:NSMakeRange(0, 3 + l) withBytes:NULL length:0]; *state = 1; return f; }
    }
    int st = 0; NSData *m = [self wsRead:&st];
    if (!m) { *state = st; return nil; }
    [_inbuf appendData:m];
  }
}

#pragma mark main run

- (void)start {
  if (_running) return;
  _running = YES; _stop = NO; sTick = CFAbsoluteTimeGetCurrent();
  WALoadRevision(); WARefreshRevision(); [self startWatchdog];
  dispatch_async(_q, ^{ [self runLoop]; self->_running = NO; });
}
- (void)stop { _stop = YES; }
// Watchdog: if the connection loop does not move for 60 s (a read or write stuck on a dead network), cut the socket so it reconnects.
- (void)startWatchdog { if (sWatchOn) return; sWatchOn = YES; [self watchTick]; }
- (void)watchTick {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    if (self->_running && self->_loggedIn && CFAbsoluteTimeGetCurrent() - sTick > 60) {
      int fd = self->_fd; LiveLog(@"watchdog: connection stuck, restarting it");
      if (fd >= 0) shutdown(fd, SHUT_RDWR);
      sTick = CFAbsoluteTimeGetCurrent();
    }
    [self watchTick];
  });
}

- (void)runLoop {
  _loginMode = NO; _authRejected = NO;
  { BOOL hs = [WAPairing hasStoredLogin]; if (hs && !([self loadCreds] && _jid)) { LiveLog(@"credentials not readable on the first try, retrying"); [NSThread sleepForTimeInterval:1.5]; hs = [WAPairing hasStoredLogin]; if (hs) [self loadCreds]; } }
  if ([WAPairing hasStoredLogin] && [self loadCreds] && _jid) _loginMode = YES; else { [self generateCreds]; [[WASignal shared] wipe]; }   // new identity: old Signal sessions would be undecryptable
  if (_loginMode) [[WASignal shared] setIdentityPriv:_idPriv pub:_idPub signedPreKeyPriv:_spkPriv pub:_spkPub registrationId:_regId];
  int backoff = 5, fails = 0;
  while (!_stop) {
    _loggedIn = NO;
    { // never more than kMaxLoginsPerHour logins in an hour, never before a hold ends
      if (!sLoginTimes) sLoginTimes = [NSMutableArray array];
      NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
      while ([sLoginTimes count] && now - [[sLoginTimes objectAtIndex:0] doubleValue] > 3600) [sLoginTimes removeObjectAtIndex:0];
      NSTimeInterval waitTo = MAX(sHoldUntil, [[NSUserDefaults standardUserDefaults] doubleForKey:@"wa_holdUntil"]);   // a 403 pause survives a relaunch
      if ((int)[sLoginTimes count] >= kMaxLoginsPerHour) waitTo = MAX(waitTo, [[sLoginTimes objectAtIndex:0] doubleValue] + 3600);
      if (waitTo > now) {
        LiveLog([NSString stringWithFormat:@"login paused for %d min (calm connection: no reconnect storms)", (int)((waitTo - now) / 60) + 1]);
        [self say:[NSString stringWithFormat:WAT(@"Pausa di sicurezza: riprovo tra %d min."), (int)((waitTo - now) / 60) + 1]];
        while (!_stop && [[NSDate date] timeIntervalSince1970] < waitTo) usleep(1000000);
        if (_stop) return;
      }
      [sLoginTimes addObject:[NSNumber numberWithDouble:[[NSDate date] timeIntervalSince1970]]];
    }
    NSDate *sessStart = [NSDate date];
    NSString *why = [self sessionOnce];
    BOOL wasIn = _loggedIn; _loggedIn = NO;
    [self closeSocket];
    if (_stop) return;
    if (why == nil) return;                           // finished normally
    if ([why isEqualToString:@"RESYNC"]) { LiveLog(@"reconnect requested by the user"); continue; }
    if ([why isEqualToString:@"RESTART"]) { _loginMode = YES; LiveLog(@"reconnecting after pairing"); [self say:@"Account collegato. Riconnessione in corso…"]; continue; }
    LiveLog([NSString stringWithFormat:@"session ended: %@", why]);
    if (!_loginMode || _authRejected) { [self fail:why]; return; }
    BOOL longSession = wasIn && -[sessStart timeIntervalSinceNow] > 120;
    if (longSession) { backoff = 5; fails = 0; } else fails++;
    if (sAuthRefusedNow) { sAuthRefusedNow = NO; backoff = MAX(backoff, 120); }        // a refused login is never retried quickly
    [self say:[NSString stringWithFormat:WAT(@"Riconnessione tra %d s…"), backoff]];
    int i; _kick = NO;
    // a kick (app opened, iOS wake-up) may shorten the wait only while things are healthy; after repeated failures we wait it out
    for (i = 0; i < backoff * 2 && !_stop && !(_kick && fails < 2 && sHoldUntil < [[NSDate date] timeIntervalSince1970]); i++) usleep(500000);
    _kick = NO;
    backoff = MIN(backoff * 2, 300);
  }
}

// Returns nil when done, @"RESTART" to reconnect with the login payload, or an error text.
- (NSString *)sessionOnce {
  _inbuf = [NSMutableData data]; _sentHeader = NO;
  [self say:_loginMode ? WAT(@"Connessione ai server…") : WAT(@"Connessione sicura ai server WhatsApp…")];
  NSString *err = [self openSocket]; if (err) return err;
  [self say:WAT(@"Handshake crittografico (Noise XX)…")];
  uint8_t pro[4] = {'W', 'A', 6, 3}, ep[32]; RandBytes(ep, 32);
  wa_xx_client_t c; wa_xx_client_start(&c, pro, ep, _noisePriv);
  PBW *ch = [PBW new]; [ch bytes:1 data:[NSData dataWithBytes:c.ePub length:32]];
  PBW *hm = [PBW new]; [hm message:2 msg:ch];
  if (![self sendRaw:hm->d]) return WAT(@"Invio ClientHello fallito.");
  int st = 0; NSData *sh = nil; int waits;
  for (waits = 0; waits < 6 && !_stop; waits++) { sh = [self nextFrame:&st]; if (sh || st < 0) break; }
  if (!sh) return WAT(@"Il server non ha risposto all'handshake (ServerHello).");
  NSData *shm = PBGetBytes(sh, 3); NSData *eph = PBGetBytes(shm, 1), *sst = PBGetBytes(shm, 2), *pay = PBGetBytes(shm, 3);
  if ([eph length] != 32 || [sst length] != 48 || ![pay length]) return WAT(@"ServerHello non valido.");
  uint8_t *cert = malloc([pay length] + 1); size_t certLen = 0; uint8_t srvStatic[32];
  int r = wa_xx_client_server_hello(&c, [eph bytes], [sst bytes], [pay bytes], [pay length], cert, &certLen, srvStatic);
  free(cert);
  if (r != 0) return WAT(@"Handshake Noise fallito (verifica AES-GCM).");
  NSData *payload = _loginMode ? [self loginPayload] : [self registrationPayload];
  uint8_t sEnc[48]; NSMutableData *pEnc = [NSMutableData dataWithLength:[payload length] + 16]; uint8_t wk[32], rk[32];
  wa_xx_client_finish(&c, [payload bytes], [payload length], sEnc, [pEnc mutableBytes], wk, rk);
  PBW *cf = [PBW new]; [cf bytes:1 data:[NSData dataWithBytes:sEnc length:48]]; [cf bytes:2 data:pEnc];
  PBW *fin = [PBW new]; [fin message:4 msg:cf];
  if (![self sendRaw:fin->d]) return WAT(@"Invio ClientFinish fallito.");
  wa_noise_cipher_init(&_wr, wk); wa_noise_cipher_init(&_rd, rk);
  { struct timeval tv1 = {1, 0}; setsockopt(_fd, SOL_SOCKET, SO_RCVTIMEO, &tv1, sizeof tv1); }   // 1 s ticks: outgoing messages go out quickly
  [self say:_loginMode ? WAT(@"Accesso in corso…") : WAT(@"In attesa del codice QR dal server…")];

  BOOL gotFirstQR = NO; int idle = 0, probeAt = 0;
  while (!_stop) {
    sTick = CFAbsoluteTimeGetCurrent();
    if (_forceReconnect) { _forceReconnect = NO; return @"RESYNC"; }
    NSData *f = [self nextFrame:&st];
    if (!f) {
      if (st < 0) return gotFirstQR || _loginMode ? WAT(@"Connessione chiusa dal server.") : WAT(@"Connessione chiusa dal server prima del QR.");
      ++idle;
      if (_loggedIn) {
        if (_probe) { _probe = NO; probeAt = idle + 7; [self sendPing]; LiveLog(@"checking the connection on return to the foreground"); }
        if (probeAt && idle >= probeAt) { LiveLog(@"the connection does not answer: reconnecting"); return WAT(@"Connessione non pi\u00f9 attiva."); }
        if (idle >= 45) return WAT(@"Connessione persa (nessuna risposta al ping).");
        if (idle % 20 == 0) [self sendPing];
      } else if (idle > 2000) return WAT(@"Timeout.");
      if (_loggedIn) [self pumpOutbox];
      continue;
    }
    idle = 0; probeAt = 0;
    if (_loggedIn) [self pumpOutbox];
    if ([f length] < 17) continue;
    NSMutableData *plain = [NSMutableData dataWithLength:[f length] - 16];
    if (wa_noise_open(&_rd, [f bytes], [f length], [plain mutableBytes]) != 0) return WAT(@"Errore di decifratura del canale.");
    NSDictionary *node = [WABinary decodeFrame:plain];
    if (!node) {
      const uint8_t *pb = [plain bytes]; NSMutableString *hx = [NSMutableString string]; NSUInteger hi;
      for (hi = 0; hi < [plain length] && hi < 20; hi++) [hx appendFormat:@"%02x", pb[hi]];
      LiveLog([NSString stringWithFormat:@"packet NOT decodable (%lu bytes): %@", (unsigned long)[plain length], hx]);
      continue;
    }
    NSString *tag = [node objectForKey:@"tag"]; NSDictionary *attrs = [node objectForKey:@"attrs"];
    if (TechOn()) LiveLog([@"<< " stringByAppendingString:NodeBrief(node, 0)]);
    if ([tag isEqualToString:@"success"]) {
      [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"wa_authstrike"];
      _loggedIn = YES; _loginAttrs = attrs; _loginAt = [NSDate date]; _forceReconnect = NO;
      LiveLog([NSString stringWithFormat:@"login accepted (%@)", [attrs objectForKey:@"lid"] ? @"lid" : @"ok"]);
      NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:(_jid ? _jid : @""), @"jid", nil];
      [self ui:^(id<WAPairingDelegate> d) { [d pairing:self loggedIn:info]; }];
      [self afterLogin];
      continue;
    }
    if ([tag isEqualToString:@"failure"]) {
      NSString *reason = [attrs objectForKey:@"reason"] ? [attrs objectForKey:@"reason"] : @"?";
      LiveLog([NSString stringWithFormat:@"failure %@", reason]);
      if ([reason isEqualToString:@"405"]) { WANextRevision(); WACheckForUpdate(YES); return WAT(@"Il server ha rifiutato l'accesso (codice 405): WhatsApp ha cambiato la versione richiesta. Controllo se esiste un aggiornamento di WALegacy; intanto tocca il riquadro per riprovare."); }
      if (_loginMode && [reason isEqualToString:@"403"]) {
        sHoldUntil = [[NSDate date] timeIntervalSince1970] + 3600; [[NSUserDefaults standardUserDefaults] setDouble:sHoldUntil forKey:@"wa_holdUntil"];
        LiveLog(@"login refused with 403 (account restricted?): no new attempt for 60 minutes");
        return WAT(@"WhatsApp ha rifiutato l'accesso (403). Per non peggiorare la situazione, WALegacy aspetta 60 minuti prima di riprovare."); }
      if (_loginMode && ([reason isEqualToString:@"401"] || [reason isEqualToString:@"419"])) {
        if ([self authStrikeConfirmed:reason]) { [self loggedOutByServer]; return WAT(@"Il telefono ha scollegato questo dispositivo. Rifai il collegamento."); }
        return WAT(@"Il server ha rifiutato l'accesso: riprovo tra poco."); }
      _authRejected = !_loginMode;
      return [NSString stringWithFormat:WAT(@"Il server ha rifiutato l'accesso (codice %@)."), reason];
    }
    if ([tag isEqualToString:@"stream:error"]) {
      NSString *code = [attrs objectForKey:@"code"];
      if ([code isEqualToString:@"515"] && _jid) return @"RESTART";
      if ([WABinary child:node tag:@"conflict"] || [code isEqualToString:@"401"]) {
        NSDictionary *cf = [WABinary child:node tag:@"conflict"];
        if ([[[cf objectForKey:@"attrs"] objectForKey:@"type"] isEqualToString:@"device_removed"] || [code isEqualToString:@"401"]) {
          if ([self authStrikeConfirmed:@"stream:error"]) { [self loggedOutByServer]; return WAT(@"Dispositivo scollegato dal telefono. Rifai il collegamento."); }
          return WAT(@"Il server ha rifiutato l'accesso: riprovo tra poco."); }
        return WAT(@"Sessione sostituita da un altro dispositivo (conflict).");
      }
      NSMutableArray *tags = [NSMutableArray array];
      for (NSDictionary *ch in [WABinary children:node tag:nil]) [tags addObject:[ch objectForKey:@"tag"]];
      NSString *extra = [tags count] ? [NSString stringWithFormat:@" [%@]", [tags componentsJoinedByString:@","]] : @"";
      return [NSString stringWithFormat:WAT(@"Errore dal server (stream:error %@%@). Tocca il riquadro per riprovare."), code ? code : @"?", extra];
    }
    if ([tag isEqualToString:@"iq"]) {
      NSString *iid = [attrs objectForKey:@"id"]; NSString *type = [attrs objectForKey:@"type"];
      NSDictionary *pd = [WABinary child:node tag:@"pair-device"];
      NSDictionary *ps = [WABinary child:node tag:@"pair-success"];
      if (pd) {
        [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:@"s.whatsapp.net", @"to", @"result", @"type", (iid ? iid : @""), @"id", nil] content:nil]];
        [_lock lock]; [_refs removeAllObjects]; _shown = 0;
        for (NSDictionary *rn in [WABinary children:pd tag:@"ref"]) {
          id cnt = [rn objectForKey:@"content"]; NSString *s = nil;
          if ([cnt isKindOfClass:[NSData class]]) s = [[NSString alloc] initWithData:cnt encoding:NSUTF8StringEncoding]; else if ([cnt isKindOfClass:[NSString class]]) s = cnt;
          if ([s length]) [_refs addObject:s];
        }
        [_lock unlock];
        [self advanceQR]; gotFirstQR = YES;
        continue;
      }
      if (ps) { NSString *e = [self handlePairSuccess:node pairSuccess:ps iqId:iid]; if (e) return e; continue; }
      if ([type isEqualToString:@"get"] || [type isEqualToString:@"set"]) {      // ping / server request: empty result
        if (iid) [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:@"s.whatsapp.net", @"to", @"result", @"type", iid, @"id", nil] content:nil]];
      } else if ([type isEqualToString:@"result"] || [type isEqualToString:@"error"]) {
        [self handleIqReply:node];
      }
      continue;
    }
    if (_loggedIn) [self handleStanza:node];
  }
  return nil;
}

#pragma mark live connection

static NSString *Attr(NSDictionary *n, NSString *k) { return [[n objectForKey:@"attrs"] objectForKey:k]; }
static NSString *UserOf(NSString *jid) {
  if (!jid) return nil;
  NSRange at = [jid rangeOfString:@"@"]; NSString *u = at.location == NSNotFound ? jid : [jid substringToIndex:at.location];
  NSRange co = [u rangeOfString:@":"]; if (co.location != NSNotFound) u = [u substringToIndex:co.location];
  NSRange us = [u rangeOfString:@"_"]; if (us.location != NSNotFound) u = [u substringToIndex:us.location];
  return u;
}
static NSString *Str(NSData *d) { return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil; }
// The sender's phone already made the link preview (title, text, small picture): take it, no need to fetch the page.
static void SeedPreview(NSData *pt) {
  NSData *body = UnwrapMsg(pt); if (!body) body = pt;
  NSData *ext = PBGetBytes(body, 6); if (!ext) return;
  NSString *url = Str(PBGetBytes(ext, 2)); if (![url length]) url = Str(PBGetBytes(ext, 4));
  NSString *title = Str(PBGetBytes(ext, 6)), *desc = Str(PBGetBytes(ext, 5)); NSData *th = PBGetBytes(ext, 16);
  if (![url length] || (![title length] && ![th length])) return;
  NSString *t = title, *d = desc, *u = url; NSData *j = th;
  dispatch_async(dispatch_get_main_queue(), ^{ WASeedLinkPreview(u, t, d, j); });
}

// Request ids like Baileys / whatsmeow: "<16-bit number>.<16-bit number>-<counter>", e.g. "40712.5213-7".
- (NSString *)newId { return [NSString stringWithFormat:@"%u.%u-%u", (unsigned)((_bootTag >> 16) & 0xffff), (unsigned)(_bootTag & 0xffff), ++_iqCounter]; }

- (void)sendPing {
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:[self newId], @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"w:p", @"xmlns", nil]
                       content:[NSArray arrayWithObject:[WABinary node:@"ping" attrs:nil content:nil]]]];
}

// A rejection is only believed when it is repeated: one odd answer from the server (or a clock/network glitch) must never wipe the login.
- (BOOL)authStrikeConfirmed:(NSString *)why {
  sAuthRefusedNow = YES;
  NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
  NSTimeInterval now = [[NSDate date] timeIntervalSince1970], prev = [u doubleForKey:@"wa_authstrike"];
  LiveLog([NSString stringWithFormat:@"login refused (%@), %@", why, (prev > 0 && now - prev < 900) ? @"second time: unlinking" : @"first time: retrying before unlinking"]);
  if (prev > 0 && now - prev < 900) { [u removeObjectForKey:@"wa_authstrike"]; [u synchronize]; return YES; }
  [u setDouble:now forKey:@"wa_authstrike"]; [u synchronize];
  return NO;
}
+ (void)logLoginState {
  NSError *e = nil; NSData *d = [WAKeychain dataForAccount:kKCAccount service:kKCService error:&e];
  LiveLog([NSString stringWithFormat:@"start: saved login %@ (%lu bytes)%@ - iOS %@", [d length] ? @"YES" : @"NO", (unsigned long)[d length], e ? [@" error " stringByAppendingString:[e localizedDescription]] : @"", [[UIDevice currentDevice] systemVersion]]);
}
- (void)loggedOutByServer {
  LiveLog(@"session ended by the phone");
  _authRejected = YES;
  [WAPairing clearStoredLogin];
  [[WASignal shared] wipe];
  dispatch_async(dispatch_get_main_queue(), ^{ [WASession clear]; });
}

// Runs right after <success>: passive iq, pre-key count check.
- (void)afterLogin {
  _syncStart = [NSDate date]; _lastHist = nil;
  dispatch_async(dispatch_get_main_queue(), ^{ WAStore *st = [WAStore shared]; [st reloadSavedIfEmpty]; st.hideWhileSync = ([st.chats count] == 0); st.syncing = YES; st.syncText = WAT(@"Mi collego a WhatsApp\u2026"); [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil]; });
  sMyUserForNumbers = UserOf(_jid);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self resumePendingMedia]; });
  { NSString *mp = UserOf(_jid), *oldMe = [[NSUserDefaults standardUserDefaults] stringForKey:@"wa_myphone"];
    BOOL switched = [oldMe length] && [mp length] && ![oldMe isEqualToString:mp];       // a different WhatsApp number was paired on this device
    if (switched) { LiveLog([NSString stringWithFormat:@"account changed (%@ -> %@): resetting sessions and local chats", oldMe, mp]); [[WASignal shared] wipe]; }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (switched) { [[WAStore shared] resetForLogout]; [WASettings setString:[@"+" stringByAppendingString:mp] key:@"profilePhone"]; }
      [WASettings setString:mp key:@"wa_myphone"];
      if (![[WASettings string:@"profilePhone" def:@""] length]) [WASettings setString:[@"+" stringByAppendingString:mp] key:@"profilePhone"];
    }); }
  { NSString *ol = [_loginAttrs objectForKey:@"lid"]; if ([ol length]) [[WASignal shared] setLidAlias:UserOf(ol) forUser:UserOf(_jid)]; }
  [[WASignal shared] setIdentityPriv:_idPriv pub:_idPub signedPreKeyPriv:_spkPriv pub:_spkPub registrationId:_regId];
  NSString *aid = [self newId];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:aid, @"id", @"s.whatsapp.net", @"to", @"set", @"type", @"passive", @"xmlns", nil]
                       content:[NSArray arrayWithObject:[WABinary node:@"active" attrs:nil content:nil]]]];
  [_pending setObject:@"active" forKey:aid];
  NSString *cid = [self newId];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:cid, @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"encrypt", @"xmlns", nil]
                       content:[NSArray arrayWithObject:[WABinary node:@"count" attrs:nil content:nil]]]];
  [_pending setObject:@"count" forKey:cid];
  [self sendPresenceForState];                      // "available" only with the app on screen; in the background "unavailable"
  // (no automatic presence subscriptions to a list of contacts at every login: that is what "last seen" trackers do)
  LiveLog(@"build #106");
  LiveLog(@"sent: active + prekey count request");
  if (WAOnceEvery(@"wa_t_groups", 6 * 3600) || ![[WAStore shared].chats count]) [self fetchAllGroups];   // the group list changes through notifications anyway
  if (WAOnceEvery(@"wa_t_pics", 12 * 3600)) [self queueMissingPictures];
  // Baileys' executeInitQueries, on every connect: server properties, block list, privacy settings
  { NSString *pid = [self newId]; [_pending setObject:@"props" forKey:pid];
    NSString *ph = [[NSUserDefaults standardUserDefaults] stringForKey:@"wa_propHash"];
    [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:pid, @"id", @"s.whatsapp.net", @"to", @"w", @"xmlns", @"get", @"type", nil]
                         content:[NSArray arrayWithObject:[WABinary node:@"props" attrs:[NSDictionary dictionaryWithObjectsAndKeys:@"2", @"protocol", (ph ? ph : @""), @"hash", nil] content:nil]]]]; }
  [self fetchBlocklist];
  { NSString *vid = [self newId]; [_pending setObject:@"privacy" forKey:vid];
    [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:vid, @"id", @"s.whatsapp.net", @"to", @"privacy", @"xmlns", @"get", @"type", nil]
                         content:[NSArray arrayWithObject:[WABinary node:@"privacy" attrs:nil content:nil]]]]; }
}
// Presence like WhatsApp Web: online while the app is in front, unavailable as soon as it is not.
- (void)sendPresenceForState {
  if (!_loggedIn) return;
  NSString *pn = [WAContacts pushNameForPhone:UserOf(_jid)];
  NSMutableDictionary *pa = [NSMutableDictionary dictionaryWithObject:(sAppActive ? @"available" : @"unavailable") forKey:@"type"];
  if ([pn length]) [pa setObject:pn forKey:@"name"];
  [self sendNode:[WABinary node:@"presence" attrs:pa content:nil]];
}
+ (void)appBecameActive:(BOOL)active {
  if (sAppActive == active) return;
  sAppActive = active;
  WAPairing *lp = [WAPairing live];
  if (lp) [lp onConn:^{ [lp sendPresenceForState]; }];
}

- (void)uploadPreKeys:(int)n {
  NSArray *keys = [[WASignal shared] generatePreKeys:n];
  NSMutableArray *list = [NSMutableArray array];
  for (NSDictionary *k in keys) {
    [list addObject:[WABinary node:@"key" attrs:nil content:[NSArray arrayWithObjects:
      [WABinary node:@"id" attrs:nil content:BE([[k objectForKey:@"id"] unsignedIntValue], 3)],
      [WABinary node:@"value" attrs:nil content:[k objectForKey:@"pub"]], nil]]];
  }
  uint8_t kt = 5;
  NSDictionary *skey = [WABinary node:@"skey" attrs:nil content:[NSArray arrayWithObjects:
    [WABinary node:@"id" attrs:nil content:BE(1, 3)],
    [WABinary node:@"value" attrs:nil content:[NSData dataWithBytes:_spkPub length:32]],
    [WABinary node:@"signature" attrs:nil content:[NSData dataWithBytes:_spkSig length:64]], nil]];
  NSString *uid = [self newId];
  NSDictionary *iq = [WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:uid, @"id", @"s.whatsapp.net", @"to", @"set", @"type", @"encrypt", @"xmlns", nil]
    content:[NSArray arrayWithObjects:
      [WABinary node:@"registration" attrs:nil content:BE(_regId, 4)],
      [WABinary node:@"type" attrs:nil content:[NSData dataWithBytes:&kt length:1]],
      [WABinary node:@"identity" attrs:nil content:[NSData dataWithBytes:_idPub length:32]],
      [WABinary node:@"list" attrs:nil content:list], skey, nil]];
  [_pending setObject:@"upload" forKey:uid];
  [self sendNode:iq];
  LiveLog([NSString stringWithFormat:@"uploaded %d prekeys", n]);
}

- (void)handleIqReply:(NSDictionary *)node {
  NSString *iid = Attr(node, @"id"); NSString *kind = iid ? [_pending objectForKey:iid] : nil;
  if (!kind) return;
  [_pending removeObjectForKey:iid];
  if ([kind hasPrefix:@"set:"]) {
    if ([Attr(node, @"type") isEqualToString:@"error"]) LiveLog([NSString stringWithFormat:@"%@: server ERROR %@", [kind substringFromIndex:4], Attr([WABinary child:node tag:@"error"], @"code")]);
    else LiveLog([NSString stringWithFormat:@"%@: accepted by the server", [kind substringFromIndex:4]]);
    return;
  }
  if ([kind isEqualToString:@"ldev"] || [kind isEqualToString:@"ldrm"]) { [self handleLinkedReply:node kind:kind]; return; }
  if ([kind isEqualToString:@"props"]) {                                // remember the props hash, so the next login asks "only what changed" like Baileys
    NSString *h = Attr([WABinary child:node tag:@"props"], @"hash"); if ([h length]) [[NSUserDefaults standardUserDefaults] setObject:h forKey:@"wa_propHash"];
    return;
  }
  if ([kind isEqualToString:@"privacy"]) return;
  if ([kind hasPrefix:@"usync:"] || [kind hasPrefix:@"keys:"] || [kind hasPrefix:@"gjob:"] || [kind hasPrefix:@"mc:"]) { [self jobReply:node kind:kind]; return; }
  if ([kind isEqualToString:@"gmeta"] || [kind isEqualToString:@"gall"]) { [self handleGroupInfo:node]; return; }
  if ([kind hasPrefix:@"gcreate:"]) { [self handleGroupCreated:node chatId:[kind substringFromIndex:8]]; return; }
  if ([kind hasPrefix:@"gop:"]) { LiveLog([NSString stringWithFormat:@"group %@: operation %@", [kind substringFromIndex:4], [Attr(node, @"type") isEqualToString:@"error"] ? @"REFUSED by the server" : @"ok"]); [self fetchGroupInfo:[kind substringFromIndex:4] for:nil]; return; }
  if ([kind hasPrefix:@"gleave:"]) { [self handleGroupLeft:node group:[kind substringFromIndex:7]]; return; }
  if ([kind hasPrefix:@"about:"]) {
    NSString *ph = [kind substringFromIndex:6];
    NSDictionary *us = [WABinary child:node tag:@"usync"], *list = [WABinary child:us tag:@"list"];
    for (NSDictionary *u in [WABinary children:list tag:@"user"]) {
      NSDictionary *st = [WABinary child:u tag:@"status"]; id c = [st objectForKey:@"content"];
      NSString *txt = [c isKindOfClass:[NSData class]] ? [[NSString alloc] initWithData:c encoding:NSUTF8StringEncoding] : ([c isKindOfClass:[NSString class]] ? c : nil);
      if (st && !txt) txt = @"";
      if (txt) { LiveLog([NSString stringWithFormat:@"about of %@: %lu characters", ph, (unsigned long)[txt length]]); dispatch_async(dispatch_get_main_queue(), ^{ [[NSUserDefaults standardUserDefaults] setObject:txt forKey:[@"wa_about_" stringByAppendingString:ph]]; [[NSNotificationCenter defaultCenter] postNotificationName:WAPresenceChanged object:ph]; }); }
    }
    return;
  }
  if ([kind hasPrefix:@"pic:"]) { [self handlePicReply:node jid:[kind substringFromIndex:4]]; return; }
  if ([kind isEqualToString:@"blist"]) { [self handleBlocklist:node]; return; }
  if ([Attr(node, @"type") isEqualToString:@"error"]) {
    NSDictionary *er = [WABinary child:node tag:@"error"];
    LiveLog([NSString stringWithFormat:@"iq %@ error %@ %@", kind, Attr(er, @"code") ? Attr(er, @"code") : @"?", Attr(er, @"text") ? Attr(er, @"text") : @""]);
    return;
  }
  if ([kind isEqualToString:@"count"]) {
    int server = [Attr([WABinary child:node tag:@"count"], @"value") intValue], local = [[WASignal shared] preKeyCount];
    LiveLog([NSString stringWithFormat:@"prekeys: server %d, local %d", server, local]);
    if (server < 5 || local == 0) [self uploadPreKeys:50];          // whatsmeow: MinPreKeyCount 5, WantedPreKeyCount 50
  } else if ([kind isEqualToString:@"upload"]) LiveLog(@"prekeys accepted by the server");
  else if ([kind isEqualToString:@"active"]) LiveLog(@"active mode confirmed");
  else if ([kind isEqualToString:@"block"]) LiveLog(@"block: confirmed by the server");
}

- (void)sendOfflineBatch {
  LiveLog(@"requesting a batch of queued messages (offline_batch 100)");
  [self sendNode:[WABinary node:@"ib" attrs:nil content:[NSArray arrayWithObject:[WABinary node:@"offline_batch" attrs:[NSDictionary dictionaryWithObject:@"100" forKey:@"count"] content:nil]]]];
}

- (void)sendAckFor:(NSDictionary *)node {
  NSString *tag = [node objectForKey:@"tag"], *iid = Attr(node, @"id"), *from = Attr(node, @"from");
  if (!iid || !from) return;
  NSMutableDictionary *at = [NSMutableDictionary dictionaryWithObjectsAndKeys:iid, @"id", from, @"to", tag, @"class", nil];
  if (Attr(node, @"participant")) [at setObject:Attr(node, @"participant") forKey:@"participant"];
  if (Attr(node, @"recipient")) [at setObject:Attr(node, @"recipient") forKey:@"recipient"];
  // Like Baileys and whatsmeow: a message ack carries no "type" and no "from" (only for an <unavailable> placeholder);
  // receipts / notifications / calls keep their type.
  BOOL isMsg = [tag isEqualToString:@"message"], unavail = isMsg && [WABinary child:node tag:@"unavailable"] != nil;
  if (Attr(node, @"type") && (!isMsg || unavail)) [at setObject:Attr(node, @"type") forKey:@"type"];
  if (unavail && _jid) [at setObject:_jid forKey:@"from"];
  [self sendNode:[WABinary node:@"ack" attrs:at content:nil]];
}

- (void)handlePresence:(NSDictionary *)node {
  NSString *from = Attr(node, @"from"); if (![from length] || [from rangeOfString:@"@g.us"].location != NSNotFound) return;
  NSString *ph = ResolvePhone(from, Attr(node, @"from_pn")); if (![ph length]) return;
  BOOL on = ![Attr(node, @"type") isEqualToString:@"unavailable"];
  NSString *last = Attr(node, @"last"); NSDate *ld = ([last doubleValue] > 1000000000) ? [NSDate dateWithTimeIntervalSince1970:[last doubleValue]] : nil;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!sPresence) sPresence = [NSMutableDictionary dictionary];
    NSDictionary *old = [sPresence objectForKey:ph]; BOOL wasOn = [[old objectForKey:@"online"] boolValue];
    NSMutableDictionary *n = [NSMutableDictionary dictionaryWithObject:[NSNumber numberWithBool:on] forKey:@"online"];
    NSDate *keep = ld ? ld : [old objectForKey:@"last"]; if (!on && !keep) keep = [NSDate date]; if (keep) [n setObject:keep forKey:@"last"];
    [sPresence setObject:n forKey:ph];
    [[NSNotificationCenter defaultCenter] postNotificationName:WAPresenceChanged object:ph];
    if (on && !wasOn && [WAPairing notifyOnlineForPhone:ph]) {
      WAChat *c = [[WAStore shared] chatForPhone:ph create:NO]; NSString *nm = c.name ? c.name : [@"+" stringByAppendingString:ph];
      NSString *msg = [NSString stringWithFormat:WAT(@"%@ è online"), nm];
      UIApplication *app = [UIApplication sharedApplication];
      if (app.applicationState == UIApplicationStateActive) { UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"WALegacy" message:msg delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil]; [av show]; }
      else { UILocalNotification *ln = [[UILocalNotification alloc] init]; ln.alertBody = msg; ln.soundName = UILocalNotificationDefaultSoundName; [app presentLocalNotificationNow:ln]; }
    }
  });
}

// Every stanza that names a LID together with the matching phone number teaches us the pair (calls, receipts, messages carry them),
// so chats opened from a LID show the contact name / number instead of a long strange number.
static void LearnLidFromNode(NSDictionary *n, int depth) {
  NSDictionary *at = [n objectForKey:@"attrs"]; if (![at isKindOfClass:[NSDictionary class]]) return;
  static NSString *const pairs[][2] = {{@"from", @"sender_pn"}, {@"from", @"caller_pn"}, {@"call-creator", @"caller_pn"}, {@"participant", @"participant_pn"}, {@"from", @"participant_pn"}, {@"from", @"peer_recipient_pn"}, {@"recipient", @"peer_recipient_pn"}};
  int i; for (i = 0; i < 7; i++) {
    id l = [at objectForKey:pairs[i][0]], p = [at objectForKey:pairs[i][1]];
    if ([l isKindOfClass:[NSString class]] && [p isKindOfClass:[NSString class]] && [l rangeOfString:@"@lid"].location != NSNotFound && [p rangeOfString:@"@s.whatsapp.net"].location != NSNotFound)
      [[WASignal shared] setLidAlias:UserOf(l) forUser:UserOf(p)];
  }
  id c = [n objectForKey:@"content"];
  if (depth < 1 && [c isKindOfClass:[NSArray class]]) for (id ch in c) if ([ch isKindOfClass:[NSDictionary class]]) LearnLidFromNode(ch, depth + 1);
}

// Call step 2/3 (diagnostic): talk to each relay of an offer with plain STUN, then with STUN carrying the offer's tokens in a few guessed attribute
// layouts, and log every reply so the real format can be worked out from the log.
static NSData *StunPacket(uint16_t aType, NSData *aVal) {
  NSUInteger pad = aVal ? ((4 - ([aVal length] & 3)) & 3) : 0, alen = aVal ? 4 + [aVal length] + pad : 0;
  NSMutableData *p = [NSMutableData dataWithLength:20]; uint8_t *h = [p mutableBytes];
  h[1] = 1; h[2] = (alen >> 8) & 255; h[3] = alen & 255; h[4] = 0x21; h[5] = 0x12; h[6] = 0xA4; h[7] = 0x42;
  int k; for (k = 8; k < 20; k++) h[k] = (uint8_t)(arc4random() & 255);
  if (aVal) { uint8_t ah[4] = {(uint8_t)(aType >> 8), (uint8_t)(aType & 255), (uint8_t)(([aVal length] >> 8) & 255), (uint8_t)([aVal length] & 255)}; [p appendBytes:ah length:4]; [p appendData:aVal]; if (pad) { uint8_t z[3] = {0, 0, 0}; [p appendBytes:z length:pad]; } }
  return p;
}
static void ProbeOne(struct sockaddr_in sa, NSString *label, NSData *pkt) {
  int fd = socket(AF_INET, SOCK_DGRAM, 0); if (fd < 0) return;
  sendto(fd, [pkt bytes], [pkt length], 0, (struct sockaddr *)&sa, sizeof sa);
  fd_set rs; FD_ZERO(&rs); FD_SET(fd, &rs); struct timeval tv; tv.tv_sec = 1; tv.tv_usec = 200000;
  if (select(fd + 1, &rs, NULL, NULL, &tv) > 0) {
    uint8_t buf[512]; ssize_t n = recv(fd, buf, sizeof buf, 0); NSMutableString *hx = [NSMutableString string]; ssize_t i; for (i = 0; i < n && i < 72; i++) [hx appendFormat:@"%02x", buf[i]];
    LiveLog([NSString stringWithFormat:@"relay %@: answer %ld bytes: %@", label, (long)n, hx]);
  } else LiveLog([NSString stringWithFormat:@"relay %@: no answer", label]);
  close(fd);
}
static void ProbeRelays(NSArray *eps) {
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    int done = 0;
    for (NSDictionary *e in eps) {
      if (done++ >= 3) break;
      NSData *d = [e objectForKey:@"d"]; if ([d length] != 6) continue;
      const uint8_t *q = [d bytes]; struct sockaddr_in sa; memset(&sa, 0, sizeof sa); sa.sin_len = sizeof sa; sa.sin_family = AF_INET;
      memcpy(&sa.sin_addr, q, 4); sa.sin_port = htons((uint16_t)((q[4] << 8) | q[5]));
      NSString *ep = [NSString stringWithFormat:@"%@ %d.%d.%d.%d:%d", [e objectForKey:@"n"], q[0], q[1], q[2], q[3], (q[4] << 8) | q[5]];
      NSData *tok = [e objectForKey:@"t"], *au = [e objectForKey:@"a"];
      ProbeOne(sa, [ep stringByAppendingString:@" [base]"], StunPacket(0, nil));
      if ([tok length]) { ProbeOne(sa, [ep stringByAppendingFormat:@" [0x4000=token %lu]", (unsigned long)[tok length]], StunPacket(0x4000, tok));
                          ProbeOne(sa, [ep stringByAppendingString:@" [0x0006=token]"], StunPacket(0x0006, tok)); }
      if ([au length]) ProbeOne(sa, [ep stringByAppendingFormat:@" [0x4000=auth %lu]", (unsigned long)[au length]], StunPacket(0x4000, au));
    }
  });
}

- (void)handleStanza:(NSDictionary *)node {
  NSString *tag = [node objectForKey:@"tag"];
  LearnLidFromNode(node, 0);
  if (Attr(node, @"offline")) { _offlineSeen++; if (_offlineSeen % 100 == 0) [self sendOfflineBatch]; }    // the server delivers the stored stanzas in batches: ask for the next one
  if ([tag isEqualToString:@"message"] || [tag isEqualToString:@"status"]) { [self handleMessage:node]; return; }    // new servers send statuses as <status> stanzas
  if ([tag isEqualToString:@"ack"]) { [self handleServerAck:node]; return; }
  if ([tag isEqualToString:@"presence"]) { [self handlePresence:node]; return; }
  if ([tag isEqualToString:@"receipt"]) [self handleReceipt:node];
  if ([tag isEqualToString:@"call"]) [self handleCall:node];
  if ([tag isEqualToString:@"notification"] && [Attr(node, @"type") isEqualToString:@"w:gp2"] && [Attr(node, @"from") rangeOfString:@"@g.us"].location != NSNotFound) { [sDevCache removeObjectForKey:[@"g:" stringByAppendingString:Attr(node, @"from")]]; [_groupParts removeObjectForKey:Attr(node, @"from")];   // the next message asks for the members again
    if (WAOnceEvery([@"wa_t_g_" stringByAppendingString:Attr(node, @"from")], 120)) [self fetchGroupInfo:Attr(node, @"from") for:nil];   // a burst of group changes: one refresh
    [self groupNotice:node]; }
  if ([tag isEqualToString:@"notification"] && [Attr(node, @"type") isEqualToString:@"devices"]) { [sDevCache removeObjectForKey:[@"u:" stringByAppendingString:UserOf(Attr(node, @"from"))]]; [sDevCache removeObjectForKey:[@"u:" stringByAppendingString:UserOf(Attr(node, @"from") ? Attr(node, @"from") : @"")]]; }   // someone linked / removed a device
  if ([tag isEqualToString:@"receipt"] || [tag isEqualToString:@"notification"] || [tag isEqualToString:@"call"]) {
    LiveLog([NSString stringWithFormat:@"%@ %@", tag, Attr(node, @"type") ? Attr(node, @"type") : @""]);
    if ([tag isEqualToString:@"notification"] && [Attr(node, @"type") isEqualToString:@"encrypt"]) {   // like whatsmeow: top up only when the server says it is running low
      NSDictionary *cn = [WABinary child:node tag:@"count"];
      if (cn && [Attr(cn, @"value") intValue] < 5) [self uploadPreKeys:50];
    }
    if ([tag isEqualToString:@"notification"] && [Attr(node, @"type") isEqualToString:@"blocklist"]) [self fetchBlocklist];   // blocked / unblocked on the main phone
    [self sendAckFor:node];
    return;
  }
  if ([tag isEqualToString:@"ib"]) { NSArray *cs = [WABinary children:node tag:nil]; NSDictionary *c = [cs count] ? [cs objectAtIndex:0] : nil; if (c) { LiveLog([NSString stringWithFormat:@"ib/%@", [c objectForKey:@"tag"]]); if ([[c objectForKey:@"tag"] isEqualToString:@"offline"]) _offlineDone = YES; if ([[c objectForKey:@"tag"] isEqualToString:@"offline_preview"]) { _offlineSeen = 0; [self sendOfflineBatch]; } } }
}

// Group changes as grey notes in the chat, like WhatsApp: "Max joined", "Anna added Max", "Max left", "Anna removed Max",
// "Anna changed the group name to …" (the children of a w:gp2 notification, as whatsmeow / Baileys read them).
- (void)groupNotice:(NSDictionary *)node {
  NSString *gid = Attr(node, @"from"), *nid = Attr(node, @"id"), *me = UserOf(_jid);
  NSString *auth = Attr(node, @"participant"), *authPn = Attr(node, @"participant_pn");
  BOOL authMe = [auth length] && ([UserOf(auth) isEqualToString:me] || [UserOf(authPn) isEqualToString:me]);
  NSString *authName = [auth length] ? (authMe ? WAT(@"You") : PartName(auth, authPn)) : nil;
  double ts = [Attr(node, @"t") doubleValue];
  NSDate *when = ts > 1000000000 ? [NSDate dateWithTimeIntervalSince1970:ts] : [NSDate date];
  NSMutableArray *lines = [NSMutableArray array];
  for (NSDictionary *ch in [WABinary children:node tag:nil]) {
    NSString *t = [ch objectForKey:@"tag"];
    if ([t isEqualToString:@"subject"]) {
      NSString *sj = Attr(ch, @"subject"); if (![sj length]) continue;
      [lines addObject:authMe ? [NSString stringWithFormat:WAT(@"You changed the group name to \u201C%@\u201D"), sj]
                              : [NSString stringWithFormat:WAT(@"%@ changed the group name to \u201C%@\u201D"), authName ? authName : WAT(@"Someone"), sj]];
      continue;
    }
    if (![t isEqualToString:@"add"] && ![t isEqualToString:@"remove"] && ![t isEqualToString:@"leave"]) continue;
    for (NSDictionary *p in [WABinary children:ch tag:@"participant"]) {
      NSString *pj = Attr(p, @"jid"), *ppn = Attr(p, @"phone_number"); if (![pj length]) continue;
      BOOL pMe = [UserOf(pj) isEqualToString:me] || [UserOf(ppn) isEqualToString:me];
      NSString *pn = pMe ? WAT(@"You") : PartName(pj, ppn);
      BOOL self_ = !auth || [UserOf(auth) isEqualToString:UserOf(pj)] || ([authPn length] && [UserOf(authPn) isEqualToString:UserOf(ppn)]);
      NSString *line;
      if ([t isEqualToString:@"add"]) line = self_ ? (pMe ? WAT(@"You joined") : [NSString stringWithFormat:WAT(@"%@ joined"), pn])
                                                  : (authMe ? [NSString stringWithFormat:WAT(@"You added %@"), pn] : [NSString stringWithFormat:WAT(@"%@ added %@"), authName, pn]);
      else if ([t isEqualToString:@"leave"] || self_) line = pMe ? WAT(@"You left") : [NSString stringWithFormat:WAT(@"%@ left"), pn];
      else line = authMe ? [NSString stringWithFormat:WAT(@"You removed %@"), pn] : (pMe ? [NSString stringWithFormat:WAT(@"%@ removed you"), authName] : [NSString stringWithFormat:WAT(@"%@ removed %@"), authName, pn]);
      [lines addObject:line];
    }
  }
  if (![lines count]) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    WAChat *c = [[WAStore shared] chatForGroupJid:gid create:NO]; if (!c) return;
    NSUInteger k = 0;
    for (NSString *ln in lines) {
      NSString *sid = [nid length] ? [NSString stringWithFormat:@"gp2-%@-%lu", nid, (unsigned long)k++] : nil;
      BOOL had = NO; if (sid) for (WAMessage *o in c.messages) if ([o.msgId isEqualToString:sid]) { had = YES; break; }   // the same notice again (offline replay)
      if (had) continue;
      WAMessage *sm = [WAMessage system:ln]; sm.date = when; if (sid) sm.msgId = sid;
      [[WAStore shared] addMessage:sm toChat:c];
    }
  });
}

// Text of a decoded WAProto Message (nil = nothing to show: protocol / reaction / key distribution).
static NSString *MsgText(NSData *m, NSString **dest, int *tag, int depth) {
  if (!m || depth > 4) return nil;
  NSData *d;
  if ((d = PBGetBytes(m, 1))) return Str(d);
  if ((d = PBGetBytes(m, 6))) { NSString *s = Str(PBGetBytes(d, 1)); return s ? s : WAT(@"[Messaggio]"); }
  if ((d = PBGetBytes(m, 31))) { NSData *dj = PBGetBytes(d, 1); if (dj && dest) *dest = Str(dj); return MsgText(PBGetBytes(d, 2), dest, tag, depth + 1); }
  if ((d = PBGetBytes(m, 91))) return MsgText(PBGetBytes(d, 1), dest, tag, depth + 1);   // album child
  { uint32_t pf[3] = {49, 60, 64}; int pi; for (pi = 0; pi < 3; pi++) if ((d = PBGetBytes(m, pf[pi]))) {       // poll
      NSMutableString *ps = [NSMutableString stringWithFormat:@"[Sondaggio] %@", Str(PBGetBytes(d, 2)) ? Str(PBGetBytes(d, 2)) : @""];
      for (NSData *o in PBAll(d, 3)) { NSString *on = Str(PBGetBytes(o, 1)); if ([on length]) [ps appendFormat:@"\n\u2022 %@", on]; }
      return ps; } }
  if (PBGetBytes(m, 85)) return WAT(@"[Sticker animato]");
  if (PBGetBytes(m, 87) || PBGetBytes(m, 92)) return WAT(@"\U0001F4E3 Ti ha menzionato in uno stato");     // statusMentionMessage / groupStatusMentionMessage
  uint32_t wrap[6] = {40, 37, 55, 53, 58, 59};     // 59 = view-once V2 extension (voice notes and photos "view once")
  int i; for (i = 0; i < 6; i++) if ((d = PBGetBytes(m, wrap[i]))) return MsgText(PBGetBytes(d, 1), dest, tag, depth + 1);
  // Media we cannot download yet: a text bubble with a classic icon (tag 1 photo, 2 video, 3 voice, 4 place).
  if ((d = PBGetBytes(m, 3))) { NSString *c = Str(PBGetBytes(d, 3)); if (tag) *tag = 1; return [c length] ? c : WAT(@"Foto"); }
  if ((d = PBGetBytes(m, 9))) { NSString *c = Str(PBGetBytes(d, 7)); if (tag) *tag = 2; return [c length] ? c : WAT(@"Video"); }
  if (PBGetBytes(m, 8)) { if (tag) *tag = 3; return WAT(@"Messaggio vocale"); }
  if ((d = PBGetBytes(m, 7))) { NSString *fnm = Str(PBGetBytes(d, 8)); if (![fnm length]) fnm = Str(PBGetBytes(d, 3)); return [fnm length] ? [WAT(@"[Documento] ") stringByAppendingString:fnm] : WAT(@"[Documento]"); }
  if (PBGetBytes(m, 26)) return WAT(@"[Sticker]");
  if (PBGetBytes(m, 5)) { if (tag) *tag = 4; return WAT(@"Posizione"); }
  if (PBGetBytes(m, 4)) return WAT(@"[Contatto]");
  return nil;
}

static NSString *ErrHint(NSString *e) {
  if ([e rangeOfString:@"MAC"].location != NSNotFound) return @"E-MAC: chiavi di sessione non coincidono (sessione vecchia o corrotta)";
  if ([e rangeOfString:@"prekey"].location != NSNotFound) return @"E-PREKEY: la prekey usata dal mittente non è sul telefono (non caricata o già consumata)";
  if ([e rangeOfString:@"signed prekey"].location != NSNotFound) return @"E-SPK: signed prekey sconosciuta";
  if ([e rangeOfString:@"nessuna sessione"].location != NSNotFound) return @"E-NOSESSION: arrivato un 'msg' senza sessione precedente";
  if ([e rangeOfString:@"X3DH"].location != NSNotFound) return @"E-X3DH: calcolo chiavi iniziale fallito";
  if ([e rangeOfString:@"AES"].location != NSNotFound) return @"E-AES: decifratura del blocco fallita";
  if ([e rangeOfString:@"già usata"].location != NSNotFound) return @"E-DUP: messaggio già decifrato o fuori ordine";
  if ([e rangeOfString:@"avanti"].location != NSNotFound) return @"E-GAP: troppi messaggi saltati";
  return [@"E-OTHER: " stringByAppendingString:e ? e : @"?"];
}

- (BOOL)sendRetryFor:(NSDictionary *)node {
  NSString *iid = Attr(node, @"id"), *from = Attr(node, @"from");
  if (!iid || !from) return NO;
  static NSMutableDictionary *rcnt = nil; if (!rcnt) rcnt = [NSMutableDictionary dictionary];
  int cnt = [[rcnt objectForKey:iid] intValue] + 1; if (cnt > 3) return YES;          // the sender re-sends; if that fails too we ask again (up to 3 times)
  [rcnt setObject:[NSNumber numberWithInt:cnt] forKey:iid]; if ([rcnt count] > 200) { [rcnt removeAllObjects]; [rcnt setObject:[NSNumber numberWithInt:cnt] forKey:iid]; }
  NSMutableDictionary *ra = [NSMutableDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"retry", @"type", from, @"to", nil];
  if (Attr(node, @"recipient")) [ra setObject:Attr(node, @"recipient") forKey:@"recipient"];
  if (Attr(node, @"participant")) [ra setObject:Attr(node, @"participant") forKey:@"participant"];
  NSDictionary *ret = [WABinary node:@"retry" attrs:[NSDictionary dictionaryWithObjectsAndKeys:[NSString stringWithFormat:@"%d", cnt], @"count", iid, @"id", (Attr(node, @"t") ? Attr(node, @"t") : @"0"), @"t", @"1", @"v", @"0", @"error", nil] content:nil];
  NSMutableArray *rc = [NSMutableArray arrayWithObjects:ret, [WABinary node:@"registration" attrs:nil content:BE(_regId, 4)], nil];
  if (cnt >= 2) {                                                                  // from the second request on, the sender needs fresh keys to rebuild the session
    NSArray *pk = [[WASignal shared] generatePreKeys:1];
    if ([pk count]) {
      NSDictionary *k = [pk objectAtIndex:0]; uint8_t kt = 5;
      [rc addObject:[WABinary node:@"keys" attrs:nil content:[NSArray arrayWithObjects:
        [WABinary node:@"type" attrs:nil content:[NSData dataWithBytes:&kt length:1]],
        [WABinary node:@"identity" attrs:nil content:[NSData dataWithBytes:_idPub length:32]],
        [WABinary node:@"key" attrs:nil content:[NSArray arrayWithObjects:[WABinary node:@"id" attrs:nil content:BE([[k objectForKey:@"id"] unsignedIntValue], 3)], [WABinary node:@"value" attrs:nil content:[k objectForKey:@"pub"]], nil]],
        [WABinary node:@"skey" attrs:nil content:[NSArray arrayWithObjects:[WABinary node:@"id" attrs:nil content:BE(1, 3)], [WABinary node:@"value" attrs:nil content:[NSData dataWithBytes:_spkPub length:32]], [WABinary node:@"signature" attrs:nil content:[NSData dataWithBytes:_spkSig length:64]], nil]], nil]]];
    }
  }
  [self sendNode:[WABinary node:@"receipt" attrs:ra content:rc]];
  LiveLog([NSString stringWithFormat:@"requested a resend of message %@ (retry %d)", iid, cnt]);
  return NO;
}

- (void)handleMessage:(NSDictionary *)node {
  NSString *from = Attr(node, @"from"), *part = Attr(node, @"participant"), *iid = Attr(node, @"id");
  sCurIid = iid;
  NSString *addr = [part length] ? part : from;
  NSString *me = UserOf(_jid), *fromUser = UserOf(addr);
  NSString *myLid = [[WASignal shared] lidAliasForUser:me];
  NSString *pn = Attr(node, @"sender_pn"); if (!pn) pn = Attr(node, @"participant_pn");
  BOOL mine = me && ([fromUser isEqualToString:me] || (myLid && [fromUser isEqualToString:myLid]) || ([pn length] && [UserOf(pn) isEqualToString:me]));
  NSString *rcpPn = Attr(node, @"recipient_pn"); if (![rcpPn length]) rcpPn = Attr(node, @"peer_recipient_pn");
  NSString *peer = mine ? ResolvePhone(Attr(node, @"recipient"), rcpPn) : ResolvePhone(from, pn);
  if (mine && ![peer length]) peer = ResolvePhone(from, nil);
  double ts = [Attr(node, @"t") doubleValue];
  BOOL isGroup = [from rangeOfString:@"@g.us"].location != NSNotFound;
  BOOL isStatus = [from isEqualToString:@"status@broadcast"];
  int got = 0, failed = 0;
  NSArray *encs = [WABinary children:node tag:@"enc"];
  if ([encs count] > 1) {                                                          // the personal message that carries the group key must be read before the group message itself
    NSMutableArray *ord = [NSMutableArray array], *late = [NSMutableArray array];
    for (NSDictionary *e0 in encs) { if ([Attr(e0, @"type") isEqualToString:@"skmsg"]) [late addObject:e0]; else [ord addObject:e0]; }
    [ord addObjectsFromArray:late]; encs = ord;
  }
  if (![encs count]) LiveLog([NSString stringWithFormat:@"message %@ without <enc> (type=%@ from=%@)", iid ? iid : @"?", Attr(node, @"type") ? Attr(node, @"type") : @"-", from ? from : @"?"]);
  for (NSDictionary *enc in encs) {
    NSString *type = Attr(enc, @"type"); id cnt = [enc objectForKey:@"content"];
    if (![cnt isKindOfClass:[NSData class]]) { LiveLog(@"enc without binary content"); failed++; continue; }
    NSString *err = nil;
    if ([type isEqualToString:@"skmsg"]) {
      NSData *gpt = [[WASignal shared] groupDecrypt:cnt group:from sender:addr error:&err];
      if (!gpt) { failed++; _statFail++; LiveLog([NSString stringWithFormat:@"ERROR group %@ from %@: %@", from, addr, err ? err : @"?"]); continue; }
      if ([self handleReaction:gpt sender:addr mine:mine]) { got++; _statOK++; continue; }
      if ([self handlePollUpdate:gpt sender:addr mine:mine]) { got++; _statOK++; continue; }
      if ([self handleProtocolMessage:gpt node:node]) { got++; _statOK++; continue; }
      if (isStatus) [self deliverStatusPlain:gpt node:node sender:addr]; else [self deliverGroupPlain:gpt node:node group:from sender:addr mine:mine];
      got++; _statOK++;
      continue;
    }
    if ([from rangeOfString:@"@lid"].location != NSNotFound && [pn length]) [[WASignal shared] setLidAlias:UserOf(from) forUser:UserOf(pn)];
    NSData *pt = [[WASignal shared] decrypt:cnt type:type from:addr error:&err];
    if (!pt && [pn length] && [addr rangeOfString:@"@lid"].location != NSNotFound) {          // session may have been opened under the phone-number address
      NSRange co = [addr rangeOfString:@":"], at = [addr rangeOfString:@"@"];
      NSString *dev = (co.location != NSNotFound && co.location < at.location) ? [addr substringWithRange:NSMakeRange(co.location, at.location - co.location)] : @"";
      NSString *alt = [NSString stringWithFormat:@"%@%@@s.whatsapp.net", UserOf(pn), dev]; NSString *err2 = nil;
      pt = [[WASignal shared] decrypt:cnt type:type from:alt error:&err2];
      if (pt) { LiveLog(@"decrypted with the phone-number address session"); err = nil; }
    }
    if (!pt) {
      failed++; _statFail++;
      LiveLog([NSString stringWithFormat:@"ERROR decrypting %@ from %@ [%lu bytes, v=%@]: %@", type, addr, (unsigned long)[cnt length], Attr(enc, @"v") ? Attr(enc, @"v") : @"?", ErrHint(err)]);
      continue;
    }
    { NSData *sk = PBGetBytes(pt, 2);                  // SenderKeyDistributionMessage: the sender hands us the key of a group
      if (sk) {
        NSString *gid = Str(PBGetBytes(sk, 1)); NSData *dist = PBGetBytes(sk, 2);
        if ([gid length] && dist && [[WASignal shared] processSenderKeyDistribution:dist group:gid sender:addr]) LiveLog([NSString stringWithFormat:@"received group key %@ from %@", gid, addr]);
      } }
    if ([self handleReaction:pt sender:addr mine:mine]) { got++; _statOK++; continue; }
    if ([self handlePollUpdate:pt sender:addr mine:mine]) { got++; _statOK++; continue; }
    if ([self handleProtocolMessage:pt node:node]) { got++; _statOK++; continue; }
    if (isStatus) { [self deliverStatusPlain:pt node:node sender:addr]; got++; _statOK++; continue; }
    if (isGroup) { [self deliverGroupPlain:pt node:node group:from sender:addr mine:mine]; got++; _statOK++; continue; }
    NSString *dest = nil; int mtag = 0; NSString *text = MsgText(pt, &dest, &mtag, 0); SeedPreview(pt);
    got++; _statOK++;
    LiveLog([NSString stringWithFormat:@"OK %@ from %@ (%lu bytes) — total ok %d / errors %d", type, fromUser, (unsigned long)[pt length], _statOK, _statFail]);
    BOOL unsup = NO;
    if (!text) {
      if (!mine && HasUnknownContent(pt)) { LiveLog([@"unrecognised message, fields: " stringByAppendingString:TopFields(pt)]); text = HasViewOnceWrapper(pt, 0) ? WAT(@"Hai ricevuto un messaggio da visualizzare una volta. Per maggiore privacy, puoi aprirlo solo sul telefono.") : WAT(@"This message is not compatible with this WhatsApp version."); unsup = YES; LiveLog(@"unsupported message type"); }
      else { LiveLog(@"non-text content (protocol/reaction): ignored"); continue; }
    }
    NSString *chatUser = peer;
    if (mine && dest) {                                                              // sent by me from another device (phone, WhatsApp Web): into that chat
      BOOL destLid = [dest rangeOfString:@"@lid"].location != NSNotFound;
      NSString *dl = destLid ? [[WASignal shared] userForLid:UserOf(dest)] : nil;
      if (destLid && !dl && [rcpPn length]) { dl = UserOf(rcpPn); [[WASignal shared] setLidAlias:UserOf(dest) forUser:dl]; }   // learn the pair
      if (destLid && !dl && [peer length] && ![peer isEqualToString:me] && [Attr(node, @"recipient") rangeOfString:@"@lid"].location == NSNotFound) dl = peer;
      chatUser = destLid ? (dl ? dl : UserOf(dest)) : ResolvePhone(dest, nil);
      if (destLid && !dl) LiveLog([NSString stringWithFormat:@"own message to %@: number not known yet", dest]);
    }
    if (![chatUser length]) { LiveLog(@"sender without a number: message dropped"); continue; }
    NSString *name = [@"+" stringByAppendingString:chatUser];
    NSString *push = Attr(node, @"notify");
    if ([push length] && mine) { NSString *mp = me; dispatch_async(dispatch_get_main_queue(), ^{ [WAContacts setPushName:push forPhone:mp]; }); }
    if ([push length] && !mine) { NSString *pc = chatUser; dispatch_async(dispatch_get_main_queue(), ^{ [WAContacts setPushName:push forPhone:pc]; [NSObject cancelPreviousPerformRequestsWithTarget:[WAStore shared] selector:@selector(refreshNames) object:nil]; [[WAStore shared] performSelector:@selector(refreshNames) withObject:nil afterDelay:1.5]; }); }
    NSDate *when = ts > 1000000000 ? [NSDate dateWithTimeIntervalSince1970:ts] : [NSDate date];
    sCurQuote = ParseQuote(pt); sCurAddr = mine ? nil : BareJid(addr); sCurUnsupported = unsup;
    [self postText:text mtag:mtag media:(unsup ? nil : ParseMedia(pt, 0)) mine:mine date:when sender:([push length] ? push : nil) chat:^WAChat *{ return [[WAStore shared] chatForPhone:chatUser create:YES]; }];
    sCurQuote = nil; sCurUnsupported = NO;
  }
  if (got && iid && from) {
    // Delivery receipts exactly like Baileys (messages-recv sendReceipt):
    //  · from one of my own devices, category "peer" (keys, app state): type "peer_msg"
    //  · my own message sent from the phone: type "sender" (1:1: to = the sending device, recipient = the chat)
    //  · anyone else: plain delivery while the app is in front, "inactive" while it is not (like an unfocused WhatsApp Web tab)
    NSMutableDictionary *ra = [NSMutableDictionary dictionaryWithObject:iid forKey:@"id"];
    NSString *rcp = Attr(node, @"recipient");
    if ([Attr(node, @"category") isEqualToString:@"peer"]) { [ra setObject:from forKey:@"to"]; [ra setObject:@"peer_msg" forKey:@"type"]; }
    else if (mine) {
      if (!isGroup && !isStatus && [rcp length]) { [ra setObject:addr forKey:@"to"]; [ra setObject:rcp forKey:@"recipient"]; }
      else { [ra setObject:from forKey:@"to"]; if (part) [ra setObject:part forKey:@"participant"]; }
      [ra setObject:@"sender" forKey:@"type"];
    } else {
      [ra setObject:from forKey:@"to"]; if (part) [ra setObject:part forKey:@"participant"];
      if (!sAppActive) [ra setObject:@"inactive" forKey:@"type"];
    }
    if ([ra objectForKey:@"to"]) [self sendNode:[WABinary node:@"receipt" attrs:ra content:nil]];
  } else if (failed && !got) {
    if ([self sendRetryFor:node] && !mine && !isStatus && !isGroup && [peer length]) {          // gave up: at least show that something arrived
      NSString *pc = peer; NSString *push2 = Attr(node, @"notify");
      NSDate *w2 = ts > 1000000000 ? [NSDate dateWithTimeIntervalSince1970:ts] : [NSDate date];
      [self postText:WAT(@"\u26a0 Messaggio non decifrato: chiedi di rinviarlo.") mtag:0 media:nil mine:NO date:w2 sender:([push2 length] ? push2 : nil) chat:^WAChat *{ return [[WAStore shared] chatForPhone:pc create:YES]; }];
    }
  }
  [self sendAckFor:node];
}

#pragma mark incoming media

static NSArray *PBAll(NSData *msg, uint32_t want) {
  NSMutableArray *out = [NSMutableArray array];
  const uint8_t *p = [msg bytes]; size_t n = [msg length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) break;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) break; }
    else if (wt == 2) { uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) break; if (f == want) [out addObject:[NSData dataWithBytes:p + pos length:(NSUInteger)l]]; pos += (size_t)l; }
    else if (wt == 1) { if (n - pos < 8) break; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) break; pos += 4; }
    else break;
  }
  return out;
}
// Zero-copy protobuf walking (history sync is tens of MB: copying every sub-message exhausted the RAM of old devices).
static void PBEach(NSData *msg, uint32_t want, BOOL (^blk)(const uint8_t *q, size_t l)) {
  const uint8_t *p = [msg bytes]; size_t n = [msg length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) break;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) break; }
    else if (wt == 2) { uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) break; if (f == want && !blk(p + pos, (size_t)l)) return; pos += (size_t)l; }
    else if (wt == 1) { if (n - pos < 8) break; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) break; pos += 4; }
    else break;
  }
}
static NSData *PBView(const uint8_t *q, size_t l) { return [NSData dataWithBytesNoCopy:(void *)q length:(NSUInteger)l freeWhenDone:NO]; }
static NSData *PBGetView(NSData *msg, uint32_t want) { __block NSData *r = nil; PBEach(msg, want, ^BOOL(const uint8_t *q, size_t l) { r = PBView(q, l); return NO; }); return r; }
typedef struct { const uint8_t *p; size_t l; uint64_t ts; } WAHistRef;
static int WAHistRefCmp(const void *x, const void *y) { uint64_t a = ((const WAHistRef *)x)->ts, b = ((const WAHistRef *)y)->ts; return a < b ? -1 : (a > b ? 1 : 0); }
static BOOL PBGetDouble(NSData *msg, uint32_t want, double *out) {
  const uint8_t *p = [msg bytes]; size_t n = [msg length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) return NO;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) return NO; }
    else if (wt == 2) { uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) return NO; pos += (size_t)l; }
    else if (wt == 1) { if (n - pos < 8) return NO; if (f == want) { memcpy(out, p + pos, 8); return YES; } pos += 8; }
    else if (wt == 5) { if (n - pos < 4) return NO; pos += 4; }
    else return NO;
  }
  return NO;
}

static NSString *VCardPhone(NSString *vc) {
  if (![vc length]) return nil;
  NSRange w = [vc rangeOfString:@"waid="];
  NSString *src = vc; NSUInteger start = 0;
  if (w.location != NSNotFound) start = w.location + 5;
  else { NSRange t = [vc rangeOfString:@"TEL"]; if (t.location == NSNotFound) return nil; NSRange c = [vc rangeOfString:@":" options:0 range:NSMakeRange(t.location, [vc length] - t.location)]; if (c.location == NSNotFound) return nil; start = c.location + 1; }
  NSMutableString *dg = [NSMutableString string]; NSUInteger i;
  for (i = start; i < [src length]; i++) { unichar ch = [src characterAtIndex:i]; if (ch >= '0' && ch <= '9') [dg appendFormat:@"%C", ch]; else if (ch == '\n' || ch == '\r' || ch == ':' || (ch == ';' && [dg length])) break; }
  return [dg length] >= 6 ? dg : nil;
}

// The grey stand-in has the photo's own shape (width/height from the message), so nothing moves when the picture arrives.
static CGSize PlaceholderSize(NSDictionary *media) {
  double pw = [[media objectForKey:@"pw"] doubleValue], ph = [[media objectForKey:@"ph"] doubleValue];
  if (pw < 1 || ph < 1) return CGSizeMake(200, 150);
  return CGSizeMake(200, MAX(40, MIN(600, floor(200 * ph / pw))));
}
static NSDictionary *ParseMedia(NSData *m, int depth) {
  if (!m || depth > 4) return nil;
  NSData *d;
  if ((d = PBGetBytes(m, 31))) return ParseMedia(PBGetBytes(d, 2), depth + 1);
  if ((d = PBGetBytes(m, 91))) return ParseMedia(PBGetBytes(d, 1), depth + 1);
  uint32_t wrap[7] = {40, 37, 55, 53, 58, 59, 85}; int i;      // 85 = lottie sticker wrapper
  for (i = 0; i < 7; i++) if ((d = PBGetBytes(m, wrap[i]))) {
    if (i == 6) return nil;                                       // animated Lottie sticker: nothing we can draw, shown as a text bubble
    NSDictionary *r = ParseMedia(PBGetBytes(d, 1), depth + 1);
    if (r && (i == 1 || i == 2 || i == 4 || i == 5)) { NSMutableDictionary *mr = [NSMutableDictionary dictionaryWithDictionary:r]; [mr setObject:[NSNumber numberWithBool:YES] forKey:@"viewOnce"]; return mr; }
    return r;
  }
  NSMutableDictionary *o = [NSMutableDictionary dictionary];
  NSString *u = nil, *mi = nil, *cap = nil, *dp = nil; NSData *mk = nil, *es = nil, *th = nil; uint64_t secs = 0;
  if ((d = PBGetBytes(m, 3))) {
    [o setObject:@"image" forKey:@"kind"];
    u = Str(PBGetBytes(d, 1)); mi = Str(PBGetBytes(d, 2)); cap = Str(PBGetBytes(d, 3)); dp = Str(PBGetBytes(d, 11));
    mk = PBGetBytes(d, 8); es = PBGetBytes(d, 9); th = PBGetBytes(d, 16);
    { uint64_t ph = 0, pw = 0; if (PBGetUInt(d, 6, &ph) && PBGetUInt(d, 7, &pw) && ph && pw) { [o setObject:[NSNumber numberWithUnsignedLongLong:pw] forKey:@"pw"]; [o setObject:[NSNumber numberWithUnsignedLongLong:ph] forKey:@"ph"]; } }
  } else if ((d = PBGetBytes(m, 9))) {
    [o setObject:@"video" forKey:@"kind"];
    u = Str(PBGetBytes(d, 1)); mi = Str(PBGetBytes(d, 2)); cap = Str(PBGetBytes(d, 7)); dp = Str(PBGetBytes(d, 13));
    mk = PBGetBytes(d, 6); es = PBGetBytes(d, 11); th = PBGetBytes(d, 16); PBGetUInt(d, 5, &secs);
    { uint64_t ph = 0, pw = 0; if (PBGetUInt(d, 9, &ph) && PBGetUInt(d, 10, &pw) && ph && pw) { [o setObject:[NSNumber numberWithUnsignedLongLong:pw] forKey:@"pw"]; [o setObject:[NSNumber numberWithUnsignedLongLong:ph] forKey:@"ph"]; } }
  } else if ((d = PBGetBytes(m, 8))) {
    [o setObject:@"audio" forKey:@"kind"];
    u = Str(PBGetBytes(d, 1)); mi = Str(PBGetBytes(d, 2)); dp = Str(PBGetBytes(d, 9));
    mk = PBGetBytes(d, 7); es = PBGetBytes(d, 8); PBGetUInt(d, 5, &secs);
  } else if ((d = PBGetBytes(m, 7))) {                               // document (PDF, zip, rar, office...): downloaded on demand
    [o setObject:@"document" forKey:@"kind"];
    u = Str(PBGetBytes(d, 1)); mi = Str(PBGetBytes(d, 2)); dp = Str(PBGetBytes(d, 10)); cap = Str(PBGetBytes(d, 20));
    mk = PBGetBytes(d, 7); es = PBGetBytes(d, 9); th = PBGetBytes(d, 16);
    NSString *fnm = Str(PBGetBytes(d, 8)); if (![fnm length]) fnm = Str(PBGetBytes(d, 3)); if ([fnm length]) [o setObject:fnm forKey:@"name"];
    uint64_t fl = 0; if (PBGetUInt(d, 5, &fl)) [o setObject:[NSNumber numberWithUnsignedLongLong:fl] forKey:@"size"];
  } else if ((d = PBGetBytes(m, 26))) {                              // sticker: an (encrypted) WebP, downloaded like a photo
    [o setObject:@"image" forKey:@"kind"]; [o setObject:[NSNumber numberWithBool:YES] forKey:@"sticker"];
    u = Str(PBGetBytes(d, 1)); mi = Str(PBGetBytes(d, 5)); dp = Str(PBGetBytes(d, 8));
    mk = PBGetBytes(d, 4); es = PBGetBytes(d, 3);
  } else if ((d = PBGetBytes(m, 5))) {
    double la = 0, lo = 0; if (!PBGetDouble(d, 1, &la) || !PBGetDouble(d, 2, &lo)) return nil;
    return [NSDictionary dictionaryWithObjectsAndKeys:@"location", @"kind", [NSNumber numberWithDouble:la], @"lat", [NSNumber numberWithDouble:lo], @"lon", nil];
  } else if ((d = PBGetBytes(m, 49)) || (d = PBGetBytes(m, 60)) || (d = PBGetBytes(m, 64))) {
    NSMutableArray *on = [NSMutableArray array];
    for (NSData *od in PBAll(d, 3)) { NSString *nm = Str(PBGetBytes(od, 1)); if ([nm length]) [on addObject:nm]; }
    if ([on count] < 2) return nil;
    NSMutableDictionary *pr = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"poll", @"kind", (Str(PBGetBytes(d, 2)) ? Str(PBGetBytes(d, 2)) : @""), @"name", on, @"options", nil];
    NSData *sc = PBGetBytes(PBGetBytes(m, 35), 3); if ([sc length] == 32) [pr setObject:sc forKey:@"secret"];
    return pr;
  } else if ((d = PBGetBytes(m, 4))) {
    NSString *nm = Str(PBGetBytes(d, 1)), *ph = VCardPhone(Str(PBGetBytes(d, 16)));
    return [NSDictionary dictionaryWithObjectsAndKeys:@"contact", @"kind", (nm ? nm : WAT(@"Contatto")), @"name", (ph ? ph : @""), @"phone", nil];
  } else return nil;
  { uint64_t vof = 0; NSString *kk = [o objectForKey:@"kind"];                                    // the media message itself can carry the view-once flag
    if (([kk isEqualToString:@"image"] && PBGetUInt(d, 25, &vof) && vof) || ([kk isEqualToString:@"video"] && PBGetUInt(d, 20, &vof) && vof) || ([kk isEqualToString:@"audio"] && PBGetUInt(d, 21, &vof) && vof)) [o setObject:[NSNumber numberWithBool:YES] forKey:@"viewOnce"]; }
  if (u) [o setObject:u forKey:@"url"]; if (mi) [o setObject:mi forKey:@"mime"]; if (cap) [o setObject:cap forKey:@"caption"]; if (dp) [o setObject:dp forKey:@"directPath"];
  if (mk) [o setObject:mk forKey:@"mediaKey"]; if (es) [o setObject:es forKey:@"encSha"]; if (th) [o setObject:th forKey:@"thumb"];
  [o setObject:[NSNumber numberWithUnsignedLongLong:secs] forKey:@"seconds"];
  if (![[o objectForKey:@"mediaKey"] length] || (![[o objectForKey:@"url"] length] && ![[o objectForKey:@"directPath"] length])) return nil;
  return o;
}

// Creates the incoming/own message on the main thread; photos, videos and voice notes start their download right away.
- (void)postText:(NSString *)text mtag:(int)mtag media:(NSDictionary *)media mine:(BOOL)mine date:(NSDate *)when sender:(NSString *)sender chat:(WAChat *(^)(void))chatBlk {
  NSString *stampId = sCurIid; NSString *curSender = sCurSender; NSDictionary *curQuote = sCurQuote; NSString *curAddr = sCurAddr; BOOL unsupMsg = sCurUnsupported;
  dispatch_async(dispatch_get_main_queue(), ^{
    WAChat *c = chatBlk();
    NSString *k = [media objectForKey:@"kind"];
    BOOL isImg = [k isEqualToString:@"image"], isVid = [k isEqualToString:@"video"], isAud = [k isEqualToString:@"audio"];
    if (c && [stampId length] && ![text hasPrefix:@"\u26a0"]) {     // delivered again (offline replay, reconnect, a second address): nothing new, no notification
      NSUInteger n = [c.messages count], i, stop = n > 600 ? n - 600 : 0; BOOL dupe = NO;
      for (i = n; i > stop && !dupe; i--) { WAMessage *o = [c.messages objectAtIndex:i - 1]; if (![o.msgId isEqualToString:stampId]) continue;
        if (!unsupMsg && ((o.kind == WAKindText && [o.text hasPrefix:@"\u26a0"]) || o.kind == WAKindUnsupported)) { [c.messages removeObjectAtIndex:i - 1]; break; }   // the real message (resent by the phone) replaces the "could not decrypt" / "not compatible" stand-in
        dupe = YES; }
      NSData *mk = [media objectForKey:@"mediaKey"];                                // the same photo under another id (seen with some resends): within 2 min, not stickers
      if (!dupe && [mk length] && ![[media objectForKey:@"sticker"] boolValue] && when) for (i = n; i > stop && !dupe; i--) {
        WAMessage *o = [c.messages objectAtIndex:i - 1]; if (o.sticker || !o.date || fabs([o.date timeIntervalSinceDate:when]) > 120) continue;
        NSDictionary *od = o.pendingDl ? o.pendingDl : o.dlKeep; if ([[od objectForKey:@"mediaKey"] isEqual:mk]) dupe = YES; }
      if (dupe) { LiveLog([NSString stringWithFormat:@"message %@ arrived again: ignored", stampId]); return; }
    }
    WAMessage *m;
    if ([k isEqualToString:@"location"]) m = [WAMessage location:[[media objectForKey:@"lat"] doubleValue] lon:[[media objectForKey:@"lon"] doubleValue] outgoing:mine];
    else if ([k isEqualToString:@"poll"]) { m = [WAMessage pollQuestion:[media objectForKey:@"name"] options:[media objectForKey:@"options"] secret:[media objectForKey:@"secret"] outgoing:mine]; if ([curAddr length]) m.pollCreator = curAddr; }
    else if ([k isEqualToString:@"contact"]) m = [WAMessage contact:[media objectForKey:@"name"] phone:[media objectForKey:@"phone"] outgoing:mine];
    else if ([k isEqualToString:@"document"]) { m = [WAMessage document:[media objectForKey:@"name"] mime:[media objectForKey:@"mime"] size:[[media objectForKey:@"size"] doubleValue] outgoing:mine]; m.pendingDl = media; }
    else m = [WAMessage text:text outgoing:mine];
    m.date = when; m.mediaTag = mtag;
    if (unsupMsg) { m.kind = WAKindUnsupported; m.mediaTag = 0; }
    NSString *caption = (isImg || isVid || [k isEqualToString:@"document"]) ? [media objectForKey:@"caption"] : nil;
    if (isImg || isVid) {
      m.kind = WAKindImage; m.text = nil; m.mediaTag = 0;
      UIImage *th = [[media objectForKey:@"thumb"] length] ? [UIImage imageWithData:[media objectForKey:@"thumb"]] : nil;
      if ([[media objectForKey:@"sticker"] boolValue]) { m.sticker = YES; UIGraphicsBeginImageContextWithOptions(CGSizeMake(110, 110), NO, 1); th = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); }
      m.image = th ? th : [WAUI mediaPlaceholderSize:PlaceholderSize(media)];
      if (isVid) m.pendingDl = media;                                              // known as a video right away (notification, list: "Video", not "Photo")
    } else if (isAud) {
      m.kind = WAKindAudio; m.text = nil; m.mediaTag = 0; m.duration = [[media objectForKey:@"seconds"] doubleValue];
    } else if ([k length]) m.mediaTag = 0;
    if (sender) m.senderName = sender;
    if ([stampId length]) m.msgId = stampId;
    if (c.isGroup && !mine) { m.showSender = YES; if ([curSender length]) m.senderPhone = curSender; }
    if (curQuote) { m.replyName = [curQuote objectForKey:@"name"]; m.replyText = [curQuote objectForKey:@"text"]; m.replyId = [curQuote objectForKey:@"id"];
      if ([[curQuote objectForKey:@"part"] length]) m.replyParticipant = [curQuote objectForKey:@"part"];
      if ([[curQuote objectForKey:@"status"] boolValue]) { m.replyStatus = YES; NSString *wn = [sender length] ? sender : c.name; m.replyName = [NSString stringWithFormat:WAT(@"Stato di %@"), wn ? wn : @""]; } }
    if (mine) {                                                     // written on another device (the phone): it is surely read there
      m.state = WAMsgSent; [[WAStore shared] addMessage:m toChat:c];
      if (c.unread > 0) { c.unread = 0; [UIApplication sharedApplication].applicationIconBadgeNumber = [[WAStore shared] totalUnread]; [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c]; }
    }
    else [[WAConnection shared] deliverIncoming:m inChat:c];
    if ([caption length]) {
      WAMessage *cm = [WAMessage text:caption outgoing:mine]; cm.date = when; if (sender) cm.senderName = sender; if (c.isGroup && !mine) { cm.showSender = YES; if ([curSender length]) cm.senderPhone = curSender; }
      if (mine) { cm.state = WAMsgSent; [[WAStore shared] addMessage:cm toChat:c]; } else [[WAConnection shared] deliverIncoming:cm inChat:c];
    }
    if (!isImg && !isAud && !isVid) return;
    // like WhatsApp: no download storm. Old backlog items, and videos on mobile data (unless switched on), wait until the
    // chat shows them (downloaded on sight); photos and voice notes from now come at once.
    BOOL old = when && [[NSDate date] timeIntervalSinceDate:when] > 86400;
    BOOL cell = [WAReachability shared].kind == WANetCellular;
    BOOL vidWait = isVid && (cell ? ![WASettings flag:@"autoCell" def:NO] : ![WASettings flag:@"autoWifi" def:YES]);
    if (old || vidWait) {
      NSMutableDictionary *lz = [NSMutableDictionary dictionaryWithDictionary:media]; [lz setObject:[NSNumber numberWithBool:YES] forKey:@"lazy"];
      m.pendingDl = lz; return;
    }
    [self startMediaDownload:m chat:c media:media];
  });
}

// Media downloads: at most 3 at a time (an offline backlog of photos used to start dozens at once and time out), retried
// patiently, and remembered in the saved chats (m.pendingDl) so a failed photo is fetched again later instead of vanishing.
static int sDlActive = 0; static NSMutableArray *sDlQueue;
static NSDate *sDlLastStart;
static void DlPump(void) {                                                            // at most 2 at a time, started at least 0.4 s apart
  if (sDlActive >= 2 || ![sDlQueue count]) return;
  double since = sDlLastStart ? [[NSDate date] timeIntervalSinceDate:sDlLastStart] : 1;
  if (since < 0.4) { static BOOL armed; if (!armed) { armed = YES; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((0.42 - since) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ armed = NO; DlPump(); }); } return; }
  void (^b)(void) = [sDlQueue objectAtIndex:0]; [sDlQueue removeObjectAtIndex:0]; sDlActive++; sDlLastStart = [NSDate date]; b();
  DlPump();
}
- (void)startMediaDownload:(WAMessage *)m chat:(WAChat *)c media:(NSDictionary *)media {
  if (m.dlBusy) return;
  NSString *k = [media objectForKey:@"kind"];
  BOOL isImg = [k isEqualToString:@"image"], isVid = [k isEqualToString:@"video"], isAud = [k isEqualToString:@"audio"];
  if (!isImg && !isVid && !isAud) return;
  m.dlBusy = YES; m.pendingDl = media;
    if (isAud && [[media objectForKey:@"viewOnce"] boolValue]) m.viewOnce = YES;
    BOOL isStk = isImg && [[media objectForKey:@"sticker"] boolValue];
    if (isStk) m.sticker = YES;
    if (isVid && [[media objectForKey:@"seconds"] intValue] > 0) m.duration = [[media objectForKey:@"seconds"] doubleValue];
    NSMutableDictionary *dl = [NSMutableDictionary dictionaryWithDictionary:media];
    if ([c.name length]) [dl setObject:c.name forKey:@"chatName"];               // kept in Documents/Media/<chat name>
    if (m.outgoing) [dl setObject:[NSNumber numberWithBool:YES] forKey:@"mine"];   // ...in its Sent folder when I sent it (from the phone)
    __block void (^attempt)(int) = nil; __block BOOL released = NO;
    void (^relSlot)(void) = ^{ if (!released) { released = YES; m.dlBusy = NO; sDlActive--; DlPump(); } };
    attempt = ^(int tryN) {
    [WAMedia download:dl completion:^(NSData *plain0, NSString *err) {
      if (!plain0) {
        LiveLog([NSString stringWithFormat:@"media download failed (attempt %d): %@", tryN + 1, err ? err : @"?"]);
        // 403/404/410 = the signed link expired or the file is gone from the server: asking again only collects more refusals
        // (WhatsApp Web shows "not available" there). Network errors: two more tries, then at most 3 connections in total.
        BOOL gone = [err rangeOfString:@"HTTP 403"].location != NSNotFound || [err rangeOfString:@"HTTP 404"].location != NSNotFound || [err rangeOfString:@"HTTP 410"].location != NSNotFound;
        if (tryN < 2 && !gone) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((tryN == 0 ? 8 : 40) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ attempt(tryN + 1); });
        else {
          relSlot();
          int fails = [[m.pendingDl objectForKey:@"fails"] intValue] + 1;
          if (gone || fails >= 3) { m.pendingDl = nil; LiveLog(gone ? @"media: link expired on the server, not asking again" : @"media: failed 3 times, giving up"); }
          else { NSMutableDictionary *pd = [NSMutableDictionary dictionaryWithDictionary:m.pendingDl]; [pd setObject:[NSNumber numberWithInt:fails] forKey:@"fails"]; m.pendingDl = pd; LiveLog(@"media: retrying on the next connection"); }
        }
        return;
      }
      dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
      NSData *plain = plain0; NSData *stkAnim = nil, *stkRaw = nil;
      uint8_t h[32]; NSData *key = [media objectForKey:@"mediaKey"];
      wa_n_sha256([key bytes], [key length], h);
      NSMutableString *hx = [NSMutableString string]; int i; for (i = 0; i < 6; i++) [hx appendFormat:@"%02x", h[i]];
      NSString *mime = [media objectForKey:@"mime"];
      NSString *ext = isImg ? @"jpg" : (isVid ? @"mp4" : ([mime rangeOfString:@"ogg"].location != NSNotFound ? @"ogg" : ([mime rangeOfString:@"mp4"].location != NSNotFound ? @"m4a" : @"audio")));
      if (isStk) {                                                 // WebP sticker: iOS 6 cannot open it, decode to PNG
        NSData *rawWebp = plain; stkRaw = rawWebp;
        NSData *png = [WAMedia pngFromWebP:plain maxSide:256];
        if (png) { plain = png; ext = @"png"; if (memmem([rawWebp bytes], [rawWebp length], "ANMF", 4)) stkAnim = rawWebp; } else { LiveLog([NSString stringWithFormat:@"sticker: WebP decoding failed (%lu bytes, fourcc %.4s)", (unsigned long)[rawWebp length], [rawWebp length] > 15 ? (const char *)[rawWebp bytes] + 12 : "?"]); return; }
      }
      if (isAud) {                                                 // Opus voice note: iOS 6 cannot play it, so decode to WAV
        const uint8_t *hd = [plain bytes];
        if ([plain length] > 4 && memcmp(hd, "OggS", 4) == 0) {
          NSData *wav = [WAMedia wavFromOgg:plain];
          if (wav) { plain = wav; ext = @"wav"; } else LiveLog(@"voice note: Opus decoding failed");
        }
      }
      NSString *fn = WARelPathInChat(c, [NSString stringWithFormat:@"rx_%@.%@", hx, ext]), *fp = [[WASettings documentsPath] stringByAppendingPathComponent:fn];   // Media/<chat>/...
      [plain writeToFile:fp atomically:YES];
      if (stkRaw) [stkRaw writeToFile:[[fp stringByDeletingPathExtension] stringByAppendingPathExtension:@"stk"] atomically:YES];   // original WebP, so the sticker can be sent again
      if (stkAnim) [stkAnim writeToFile:[[fp stringByDeletingPathExtension] stringByAppendingPathExtension:@"webp"] atomically:YES];
      UIImage *dim = nil; if (isImg) dim = isStk ? [UIImage imageWithData:plain] : [WAMedia scaledImageWithData:plain maxSide:1024];
      UIImage *vposter = nil;                                                         // a video: a sharp frame from the file instead of the tiny sent preview
      if (isVid) { @autoreleasepool {
        AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:fp] options:nil]];
        g.appliesPreferredTrackTransform = YES; g.maximumSize = CGSizeMake(720, 720);
        CGImageRef cg = [g copyCGImageAtTime:CMTimeMake(1, 10) actualTime:NULL error:NULL];
        if (cg) { vposter = [UIImage imageWithCGImage:cg]; CGImageRelease(cg); } } }
      NSUInteger plen = [plain length];
      dispatch_async(dispatch_get_main_queue(), ^{
      if (m.pendingDl) { NSMutableDictionary *k = [NSMutableDictionary dictionaryWithDictionary:m.pendingDl]; [k removeObjectForKey:@"lazy"]; m.dlKeep = k; }
      m.mediaFile = fn; m.pendingDl = nil; relSlot();
      if (isImg) { if (dim) m.image = dim; }
      else if (isVid) { m.videoPath = fp; if (vposter) m.image = vposter; if (m.image) [UIImageJPEGRepresentation(m.image, 0.8) writeToFile:[fp stringByAppendingString:@".jpg"] atomically:YES]; }
      else { m.audioPath = fp; m.audioView = nil; }
      LiveLog([NSString stringWithFormat:@"media downloaded and decrypted (%lu bytes)", (unsigned long)plen]);
      [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
      });
      });
    }];
    };
    if (!sDlQueue) sDlQueue = [NSMutableArray array];
    [sDlQueue addObject:[^{ attempt(0); } copy]]; DlPump();
}

// Documents are downloaded when the user taps the bubble (they can be large): decrypt, then save with the original file name in
// Documents/WALegacy Downloads, where Filza / iFile / "Open in..." can reach it. Limit 30 MB: the file is decrypted in memory.
- (void)downloadDocument:(WAMessage *)m chat:(WAChat *)c {
  if (!m || m.dlBusy || [m docFullPath]) return;
  NSDictionary *media = m.pendingDl;
  if (!media) { m.docError = WAT(@"Documento non pi\u00f9 disponibile"); [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c]; return; }
  if (m.docSize > 30.0 * 1024 * 1024) { m.docError = WAT(@"File troppo grande (massimo 30 MB)"); [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c]; return; }
  m.dlBusy = YES; m.docError = nil;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
  LiveLog([NSString stringWithFormat:@"document: downloading %@ (%.0f bytes)", m.docName, m.docSize]);
  [WAMedia download:media completion:^(NSData *plain, NSString *err) {
    if (!plain) {
      LiveLog([NSString stringWithFormat:@"document: download failed: %@", err ? err : @"?"]);
      BOOL gone = [err rangeOfString:@"404"].location != NSNotFound || [err rangeOfString:@"410"].location != NSNotFound;
      m.dlBusy = NO; m.docError = gone ? WAT(@"Il documento non \u00e8 pi\u00f9 sul server") : WAT(@"Download fallito. Tocca per riprovare."); if (gone) m.pendingDl = nil;
      [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
      return;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
      NSFileManager *fm = [NSFileManager defaultManager];
      NSString *dir = [[WASettings documentsPath] stringByAppendingPathComponent:@"WALegacy Downloads"]; [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
      NSString *nm = [[m.docName lastPathComponent] stringByReplacingOccurrencesOfString:@"/" withString:@"_"]; if (![nm length] || [nm hasPrefix:@"."]) nm = [@"file_" stringByAppendingString:(nm ? nm : @"")];
      NSString *base = [nm stringByDeletingPathExtension], *ext = [nm pathExtension], *fn = nm; int n = 1;
      while ([fm fileExistsAtPath:[dir stringByAppendingPathComponent:fn]]) fn = [ext length] ? [NSString stringWithFormat:@"%@ (%d).%@", base, n++, ext] : [NSString stringWithFormat:@"%@ (%d)", base, n++];   // never overwrite another file
      BOOL ok = [plain writeToFile:[dir stringByAppendingPathComponent:fn] atomically:YES];
      NSUInteger len = [plain length];
      dispatch_async(dispatch_get_main_queue(), ^{
        m.dlBusy = NO;
        if (ok) { m.docFile = [@"WALegacy Downloads" stringByAppendingPathComponent:fn]; m.pendingDl = nil; if (!m.docSize) m.docSize = len; LiveLog([NSString stringWithFormat:@"document saved: %@ (%lu bytes)", fn, (unsigned long)len]); }
        else m.docError = WAT(@"Impossibile salvare il file");
        [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
        [[WAStore shared] saveNow];
      });
    });
  }];
}

- (void)resumePendingMedia {
  dispatch_async(dispatch_get_main_queue(), ^{
    int n = 0;                                                                         // only the last day's, at most 20: the rest on sight
    for (WAChat *c in [WAStore shared].chats) for (WAMessage *m in c.messages) {
      if (!m.pendingDl || m.dlBusy || [m.mediaFile length] || [[m.pendingDl objectForKey:@"lazy"] boolValue]) continue;
      if (n >= 20 || !m.date || [[NSDate date] timeIntervalSinceDate:m.date] > 86400) {
        NSMutableDictionary *lz = [NSMutableDictionary dictionaryWithDictionary:m.pendingDl]; [lz setObject:[NSNumber numberWithBool:YES] forKey:@"lazy"]; m.pendingDl = lz; continue; }
      n++; [self startMediaDownload:m chat:c media:m.pendingDl];
    }
  });
}


#pragma mark groups

static NSData *NodeData(NSDictionary *n);
static NSData *MsgConversation(NSString *text);

static NSString *GroupJid(NSString *id_) { return [id_ rangeOfString:@"@"].location != NSNotFound ? id_ : [id_ stringByAppendingString:@"@g.us"]; }

// Display name of a participant: address-book name, else "+number".
static NSString *PartName(NSString *jid, NSString *pnHint) {
  NSString *u = UserOf([pnHint length] ? pnHint : jid);
  NSString *n = [WAContacts nameForPhone:u];
  if (!n && [pnHint length] == 0) { NSString *real = [[WASignal shared] userForLid:u]; if (real) { u = real; n = [WAContacts nameForPhone:u]; } }
  return n ? n : [WAContacts decorate:[@"+" stringByAppendingString:u]];             // not saved: "+number (their WhatsApp name)"
}

static BOOL PlausibleMsgId(NSString *i) {
  if ([i length] < 10 || [i length] > 40) return NO;
  NSUInteger k; for (k = 0; k < [i length]; k++) { unichar c = [i characterAtIndex:k]; if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z'))) return NO; }
  return YES;
}
// A status mention carries the key of the status it refers to (inside a protocolMessage or directly as field 1).
static NSString *MentionStatusId(NSData *m, int depth) {
  if (!m || depth > 4) return nil;
  NSData *pm = PBGetBytes(m, 12);
  if (pm) { NSData *k = PBGetBytes(pm, 1); NSString *i = k ? Str(PBGetBytes(k, 3)) : nil; if (PlausibleMsgId(i)) return i; }
  NSData *w = PBGetBytes(m, 87); if (!w) w = PBGetBytes(m, 92);
  if (w) {
    NSString *r = MentionStatusId(PBGetBytes(w, 1), depth + 1); if (r) return r;
    NSData *k = PBGetBytes(w, 1); NSString *i = k ? Str(PBGetBytes(k, 3)) : nil; if (PlausibleMsgId(i)) return i;
  }
  return nil;
}
static NSDictionary *ParseQuote(NSData *pt) {
  { NSData *sm = PBGetBytes(pt, 87); if (!sm) sm = PBGetBytes(pt, 92);
    if (sm) {
      NSString *sid = MentionStatusId(pt, 0);
      LiveLog([NSString stringWithFormat:@"mention in a status: id %@, fields %@", sid ? sid : @"?", TopFields(sm)]);
      return [NSDictionary dictionaryWithObjectsAndKeys:@"", @"name", WAT(@"@ Hai ricevuto una menzione."), @"text", (sid ? sid : @""), @"id", [NSNumber numberWithBool:YES], @"status", nil];
    } }
  // the reply context sits in whatever kind of message replies: text, photo, video, voice, document, sticker...
  NSData *ctx = nil; NSData *body = UnwrapMsg(pt); if (!body) body = pt;
  { static const int kinds[] = {6, 3, 9, 8, 7, 26, 5, 4, 49, 60, 64};
    int k; for (k = 0; k < (int)(sizeof(kinds) / sizeof(kinds[0])) && !ctx; k++) { NSData *x = PBGetBytes(body, kinds[k]); if (x) ctx = PBGetBytes(x, 17); }
    if (!ctx && body != pt) { NSData *x = PBGetBytes(pt, 6); if (x) ctx = PBGetBytes(x, 17); } }
  if (!ctx) return nil;
  NSString *qid = Str(PBGetBytes(ctx, 1)), *part = Str(PBGetBytes(ctx, 2)), *remote = Str(PBGetBytes(ctx, 4));
  NSData *qm = PBGetBytes(ctx, 3); if (!qm) return nil;
  NSString *t = MsgText(qm, NULL, NULL, 0); if (![t length]) t = WAT(@"Messaggio");
  NSString *name = nil;
  if ([remote hasPrefix:@"status@"]) name = WAT(@"Stato");
  else if ([part length]) {                                                       // quoting me (by number or by my LID): "You"
    NSString *u = UserOf(part), *myLid = [sMyUserForNumbers length] ? [[WASignal shared] lidAliasForUser:sMyUserForNumbers] : nil;
    NSString *viaLid = [[WASignal shared] userForLid:u];
    BOOL me = [u isEqualToString:sMyUserForNumbers] || ([myLid length] && [u isEqualToString:UserOf(myLid)]) || ([viaLid length] && [viaLid isEqualToString:sMyUserForNumbers]);
    name = me ? WAT(@"You") : PartName(part, nil);
  }
  else name = @"";
  NSString *pd = [part length] ? UserOf(part) : nil; if ([part rangeOfString:@"@lid"].location != NSNotFound) { NSString *r = [[WASignal shared] userForLid:pd]; if ([r length]) pd = r; }
  return [NSDictionary dictionaryWithObjectsAndKeys:name, @"name", t, @"text", (qid ? qid : @""), @"id", (pd ? pd : @""), @"part", nil];
}

- (void)deliverGroupPlain:(NSData *)pt node:(NSDictionary *)node group:(NSString *)gid sender:(NSString *)addr mine:(BOOL)mine {
  NSString *dest = nil; int mtag = 0; NSString *text = MsgText(pt, &dest, &mtag, 0); SeedPreview(pt);
  if (![_groupParts objectForKey:gid] && ![_groupAsked containsObject:gid]) [self fetchGroupInfo:gid for:nil];
  BOOL unsup = NO;
  if (!text) {
    if (!mine && HasUnknownContent(pt)) { LiveLog([@"unrecognised message, fields: " stringByAppendingString:TopFields(pt)]); text = HasViewOnceWrapper(pt, 0) ? WAT(@"Hai ricevuto un messaggio da visualizzare una volta. Per maggiore privacy, puoi aprirlo solo sul telefono.") : WAT(@"This message is not compatible with this WhatsApp version."); unsup = YES; }
    else { LiveLog(@"group: non-text content (key/protocol): ignored"); return; }
  }
  NSString *pn = Attr(node, @"participant_pn"); if (!pn) pn = Attr(node, @"sender_pn");
  NSString *who = PartName(addr, pn), *push = Attr(node, @"notify");
  if ([push length] && !mine) {
    NSString *ph = [pn length] ? UserOf(pn) : ([[WASignal shared] userForLid:UserOf(addr)] ? [[WASignal shared] userForLid:UserOf(addr)] : UserOf(addr));
    dispatch_async(dispatch_get_main_queue(), ^{ [WAContacts setPushName:push forPhone:ph]; });
  }
  if ([who hasPrefix:@"+"] && [push length]) who = push;
  double ts = [Attr(node, @"t") doubleValue];
  NSDate *when = ts > 1000000000 ? [NSDate dateWithTimeIntervalSince1970:ts] : [NSDate date];
  sCurSender = ResolvePhone(addr, pn); sCurQuote = ParseQuote(pt); sCurAddr = mine ? nil : BareJid(addr); sCurUnsupported = unsup;
  [self postText:text mtag:mtag media:(unsup ? nil : ParseMedia(pt, 0)) mine:mine date:when sender:who chat:^WAChat *{ return [[WAStore shared] chatForGroupJid:gid create:YES]; }];
  sCurSender = nil; sCurQuote = nil; sCurUnsupported = NO;
}

- (void)fetchAllGroups {
  NSString *iid = [self newId];
  NSDictionary *q = [WABinary node:@"participating" attrs:nil content:[NSArray arrayWithObjects:[WABinary node:@"participants" attrs:nil content:nil], [WABinary node:@"description" attrs:nil content:nil], nil]];
  [_pending setObject:@"gall" forKey:iid];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"g.us", @"to", @"get", @"type", @"w:g2", @"xmlns", nil] content:[NSArray arrayWithObject:q]]];
  LiveLog(@"requesting the group list");
}

// job == nil: informational query ("gmeta"); otherwise the reply continues a send job ("gjob:<mid>").
- (void)fetchGroupInfo:(NSString *)gid for:(NSString *)mid {
  NSString *iid = [self newId];
  [_groupAsked addObject:gid];
  [_pending setObject:(mid ? [@"gjob:" stringByAppendingString:mid] : @"gmeta") forKey:iid];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", gid, @"to", @"get", @"type", @"w:g2", @"xmlns", nil]
                       content:[NSArray arrayWithObject:[WABinary node:@"query" attrs:[NSDictionary dictionaryWithObject:@"interactive" forKey:@"request"] content:nil]]]];
}

// Reads <group> nodes (single query or "participating" list): updates the chat (name, participants) and the send cache.
- (void)handleGroupInfo:(NSDictionary *)node {
  if ([Attr(node, @"type") isEqualToString:@"error"]) { LiveLog(@"group info: server error"); return; }
  NSMutableArray *groups = [NSMutableArray array];
  NSDictionary *gs = [WABinary child:node tag:@"groups"];
  if (gs) [groups addObjectsFromArray:[WABinary children:gs tag:@"group"]];
  NSDictionary *g1 = [WABinary child:node tag:@"group"]; if (g1) [groups addObject:g1];
  for (NSDictionary *g in groups) [self applyGroupNode:g];
  LiveLog([NSString stringWithFormat:@"groups updated: %lu", (unsigned long)[groups count]]);
}

- (NSString *)applyGroupNode:(NSDictionary *)g {
  if (!Attr(g, @"id")) return nil;
  NSString *gid = GroupJid(Attr(g, @"id")), *subject = Attr(g, @"subject");
  NSMutableArray *jids = [NSMutableArray array], *names = [NSMutableArray array], *phones = [NSMutableArray array];
  NSString *me = UserOf(_jid);
  for (NSDictionary *p in [WABinary children:g tag:@"participant"]) {
    NSString *j = Attr(p, @"jid"); if (![j length]) continue;
    NSString *pn = Attr(p, @"phone_number");
    [jids addObject:([pn length] ? pn : j)];
    if ([UserOf(j) isEqualToString:me] || [UserOf(pn) isEqualToString:me]) continue;
    NSString *ph = [pn length] ? UserOf(pn) : UserOf(j);
    if (![pn length] && [j rangeOfString:@"@lid"].location != NSNotFound) { NSString *real = [[WASignal shared] userForLid:UserOf(j)]; if (real) ph = real; }
    [names addObject:PartName(j, pn)]; [phones addObject:ph];
  }
  [names insertObject:WAT(@"Tu") atIndex:0]; [phones insertObject:@"" atIndex:0];
  { BOOL lg = [Attr(g, @"addressing_mode") isEqualToString:@"lid"];
    for (NSDictionary *p in [WABinary children:g tag:@"participant"]) if ([Attr(p, @"jid") rangeOfString:@"@lid"].location != NSNotFound) { lg = YES; break; }
    [_outLock lock]; if (!sLidGroups) sLidGroups = [NSMutableSet set]; if (lg) [sLidGroups addObject:gid]; else [sLidGroups removeObject:gid]; [_outLock unlock]; }
  [_groupParts setObject:jids forKey:gid];
  NSString *desc = Str(NodeData([WABinary child:g tag:@"description"])); (void)desc;
  dispatch_async(dispatch_get_main_queue(), ^{
    WAChat *c = [[WAStore shared] chatForGroupJid:gid create:YES];
    if ([subject length]) c.name = subject;
    c.members = [NSMutableArray arrayWithArray:names]; c.memberPhones = [NSMutableArray arrayWithArray:phones];
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c];
    [self queueMissingPictures];
  });
  return gid;
}


#pragma mark plain messages, retries

- (BOOL)sendPlain:(NSData *)plain toUser:(NSString *)user group:(NSString *)gjid msgId:(NSString *)mid { return [self sendPlain:plain toUser:user group:gjid msgId:mid mediaType:nil]; }
// mediaType like Baileys' getMediaType: "location", "vcard"... then the stanza is type="media" with enc mediatype=...
- (BOOL)sendPlain:(NSData *)plain toUser:(NSString *)user group:(NSString *)gjid msgId:(NSString *)mid mediaType:(NSString *)mt {
  if (![plain length] || ![mid length] || (![user length] && ![gjid length])) return NO;
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:plain, @"plain", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", nil];
  if ([mt length]) { [job setObject:@"media" forKey:@"stype"]; [job setObject:mt forKey:@"mediatype"]; }
  if ([gjid length]) [job setObject:gjid forKey:@"group"]; else [job setObject:user forKey:@"user"];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  return _loggedIn || _running;
}

- (BOOL)revokeMessageId:(NSString *)orig toUser:(NSString *)user group:(NSString *)gjid {
  if (![orig length] || (![user length] && ![gjid length])) return NO;
  NSString *chatJid = [gjid length] ? gjid : [user stringByAppendingString:@"@s.whatsapp.net"];
  PBW *key = [PBW new]; [key string:1 value:chatJid]; [key bool:2 value:YES]; [key string:3 value:orig];
  if ([gjid length]) [key string:4 value:_jid ? [UserOf(_jid) stringByAppendingString:@"@s.whatsapp.net"] : @""];
  PBW *pm = [PBW new]; [pm message:1 msg:key]; [pm uint:2 value:0];
  PBW *msg = [PBW new]; [msg message:12 msg:pm];
  NSString *mid = [WAPairing newMessageId];
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:msg->d, @"plain", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", @"7", @"edit", nil];
  if ([gjid length]) [job setObject:gjid forKey:@"group"]; else [job setObject:user forKey:@"user"];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  LiveLog([NSString stringWithFormat:@"revoke of message %@ queued", orig]);
  return _loggedIn || _running;
}

- (BOOL)editMessageId:(NSString *)orig text:(NSString *)text toUser:(NSString *)user group:(NSString *)gjid {
  if (![orig length] || ![text length] || (![user length] && ![gjid length])) return NO;
  NSString *chatJid = [gjid length] ? gjid : [user stringByAppendingString:@"@s.whatsapp.net"];
  PBW *key = [PBW new]; [key string:1 value:chatJid]; [key bool:2 value:YES]; [key string:3 value:orig];
  if ([gjid length]) [key string:4 value:_jid ? [UserOf(_jid) stringByAppendingString:@"@s.whatsapp.net"] : @""];
  PBW *inner = [PBW new]; [inner string:1 value:text];
  PBW *pm = [PBW new]; [pm message:1 msg:key]; [pm uint:2 value:14]; [pm message:14 msg:inner];
  [pm uint:15 value:((uint64_t)(uint32_t)[[NSDate date] timeIntervalSince1970]) * 1000u];
  PBW *msg = [PBW new]; [msg message:12 msg:pm];
  NSString *mid = [WAPairing newMessageId];
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:msg->d, @"plain", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", @"1", @"edit", nil];
  if ([gjid length]) [job setObject:gjid forKey:@"group"]; else [job setObject:user forKey:@"user"];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  LiveLog([NSString stringWithFormat:@"edit of message %@ queued", orig]);
  return _loggedIn || _running;
}

- (BOOL)isLidGroup:(NSString *)g { BOOL r; [_outLock lock]; r = [sLidGroups containsObject:g]; [_outLock unlock]; return r; }
static BOOL sReactPN = NO;          // second copy of a reaction, keyed by phone number instead of LID (receivers differ in what they match)
- (BOOL)sendReaction:(NSString *)emoji toMessageId:(NSString *)orig fromMe:(BOOL)fm participant:(NSString *)part toUser:(NSString *)user group:(NSString *)gjid {
  if (![orig length] || (![user length] && ![gjid length])) { LiveLog([NSString stringWithFormat:@"reaction: NOT sent (message id %@, recipient %@)", [orig length] ? @"ok" : @"missing", ([user length] || [gjid length]) ? @"ok" : @"unknown"]); return NO; }
  NSString *laR = ([gjid length] || sReactPN) ? nil : [[WASignal shared] lidAliasForUser:user];             // LID-migrated contact: its chat is addressed by LID
  NSString *chatJid = [gjid length] ? gjid : (laR ? [laR stringByAppendingString:@"@lid"] : [user stringByAppendingString:@"@s.whatsapp.net"]);
  PBW *key = [PBW new]; [key string:1 value:chatJid]; [key bool:2 value:fm]; [key string:3 value:orig];
  if ([gjid length] && !fm && [part length]) {
    NSString *pj = [part rangeOfString:@"@"].location != NSNotFound ? part : [part stringByAppendingString:@"@s.whatsapp.net"];
    if ([self isLidGroup:gjid] && [pj rangeOfString:@"@lid"].location == NSNotFound) { NSString *pl = [[WASignal shared] lidAliasForUser:UserOf(pj)]; if ([pl length]) pj = [pl stringByAppendingString:@"@lid"]; }
    [key string:4 value:pj];
  }
  PBW *rm = [PBW new]; [rm message:1 msg:key]; [rm string:2 value:(emoji ? emoji : @"")]; [rm uint:4 value:((uint64_t)(uint32_t)[[NSDate date] timeIntervalSince1970]) * 1000u];
  PBW *msg = [PBW new]; [msg message:46 msg:rm];
  NSString *mid = [WAPairing newMessageId];
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:msg->d, @"plain", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", @"reaction", @"stype", nil];
  if ([gjid length]) [job setObject:gjid forKey:@"group"]; else [job setObject:user forKey:@"user"];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  LiveLog([NSString stringWithFormat:@"reaction %@ to message %@ queued (chat %@, fromMe %d)", [emoji length] ? emoji : @"(removed)", orig, chatJid, (int)fm]);
  if ([laR length] && !sReactPN) { sReactPN = YES; [self sendReaction:emoji toMessageId:orig fromMe:fm participant:part toUser:user group:gjid]; sReactPN = NO; }
  return _loggedIn || _running;
}


static NSString *BareJid(NSString *j) {
  if (![j length]) return nil;
  NSRange at = [j rangeOfString:@"@"]; if (at.location == NSNotFound) return nil;
  return [UserOf(j) stringByAppendingString:[j substringFromIndex:at.location]];
}
// All the ways a user can be written in a poll key (phone and LID), most likely first.
static NSString *sPollMe = nil, *sPollMeLid = nil;      // this account (phone number and LID), set before poll work
static NSArray *PollJidCands(NSString *anyJid) {
  NSMutableArray *o = [NSMutableArray array]; NSString *u = UserOf(anyJid); if (![u length]) return o;
  BOOL isLid = [anyJid rangeOfString:@"@lid"].location != NSNotFound;
  if ([sPollMe length] && ([u isEqualToString:sPollMe] || ([sPollMeLid length] && [u isEqualToString:sPollMeLid]))) {      // our own account: both forms are known
    NSString *p = [sPollMe stringByAppendingString:@"@s.whatsapp.net"], *l = [sPollMeLid length] ? [sPollMeLid stringByAppendingString:@"@lid"] : nil;
    if (isLid) { if (l) [o addObject:l]; [o addObject:p]; } else { [o addObject:p]; if (l) [o addObject:l]; }
    return o;
  }
  NSString *pn = isLid ? [[WASignal shared] userForLid:u] : u, *lid = isLid ? u : [[WASignal shared] lidAliasForUser:u];
  NSString *p = [pn length] ? [pn stringByAppendingString:@"@s.whatsapp.net"] : nil, *l = [lid length] ? [lid stringByAppendingString:@"@lid"] : nil;
  if (isLid) { if (l) [o addObject:l]; if (p) [o addObject:p]; } else { if (p) [o addObject:p]; if (l) [o addObject:l]; }
  return o;
}
static NSData *PollKey(NSData *secret, NSString *pid, NSString *creator, NSString *voter) {
  NSMutableData *sign = [NSMutableData data]; uint8_t one = 1;
  [sign appendData:[pid dataUsingEncoding:NSUTF8StringEncoding]]; [sign appendData:[creator dataUsingEncoding:NSUTF8StringEncoding]];
  [sign appendData:[voter dataUsingEncoding:NSUTF8StringEncoding]]; [sign appendData:[@"Poll Vote" dataUsingEncoding:NSUTF8StringEncoding]]; [sign appendBytes:&one length:1];
  uint8_t zero[32], k0[32], key[32]; memset(zero, 0, 32);
  wa_n_hmac_sha256(zero, 32, (const uint8_t *)[secret bytes], 32, k0);
  wa_n_hmac_sha256(k0, 32, (const uint8_t *)[sign bytes], [sign length], key);
  return [NSData dataWithBytes:key length:32];
}
static NSData *PollAAD(NSString *pid, NSString *voter) {
  NSMutableData *d = [NSMutableData dataWithData:[pid dataUsingEncoding:NSUTF8StringEncoding]]; uint8_t z = 0; [d appendBytes:&z length:1]; [d appendData:[voter dataUsingEncoding:NSUTF8StringEncoding]]; return d;
}

// Incoming vote (Message.pollUpdateMessage): AES-GCM with a key derived from the poll's messageSecret.
- (BOOL)handlePollUpdate:(NSData *)pt0 sender:(NSString *)addr mine:(BOOL)mine {
  NSData *pu = PBGetBytes(UnwrapMsg(pt0), 50); if (!pu) return NO;
  NSData *k = PBGetBytes(pu, 1), *v = PBGetBytes(pu, 2);
  NSString *pid = k ? Str(PBGetBytes(k, 3)) : nil; NSData *ct = v ? PBGetBytes(v, 1) : nil, *iv = v ? PBGetBytes(v, 2) : nil;
  if (![pid length] || [ct length] < 16 || [iv length] != 12) return YES;
  NSString *who = mine ? WAT(@"You") : PartName(addr, nil), *voterAddr = mine ? [UserOf(_jid) stringByAppendingString:@"@s.whatsapp.net"] : addr;
  NSString *vkey = mine ? @"me" : (ResolvePhone(addr, nil) ? ResolvePhone(addr, nil) : UserOf(addr));
  NSString *meJid = [UserOf(_jid) stringByAppendingString:@"@s.whatsapp.net"];
  sPollMe = UserOf(_jid); sPollMeLid = UserOf([_loginAttrs objectForKey:@"lid"]);
  [self applyPollVotePid:pid ct:ct iv:iv voterAddr:voterAddr who:who vkey:vkey meJid:meJid tries:0];
  return YES;
}
// Runs on the main thread. A vote can arrive before the poll itself (history still importing): retry a few times before giving up.
- (void)applyPollVotePid:(NSString *)pid ct:(NSData *)ct iv:(NSData *)iv voterAddr:(NSString *)voterAddr who:(NSString *)who vkey:(NSString *)vkey meJid:(NSString *)meJid tries:(int)tries {
  dispatch_async(dispatch_get_main_queue(), ^{
    WAMessage *pm = [[WAStore shared] pollMessageWithId:pid];
    if (!pm || [pm.pollSecret length] != 32) {
      static const int delays[4] = {4, 12, 40, 120};
      if (tries < 4) {
        LiveLog([NSString stringWithFormat:@"vote: poll %@ not there yet, retrying in %d s", pid, delays[tries]]);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[tries] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self applyPollVotePid:pid ct:ct iv:iv voterAddr:voterAddr who:who vkey:vkey meJid:meJid tries:tries + 1]; });
      } else LiveLog([NSString stringWithFormat:@"vote: poll %@ not found or without a key", pid]);
      return;
    }
    NSArray *cc = pm.outgoing ? PollJidCands(meJid) : ([pm.pollCreator length] ? PollJidCands(pm.pollCreator) : [NSArray array]);
    NSArray *vc = PollJidCands(voterAddr);
    NSMutableData *plain = [NSMutableData dataWithLength:[ct length]]; BOOL ok = NO;
    for (NSString *cj in cc) { for (NSString *vj in vc) {
      NSData *key = PollKey(pm.pollSecret, pid, cj, vj); NSData *aad = PollAAD(pid, vj);
      if (wa_n_gcm_decrypt((const uint8_t *)[key bytes], (const uint8_t *)[iv bytes], (const uint8_t *)[aad bytes], [aad length], (const uint8_t *)[ct bytes], [ct length], (uint8_t *)[plain mutableBytes]) == 0) { ok = YES; LiveLog([NSString stringWithFormat:@"vote: key decrypted with creator %@ and voter %@", cj, vj]); break; }
    } if (ok) break; }
    if (!ok) { LiveLog([NSString stringWithFormat:@"vote: cannot decrypt (creator %@, voter %@)", [cc count] ? [cc objectAtIndex:0] : @"?", [vc count] ? [vc objectAtIndex:0] : @"?"]); return; }
    NSData *pl = [plain subdataWithRange:NSMakeRange(0, [ct length] - 16)];
    NSMutableArray *idxs = [NSMutableArray array];
    for (NSData *h in PBAll(pl, 1)) {
      NSUInteger oi; for (oi = 0; oi < [pm.pollOptions count]; oi++) {
        NSData *od = [[pm.pollOptions objectAtIndex:oi] dataUsingEncoding:NSUTF8StringEncoding]; uint8_t hh[32]; wa_n_sha256((const uint8_t *)[od bytes], [od length], hh);
        if ([h length] == 32 && memcmp(hh, [h bytes], 32) == 0) { [idxs addObject:[NSNumber numberWithUnsignedInteger:oi]]; break; }
      }
    }
    LiveLog([NSString stringWithFormat:@"vote: %@ voted %lu option(s)", who, (unsigned long)[idxs count]]);
    [[WAStore shared] applyPollVote:idxs voter:vkey name:who toMessageId:pid];
  });
}

- (BOOL)sendPollVote:(NSArray *)idxs forPoll:(WAMessage *)pm toUser:(NSString *)user group:(NSString *)gjid {
  sPollMe = UserOf(_jid); sPollMeLid = UserOf([_loginAttrs objectForKey:@"lid"]);
  if (![pm.msgId length] || [pm.pollSecret length] != 32 || (![user length] && ![gjid length])) return NO;
  NSString *me = UserOf(_jid), *myLid = UserOf([_loginAttrs objectForKey:@"lid"]);
  NSString *creator = pm.outgoing ? [me stringByAppendingString:@"@s.whatsapp.net"] : pm.pollCreator;
  if (![creator length]) { LiveLog(@"vote: poll creator unknown (old poll): not sent"); return NO; }
  NSString *laP = [gjid length] ? nil : [[WASignal shared] lidAliasForUser:user];               // LID-migrated contact: creator, voter and chat are all LIDs
  BOOL lidGrp = [gjid length] && [myLid length] && [self isLidGroup:gjid];
  BOOL lidForm = lidGrp || [creator rangeOfString:@"@lid"].location != NSNotFound || ([laP length] && [myLid length]);
  if (pm.outgoing && lidForm && [myLid length]) creator = [myLid stringByAppendingString:@"@lid"];
  else if (!pm.outgoing && [laP length] && [creator rangeOfString:@"@lid"].location == NSNotFound) creator = [laP stringByAppendingString:@"@lid"];
  else if (!pm.outgoing && lidGrp && [creator rangeOfString:@"@lid"].location == NSNotFound) { NSString *cl = [[WASignal shared] lidAliasForUser:UserOf(creator)]; if ([cl length]) creator = [cl stringByAppendingString:@"@lid"]; }
  NSString *voter = (lidForm && [myLid length]) ? [myLid stringByAppendingString:@"@lid"] : [me stringByAppendingString:@"@s.whatsapp.net"];
  PBW *sel = [PBW new];
  for (NSNumber *n in idxs) { NSUInteger oi = [n unsignedIntegerValue]; if (oi >= [pm.pollOptions count]) continue; NSData *od = [[pm.pollOptions objectAtIndex:oi] dataUsingEncoding:NSUTF8StringEncoding]; uint8_t hh[32]; wa_n_sha256((const uint8_t *)[od bytes], [od length], hh); [sel bytes:1 data:[NSData dataWithBytes:hh length:32]]; }
  // Phones may derive the vote key from LID or from phone-number addresses; the one that does not match is ignored by the receiver, so send both forms.
  NSString *creatorPN = nil, *voterPN = [me stringByAppendingString:@"@s.whatsapp.net"];
  if (pm.outgoing) creatorPN = voterPN;
  else if ([pm.pollCreator rangeOfString:@"@lid"].location == NSNotFound) creatorPN = pm.pollCreator;
  else { NSString *rp = [[WASignal shared] userForLid:UserOf(pm.pollCreator)]; if ([rp length]) creatorPN = [rp stringByAppendingString:@"@s.whatsapp.net"]; }
  BOOL first = YES, okAll = NO; int pass;
  for (pass = 0; pass < 2; pass++) {
    NSString *cr = creator, *vt = voter;
    if (pass == 1) { if (!lidForm || ![creatorPN length] || ([creatorPN isEqualToString:creator] && [voterPN isEqualToString:voter])) break; cr = creatorPN; vt = voterPN; }
  NSData *key = PollKey(pm.pollSecret, pm.msgId, cr, vt), *aad = PollAAD(pm.msgId, vt);
  uint8_t ivb[12]; RandBytes(ivb, 12);
  NSMutableData *out = [NSMutableData dataWithLength:[sel->d length] + 16];
  wa_n_gcm_encrypt((const uint8_t *)[key bytes], ivb, (const uint8_t *)[aad bytes], [aad length], (const uint8_t *)[sel->d bytes], [sel->d length], (uint8_t *)[out mutableBytes]);
  NSString *chatJid = [gjid length] ? gjid : ([laP length] ? [laP stringByAppendingString:@"@lid"] : [user stringByAppendingString:@"@s.whatsapp.net"]);
  LiveLog([NSString stringWithFormat:@"vote: sending (chat %@, creator %@, voter %@, %lu options)", chatJid, cr, vt, (unsigned long)[idxs count]]);
  PBW *mk = [PBW new]; [mk string:1 value:chatJid]; [mk bool:2 value:pm.outgoing]; [mk string:3 value:pm.msgId];
  if ([gjid length] && !pm.outgoing) [mk string:4 value:creator];
  PBW *enc = [PBW new]; [enc bytes:1 data:out]; [enc bytes:2 data:[NSData dataWithBytes:ivb length:12]];
  PBW *upd = [PBW new]; [upd message:1 msg:mk]; [upd message:2 msg:enc]; [upd uint:4 value:((uint64_t)(uint32_t)[[NSDate date] timeIntervalSince1970]) * 1000u];
  PBW *msg = [PBW new]; [msg message:50 msg:upd];
    BOOL q = [self queuePoll:msg->d type:@"vote" toUser:user group:gjid msgId:[WAPairing newMessageId]];
    if (first) okAll = q; first = NO;
  }
  return okAll;
}

// Incoming reaction (Message.reactionMessage): shown under the bubble it refers to.
// Reactions/votes can arrive inside a wrapper (own-device copy, disappearing-messages chats, view-once...): peel it off.
static NSData *UnwrapMsg(NSData *pt) {
  static const uint32_t wf[][2] = {{31, 2}, {40, 1}, {37, 1}, {55, 1}, {58, 1}, {53, 1}, {43, 1}};
  int depth, w;
  for (depth = 0; depth < 4; depth++) {
    if (PBGetBytes(pt, 46) || PBGetBytes(pt, 50)) return pt;
    NSData *inner = nil;
    for (w = 0; w < 7 && !inner; w++) { NSData *c = PBGetBytes(pt, wf[w][0]); if (c) inner = PBGetBytes(c, wf[w][1]); }
    if (!inner) return pt;
    pt = inner;
  }
  return pt;
}
- (BOOL)handleReaction:(NSData *)pt0 sender:(NSString *)addr mine:(BOOL)mine {
  NSData *pt = UnwrapMsg(pt0);
  NSData *rm = PBGetBytes(pt, 46); if (!rm) return NO;
  NSData *k = PBGetBytes(rm, 1); NSString *rid = k ? Str(PBGetBytes(k, 3)) : nil; NSString *e = Str(PBGetBytes(rm, 2));
  if (![rid length]) return YES;
  NSString *who = mine ? WAT(@"You") : PartName(addr, nil);
  LiveLog([NSString stringWithFormat:@"reaction %@ from %@", [e length] ? e : @"(removed)", who]);
  if (k) { uint64_t fm = 0; PBGetUInt(k, 2, &fm); LiveLog([NSString stringWithFormat:@"reaction received, key: remoteJid=%@ fromMe=%d participant=%@", Str(PBGetBytes(k, 1)), (int)fm, Str(PBGetBytes(k, 4))]); }
  NSString *rph = mine ? nil : ResolvePhone(addr, nil);
  dispatch_async(dispatch_get_main_queue(), ^{
    if (![[WAStore shared] hasMessageId:rid]) LiveLog([NSString stringWithFormat:@"reaction: message %@ NOT found (retrying)", rid]);
    [[WAStore shared] applyReaction:e toMessageId:rid who:who phone:rph];
  });
  return YES;
}

- (void)rememberJob:(NSMutableDictionary *)job plain:(NSData *)plain {
  NSString *mid = [job objectForKey:@"mid"]; if (!mid || !plain) return;
  if (TechOn()) LiveLog([NSString stringWithFormat:@"tx plain %@ %@ fields[%@] %@", [job objectForKey:@"stype"] ? [job objectForKey:@"stype"] : @"text", mid, TopFields(plain), HexHead(plain, 220)]);
  NSMutableDictionary *r = [NSMutableDictionary dictionaryWithObjectsAndKeys:plain, @"plain", mid, @"mid", [NSNumber numberWithInt:[[job objectForKey:@"tries"] intValue]], @"tries", nil];
  for (NSString *k in [NSArray arrayWithObjects:@"user", @"group", @"stype", @"polltype", @"mediatype", @"usedDevs", @"edit", @"toLid", @"devKey", nil]) if ([job objectForKey:k]) [r setObject:[job objectForKey:k] forKey:k];
  [_sent setObject:r forKey:mid];
  while ([_sent count] > 60) [_sent removeObjectForKey:[[_sent allKeys] objectAtIndex:0]];
}

// A recipient device could not decrypt: forget our session with it and send the message again (fresh pre-key session).
- (void)handleRetryReceipt:(NSDictionary *)node {
  NSString *dev = [Attr(node, @"participant") length] ? Attr(node, @"participant") : Attr(node, @"from");
  NSMutableArray *ids = [NSMutableArray array];
  if (Attr(node, @"id")) [ids addObject:Attr(node, @"id")];
  for (NSDictionary *it in [WABinary children:[WABinary child:node tag:@"list"] tag:@"item"]) if (Attr(it, @"id")) [ids addObject:Attr(it, @"id")];
  NSString *u = UserOf(dev); int dn = 0;
  { NSRange co = [dev rangeOfString:@":"], at = [dev rangeOfString:@"@"]; if (co.location != NSNotFound && at.location != NSNotFound && co.location < at.location) dn = [[dev substringWithRange:NSMakeRange(co.location + 1, at.location - co.location - 1)] intValue]; }
  NSString *lid = [[WASignal shared] lidAliasForUser:u];
  NSMutableArray *variants = [NSMutableArray arrayWithObject:DevJid(u, dn, @"s.whatsapp.net")];
  if (lid) [variants addObject:DevJid(lid, dn, @"lid")];
  for (NSString *mid in ids) {
    NSDictionary *r = [_sent objectForKey:mid];
    if (!r) { LiveLog([NSString stringWithFormat:@"retry for %@: message no longer in memory", mid]); continue; }
    int tries = [[r objectForKey:@"tries"] intValue];
    if (tries >= 2) { LiveLog([NSString stringWithFormat:@"retry for %@: already resent %d times, stopping", mid, tries]); continue; }
    for (NSString *vj in variants) { [[WASignal shared] forgetSession:vj]; if ([r objectForKey:@"group"]) [[WASignal shared] group:[r objectForKey:@"group"] unmarkKeySentTo:vj]; }
    NSMutableDictionary *job = [NSMutableDictionary dictionaryWithDictionary:r];
    [job setObject:[NSNumber numberWithInt:tries + 1] forKey:@"tries"]; [job setObject:[NSNumber numberWithInt:0] forKey:@"stage"]; [job setObject:[NSDate date] forKey:@"t0"];
    [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
    LiveLog([NSString stringWithFormat:@"retry requested by %@ for %@: resending (attempt %d)", dev, mid, tries + 1]);
  }
}

#pragma mark calls

// Decline a call from this device (signalling only; there is no audio on iOS 6).
- (void)rejectCall:(NSString *)cid creator:(NSString *)creator {
  if (![cid length] || ![creator length]) return;
  NSDictionary *rj = [WABinary node:@"reject" attrs:[NSDictionary dictionaryWithObjectsAndKeys:cid, @"call-id", creator, @"call-creator", @"0", @"count", nil] content:nil];
  [self sendNode:[WABinary node:@"call" attrs:[NSDictionary dictionaryWithObjectsAndKeys:(_jid ? _jid : @""), @"from", creator, @"to", nil] content:[NSArray arrayWithObject:rj]]];   // exactly Baileys' rejectCall
  LiveLog([NSString stringWithFormat:@"call %@ declined", cid]);
}

// Compact structural dump of a node (tags, attributes, content sizes) for the connection log: lets us see what a call offer carries.
static NSString *NodeDump(NSDictionary *n, int d) {
  if (![n isKindOfClass:[NSDictionary class]]) return @"?";
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@", [n objectForKey:@"tag"]];
  NSDictionary *at = [n objectForKey:@"attrs"];
  for (NSString *k in [[at allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
    NSString *v = [[at objectForKey:k] description]; if ([v length] > 24) v = [[v substringToIndex:24] stringByAppendingString:@"~"];
    [s appendFormat:@" %@=%@", k, v];
  }
  id c = [n objectForKey:@"content"];
  if ([c isKindOfClass:[NSArray class]]) { [s appendString:@">"]; if (d < 6) { for (id ch in c) [s appendString:NodeDump(ch, d + 1)]; } [s appendString:@"</>"]; }
  else if ([c isKindOfClass:[NSData class]]) [s appendFormat:@"> %lu bytes</>", (unsigned long)[c length]];
  else if ([c isKindOfClass:[NSString class]]) [s appendFormat:@">%@</>", [c length] > 24 ? [[c substringToIndex:24] stringByAppendingString:@"~"] : c];
  else [s appendString:@"/>"];
  return s;
}

- (void)handleCall:(NSDictionary *)node {
  { NSString *dump = NodeDump(node, 0); LiveLog([NSString stringWithFormat:@"call node: %@", [dump length] > 1800 ? [dump substringToIndex:1800] : dump]); }
  NSArray *cs = [WABinary children:node tag:nil]; NSDictionary *c = [cs count] ? [cs objectAtIndex:0] : nil; if (!c) return;
  NSString *t = [c objectForKey:@"tag"], *cid = Attr(c, @"call-id"), *creator = Attr(c, @"call-creator");
  if (![cid length]) return;
  if ([t isEqualToString:@"offer"]) {
    BOOL video = [WABinary child:c tag:@"video"] != nil;
    [_calls setObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:(creator ? creator : @""), @"who", [NSNumber numberWithBool:video], @"video", [NSDate date], @"t", nil] forKey:cid];
    LiveLog(@"incoming call (answer on the phone)");
    {
      NSMutableArray *eps = [NSMutableArray array];
      for (NSDictionary *rl in [WABinary children:c tag:@"relay"]) {
        NSMutableDictionary *toks = [NSMutableDictionary dictionary], *auths = [NSMutableDictionary dictionary];
        for (NSDictionary *tn in [WABinary children:rl tag:@"token"]) { id tc = [tn objectForKey:@"content"]; if ([tc isKindOfClass:[NSData class]]) [toks setObject:tc forKey:(Attr(tn, @"id") ? Attr(tn, @"id") : @"0")]; }
        for (NSDictionary *an in [WABinary children:rl tag:@"auth_token"]) { id ac = [an objectForKey:@"content"]; if ([ac isKindOfClass:[NSData class]]) [auths setObject:ac forKey:(Attr(an, @"id") ? Attr(an, @"id") : @"0")]; }
        for (NSDictionary *te in [WABinary children:rl tag:@"te2"]) {
          id tc = [te objectForKey:@"content"]; if (![tc isKindOfClass:[NSData class]] || [tc length] != 6) continue;
          NSMutableDictionary *ed = [NSMutableDictionary dictionaryWithObjectsAndKeys:tc, @"d", (Attr(te, @"relay_name") ? Attr(te, @"relay_name") : @"?"), @"n", nil];
          NSData *t0 = [toks objectForKey:(Attr(te, @"token_id") ? Attr(te, @"token_id") : @"0")]; if (t0) [ed setObject:t0 forKey:@"t"];
          NSData *a0 = [auths objectForKey:(Attr(te, @"auth_token_id") ? Attr(te, @"auth_token_id") : @"0")]; if (a0) [ed setObject:a0 forKey:@"a"];
          [eps addObject:ed];
        }
      }
      // relay probing removed in #77: relays answer every variant identically (no information)
    }
    {                                                                    // step 1 of real calls: decrypt the offer's <enc> (it carries the call key) and log what it holds
      NSDictionary *en = [WABinary child:c tag:@"enc"]; id ect = [en objectForKey:@"content"];
      if ([ect isKindOfClass:[NSData class]]) {
        NSString *err = nil; NSData *pt = [[WASignal shared] decrypt:ect type:(Attr(en, @"type") ? Attr(en, @"type") : @"msg") from:Attr(node, @"from") error:&err];
        if (pt) { NSMutableString *hx = [NSMutableString string]; const uint8_t *q = [pt bytes]; for (NSUInteger i = 0; i < [pt length] && i < 96; i++) [hx appendFormat:@"%02x", q[i]];
          LiveLog([NSString stringWithFormat:@"call: offer decrypted (%lu bytes): %@", (unsigned long)[pt length], hx]); }
        else LiveLog([NSString stringWithFormat:@"call: offer not decrypted: %@", err ? err : @"?"]);
      }
    }
    double ct = [Attr(node, @"t") doubleValue]; BOOL fresh = !Attr(node, @"offline") && (ct < 1000000000 || fabs([[NSDate date] timeIntervalSince1970] - ct) < 90);
    if (fresh && [creator length]) {
      NSString *cwho = PartName(creator, Attr(node, @"caller_pn")), *ccreator = creator;
      dispatch_async(dispatch_get_main_queue(), ^{ [[WAConnection shared] deliverIncomingCallFrom:cwho video:video callId:cid creator:ccreator]; });
    }
  } else if ([t isEqualToString:@"accept"]) {
    [[_calls objectForKey:cid] setObject:[NSNumber numberWithBool:YES] forKey:@"accepted"];
  } else if ([t isEqualToString:@"terminate"] || [t isEqualToString:@"reject"]) {
    dispatch_async(dispatch_get_main_queue(), ^{ [[NSNotificationCenter defaultCenter] postNotificationName:@"WACallEnded" object:cid]; });
    NSMutableDictionary *ci = [_calls objectForKey:cid]; if (!ci) return;
    [_calls removeObjectForKey:cid];
    BOOL acc = [[ci objectForKey:@"accepted"] boolValue], video = [[ci objectForKey:@"video"] boolValue];
    NSString *who = PartName([ci objectForKey:@"who"], nil);
    NSTimeInterval dur = [[NSDate date] timeIntervalSinceDate:[ci objectForKey:@"t"]];
    dispatch_async(dispatch_get_main_queue(), ^{
      [WACallLog addName:who video:video incoming:YES missed:!acc duration:acc ? dur : 0];
      if (acc) return;
      // missed call: note in the chat and (app in the background) a notification
      NSString *txt = video ? WAT(@"Missed video call") : WAT(@"Missed audio call");   // whole phrases: German nouns keep their capital letter
      WAChat *mc = [[WAStore shared] chatNamed:who create:NO];
      if (mc) [[WAStore shared] addMessage:[WAMessage system:txt] toChat:mc];
      if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        UILocalNotification *ln = [[UILocalNotification alloc] init];
        ln.alertBody = [NSString stringWithFormat:@"%@: %@", who, txt]; ln.soundName = @"aero_notify.wav";
        [[UIApplication sharedApplication] presentLocalNotificationNow:ln];
      }
    });
  }
}

#pragma mark statuses

- (void)deliverStatusPlain:(NSData *)pt node:(NSDictionary *)node sender:(NSString *)addr {
  NSString *pn = Attr(node, @"participant_pn"); if (!pn) pn = Attr(node, @"sender_pn");
  BOOL own = [UserOf(addr) isEqualToString:UserOf(_jid)] || ([pn length] && [UserOf(pn) isEqualToString:UserOf(_jid)]);
  NSString *who = own ? WAT(@"Tu") : PartName(addr, pn), *push = Attr(node, @"notify");
  if (!own && [who hasPrefix:@"+"] && [push length]) who = push;
  double ts = [Attr(node, @"t") doubleValue];
  NSDate *when = ts > 1000000000 ? [NSDate dateWithTimeIntervalSince1970:ts] : [NSDate date];
  NSDictionary *media = ParseMedia(pt, 0);
  NSString *sid = Attr(node, @"id"), *sph = own ? nil : ResolvePhone(addr, pn);
  if (!own) LiveLog([NSString stringWithFormat:@"status received from %@ (%@)", who, media ? [media objectForKey:@"kind"] : @"text"]);
  // the same status again (offline replay, a retry, a second address) while it is downloading or already saved: no second download
  static NSMutableSet *sInFlight; static NSMutableSet *sMediaSeen;
  @synchronized ([WAPairing class]) {
    if (!sInFlight) { sInFlight = [NSMutableSet set]; sMediaSeen = [NSMutableSet set]; }
    NSData *fsha = [media objectForKey:@"encSha"]; if (![fsha length]) fsha = [media objectForKey:@"mediaKey"];
    if (([sid length] && [sInFlight containsObject:sid]) || ([fsha length] && [sMediaSeen containsObject:fsha])) { LiveLog([NSString stringWithFormat:@"status %@ again: already have it", sid]); return; }
    if ([sid length]) [sInFlight addObject:sid];
    if ([fsha length]) [sMediaSeen addObject:fsha];
  }
  if ([sid length]) { BOOL have = NO; for (WAStatus *e in [[WAStatusStore shared].items copy]) if ([e.sid isEqualToString:sid]) { have = YES; break; } if (have) return; }
  NSData *fkey = [[media objectForKey:@"encSha"] length] ? [media objectForKey:@"encSha"] : [media objectForKey:@"mediaKey"];
  void (^forget)(void) = ^{ @synchronized ([WAPairing class]) { if ([sid length]) [sInFlight removeObject:sid]; if ([fkey length]) [sMediaSeen removeObject:fkey]; } };   // failed: may come again
  if ([[media objectForKey:@"kind"] isEqualToString:@"image"]) {
    NSString *cap = [media objectForKey:@"caption"];
    dispatch_async(dispatch_get_main_queue(), ^{
      [WAMedia download:media completion:^(NSData *plain, NSString *err) {
        UIImage *im = plain ? [WAMedia scaledImageWithData:plain maxSide:900] : nil;
        if (im) [[WAStatusStore shared] addFromName:who image:im caption:cap date:when sid:sid phone:sph]; else { forget(); LiveLog([NSString stringWithFormat:@"status: download failed %@", err ? err : @""]); }
      }];
    });
    return;
  }
  if ([[media objectForKey:@"kind"] isEqualToString:@"video"]) {
    NSString *cap = [media objectForKey:@"caption"]; NSData *thd = [media objectForKey:@"thumb"];
    dispatch_async(dispatch_get_main_queue(), ^{
      [WAMedia download:media completion:^(NSData *plain, NSString *err) {
        if (![plain length]) { forget(); LiveLog([NSString stringWithFormat:@"video status: download failed %@", err ? err : @""]); return; }
        NSString *fp = WAPathForFile([NSString stringWithFormat:@"status_vid_%.0f_%u.mp4", [[NSDate date] timeIntervalSince1970] * 1000, arc4random() % 1000]);
        [plain writeToFile:fp atomically:YES];
        UIImage *th = [thd length] ? [UIImage imageWithData:thd] : nil;
        if (!th) { UIGraphicsBeginImageContext(CGSizeMake(90, 120)); [[UIColor blackColor] setFill]; UIRectFill(CGRectMake(0, 0, 90, 120)); th = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); }
        [[WAStatusStore shared] addFromName:who image:th caption:cap date:when sid:sid phone:sph video:fp];
        LiveLog([NSString stringWithFormat:@"video status of %@ downloaded (%lu bytes)", who, (unsigned long)[plain length]]);
      }];
    });
    return;
  }
  if (media) return;
  int mt = 0; NSString *dest = nil; NSString *text = MsgText(pt, &dest, &mt, 0);
  if ([text length] && !mt) dispatch_async(dispatch_get_main_queue(), ^{ [[WAStatusStore shared] addFromName:who image:[WAStatusStore sampleImage:(int)[who length] caption:text] caption:text date:when sid:sid phone:sph]; });
}

#pragma mark history sync

static NSData *Inflate(NSData *in) {
  z_stream z; memset(&z, 0, sizeof z);
  if (inflateInit(&z) != Z_OK) return nil;
  z.next_in = (Bytef *)[in bytes]; z.avail_in = (uInt)[in length];
  NSMutableData *out = [NSMutableData data]; uint8_t buf[16384]; int r;
  do {
    z.next_out = buf; z.avail_out = sizeof buf;
    r = inflate(&z, Z_NO_FLUSH);
    if (r != Z_OK && r != Z_STREAM_END) { inflateEnd(&z); return [out length] ? out : nil; }
    [out appendBytes:buf length:sizeof buf - z.avail_out];
    if ([out length] > 48u * 1024u * 1024u) break;
  } while (r != Z_STREAM_END);
  inflateEnd(&z);
  return out;
}

// Returns YES when the plaintext is a protocolMessage (handled or ignored here, never shown as a chat message).
- (BOOL)handleProtocolMessage:(NSData *)pt node:(NSDictionary *)node {
  if (TechOn()) LiveLog([NSString stringWithFormat:@"rx plain from %@ fields[%@] %@", Attr(node, @"participant") ? Attr(node, @"participant") : Attr(node, @"from"), TopFields(pt), HexHead(pt, 220)]);
  NSData *pm = nil;
  for (int depth = 0; depth < 5 && !pm; depth++) {                       // edits can come wrapped (editedMessage, ephemeral, view-once, device-sent...)
    if ((pm = PBGetBytes(pt, 12))) break;
    NSData *in = nil, *w;
    uint32_t wf[6] = {58, 40, 37, 53, 55, 59}; int k;
    for (k = 0; k < 6 && !in; k++) if ((w = PBGetBytes(pt, wf[k]))) in = PBGetBytes(w, 1);
    if (!in && (w = PBGetBytes(pt, 31))) in = PBGetBytes(w, 2);          // deviceSentMessage
    if (!in) break;
    pt = in;
  }
  if (!pm && HasUnknownContent(pt)) { pm = FindEditPM(pt, 0); if (pm) LiveLog(@"edit found in an unknown container"); }
  if (!pm) return NO;
  NSData *hs = PBGetBytes(pm, 6);
  if (!hs) {
    NSData *rk = PBGetBytes(pm, 1); uint64_t ty = 0; PBGetUInt(pm, 2, &ty);
    NSString *rid = rk ? Str(PBGetBytes(rk, 3)) : nil;
    if ([rid length] && ty == 14) {                          // message edited by the sender
      NSData *em = PBGetBytes(pm, 14); NSString *nt = em ? MsgText(em, NULL, NULL, 0) : nil;
      LiveLog([NSString stringWithFormat:@"message %@ edited by the sender", rid]);
      if ([nt length]) dispatch_async(dispatch_get_main_queue(), ^{ [[WAStore shared] applyEditToMessageId:rid text:nt]; });
      return YES;
    }
    if ([rid length] && ty == 0) {                           // message deleted for everyone by the sender
      LiveLog([NSString stringWithFormat:@"message %@ deleted by the sender", rid]);
      dispatch_async(dispatch_get_main_queue(), ^{ [[WAStore shared] markRevokedId:rid]; });
    }
    return YES;
  }
  uint64_t st = 99; PBGetUInt(hs, 6, &st);
  _lastHist = [NSDate date];
  dispatch_async(dispatch_get_main_queue(), ^{ if ([WAStore shared].syncing) { [WAStore shared].syncText = WAT(@"Scarico la cronologia dal telefono\u2026"); [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil]; } });
  LiveLog([NSString stringWithFormat:@"history: sync notification (type %llu)", st]);
  NSString *iid = Attr(node, @"id"), *from = Attr(node, @"from");
  if (iid && from) [self sendNode:[WABinary node:@"receipt" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"hist_sync", @"type", from, @"to", nil] content:nil]];
  BOOL statusChunk = (st == 1);                              // status-v3 chunk: the statuses already published by the contacts
  NSData *inl = PBGetBytes(hs, 11);
  void (^process)(NSData *) = ^(NSData *comp) {
    static dispatch_queue_t hq; static dispatch_once_t ho; dispatch_once(&ho, ^{ hq = dispatch_queue_create("walegacy.history", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(hq, ^{
      NSData *raw = nil;
      @autoreleasepool { raw = Inflate(comp); }
      if (!raw) { LiveLog(@"history: decompression failed"); return; }
      { struct mach_task_basic_info ti; mach_msg_type_number_t cnt = MACH_TASK_BASIC_INFO_COUNT;      // memory in the log: 1 GB iPhones get killed by iOS when it runs out
        if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&ti, &cnt) == KERN_SUCCESS)
          LiveLog([NSString stringWithFormat:@"history: chunk %lu KB, app memory %llu MB%@", (unsigned long)([raw length] / 1024), (unsigned long long)(ti.resident_size / (1024 * 1024)), @""]); }
      if (statusChunk) [self importStatusHistory:raw]; else [self importHistory:raw];
    });
  };
  if ([inl length]) { process(inl); return YES; }
  NSMutableDictionary *media = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"history", @"kind", nil];
  NSData *mk = PBGetBytes(hs, 3); NSString *dp = Str(PBGetBytes(hs, 5));
  if (mk) [media setObject:mk forKey:@"mediaKey"]; if (dp) [media setObject:dp forKey:@"directPath"];
  dispatch_async(dispatch_get_main_queue(), ^{
    [WAMedia download:media completion:^(NSData *plain, NSString *err) {
      if (!plain) { LiveLog([NSString stringWithFormat:@"history: download failed: %@", err ? err : @"?"]); return; }
      process(plain);
    }];
  });
  return YES;
}

- (void)importStatusHistory:(NSData *)raw {
  __block int n = 0;
  { for (NSData *mp in PBAll(raw, 15)) {                                              // phone <-> LID table first: statuses are addressed by LID
      NSString *x = Str(PBGetBytes(mp, 1)), *y = Str(PBGetBytes(mp, 2)); if (![x length] || ![y length]) continue;
      BOOL xl = [x rangeOfString:@"@lid"].location != NSNotFound;
      NSString *pn = xl ? y : x, *ld = xl ? x : y;
      if ([pn rangeOfString:@"@s.whatsapp.net"].location == NSNotFound || [ld rangeOfString:@"@lid"].location == NSNotFound) continue;
      [[WASignal shared] setLidAlias:UserOf(ld) forUser:UserOf(pn)]; } }
  PBEach(raw, 3, ^BOOL(const uint8_t *q, size_t l) { @autoreleasepool {            // HistorySync.statusV3Messages = WebMessageInfo
    if (n >= 60) return NO;
    NSData *wm = PBView(q, l); NSData *key = PBGetBytes(wm, 1), *msg = PBGetBytes(wm, 2);
    if (!msg || !key) return YES;
    uint64_t fromMe = 0; PBGetUInt(key, 2, &fromMe); if (fromMe) return YES;
    NSString *part = Str(PBGetBytes(key, 4)); if (![part length]) part = Str(PBGetBytes(wm, 5));
    if (![part length]) return YES;
    uint64_t ts = 0; PBGetUInt(wm, 3, &ts);
    { uint32_t t32 = (uint32_t)ts, now32 = (uint32_t)[[NSDate date] timeIntervalSince1970]; if (t32 > 1000000000 && now32 > t32 && now32 - t32 > 86400) return YES; }     // older than 24 h
    NSMutableDictionary *at = [NSMutableDictionary dictionaryWithObjectsAndKeys:[NSString stringWithFormat:@"%u", (unsigned)ts], @"t", nil];
    NSString *mid = Str(PBGetBytes(key, 3)); if ([mid length]) [at setObject:mid forKey:@"id"];
    NSString *pu = Str(PBGetBytes(wm, 19)); if ([pu length]) [at setObject:pu forKey:@"notify"];
    { NSString *pu0 = UserOf(part), *real = pu0;
      if ([part rangeOfString:@"@lid"].location != NSNotFound) real = [[WASignal shared] userForLid:pu0];
      if ([real length] && [part rangeOfString:@"@lid"].location != NSNotFound) [at setObject:[real stringByAppendingString:@"@s.whatsapp.net"] forKey:@"participant_pn"];
      if ([real length] && [pu length]) { NSString *rr = real, *pp = pu; dispatch_async(dispatch_get_main_queue(), ^{ [WAContacts setPushName:pp forPhone:rr]; }); } }
    NSDictionary *nd = [WABinary node:@"message" attrs:at content:nil];
    [self deliverStatusPlain:[NSData dataWithData:msg] node:nd sender:part];
    n++;
    return YES; } });
  LiveLog([NSString stringWithFormat:@"history: %d contact statuses imported", n]);
}
- (void)importHistory:(NSData *)raw {
  NSMutableArray *convs = [NSMutableArray array]; __block int total = 0, skipped = 0;
  { // push names (field 7: id=1, pushname=2)
    NSMutableDictionary *pnames = [NSMutableDictionary dictionary];
    for (NSData *pnb in PBAll(raw, 7)) {
      NSString *pid = Str(PBGetBytes(pnb, 1)), *pname = Str(PBGetBytes(pnb, 2));
      if (![pid length] || ![pname length]) continue;
      NSString *u = UserOf(pid);
      if ([pid rangeOfString:@"@lid"].location != NSNotFound) { NSString *real = [[WASignal shared] userForLid:u]; if (!real) continue; u = real; }
      [pnames setObject:pname forKey:u];
    }
    if ([pnames count]) {
      LiveLog([NSString stringWithFormat:@"history: %lu profile names", (unsigned long)[pnames count]]);
      dispatch_async(dispatch_get_main_queue(), ^{ for (NSString *k in pnames) [WAContacts setPushName:[pnames objectForKey:k] forPhone:k]; [[WAStore shared] refreshNames]; });
    }
  }
  { int nm = 0; for (NSData *mp in PBAll(raw, 15)) {                         // phone <-> LID table
      NSString *x = Str(PBGetBytes(mp, 1)), *y = Str(PBGetBytes(mp, 2)); if (![x length] || ![y length]) continue;
      NSString *pn = [x rangeOfString:@"@lid"].location != NSNotFound ? y : x, *ld = [x rangeOfString:@"@lid"].location != NSNotFound ? x : y;
      if ([pn rangeOfString:@"@s.whatsapp.net"].location == NSNotFound || [ld rangeOfString:@"@lid"].location == NSNotFound) continue;
      [[WASignal shared] setLidAlias:UserOf(ld) forUser:UserOf(pn)]; nm++; }
    if (nm) LiveLog([NSString stringWithFormat:@"history: %d phone/LID mappings", nm]); }
  PBEach(raw, 2, ^BOOL(const uint8_t *cq, size_t cl) { @autoreleasepool {
    if ([convs count] >= 150) return NO;
    NSData *cv = PBView(cq, cl);
    NSString *jid = Str(PBGetBytes(cv, 1)), *name = Str(PBGetBytes(cv, 13));
    if (![jid length] || [jid isEqualToString:@"status@broadcast"] || [jid rangeOfString:@"@broadcast"].location != NSNotFound) return YES;
    BOOL grp = [jid rangeOfString:@"@g.us"].location != NSNotFound;
    if (!grp && [jid rangeOfString:@"@lid"].location != NSNotFound) {          // chat addressed by LID: find the phone number
      NSString *pnj = Str(PBGetBytes(cv, 39)); NSString *real = nil;
      if ([pnj rangeOfString:@"@s.whatsapp.net"].location == NSNotFound) { int fi; for (fi = 36; fi <= 46; fi++) { NSString *c2 = Str(PBGetBytes(cv, fi)); if ([c2 hasSuffix:@"@s.whatsapp.net"]) { pnj = c2; break; } } }
      if ([pnj rangeOfString:@"@s.whatsapp.net"].location != NSNotFound) { real = UserOf(pnj); [[WASignal shared] setLidAlias:UserOf(jid) forUser:real]; }
      else real = [[WASignal shared] userForLid:UserOf(jid)];
      if (!real) { skipped++; real = UserOf(jid); }
      jid = [real stringByAppendingString:@"@s.whatsapp.net"];
    }
    if (!grp && [jid rangeOfString:@"@s.whatsapp.net"].location == NSNotFound) return YES;
    if (!grp) {                                                                    // the name the phone shows for this person
      NSString *dn = [name length] ? name : Str(PBGetBytes(cv, 38));
      if ([dn length]) { NSString *u = UserOf(jid), *nn = dn; dispatch_async(dispatch_get_main_queue(), ^{ [WAContacts setWAName:nn forPhone:u]; }); }
    }
    NSMutableArray *msgs = [NSMutableArray array], *loose = [NSMutableArray array];   // loose: reactions stored as messages of their own
    NSString *cjid = jid;
    // cheap first pass: only the timestamps; then decode just the newest ones (a chat can hold thousands of messages)
    NSMutableData *refs = [NSMutableData data];
    PBEach(cv, 2, ^BOOL(const uint8_t *mq, size_t ml) {
      NSData *wv = PBGetView(PBView(mq, ml), 1); uint64_t t0 = 0; if (wv) PBGetUInt(wv, 3, &t0);
      WAHistRef r; r.p = mq; r.l = ml; r.ts = t0; [refs appendBytes:&r length:sizeof r]; return YES; });
    NSUInteger nrefs = [refs length] / sizeof(WAHistRef), ri;
    qsort([refs mutableBytes], nrefs, sizeof(WAHistRef), WAHistRefCmp);
    NSUInteger keepN = [convs count] < 40 ? 120 : 70;   // the busiest recent chats keep a longer stretch of history (less on 1 GB iPhones)
    for (ri = (nrefs > keepN ? nrefs - keepN : 0); ri < nrefs; ri++) {
      WAHistRef *rf = (WAHistRef *)[refs mutableBytes] + ri;
      NSData *hm = PBView(rf->p, rf->l);
      NSData *wmi = PBGetBytes(hm, 1); if (!wmi) continue;
      NSData *key = PBGetBytes(wmi, 1), *body = PBGetBytes(wmi, 2); if (!body) continue;
      uint64_t fm = 0, ts = 0; if (key) PBGetUInt(key, 2, &fm); PBGetUInt(wmi, 3, &ts);
      int mt = 0; NSString *dest = nil; NSString *text = MsgText(body, &dest, &mt, 0); SeedPreview(body);
      if (![text length]) {                                                  // a reaction kept as its own history entry
        NSData *rm = PBGetBytes(UnwrapMsg(body), 46), *rk = rm ? PBGetBytes(rm, 1) : nil;
        NSString *rid = rk ? Str(PBGetBytes(rk, 3)) : nil, *re = rm ? Str(PBGetBytes(rm, 2)) : nil;
        if ([rid length] && [re length]) {
          NSString *rpart = key ? Str(PBGetBytes(key, 4)) : nil; if (![rpart length]) rpart = Str(PBGetBytes(wmi, 5)); if (![rpart length]) rpart = Str(PBGetBytes(key, 1));
          NSString *who = fm ? WAT(@"You") : PartName(rpart, nil), *ph = fm ? @"" : ResolvePhone(rpart, nil);
          [loose addObject:[NSDictionary dictionaryWithObjectsAndKeys:rid, @"rid", re, @"emoji", (who ? who : @"?"), @"who", (ph ? ph : @""), @"phone", nil]];
        }
        continue;
      }
      NSMutableArray *reacts = [NSMutableArray array];                       // WebMessageInfo.reactions: the tapbacks the phone already knows
      for (NSData *rx in PBAll(wmi, 41)) {
        NSData *rk = PBGetBytes(rx, 1); NSString *re = Str(PBGetBytes(rx, 2)); if (![re length]) continue;
        uint64_t rfm = 0; if (rk) PBGetUInt(rk, 2, &rfm);
        NSString *rpart = rk ? Str(PBGetBytes(rk, 4)) : nil; if (![rpart length] && rk) rpart = Str(PBGetBytes(rk, 1)); if (![rpart length]) rpart = cjid;
        NSString *who = rfm ? WAT(@"You") : PartName(rpart, nil), *ph = rfm ? @"" : ResolvePhone(rpart, nil);
        NSMutableArray *dup = [NSMutableArray array]; for (NSDictionary *o in reacts) if ([[o objectForKey:@"who"] isEqualToString:who]) [dup addObject:o]; [reacts removeObjectsInArray:dup];
        [reacts addObject:[NSDictionary dictionaryWithObjectsAndKeys:(who ? who : @"?"), @"who", re, @"emoji", (ph ? ph : @""), @"phone", nil]];
      }
      NSDictionary *hmed = nil;
      { NSDictionary *pm = ParseMedia(body, 0); NSString *pk = [pm objectForKey:@"kind"];
        if (([pk isEqualToString:@"image"] || [pk isEqualToString:@"video"] || [pk isEqualToString:@"audio"]) && [[pm objectForKey:@"mediaKey"] length] && ([[pm objectForKey:@"directPath"] length] || [[pm objectForKey:@"url"] length])) {
          NSMutableDictionary *lz = [NSMutableDictionary dictionaryWithDictionary:pm]; [lz setObject:[NSNumber numberWithBool:YES] forKey:@"lazy"]; hmed = lz; } }
      NSString *part = key ? Str(PBGetBytes(key, 4)) : nil; if (![part length]) part = Str(PBGetBytes(wmi, 5));
      NSMutableDictionary *polld = nil;
      { NSDictionary *pmed = ParseMedia(body, 0);
        if ([[pmed objectForKey:@"kind"] isEqualToString:@"poll"] && [[pmed objectForKey:@"secret"] length] == 32) {
          polld = [NSMutableDictionary dictionaryWithObjectsAndKeys:[pmed objectForKey:@"name"], @"pname", [pmed objectForKey:@"options"], @"popts", [pmed objectForKey:@"secret"], @"psec", nil];
          NSMutableArray *pv = [NSMutableArray array];
          for (NSData *u in [PBAll(wmi, 45) arrayByAddingObjectsFromArray:PBAll(wmi, 65)]) {                        // WebMessageInfo.pollUpdates: votes already decrypted by the phone
            NSData *uk = PBGetBytes(u, 1), *vt = PBGetBytes(u, 2); if (!vt) continue;
            uint64_t ufm = 0; if (uk) PBGetUInt(uk, 2, &ufm);
            NSString *upart = uk ? Str(PBGetBytes(uk, 4)) : nil; if (![upart length]) upart = Str(PBGetBytes(u, 5));
            NSMutableArray *hs = [NSMutableArray array]; for (NSData *hh in PBAll(vt, 1)) if ([hh length] == 32) [hs addObject:hh];
            [pv addObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithBool:ufm != 0], @"mine", (upart ? upart : @""), @"part", hs, @"hashes", nil]];
          }
          [polld setObject:pv forKey:@"pvotes"];
        } }
      [msgs addObject:[NSDictionary dictionaryWithObjectsAndKeys:(hmed ? hmed : [NSDictionary dictionary]), @"media", (polld ? polld : [NSDictionary dictionary]), @"poll", text, @"text", [NSNumber numberWithBool:fm != 0], @"mine", [NSNumber numberWithUnsignedLongLong:ts], @"ts", [NSNumber numberWithInt:mt], @"tag",
        (key ? (Str(PBGetBytes(key, 3)) ? Str(PBGetBytes(key, 3)) : @"") : @""), @"id", (part ? part : @""), @"part", reacts, @"reacts", (ParseQuote(body) ? ParseQuote(body) : [NSDictionary dictionary]), @"quote", [NSNumber numberWithUnsignedLongLong:({ uint64_t hs = 0; PBGetUInt(wmi, 4, &hs); hs; })], @"st", nil]];
    }
    [msgs sortUsingComparator:^NSComparisonResult(id a, id b) { return [[a objectForKey:@"ts"] compare:[b objectForKey:@"ts"]]; }];
    if ([msgs count] > 40) [msgs removeObjectsInRange:NSMakeRange(0, [msgs count] - 40)];
    total += (int)[msgs count];
    uint64_t pinTs = 0, arch = 0, muteEnd = 0; PBGetUInt(cv, 24, &pinTs); PBGetUInt(cv, 16, &arch); PBGetUInt(cv, 25, &muteEnd);   // Conversation.pinned / archived / muteEndTime
    [convs addObject:[NSDictionary dictionaryWithObjectsAndKeys:jid, @"jid", (name ? name : @""), @"name", msgs, @"msgs", loose, @"loose",
      [NSNumber numberWithUnsignedLongLong:pinTs], @"pin", [NSNumber numberWithBool:arch != 0], @"arch", [NSNumber numberWithUnsignedLongLong:muteEnd], @"mute", nil]];
  } return YES; });
  LiveLog([NSString stringWithFormat:@"history: %lu chats, %d messages to import (%d without a number)", (unsigned long)[convs count], total, skipped]);
  dispatch_async(dispatch_get_main_queue(), ^{ [self applyHistConvs:convs from:0 total:total]; });
}

// Main thread: a few chats per run-loop turn, so the screen never freezes while a big history is merged in.
- (void)applyHistConv:(NSDictionary *)cv {
  @autoreleasepool {
      NSString *jid = [cv objectForKey:@"jid"]; BOOL grp = [jid rangeOfString:@"@g.us"].location != NSNotFound;
      WAChat *c = grp ? [[WAStore shared] chatForGroupJid:jid create:YES] : [[WAStore shared] chatForPhone:UserOf(jid) create:YES];
      if (grp && [[cv objectForKey:@"name"] length]) c.name = [cv objectForKey:@"name"];
      { double pin = [[cv objectForKey:@"pin"] doubleValue]; if (pin > 0) c.pinned = pin > 1e11 ? pin / 1000.0 : pin;   // pinned on the phone: pinned here
        if ([[cv objectForKey:@"arch"] boolValue]) c.archived = YES;
        double me = [[cv objectForKey:@"mute"] doubleValue]; if (me > 0) { double s = me > 1e11 ? me / 1000.0 : me; if (s > [[NSDate date] timeIntervalSince1970] || me == (double)UINT64_MAX || s < 0) c.muted = YES; } }
      NSMutableSet *have = [NSMutableSet set];                      // merge: several chunks (recent + full) carry the same chat
      for (WAMessage *x in c.messages) { if ([x.msgId length]) [have addObject:x.msgId]; if (x.text) [have addObject:[NSString stringWithFormat:@"%d|%@", (int)(uint32_t)[x.date timeIntervalSince1970], x.text]]; }
      BOOL added = NO;
      for (NSDictionary *md in [cv objectForKey:@"msgs"]) {
        BOOL mine = [[md objectForKey:@"mine"] boolValue];
        NSString *xid = [md objectForKey:@"id"]; uint32_t xts = (uint32_t)[[md objectForKey:@"ts"] unsignedLongLongValue];
        if ([xid length] && [have containsObject:xid]) continue;
        if ([have containsObject:[NSString stringWithFormat:@"%d|%@", (int)xts, [md objectForKey:@"text"]]]) continue;
        NSDictionary *pd = [md objectForKey:@"poll"];
        WAMessage *m = [pd objectForKey:@"psec"] ? [WAMessage pollQuestion:[pd objectForKey:@"pname"] options:[pd objectForKey:@"popts"] secret:[pd objectForKey:@"psec"] outgoing:mine] : [WAMessage text:[md objectForKey:@"text"] outgoing:mine];
        if ([pd objectForKey:@"psec"]) {
          if (!mine) m.pollCreator = ([[md objectForKey:@"part"] length] ? [md objectForKey:@"part"] : jid);
          for (NSDictionary *pvv in [pd objectForKey:@"pvotes"]) {            // map the option hashes back to option numbers
            NSMutableArray *ix = [NSMutableArray array];
            for (NSData *hh in [pvv objectForKey:@"hashes"]) { NSUInteger oi; for (oi = 0; oi < [m.pollOptions count]; oi++) { NSData *od = [[m.pollOptions objectAtIndex:oi] dataUsingEncoding:NSUTF8StringEncoding]; uint8_t h32[32]; wa_n_sha256((const uint8_t *)[od bytes], [od length], h32); if (memcmp(h32, [hh bytes], 32) == 0) { [ix addObject:[NSNumber numberWithUnsignedInteger:oi]]; break; } } }
            BOOL vm = [[pvv objectForKey:@"mine"] boolValue]; NSString *vp = [pvv objectForKey:@"part"];
            NSString *vk = vm ? @"me" : ([vp length] ? (ResolvePhone(vp, nil) ? ResolvePhone(vp, nil) : UserOf(vp)) : UserOf(jid));
            if (!m.pollVotes) m.pollVotes = [NSMutableDictionary dictionary];
            [m.pollVotes setObject:[NSDictionary dictionaryWithObjectsAndKeys:(vm ? WAT(@"You") : ([vp length] ? PartName(vp, nil) : [c name])), @"name", ix, @"opts", nil] forKey:vk];
          }
        }
        m.date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)xts];
        m.mediaTag = [[md objectForKey:@"tag"] intValue];
        { NSDictionary *hm = [md objectForKey:@"media"]; NSString *hk = [hm objectForKey:@"kind"];
          if ([hk length]) {                                                       // an old photo, video or voice note: fetched when the chat shows it
            if ([hk isEqualToString:@"audio"]) { m.kind = WAKindAudio; m.text = nil; m.duration = [[hm objectForKey:@"seconds"] doubleValue]; }
            else {
              m.kind = WAKindImage; m.text = nil;
              UIImage *th = [[hm objectForKey:@"thumb"] length] ? [UIImage imageWithData:[hm objectForKey:@"thumb"]] : nil;
              if ([[hm objectForKey:@"sticker"] boolValue]) m.sticker = YES;
              m.image = th ? th : [WAUI mediaPlaceholderSize:PlaceholderSize(hm)];
            }
            m.mediaTag = 0; m.pendingDl = hm;
          } }
        if ([xid length]) m.msgId = xid;
        if ([[md objectForKey:@"reacts"] count]) m.reactions = [NSMutableArray arrayWithArray:[md objectForKey:@"reacts"]];
        { NSDictionary *q = [md objectForKey:@"quote"];                              // replies keep their quote after the history sync too
          if ([[q objectForKey:@"id"] length] || [[q objectForKey:@"text"] length]) {
            m.replyName = [q objectForKey:@"name"]; m.replyText = [q objectForKey:@"text"]; m.replyId = [q objectForKey:@"id"];
            if ([[q objectForKey:@"part"] length]) m.replyParticipant = [q objectForKey:@"part"];
            if ([[q objectForKey:@"status"] boolValue]) m.replyStatus = YES;
          } }
        if (mine) m.state = [[md objectForKey:@"st"] intValue] >= 4 ? WAMsgRead : WAMsgDelivered;     // WebMessageInfo.status: 4 read, 5 played
        else if (grp && [[md objectForKey:@"part"] length]) { m.senderPhone = ResolvePhone([md objectForKey:@"part"], nil); m.senderName = PartName([md objectForKey:@"part"], nil); m.showSender = YES; }
        [c.messages addObject:m]; added = YES;
      }
      if (added) [c.messages sortUsingComparator:^NSComparisonResult(WAMessage *a, WAMessage *b) { return [a.date compare:b.date]; }];
      for (NSDictionary *lr in [cv objectForKey:@"loose"]) {                   // reactions that came as their own entries: onto their message
        for (WAMessage *x in c.messages) {
          if (![x.msgId isEqualToString:[lr objectForKey:@"rid"]]) continue;
          NSMutableArray *keep = [NSMutableArray array];
          for (NSDictionary *r in x.reactions) if (![[r objectForKey:@"who"] isEqualToString:[lr objectForKey:@"who"]]) [keep addObject:r];
          [keep addObject:[NSDictionary dictionaryWithObjectsAndKeys:[lr objectForKey:@"who"], @"who", [lr objectForKey:@"emoji"], @"emoji", [lr objectForKey:@"phone"], @"phone", nil]];
          x.reactions = keep; break;
        }
      }
      }
}
- (void)applyHistConvs:(NSArray *)convs from:(NSUInteger)from total:(int)total {
  NSUInteger k, end = MIN([convs count], from + 5);
  for (k = from; k < end; k++) [self applyHistConv:[convs objectAtIndex:k]];
  _lastHist = [NSDate date];
  if (end < [convs count]) { dispatch_async(dispatch_get_main_queue(), ^{ [self applyHistConvs:convs from:end total:total]; }); return; }
  {
    { static int sC = 0, sM = 0; sC += (int)[convs count]; sM += total;
      [WAStore shared].syncText = [NSString stringWithFormat:WAT(@"Importo le chat e i messaggi\n%d chat \u00B7 %d messaggi"), sC, sM]; }
    [[WAStore shared] mergeAliasChats];
    [[WAStore shared].chats sortUsingComparator:^NSComparisonResult(WAChat *a, WAChat *b) { return [[b lastDate] compare:[a lastDate]]; }];
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
    [[WAStore shared] refreshNames];
    LiveLog(@"history imported");
    [self queueMissingPictures];
  }
}

#pragma mark group management

- (void)createGroupNamed:(NSString *)subject phones:(NSArray *)phones chatId:(NSString *)cid {
  NSArray *ps = [phones copy];
  [self onConn:^{
    NSMutableArray *users = [NSMutableArray array];
    for (NSString *p in ps) [users addObject:[WABinary node:@"participant" attrs:[NSDictionary dictionaryWithObject:DevJid(p, 0, @"s.whatsapp.net") forKey:@"jid"] content:nil]];
    NSString *iid = [self newId];
    [_pending setObject:[@"gcreate:" stringByAppendingString:cid] forKey:iid];
    NSDictionary *cr = [WABinary node:@"create" attrs:[NSDictionary dictionaryWithObjectsAndKeys:subject, @"subject", [WAPairing newMessageId], @"key", nil] content:users];
    [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"g.us", @"to", @"set", @"type", @"w:g2", @"xmlns", nil] content:[NSArray arrayWithObject:cr]]];
    LiveLog([NSString stringWithFormat:@"creating the group \"%@\" with %lu participants", subject, (unsigned long)[ps count]]);
  }];
}

- (void)handleGroupCreated:(NSDictionary *)node chatId:(NSString *)cid {
  if ([Attr(node, @"type") isEqualToString:@"error"]) {
    LiveLog([NSString stringWithFormat:@"group creation REJECTED (error %@)", Attr([WABinary child:node tag:@"error"], @"code") ? Attr([WABinary child:node tag:@"error"], @"code") : @"?"]);
    dispatch_async(dispatch_get_main_queue(), ^{ [WAUI alert:WAT(@"WhatsApp ha rifiutato la creazione del gruppo.")]; });
    return;
  }
  NSDictionary *g = [WABinary child:node tag:@"group"]; if (!g || !Attr(g, @"id")) return;
  NSString *gid = GroupJid(Attr(g, @"id"));
  dispatch_async(dispatch_get_main_queue(), ^{ WAChat *c = [[WAStore shared] chatWithId:cid]; if (c) c.groupJid = gid; });
  [self applyGroupNode:g];
  LiveLog([NSString stringWithFormat:@"group created: %@", gid]);
}

- (void)groupParticipantOp:(NSString *)op phones:(NSArray *)phones group:(NSString *)gjid {
  NSArray *ps = [phones copy];
  [self onConn:^{
    NSMutableArray *users = [NSMutableArray array];
    for (NSString *p in ps) [users addObject:[WABinary node:@"participant" attrs:[NSDictionary dictionaryWithObject:DevJid(p, 0, @"s.whatsapp.net") forKey:@"jid"] content:nil]];
    NSString *iid = [self newId];
    [_pending setObject:[@"gop:" stringByAppendingString:gjid] forKey:iid];
    [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", gjid, @"to", @"set", @"type", @"w:g2", @"xmlns", nil] content:[NSArray arrayWithObject:[WABinary node:op attrs:nil content:users]]]];
  }];
}
- (void)groupAdd:(NSArray *)phones to:(NSString *)gjid { [self groupParticipantOp:@"add" phones:phones group:gjid]; }
- (void)groupRemove:(NSArray *)phones from:(NSString *)gjid { [self groupParticipantOp:@"remove" phones:phones group:gjid]; }
- (void)refreshGroup:(NSString *)gjid { [self onConn:^{ [self fetchGroupInfo:gjid for:nil]; }]; }

- (void)groupLeave:(NSString *)gjid {
  [self onConn:^{
    NSString *iid = [self newId];
    [_pending setObject:[@"gleave:" stringByAppendingString:gjid] forKey:iid];
    NSDictionary *lv = [WABinary node:@"leave" attrs:nil content:[NSArray arrayWithObject:[WABinary node:@"group" attrs:[NSDictionary dictionaryWithObject:gjid forKey:@"id"] content:nil]]];
    [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"g.us", @"to", @"set", @"type", @"w:g2", @"xmlns", nil] content:[NSArray arrayWithObject:lv]]];
  }];
}
- (void)handleGroupLeft:(NSDictionary *)node group:(NSString *)gjid {
  if ([Attr(node, @"type") isEqualToString:@"error"]) { dispatch_async(dispatch_get_main_queue(), ^{ [WAUI alert:WAT(@"Impossibile uscire dal gruppo.")]; }); return; }
  [_groupParts removeObjectForKey:gjid]; [sDevCache removeObjectForKey:[@"g:" stringByAppendingString:gjid]];
  dispatch_async(dispatch_get_main_queue(), ^{ WAChat *c = [[WAStore shared] chatForGroupJid:gjid create:NO]; if (c) [[WAStore shared] removeChat:c]; });
  LiveLog(@"left the group");
}

#pragma mark profile pictures

- (void)queueMissingPictures {
  dispatch_async(dispatch_get_main_queue(), ^{
    NSMutableArray *jids = [NSMutableArray array];
    NSString *mine = [WASettings string:@"wa_myphone" def:@""];
    if ([mine length] && ![WAStore personPhotoForPhone:mine]) [jids addObject:[mine stringByAppendingString:@"@s.whatsapp.net"]];
    for (WAChat *c in [WAStore shared].chats) {
      if (c.groupPhoto) continue;
      if (c.isGroup && [c.groupJid length]) [jids addObject:c.groupJid];
      else if (!c.isGroup && [c.phone length]) [jids addObject:[c.phone stringByAppendingString:@"@s.whatsapp.net"]];
      if ([jids count] >= 60) break;
    }
    // No periodic re-checks of pictures we already have, and no pictures of group members we have no chat with:
    // asking the server for hundreds of profile pictures is exactly what WhatsApp calls scraping.
    NSMutableDictionary *tried = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"wa_picTried"]];
    double now = [[NSDate date] timeIntervalSince1970];
    NSMutableArray *fresh = [NSMutableArray array];
    for (NSString *j in jids) if (now - [[tried objectForKey:j] doubleValue] > 7 * 86400 && [fresh count] < 30) { [fresh addObject:j]; [tried setObject:[NSNumber numberWithDouble:now] forKey:j]; }
    if ([tried count] > 2000) [tried removeAllObjects];
    [[NSUserDefaults standardUserDefaults] setObject:tried forKey:@"wa_picTried"];
    [self onConn:^{ for (NSString *j in fresh) if (![_picQueue containsObject:j]) [_picQueue addObject:j]; }];
  });
}

- (void)requestPicture:(NSString *)jid {
  NSString *iid = [self newId];
  [_pending setObject:[@"pic:" stringByAppendingString:jid] forKey:iid];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"w:profile:picture", @"xmlns", jid, @"target", nil]
    content:[NSArray arrayWithObject:[WABinary node:@"picture" attrs:[NSDictionary dictionaryWithObjectsAndKeys:@"image", @"type", @"url", @"query", nil] content:nil]]]];
}

- (void)handlePicReply:(NSDictionary *)node jid:(NSString *)jid {
  static NSMutableDictionary *tries; if (!tries) tries = [NSMutableDictionary dictionary];
  if ([Attr(node, @"type") isEqualToString:@"error"]) {                      // 401/404 = no picture or hidden; anything else (busy, rate limit, timeout) is retried
    NSString *code = Attr([WABinary child:node tag:@"error"], @"code");
    int n = [[tries objectForKey:jid] intValue];
    if (([code isEqualToString:@"401"] || [code isEqualToString:@"404"] || [code isEqualToString:@"403"]) && [jid rangeOfString:@"@g.us"].location == NSNotFound) {
      NSString *ph = UserOf(jid);                                              // the contact blocked us / hid or removed the picture: it disappears here too
      dispatch_async(dispatch_get_main_queue(), ^{ [[WAStore shared] clearPhotoForPhone:ph]; });
    }
    if (![code isEqualToString:@"401"] && ![code isEqualToString:@"404"] && ![code isEqualToString:@"403"] && n < 3) {
      [tries setObject:[NSNumber numberWithInt:n + 1] forKey:jid];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self onConn:^{ if (![_picQueue containsObject:jid]) [_picQueue addObject:jid]; }]; });
    }
    return;
  }
  NSString *url = Attr([WABinary child:node tag:@"picture"], @"url"); if (![url length]) return;
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    NSHTTPURLResponse *resp = nil; NSData *d = [NSURLConnection sendSynchronousRequest:rq returningResponse:&resp error:NULL];
    UIImage *im = (d && [resp statusCode] == 200) ? [UIImage imageWithData:d] : nil;
    if (!im) {                                                                // download failed: try again later
      int n = [[tries objectForKey:jid] intValue];
      if (n < 3) { [self onConn:^{ [tries setObject:[NSNumber numberWithInt:n + 1] forKey:jid]; if (![_picQueue containsObject:jid]) [_picQueue addObject:jid]; }]; }
      return;
    }
    UIImage *im160 = (im.size.width <= 640 && im.size.height <= 640) ? im : [WAUI scaled:im max:640]; if (!im160) im160 = im;     // the full picture (lists scale it down themselves)
    dispatch_async(dispatch_get_main_queue(), ^{
      BOOL grp = [jid rangeOfString:@"@g.us"].location != NSNotFound;
      UIImage *im = im160;
      if (!grp) [WAStore setPersonPhoto:im forPhone:UserOf(jid)];
      WAChat *c = grp ? [[WAStore shared] chatForGroupJid:jid create:NO] : [[WAStore shared] chatForPhone:UserOf(jid) create:NO];
      if (c) [[WAStore shared] setPhoto:im forChat:c]; else [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
    });
  });
}

#pragma mark blocking

- (void)blockUser:(NSString *)phone block:(BOOL)b {
  if (![phone length]) return;
  NSString *jid = [phone stringByAppendingString:@"@s.whatsapp.net"];
  [self onConn:^{
    NSString *iid = [self newId];
    [_pending setObject:@"block" forKey:iid];
    [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"set", @"type", @"blocklist", @"xmlns", nil]
      content:[NSArray arrayWithObject:[WABinary node:@"item" attrs:[NSDictionary dictionaryWithObjectsAndKeys:(b ? @"block" : @"unblock"), @"action", jid, @"jid", nil] content:nil]]]];
    LiveLog([NSString stringWithFormat:@"block: %@ %@ sent", b ? @"block" : @"unblock", phone]);
  }];
}

- (void)fetchBlocklist {
  NSString *iid = [self newId];
  [_pending setObject:@"blist" forKey:iid];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"blocklist", @"xmlns", nil] content:nil]];
}

- (void)handleBlocklist:(NSDictionary *)node {
  if ([Attr(node, @"type") isEqualToString:@"error"]) { LiveLog([NSString stringWithFormat:@"block list: error %@", Attr([WABinary child:node tag:@"error"], @"code")]); return; }
  NSDictionary *list = [WABinary child:node tag:@"list"]; if (!list) list = node;
  NSMutableArray *ph = [NSMutableArray array];
  for (NSDictionary *it in [WABinary children:list tag:@"item"]) {
    NSString *j = Attr(it, @"pn_jid"); if (![j length]) j = Attr(it, @"jid");
    if ([j rangeOfString:@"@lid"].location != NSNotFound && ![Attr(it, @"pn_jid") length]) continue;     // only a LID, no number: cannot be matched to a chat
    NSString *u = UserOf(j); if ([u length] && ![ph containsObject:u]) [ph addObject:u];
  }
  LiveLog([NSString stringWithFormat:@"block list: %lu contacts", (unsigned long)[ph count]]);
  dispatch_async(dispatch_get_main_queue(), ^{ [WASettings replaceBlockedPhones:ph]; });
}

#pragma mark sending (1:1 text)

// Message ids exactly like WhatsApp Web / whatsmeow's GenerateMessageID (V2): "3EB0" + the first 9 bytes (18 hex digits)
// of SHA-256(8-byte big-endian unix time | own number + "@c.us" | 16 random bytes). 22 characters, as every web client sends.
+ (NSString *)newMessageId {
  NSMutableData *d = [NSMutableData data];
  uint64_t t = (uint64_t)[[NSDate date] timeIntervalSince1970]; uint8_t tb[8]; int i;
  for (i = 0; i < 8; i++) tb[i] = (uint8_t)(t >> (8 * (7 - i)));
  [d appendBytes:tb length:8];
  NSString *me = [[NSUserDefaults standardUserDefaults] stringForKey:@"wa_myphone"];
  if ([me length]) [d appendData:[[me stringByAppendingString:@"@c.us"] dataUsingEncoding:NSUTF8StringEncoding]];
  uint8_t r[16]; RandBytes(r, 16); [d appendBytes:r length:16];
  uint8_t h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256([d bytes], (CC_LONG)[d length], h);
  NSMutableString *s = [NSMutableString stringWithString:@"3EB0"];
  for (i = 0; i < 9; i++) [s appendFormat:@"%02X", h[i]];
  return s;
}

+ (NSString *)recipientUserForChatName:(NSString *)name {
  if (![name length]) return nil;
  NSString *raw = name;
  if (![name hasPrefix:@"+"]) {
    raw = nil;
    for (NSDictionary *d in [WAContacts cached]) if ([[d objectForKey:@"name"] isEqualToString:name]) { raw = [d objectForKey:@"phone"]; break; }
    if (![raw length]) return nil;
  }
  BOOL plus = [raw rangeOfString:@"+"].location != NSNotFound;
  NSMutableString *dg = [NSMutableString string]; NSUInteger i;
  for (i = 0; i < [raw length]; i++) { unichar ch = [raw characterAtIndex:i]; if (ch >= '0' && ch <= '9') [dg appendFormat:@"%C", ch]; }
  if (plus) return [dg length] >= 8 ? dg : nil;
  if ([dg hasPrefix:@"00"]) return [dg length] >= 10 ? [dg substringFromIndex:2] : nil;
  NSString *me = sMyUserForNumbers;                       // national number: borrow our own country code (Italy: 39)
  if ([me hasPrefix:@"39"] && [dg length] >= 8 && [dg length] <= 11) return [@"39" stringByAppendingString:dg];
  return [dg length] >= 11 ? dg : nil;
}

static void (^sLdevCb)(NSArray *, NSString *) = nil;
static void (^sLdrmCb)(BOOL) = nil;

- (BOOL)publishStatusImage:(NSData *)jpg width:(int)w height:(int)h caption:(NSString *)cap msgId:(NSString *)mid recipients:(NSArray *)phones {
  if (![jpg length] || ![mid length] || ![phones count]) return NO;
  NSMutableArray *jids = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
  for (NSString *p in phones) { if ([p length] < 5 || [seen containsObject:p]) continue; [seen addObject:p]; [jids addObject:[p stringByAppendingString:@"@s.whatsapp.net"]]; }
  if (![jids count]) return NO;
  NSMutableDictionary *md = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"image", @"kind", jpg, @"data", @"image/jpeg", @"mime", [NSNumber numberWithInt:w], @"width", [NSNumber numberWithInt:h], @"height", nil];
  if ([cap length]) [md setObject:cap forKey:@"caption"];
  LiveLog([NSString stringWithFormat:@"status: publishing to %lu contacts", (unsigned long)[jids count]]);
  [[NSUserDefaults standardUserDefaults] setObject:jids forKey:@"wa_status_parts"];
  [_outLock lock]; sStatusParts = [jids copy]; [_outLock unlock];     // read by the send ladder; never dispatch_sync on _q from the UI thread
  return [self sendMedia:md toUser:nil group:@"status@broadcast" msgId:mid];
}
- (BOOL)revokeStatusId:(NSString *)orig {
  if (![orig length]) return NO;
  NSArray *saved = [[NSUserDefaults standardUserDefaults] objectForKey:@"wa_status_parts"];
  [_outLock lock]; if (![sStatusParts count] && [saved count]) sStatusParts = [saved copy]; [_outLock unlock];
  PBW *key = [PBW new]; [key string:1 value:@"status@broadcast"]; [key bool:2 value:YES]; [key string:3 value:orig];
  PBW *pm = [PBW new]; [pm message:1 msg:key]; [pm uint:2 value:0];
  PBW *msg = [PBW new]; [msg message:12 msg:pm];
  NSString *mid = [WAPairing newMessageId];
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:msg->d, @"plain", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", @"7", @"edit", @"status@broadcast", @"group", nil];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  LiveLog([NSString stringWithFormat:@"revoke of status %@ queued", orig]);
  return _loggedIn || _running;
}
- (int)myDeviceId {
  NSRange co = [_jid rangeOfString:@":"], at = [_jid rangeOfString:@"@"];
  if (co.location != NSNotFound && co.location < at.location) return [[_jid substringWithRange:NSMakeRange(co.location + 1, at.location - co.location - 1)] intValue];
  return 0;
}
- (void)fetchLinkedDevices:(void (^)(NSArray *, NSString *))cb {
  NSString *me = UserOf(_jid); if (![me length]) { if (cb) cb(nil, WAT(@"Non sei collegato.")); return; }
  NSString *iid = [self newId];
  sLdevCb = [cb copy];
  NSDictionary *us = [WABinary node:@"usync" attrs:[NSDictionary dictionaryWithObjectsAndKeys:[self newId], @"sid", @"query", @"mode", @"true", @"last", @"0", @"index", @"message", @"context", nil]
    content:[NSArray arrayWithObjects:
      [WABinary node:@"query" attrs:nil content:[NSArray arrayWithObject:[WABinary node:@"devices" attrs:[NSDictionary dictionaryWithObject:@"2" forKey:@"version"] content:nil]]],
      [WABinary node:@"list" attrs:nil content:[NSArray arrayWithObject:[WABinary node:@"user" attrs:[NSDictionary dictionaryWithObject:DevJid(me, 0, @"s.whatsapp.net") forKey:@"jid"] content:nil]]], nil]];
  [_pending setObject:@"ldev" forKey:iid];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"usync", @"xmlns", nil] content:[NSArray arrayWithObject:us]]];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (sLdevCb) { void (^f)(NSArray *, NSString *) = sLdevCb; sLdevCb = nil; f(nil, WAT(@"Nessuna risposta dal server (sei online?).")); }
  });
}
- (void)removeLinkedDevice:(int)dev completion:(void (^)(BOOL))cb {
  NSString *me = UserOf(_jid); NSString *iid = [self newId];
  sLdrmCb = [cb copy];
  NSDictionary *rm = [WABinary node:@"remove-companion-device" attrs:[NSDictionary dictionaryWithObjectsAndKeys:DevJid(me, dev, @"s.whatsapp.net"), @"jid", @"user_initiated", @"reason", nil] content:nil];
  [_pending setObject:@"ldrm" forKey:iid];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"set", @"type", @"md", @"xmlns", nil] content:[NSArray arrayWithObject:rm]]];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (sLdrmCb) { void (^f)(BOOL) = sLdrmCb; sLdrmCb = nil; f(NO); }
  });
}
- (void)handleLinkedReply:(NSDictionary *)node kind:(NSString *)kind {
  BOOL err = [Attr(node, @"type") isEqualToString:@"error"];
  if ([kind isEqualToString:@"ldrm"]) { if (sLdrmCb) { void (^f)(BOOL) = sLdrmCb; sLdrmCb = nil; f(!err); } LiveLog(err ? @"devices: removal REFUSED" : @"devices: removed"); return; }
  if (!sLdevCb) return;
  void (^f)(NSArray *, NSString *) = sLdevCb; sLdevCb = nil;
  if (err) { f(nil, WAT(@"Il server ha rifiutato la richiesta.")); return; }
  NSMutableArray *out = [NSMutableArray array]; int mine = [self myDeviceId];
  NSDictionary *us = [WABinary child:node tag:@"usync"], *list = [WABinary child:us tag:@"list"];
  for (NSDictionary *u in [WABinary children:list tag:@"user"]) {
    NSDictionary *dl = [WABinary child:[WABinary child:u tag:@"devices"] tag:@"device-list"];
    for (NSDictionary *d in [WABinary children:dl tag:@"device"]) {
      if ([Attr(d, @"is_hosted") isEqualToString:@"true"]) continue;
      int dev = [Attr(d, @"id") intValue];
      [out addObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithInt:dev], @"id", [NSNumber numberWithBool:dev == mine], @"me", nil]];
    }
  }
  LiveLog([NSString stringWithFormat:@"linked devices: %lu", (unsigned long)[out count]]);
  f(out, nil);
}

- (NSData *)quotedPlain:(NSString *)text quote:(NSDictionary *)q {
  NSString *part = [q objectForKey:@"part"];
  BOOL fm = [[q objectForKey:@"fromMe"] boolValue], st = [[q objectForKey:@"status"] boolValue];
  NSString *pj = fm ? [UserOf(_jid) stringByAppendingString:@"@s.whatsapp.net"] : ([part length] ? [part stringByAppendingString:@"@s.whatsapp.net"] : nil);
  PBW *qm = [PBW new]; [qm bytes:1 data:[([q objectForKey:@"text"] ? [q objectForKey:@"text"] : @"") dataUsingEncoding:NSUTF8StringEncoding]];
  PBW *ctx = [PBW new];
  [ctx string:1 value:[q objectForKey:@"id"]];
  if (pj) [ctx string:2 value:pj];
  [ctx message:3 msg:qm];
  if (st) [ctx string:4 value:@"status@broadcast"];
  PBW *ext = [PBW new]; [ext string:1 value:text]; [ext message:17 msg:ctx];
  PBW *msg = [PBW new]; [msg message:6 msg:ext];
  return msg->d;
}

- (BOOL)sendText:(NSString *)text toUser:(NSString *)user msgId:(NSString *)mid { return [self sendText:text toUser:user msgId:mid quote:nil]; }
- (BOOL)sendText:(NSString *)text toUser:(NSString *)user msgId:(NSString *)mid quote:(NSDictionary *)q {
  if (![text length] || ![user length] || ![mid length]) return NO;
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:text, @"text", user, @"user", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", nil];
  if (q) [job setObject:[self quotedPlain:text quote:q] forKey:@"plain"];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  LiveLog([NSString stringWithFormat:@"message %@ queued for +%@", mid, user]);
  return _loggedIn || _running;
}

static NSDictionary *EncAttrs(NSString *type, NSString *mediatype) {
  NSMutableDictionary *a = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"2", @"v", type, @"type", nil];
  if ([mediatype length]) [a setObject:mediatype forKey:@"mediatype"];
  return a;
}
// Official clients mark reactions, poll votes and edits with decrypt-fail="hide" (a receiver that cannot decrypt them must stay silent).
static NSDictionary *EncAttrsJ(NSString *type, NSString *mediatype, NSDictionary *job) {
  NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary:EncAttrs(type, mediatype)];
  NSString *st = [job objectForKey:@"stype"];
  if ([st isEqualToString:@"reaction"] || [[job objectForKey:@"polltype"] isEqualToString:@"vote"] || [job objectForKey:@"edit"]) [a setObject:@"hide" forKey:@"decrypt-fail"];
  return a;
}

- (BOOL)queuePoll:(NSData *)plain type:(NSString *)pt toUser:(NSString *)user group:(NSString *)gjid msgId:(NSString *)mid {
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:plain, @"plain", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", @"poll", @"stype", pt, @"polltype", nil];
  if ([gjid length]) [job setObject:gjid forKey:@"group"]; else [job setObject:user forKey:@"user"];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  LiveLog([NSString stringWithFormat:@"poll (%@) %@ queued", pt, mid]);
  return _loggedIn || _running;
}
- (BOOL)sendMedia:(NSDictionary *)media toUser:(NSString *)user group:(NSString *)gjid msgId:(NSString *)mid {
  if (!media || ![mid length] || (![user length] && ![gjid length])) return NO;
  NSString *mk = [media objectForKey:@"kind"];
  if ([mk isEqualToString:@"poll"]) {
    PBW *pm = [PBW new]; [pm string:2 value:[media objectForKey:@"name"]];
    NSArray *opts = [media objectForKey:@"options"]; NSUInteger oi;
    for (oi = 0; oi < [opts count]; oi++) { PBW *o = [PBW new]; [o string:1 value:[opts objectAtIndex:oi]]; [pm message:3 msg:o]; }
    [pm uint:4 value:1];
    NSData *sec = [media objectForKey:@"secret"];
    if ([sec length] != 32) { uint8_t rs[32]; RandBytes(rs, 32); sec = [NSData dataWithBytes:rs length:32]; }
    PBW *mci = [PBW new]; [mci bytes:3 data:sec];
    PBW *msg = [PBW new]; [msg message:49 msg:pm]; [msg message:35 msg:mci];
    return [self queuePoll:msg->d type:@"creation" toUser:user group:gjid msgId:mid];
  }
  if ([mk isEqualToString:@"location"]) {
    PBW *loc = [PBW new]; [loc double:1 value:[[media objectForKey:@"lat"] doubleValue]]; [loc double:2 value:[[media objectForKey:@"lon"] doubleValue]];
    PBW *msg = [PBW new]; [msg message:5 msg:loc];
    return [self sendPlain:msg->d toUser:user group:gjid msgId:mid mediaType:@"location"];
  }
  if ([mk isEqualToString:@"contact"]) {
    NSString *nm = [media objectForKey:@"name"], *ph = [[media objectForKey:@"phone"] stringByReplacingOccurrencesOfString:@"+" withString:@""];
    NSMutableString *dg = [NSMutableString string]; NSUInteger i; for (i = 0; i < [ph length]; i++) { unichar ch = [ph characterAtIndex:i]; if (ch >= '0' && ch <= '9') [dg appendFormat:@"%C", ch]; }
    NSString *vc = [NSString stringWithFormat:@"BEGIN:VCARD\nVERSION:3.0\nN:;%@;;;\nFN:%@\nTEL;type=CELL;type=VOICE;waid=%@:+%@\nEND:VCARD", nm, nm, dg, dg];
    PBW *c = [PBW new]; [c string:1 value:nm]; [c string:16 value:vc];
    PBW *msg = [PBW new]; [msg message:4 msg:c];
    return [self sendPlain:msg->d toUser:user group:gjid msgId:mid mediaType:@"vcard"];
  }
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:media, @"media", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", @"media", @"stype",
    ([[media objectForKey:@"kind"] isEqualToString:@"audio"] ? @"ptt" : ([[media objectForKey:@"kind"] isEqualToString:@"video"] ? @"video" : ([[media objectForKey:@"kind"] isEqualToString:@"sticker"] ? @"sticker" : ([[media objectForKey:@"kind"] isEqualToString:@"document"] ? @"document" : @"image")))), @"mediatype", nil];
  if ([gjid length]) [job setObject:gjid forKey:@"group"]; else [job setObject:user forKey:@"user"];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  LiveLog([NSString stringWithFormat:@"media %@ (%@, %lu bytes) queued", mid, [media objectForKey:@"kind"], (unsigned long)[[media objectForKey:@"data"] length]]);
  return _loggedIn || _running;
}

// Reply of the media_conn iq: encrypt + upload on a background queue, then re-queue the job with the finished Message.
- (void)jobGotMediaConn:(NSDictionary *)node job:(NSMutableDictionary *)job {
  NSDictionary *mc = [WABinary child:node tag:@"media_conn"];
  NSString *auth = Attr(mc, @"auth"), *host = nil;
  for (NSDictionary *h in [WABinary children:mc tag:@"host"]) { host = Attr(h, @"hostname"); if ([host length]) break; }
  if (![auth length] || ![host length]) { [self failJob:job why:WAT(@"server di upload media non disponibile")]; return; }
  NSMutableDictionary *snap = [NSMutableDictionary dictionaryWithDictionary:job];
  [_jobs removeObjectForKey:[job objectForKey:@"mid"]];
  LiveLog([NSString stringWithFormat:@"media: uploading to %@", host]);
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    NSDictionary *mi = [snap objectForKey:@"media"]; NSString *kind = [mi objectForKey:@"kind"]; NSData *data = [mi objectForKey:@"data"];
    uint8_t mk[32]; RandBytes(mk, 32); NSData *mediaKey = [NSData dataWithBytes:mk length:32];
    NSString *wk = [kind isEqualToString:@"sticker"] ? @"image" : kind;       // stickers use the image keys and the image upload path
    NSData *enc = [WAMedia encrypt:data mediaKey:mediaKey kind:wk];
    NSString *err = nil; NSDictionary *up = nil;
    if (!enc) err = WAT(@"cifratura del media fallita");
    else up = [WAMedia upload:enc kind:wk encSha:[WAMedia sha256:enc] host:host auth:auth error:&err];
    if (!up) { [snap setObject:(err ? err : WAT(@"upload fallito")) forKey:@"upErr"]; }
    else {
      NSData *fsha = [WAMedia sha256:data], *esha = [WAMedia sha256:enc]; uint64_t now = (uint64_t)(uint32_t)[[NSDate date] timeIntervalSince1970];   // 32-bit conversion: armv6/7 has no 64-bit double helper
      PBW *x = [PBW new];
      if ([kind isEqualToString:@"audio"]) {
        [x string:1 value:[up objectForKey:@"url"]]; [x string:2 value:([mi objectForKey:@"mime"] ? [mi objectForKey:@"mime"] : @"audio/ogg; codecs=opus")]; [x bytes:3 data:fsha]; [x uint:4 value:[data length]];
        [x uint:5 value:[[mi objectForKey:@"seconds"] intValue]]; [x bool:6 value:YES]; [x bytes:7 data:mediaKey]; [x bytes:8 data:esha];
        [x string:9 value:[up objectForKey:@"directPath"]]; [x uint:10 value:now];
        PBW *msg = [PBW new];
        if ([[mi objectForKey:@"viewOnce"] boolValue]) { [x bool:21 value:YES]; PBW *inner = [PBW new]; [inner message:8 msg:x]; PBW *vo = [PBW new]; [vo message:1 msg:inner]; [msg message:37 msg:vo]; }
        else [msg message:8 msg:x];
        [snap setObject:msg->d forKey:@"plain"];
      } else if ([kind isEqualToString:@"video"]) {
        [x string:1 value:[up objectForKey:@"url"]]; [x string:2 value:@"video/mp4"]; [x bytes:3 data:fsha]; [x uint:4 value:[data length]];
        [x uint:5 value:[[mi objectForKey:@"seconds"] intValue]]; [x bytes:6 data:mediaKey];
        [x uint:9 value:[[mi objectForKey:@"height"] intValue]]; [x uint:10 value:[[mi objectForKey:@"width"] intValue]];
        [x bytes:11 data:esha]; [x string:13 value:[up objectForKey:@"directPath"]]; [x uint:14 value:now];
        if ([[mi objectForKey:@"thumb"] length]) [x bytes:16 data:[mi objectForKey:@"thumb"]];
        PBW *msg = [PBW new]; [msg message:9 msg:x]; [snap setObject:msg->d forKey:@"plain"];
      } else if ([kind isEqualToString:@"sticker"]) {
        // StickerMessage: 1 url, 2 fileSha256, 3 fileEncSha256, 4 mediaKey, 5 mimetype, 6 height, 7 width, 8 directPath, 9 fileLength, 10 mediaKeyTimestamp, 13 isAnimated
        [x string:1 value:[up objectForKey:@"url"]]; [x bytes:2 data:fsha]; [x bytes:3 data:esha]; [x bytes:4 data:mediaKey]; [x string:5 value:@"image/webp"];
        [x uint:6 value:[[mi objectForKey:@"height"] intValue]]; [x uint:7 value:[[mi objectForKey:@"width"] intValue]];
        [x string:8 value:[up objectForKey:@"directPath"]]; [x uint:9 value:[data length]]; [x uint:10 value:now];
        if ([[mi objectForKey:@"animated"] boolValue]) [x bool:13 value:YES];
        PBW *msg = [PBW new]; [msg message:26 msg:x]; [snap setObject:msg->d forKey:@"plain"];
      } else if ([kind isEqualToString:@"document"]) {
        // DocumentMessage: 1 url, 2 mimetype, 3 title, 4 fileSha256, 5 fileLength, 7 mediaKey, 8 fileName, 9 fileEncSha256, 10 directPath, 11 mediaKeyTimestamp
        NSString *dn = [mi objectForKey:@"name"] ? [mi objectForKey:@"name"] : @"file";
        [x string:1 value:[up objectForKey:@"url"]]; [x string:2 value:([mi objectForKey:@"mime"] ? [mi objectForKey:@"mime"] : @"application/octet-stream")]; [x string:3 value:dn];
        [x bytes:4 data:fsha]; [x uint:5 value:[data length]]; [x bytes:7 data:mediaKey]; [x string:8 value:dn]; [x bytes:9 data:esha];
        [x string:10 value:[up objectForKey:@"directPath"]]; [x uint:11 value:now];
        PBW *msg = [PBW new]; [msg message:7 msg:x]; [snap setObject:msg->d forKey:@"plain"];
      } else {
        [x string:1 value:[up objectForKey:@"url"]]; [x string:2 value:@"image/jpeg"]; [x bytes:4 data:fsha]; [x uint:5 value:[data length]];
        [x uint:6 value:[[mi objectForKey:@"height"] intValue]]; [x uint:7 value:[[mi objectForKey:@"width"] intValue]];
        [x bytes:8 data:mediaKey]; [x bytes:9 data:esha]; [x string:11 value:[up objectForKey:@"directPath"]]; [x uint:12 value:now];
        if ([[mi objectForKey:@"thumb"] length]) [x bytes:16 data:[mi objectForKey:@"thumb"]];
        PBW *msg = [PBW new]; [msg message:3 msg:x]; [snap setObject:msg->d forKey:@"plain"];
      }
      [snap removeObjectForKey:@"media"];
      [snap setObject:[NSDate date] forKey:@"t0"]; [snap setObject:[NSNumber numberWithInt:0] forKey:@"stage"];
      LiveLog(@"media uploaded, sending the message");
    }
    [self->_outLock lock]; [self->_outbox addObject:snap]; [self->_outLock unlock];
  });
}

- (BOOL)sendText:(NSString *)text toGroup:(NSString *)gjid msgId:(NSString *)mid { return [self sendText:text toGroup:gjid msgId:mid quote:nil]; }
- (BOOL)sendText:(NSString *)text toGroup:(NSString *)gjid msgId:(NSString *)mid quote:(NSDictionary *)q {
  if (![text length] || ![gjid length] || ![mid length]) return NO;
  NSMutableDictionary *job = [NSMutableDictionary dictionaryWithObjectsAndKeys:text, @"text", gjid, @"group", mid, @"mid", [NSNumber numberWithInt:0], @"stage", [NSDate date], @"t0", nil];
  if (q) [job setObject:[self quotedPlain:text quote:q] forKey:@"plain"];
  [_outLock lock]; [_outbox addObject:job]; [_outLock unlock];
  LiveLog([NSString stringWithFormat:@"message %@ queued for group %@", mid, gjid]);
  return _loggedIn || _running;
}

- (void)failJob:(NSMutableDictionary *)job why:(NSString *)why {
  NSString *mid = [job objectForKey:@"mid"];
  LiveLog([NSString stringWithFormat:@"INVIO FALLITO %@: %@", mid, why]);
  [_jobs removeObjectForKey:mid];
  dispatch_async(dispatch_get_main_queue(), ^{
    static NSDate *last;
    if (last && [[NSDate date] timeIntervalSinceDate:last] < 8) return;
    last = [NSDate date];
    [WAUI alert:[NSString stringWithFormat:WAT(@"Invio non riuscito: %@"), why]];
  });
}

- (NSString *)attrSummary:(NSDictionary *)n {
  NSDictionary *a = [n objectForKey:@"attrs"]; if (![a count]) return @"-";
  NSMutableArray *p = [NSMutableArray array];
  for (NSString *k in [[a allKeys] sortedArrayUsingSelector:@selector(compare:)]) [p addObject:[NSString stringWithFormat:@"%@=%@", k, [a objectForKey:k]]];
  return [p componentsJoinedByString:@" "];
}
- (void)onConn:(void (^)(void))blk { [_outLock lock]; [_tasks addObject:[blk copy]]; [_outLock unlock]; }

- (void)pumpOutbox {
  if (_syncStart) {
    { static NSTimeInterval lastCk = 0; NSTimeInterval nt = [[NSDate date] timeIntervalSince1970];        // checkpoint: during a long history import the chats are saved every 25 s, so a freeze or a kill does not lose them
      if (nt - lastCk > 25) { lastCk = nt; dispatch_async(dispatch_get_main_queue(), ^{ WAStore *cs = [WAStore shared]; if (cs.syncing && [cs.chats count]) [cs saveNow]; }); } }
    NSTimeInterval since = -[(_lastHist ? _lastHist : _syncStart) timeIntervalSinceNow], total = -[_syncStart timeIntervalSinceNow];
    if ((_lastHist && since > 12) || (!_lastHist && since > 25) || total > 150) {
      _syncStart = nil;
      dispatch_async(dispatch_get_main_queue(), ^{ WAStore *st = [WAStore shared]; LiveLog(@"sync finished: saving the chats"); [st saveNow]; st.syncing = NO; st.hideWhileSync = NO; st.syncText = nil; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [st mergeAliasChats]; LiveLog(@"sync finished: chats merged"); }); [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil]; });
      LiveLog(@"sync complete");
    }
  }
  [_outLock lock]; NSArray *fresh = [_outbox copy]; [_outbox removeAllObjects]; NSArray *tasks = [_tasks copy]; [_tasks removeAllObjects]; [_outLock unlock];
  for (dispatch_block_t t in tasks) t();
  { static CFAbsoluteTime lastPic = 0; CFAbsoluteTime nowp = CFAbsoluteTimeGetCurrent();     // one picture request every 3 s at most
    if ([_picQueue count] && nowp - lastPic >= 3) { lastPic = nowp; NSString *pj = [_picQueue objectAtIndex:0]; [_picQueue removeObjectAtIndex:0]; [self requestPicture:pj]; } }
  for (NSMutableDictionary *job in fresh) { [_jobs setObject:job forKey:[job objectForKey:@"mid"]]; [self startJob:job]; }
  for (NSString *sk in [_sent allKeys]) {                       // delivered? if nobody confirms in 25 s, drop the session so the next message starts a fresh one
    NSMutableDictionary *rec = [_sent objectForKey:sk]; NSDate *sa = [rec objectForKey:@"sentAt"];
    if (!sa || [[rec objectForKey:@"stype"] isEqualToString:@"reaction"] || [[rec objectForKey:@"stype"] isEqualToString:@"poll"] || [rec objectForKey:@"recv"] || [rec objectForKey:@"wd"] || [[NSDate date] timeIntervalSinceDate:sa] < 25) continue;
    [rec setObject:[NSNumber numberWithBool:YES] forKey:@"wd"];
    LiveLog([NSString stringWithFormat:@"%@: no delivery receipt after 25 s (phone off or message not decrypted); resetting the sessions", sk]);
    if (![rec objectForKey:@"group"]) for (NSString *dj in [rec objectForKey:@"usedDevs"]) [[WASignal shared] forgetSession:dj];
    if ([rec objectForKey:@"devKey"]) [sDevCache removeObjectForKey:[rec objectForKey:@"devKey"]];
  }
  for (NSString *k in [_jobs allKeys]) {
    NSMutableDictionary *job = [_jobs objectForKey:k]; if (!job) continue;
    [self keyWatchdog:job];
    if ([[NSDate date] timeIntervalSinceDate:[job objectForKey:@"t0"]] > ([[job objectForKey:@"group"] isEqualToString:@"status@broadcast"] ? 240 : ([job objectForKey:@"media"] && ![job objectForKey:@"plain"] ? 240 : 45))) [self failJob:job why:WAT(@"timeout (il server non ha risposto)")];
  }
}

static NSString *DevJid(NSString *user, int dev, NSString *server) {
  return dev > 0 ? [NSString stringWithFormat:@"%@:%d@%@", user, dev, server] : [NSString stringWithFormat:@"%@@%@", user, server];
}

// stage 0 -> ask the server for the device lists of the recipient and of our own account
- (void)startJob:(NSMutableDictionary *)job {
  if (!_accKey) { [self failJob:job why:WAT(@"per inviare serve un nuovo collegamento: Me → Disconnetti, poi rifai il QR")]; return; }
  if ([job objectForKey:@"upErr"]) { [self failJob:job why:[job objectForKey:@"upErr"]]; return; }
  if ([job objectForKey:@"media"] && ![job objectForKey:@"plain"]) {
    NSString *mc = [self newId];
    [_pending setObject:[@"mc:" stringByAppendingString:[job objectForKey:@"mid"]] forKey:mc];
    [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:mc, @"id", @"s.whatsapp.net", @"to", @"set", @"type", @"w:m", @"xmlns", nil] content:[NSArray arrayWithObject:[WABinary node:@"media_conn" attrs:nil content:nil]]]];
    [job setObject:[NSNumber numberWithInt:1] forKey:@"stage"];
    LiveLog(@"media: asking for the upload server");
    return;
  }
  NSString *me = UserOf(_jid), *peer = [job objectForKey:@"user"];
  if ([peer length]) {                                                    // chat keyed by an own/known LID: use the real phone number
    NSString *ml = [[WASignal shared] lidAliasForUser:me], *rp = [[WASignal shared] userForLid:peer];
    if (ml && [ml isEqualToString:peer]) { peer = me; }
    else if (rp) { peer = rp; }
    if (![peer isEqualToString:[job objectForKey:@"user"]]) { [job setObject:peer forKey:@"user"]; LiveLog([NSString stringWithFormat:@"recipient %@ resolved to %@", [job objectForKey:@"user"], peer]); }
  }
  NSString *gj = [job objectForKey:@"group"];
  if ([gj isEqualToString:@"status@broadcast"]) { [_outLock lock]; NSArray *sp = sStatusParts; [_outLock unlock]; if ([sp count]) [_groupParts setObject:sp forKey:gj]; }
  if (gj && ![_groupParts objectForKey:gj]) { [self fetchGroupInfo:gj for:[job objectForKey:@"mid"]]; [job setObject:[NSNumber numberWithInt:1] forKey:@"stage"]; LiveLog(@"group: fetching the participants"); return; }
  { NSString *ck = gj ? [@"g:" stringByAppendingString:gj] : [@"u:" stringByAppendingString:(peer ? peer : @"")];
    NSDictionary *cached = [job objectForKey:@"fresh"] ? nil : WADevCached(ck);           // a resend with fresh keys always asks again
    if (cached) {
      LiveLog(@"devices: from the cache (no new query)");
      [job setObject:ck forKey:@"devKey"];
      if (gj) [self jobGotGroupDevices:cached job:job]; else [self jobGotDevices:cached job:job];
      return;
    }
    [job setObject:ck forKey:@"devKey"]; }
  NSString *iid = [self newId], *tag = [NSString stringWithFormat:@"usync:%@", [job objectForKey:@"mid"]];
  NSMutableArray *users = gj ? [NSMutableArray array] : [NSMutableArray arrayWithObject:[WABinary node:@"user" attrs:[NSDictionary dictionaryWithObject:DevJid(peer, 0, @"s.whatsapp.net") forKey:@"jid"] content:nil]];
  if (gj) {
    NSMutableSet *seen = [NSMutableSet set];
    for (NSString *pj in [_groupParts objectForKey:gj]) { NSString *u = UserOf(pj); if ([seen containsObject:u]) continue; [seen addObject:u]; [users addObject:[WABinary node:@"user" attrs:[NSDictionary dictionaryWithObject:DevJid(u, 0, @"s.whatsapp.net") forKey:@"jid"] content:nil]]; }
    if (![seen containsObject:me]) [users addObject:[WABinary node:@"user" attrs:[NSDictionary dictionaryWithObject:DevJid(me, 0, @"s.whatsapp.net") forKey:@"jid"] content:nil]];
  } else if (![me isEqualToString:peer]) [users addObject:[WABinary node:@"user" attrs:[NSDictionary dictionaryWithObject:DevJid(me, 0, @"s.whatsapp.net") forKey:@"jid"] content:nil]];
  NSDictionary *us = [WABinary node:@"usync" attrs:[NSDictionary dictionaryWithObjectsAndKeys:[self newId], @"sid", @"query", @"mode", @"true", @"last", @"0", @"index", @"message", @"context", nil]
    content:[NSArray arrayWithObjects:
      [WABinary node:@"query" attrs:nil content:[NSArray arrayWithObjects:[WABinary node:@"devices" attrs:[NSDictionary dictionaryWithObject:@"2" forKey:@"version"] content:nil], [WABinary node:@"lid" attrs:nil content:nil], nil]],
      [WABinary node:@"list" attrs:nil content:users], nil]];
  [_pending setObject:tag forKey:iid];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"usync", @"xmlns", nil] content:[NSArray arrayWithObject:us]]];
  [job setObject:[NSNumber numberWithInt:1] forKey:@"stage"];
  LiveLog([NSString stringWithFormat:@"sending %@: looking up the devices", [job objectForKey:@"mid"]]);
}

- (void)jobReply:(NSDictionary *)node kind:(NSString *)kind {
  NSString *mid = [kind substringFromIndex:[kind rangeOfString:@":"].location + 1];
  NSMutableDictionary *job = [_jobs objectForKey:mid]; if (!job) return;
  if ([Attr(node, @"type") isEqualToString:@"error"] && [kind hasPrefix:@"keys:"] && [[job objectForKey:@"stage"] intValue] == 2) {
    LiveLog([NSString stringWithFormat:@"keys: error %@", Attr([WABinary child:node tag:@"error"], @"code")]);
    int kw = [[job objectForKey:@"kwait"] intValue] - 1; [job setObject:[NSNumber numberWithInt:kw] forKey:@"kwait"];
    if (kw <= 0) [self finishJob:job];
    return;
  }
  if ([Attr(node, @"type") isEqualToString:@"error"]) {
    NSDictionary *er = [WABinary child:node tag:@"error"];
    [self failJob:job why:[NSString stringWithFormat:WAT(@"errore del server %@ (%@)"), Attr(er, @"code") ? Attr(er, @"code") : @"?", [kind hasPrefix:@"usync"] ? WAT(@"elenco dispositivi") : @"chiavi"]];
    return;
  }
  if ([kind hasPrefix:@"gjob:"]) { [self handleGroupInfo:node]; if ([_groupParts objectForKey:[job objectForKey:@"group"]]) [self startJob:job]; else [self failJob:job why:WAT(@"impossibile leggere i partecipanti del gruppo")]; return; }
  if ([kind hasPrefix:@"mc:"]) { [self jobGotMediaConn:node job:job]; return; }
  if ([kind hasPrefix:@"usync:"]) { WADevStore([job objectForKey:@"devKey"], node); if ([job objectForKey:@"group"]) [self jobGotGroupDevices:node job:job]; else [self jobGotDevices:node job:job]; } else [self jobGotKeys:node job:job];
}

- (void)jobGotGroupDevices:(NSDictionary *)node job:(NSMutableDictionary *)job {
  NSString *me = UserOf(_jid);
  int myDev = 0; { NSRange co = [_jid rangeOfString:@":"], at = [_jid rangeOfString:@"@"]; if (co.location != NSNotFound && co.location < at.location) myDev = [[_jid substringWithRange:NSMakeRange(co.location + 1, at.location - co.location - 1)] intValue]; }
  NSMutableArray *devs = [NSMutableArray array];
  NSDictionary *us = [WABinary child:node tag:@"usync"], *list = [WABinary child:us tag:@"list"];
  for (NSDictionary *u in [WABinary children:list tag:@"user"]) {
    NSString *ju = UserOf(Attr(u, @"jid"));
    { NSString *lv = Attr([WABinary child:u tag:@"lid"], @"val"); if ([lv length] && [lv rangeOfString:@"@lid"].location != NSNotFound) [[WASignal shared] setLidAlias:UserOf(lv) forUser:ju]; }
    NSString *lid = [[WASignal shared] lidAliasForUser:ju];
    NSDictionary *dl = [WABinary child:[WABinary child:u tag:@"devices"] tag:@"device-list"];
    for (NSDictionary *d in [WABinary children:dl tag:@"device"]) {
      if ([Attr(d, @"is_hosted") isEqualToString:@"true"]) continue;
      int dev = [Attr(d, @"id") intValue];
      if ([ju isEqualToString:me] && dev == myDev) continue;
      [devs addObject:(lid ? DevJid(lid, dev, @"lid") : DevJid(ju, dev, @"s.whatsapp.net"))];
    }
  }
  if (![devs count]) { [self failJob:job why:WAT(@"gruppo senza dispositivi raggiungibili")]; return; }
  [job setObject:devs forKey:@"peerDevs"]; [job setObject:[NSArray array] forKey:@"myDevs"];
  NSMutableArray *need = [NSMutableArray array];
  for (NSString *j in devs) if (![[WASignal shared] group:[job objectForKey:@"group"] alreadySentKeyTo:j] && ![[WASignal shared] hasSessionWith:j]) [need addObject:j];
  LiveLog([NSString stringWithFormat:@"group: %lu devices, %lu without a session", (unsigned long)[devs count], (unsigned long)[need count]]);
  if (![need count]) { [self finishJob:job]; return; }
  [self requestKeys:need job:job];
}

- (void)finishGroupJob:(NSMutableDictionary *)job {
  NSString *gid = [job objectForKey:@"group"], *mid = [job objectForKey:@"mid"];
  NSData *plain = [job objectForKey:@"plain"] ? [job objectForKey:@"plain"] : MsgConversation([job objectForKey:@"text"]);
  NSString *mtype = [job objectForKey:@"mediatype"];
  NSData *dist = [[WASignal shared] distributionForGroup:gid];            // must be read before encrypting (current chain position)
  NSString *err = nil;
  NSData *sk = [[WASignal shared] groupEncrypt:plain group:gid error:&err];
  if (!sk) { [self failJob:job why:[NSString stringWithFormat:WAT(@"cifratura di gruppo fallita: %@"), err ? err : @"?"]]; return; }
  PBW *skd = [PBW new]; [skd string:1 value:gid]; [skd bytes:2 data:dist];
  PBW *wrap = [PBW new]; [wrap message:2 msg:skd];
  NSMutableArray *parts = [NSMutableArray array], *sentOK = [NSMutableArray array]; BOOL needIdentity = NO;
  for (NSString *j in [job objectForKey:@"peerDevs"]) {
    if (![gid isEqualToString:@"status@broadcast"] && [[WASignal shared] group:gid alreadySentKeyTo:j]) continue;     // status: the server has no member list, so EVERY device must be in <participants> each time (ack count=0 otherwise)
    NSString *type = nil, *e2 = nil;
    NSData *ct = [[WASignal shared] encrypt:wrap->d to:j type:&type error:&e2];
    if (!ct) { LiveLog([NSString stringWithFormat:@"group: key for %@ not sent: %@", j, e2 ? e2 : @"?"]); continue; }
    if ([type isEqualToString:@"pkmsg"]) needIdentity = YES;
    [sentOK addObject:j];
    [parts addObject:[WABinary node:@"to" attrs:[NSDictionary dictionaryWithObject:j forKey:@"jid"]
      content:[NSArray arrayWithObject:[WABinary node:@"enc" attrs:EncAttrsJ(type, mtype, job) content:ct]]]];
  }
  NSMutableArray *content = [NSMutableArray array];
  if ([parts count]) [content addObject:[WABinary node:@"participants" attrs:nil content:parts]];
  [content addObject:[WABinary node:@"enc" attrs:EncAttrsJ(@"skmsg", mtype, job) content:sk]];
  if (needIdentity) {
    NSData *det = PBGetBytes(_accountEnc, 1), *asig = PBGetBytes(_accountEnc, 3), *dsig = PBGetBytes(_accountEnc, 4);
    PBW *adv = [PBW new]; [adv bytes:1 data:det]; [adv bytes:2 data:_accKey]; [adv bytes:3 data:asig]; [adv bytes:4 data:dsig];
    [content addObject:[WABinary node:@"device-identity" attrs:nil content:adv->d]];
  }
  [[WASignal shared] group:gid markKeySentTo:sentOK];
  [self rememberJob:job plain:plain];
  { NSMutableDictionary *ma = [NSMutableDictionary dictionaryWithObjectsAndKeys:mid, @"id", gid, @"to", ([job objectForKey:@"stype"] ? [job objectForKey:@"stype"] : @"text"), @"type", nil]; if ([job objectForKey:@"edit"]) [ma setObject:[job objectForKey:@"edit"] forKey:@"edit"];
    if ([job objectForKey:@"polltype"]) [content addObject:[WABinary node:@"meta" attrs:[NSDictionary dictionaryWithObject:[job objectForKey:@"polltype"] forKey:@"polltype"] content:nil]];
    [self sendNode:[WABinary node:@"message" attrs:ma content:content]]; }
  [job setObject:[NSNumber numberWithInt:3] forKey:@"stage"];
  LiveLog([NSString stringWithFormat:@"sent to group %@ (%@): key to %lu devices", gid, mid, (unsigned long)[parts count]]);
}

- (void)jobGotDevices:(NSDictionary *)node job:(NSMutableDictionary *)job {
  NSString *me = UserOf(_jid), *peer = [job objectForKey:@"user"];
  NSString *lid = [[WASignal shared] lidAliasForUser:peer];
  int myDev = 0; { NSRange co = [_jid rangeOfString:@":"], at = [_jid rangeOfString:@"@"]; if (co.location != NSNotFound && co.location < at.location) myDev = [[_jid substringWithRange:NSMakeRange(co.location + 1, at.location - co.location - 1)] intValue]; }
  NSMutableArray *peerDevs = [NSMutableArray array], *myDevs = [NSMutableArray array];
  NSDictionary *us = [WABinary child:node tag:@"usync"], *list = [WABinary child:us tag:@"list"];
  for (NSDictionary *u in [WABinary children:list tag:@"user"]) {
    NSString *ju = UserOf(Attr(u, @"jid"));
    { NSString *lv = Attr([WABinary child:u tag:@"lid"], @"val"); if ([lv length] && [lv rangeOfString:@"@lid"].location != NSNotFound) { [[WASignal shared] setLidAlias:UserOf(lv) forUser:ju]; if ([ju isEqualToString:peer]) lid = UserOf(lv); } }
    NSDictionary *dl = [WABinary child:[WABinary child:u tag:@"devices"] tag:@"device-list"];
    for (NSDictionary *d in [WABinary children:dl tag:@"device"]) {
      if ([Attr(d, @"is_hosted") isEqualToString:@"true"]) continue;
      int dev = [Attr(d, @"id") intValue];
      if ([ju isEqualToString:me]) { if (dev == myDev) continue; NSString *ml = [[WASignal shared] lidAliasForUser:me]; [myDevs addObject:(ml ? DevJid(ml, dev, @"lid") : DevJid(ju, dev, @"s.whatsapp.net"))]; }
      else if ([ju isEqualToString:peer]) [peerDevs addObject:(lid ? DevJid(lid, dev, @"lid") : DevJid(ju, dev, @"s.whatsapp.net"))];
    }
  }
  if (![peerDevs count] && !([peer isEqualToString:me] && [myDevs count])) { [self failJob:job why:WAT(@"il destinatario non risulta su WhatsApp (nessun dispositivo)")]; return; }
  [job setObject:peerDevs forKey:@"peerDevs"]; [job setObject:myDevs forKey:@"myDevs"];
  LiveLog([NSString stringWithFormat:@"devices: recipient %lu, mine %lu", (unsigned long)[peerDevs count], (unsigned long)[myDevs count]]);
  NSMutableArray *need = [NSMutableArray array];
  for (NSString *j in [peerDevs arrayByAddingObjectsFromArray:myDevs]) if (![[WASignal shared] hasSessionWith:j]) [need addObject:j];
  if (![need count]) { [self finishJob:job]; return; }
  [self requestKeys:need job:job];
}

- (void)requestKeys:(NSArray *)need job:(NSMutableDictionary *)job {
  NSMutableArray *un = [NSMutableArray array];
  for (NSString *j in need) [un addObject:[WABinary node:@"user" attrs:[NSDictionary dictionaryWithObjectsAndKeys:j, @"jid", @"identity", @"reason", nil] content:nil]];
  NSString *iid = [self newId];
  [_pending setObject:[NSString stringWithFormat:@"keys:%@", [job objectForKey:@"mid"]] forKey:iid];
  [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"encrypt", @"xmlns", nil]
                       content:[NSArray arrayWithObject:[WABinary node:@"key" attrs:nil content:un]]]];
  [job setObject:[NSNumber numberWithInt:2] forKey:@"stage"];
  [job setObject:[NSNumber numberWithInt:1] forKey:@"kwait"];
  [job setObject:[NSDate date] forKey:@"kt"];
  [job setObject:need forKey:@"kneed"];
  LiveLog([NSString stringWithFormat:@"fetching the keys of %lu devices", (unsigned long)[need count]]);
}

// key iq unanswered: after 6 s ask device by device, after 14 s send with the sessions we already have
- (void)keyWatchdog:(NSMutableDictionary *)job {
  if ([[job objectForKey:@"stage"] intValue] != 2) return;
  NSTimeInterval el = [[NSDate date] timeIntervalSinceDate:[job objectForKey:@"kt"]];
  if (el > 14) { LiveLog(@"keys did not arrive: sending with the sessions already open"); [self finishJob:job]; return; }
  if (el > 6 && ![job objectForKey:@"kretry"]) {
    [job setObject:@"1" forKey:@"kretry"];
    NSMutableArray *left = [NSMutableArray array];
    for (NSString *j in [job objectForKey:@"kneed"]) if (![[WASignal shared] hasSessionWith:j]) [left addObject:j];
    if (![left count]) { [self finishJob:job]; return; }
    LiveLog([NSString stringWithFormat:@"no answer for the keys: retrying one by one (%lu)", (unsigned long)[left count]]);
    int n = 0;
    for (NSString *j in left) {
      if (n++ >= 8) break;
      NSString *iid = [self newId];
      [_pending setObject:[NSString stringWithFormat:@"keys:%@", [job objectForKey:@"mid"]] forKey:iid];
      [self sendNode:[WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:iid, @"id", @"s.whatsapp.net", @"to", @"get", @"type", @"encrypt", @"xmlns", nil]
        content:[NSArray arrayWithObject:[WABinary node:@"key" attrs:nil content:[NSArray arrayWithObject:[WABinary node:@"user" attrs:[NSDictionary dictionaryWithObjectsAndKeys:j, @"jid", @"identity", @"reason", nil] content:nil]]]]]];
    }
    [job setObject:[NSNumber numberWithInt:n + 1] forKey:@"kwait"];
  }
}

static uint32_t BEUInt(NSData *d) { uint32_t v = 0; NSUInteger i; const uint8_t *p = [d bytes]; for (i = 0; i < [d length] && i < 4; i++) v = (v << 8) | p[i]; return v; }
static NSData *NodeData(NSDictionary *n) { id c = [n objectForKey:@"content"]; return [c isKindOfClass:[NSData class]] ? c : nil; }

- (void)jobGotKeys:(NSDictionary *)node job:(NSMutableDictionary *)job {
  NSDictionary *list = [WABinary child:node tag:@"list"]; int ok = 0;
  for (NSDictionary *u in [WABinary children:list tag:@"user"]) {
    NSString *jid = Attr(u, @"jid");
    if ([WABinary child:u tag:@"error"]) { LiveLog([NSString stringWithFormat:@"keys of %@: error %@", jid, Attr([WABinary child:u tag:@"error"], @"code")]); continue; }
    NSDictionary *sk = [WABinary child:u tag:@"skey"], *k = [WABinary child:u tag:@"key"];
    NSData *ident = NodeData([WABinary child:u tag:@"identity"]), *reg = NodeData([WABinary child:u tag:@"registration"]);
    NSData *spk = NodeData([WABinary child:sk tag:@"value"]), *sig = NodeData([WABinary child:sk tag:@"signature"]), *sid = NodeData([WABinary child:sk tag:@"id"]);
    NSData *pk = NodeData([WABinary child:k tag:@"value"]), *pid = NodeData([WABinary child:k tag:@"id"]);
    if (!ident || !spk || !sig || !sid) { LiveLog([NSString stringWithFormat:@"keys of %@ incomplete", jid]); continue; }
    NSString *err = [[WASignal shared] startSessionWith:jid registrationId:BEUInt(reg) identity:ident signedPreKeyId:BEUInt(sid) signedPreKey:spk signature:sig
                                               preKeyId:(pk && pid) ? (int)BEUInt(pid) : -1 preKey:pk];
    if (err) LiveLog([NSString stringWithFormat:@"session with %@ failed: %@", jid, err]); else ok++;
  }
  LiveLog([NSString stringWithFormat:@"sessions created: %d", ok]);
  int kw = [[job objectForKey:@"kwait"] intValue] - 1; [job setObject:[NSNumber numberWithInt:kw] forKey:@"kwait"];
  if ([[job objectForKey:@"stage"] intValue] == 2 && (kw <= 0 || ok > 0 && ![job objectForKey:@"kretry"])) [self finishJob:job];
}

static NSData *MsgConversation(NSString *text) { PBW *m = [PBW new]; [m bytes:1 data:[text dataUsingEncoding:NSUTF8StringEncoding]]; return m->d; }

- (void)finishJob:(NSMutableDictionary *)job {
  if ([job objectForKey:@"group"]) { [self finishGroupJob:job]; return; }
  NSString *peer = [job objectForKey:@"user"], *mid = [job objectForKey:@"mid"];
  NSString *peerJid = DevJid(peer, 0, @"s.whatsapp.net");
  { NSString *la0 = [[WASignal shared] lidAliasForUser:peer]; if (la0 && ![job objectForKey:@"toLid"]) [job setObject:@"1" forKey:@"toLid"]; }   // the server refuses the phone address of LID-migrated contacts (error 400): go straight to the LID
  if ([job objectForKey:@"toLid"]) { NSString *la = [[WASignal shared] lidAliasForUser:peer]; if (la) peerJid = DevJid(la, 0, @"lid"); }
  NSData *plain = [job objectForKey:@"plain"] ? [job objectForKey:@"plain"] : MsgConversation([job objectForKey:@"text"]);
  NSString *mtype = [job objectForKey:@"mediatype"];
  PBW *inner = [PBW new]; [inner bytes:1 data:[peerJid dataUsingEncoding:NSUTF8StringEncoding]]; [inner bytes:2 data:plain];
  PBW *dsm = [PBW new]; [dsm message:31 msg:inner];
  NSMutableArray *parts = [NSMutableArray array], *all = [NSMutableArray array]; BOOL needIdentity = NO;
  NSArray *peerDevs = [job objectForKey:@"peerDevs"], *myDevs = [job objectForKey:@"myDevs"];
  int pass;
  for (pass = 0; pass < 2; pass++) {
    for (NSString *j in (pass == 0 ? peerDevs : myDevs)) {
      NSString *type = nil, *err = nil;
      NSData *ct = [[WASignal shared] encrypt:(pass == 0 ? plain : dsm->d) to:j type:&type error:&err];
      if (!ct) { LiveLog([NSString stringWithFormat:@"encryption for %@ failed: %@", j, err ? err : @"?"]); continue; }
      if ([type isEqualToString:@"pkmsg"]) needIdentity = YES;
      [all addObject:j];
      [parts addObject:[WABinary node:@"to" attrs:[NSDictionary dictionaryWithObject:j forKey:@"jid"]
        content:[NSArray arrayWithObject:[WABinary node:@"enc" attrs:EncAttrsJ(type, mtype, job) content:ct]]]];
    }
  }
  if (![parts count]) { [self failJob:job why:WAT(@"nessun dispositivo raggiungibile (cifratura fallita)")]; return; }
  uint8_t h[32]; NSArray *sorted = [all sortedArrayUsingSelector:@selector(compare:)]; NSData *hin = [[sorted componentsJoinedByString:@""] dataUsingEncoding:NSUTF8StringEncoding];
  wa_n_sha256([hin bytes], [hin length], h); char b64[64]; size_t bl = wa_base64_encode(h, 32, b64); b64[bl] = 0;
  NSString *phash = [@"2:" stringByAppendingString:[[NSString stringWithUTF8String:b64] substringToIndex:6]];
  NSMutableArray *content = [NSMutableArray arrayWithObject:[WABinary node:@"participants" attrs:nil content:parts]];
  if (needIdentity) {
    NSData *det = PBGetBytes(_accountEnc, 1), *asig = PBGetBytes(_accountEnc, 3), *dsig = PBGetBytes(_accountEnc, 4);
    PBW *adv = [PBW new]; [adv bytes:1 data:det]; [adv bytes:2 data:_accKey]; [adv bytes:3 data:asig]; [adv bytes:4 data:dsig];
    [content addObject:[WABinary node:@"device-identity" attrs:nil content:adv->d]];
  }
  [job setObject:all forKey:@"usedDevs"];
  [self rememberJob:job plain:plain];
  NSMutableDictionary *sa = [NSMutableDictionary dictionaryWithObjectsAndKeys:mid, @"id", peerJid, @"to", ([job objectForKey:@"stype"] ? [job objectForKey:@"stype"] : @"text"), @"type", nil];
  (void)phash;   // direct chats: never send phash (the server answers 479 when it does not match)
  //          // direct chats: no phash on the first tries (a wrong value is rejected); last try sends it
  if ([job objectForKey:@"edit"]) [sa setObject:[job objectForKey:@"edit"] forKey:@"edit"];
  if ([job objectForKey:@"polltype"]) [content addObject:[WABinary node:@"meta" attrs:[NSDictionary dictionaryWithObject:[job objectForKey:@"polltype"] forKey:@"polltype"] content:nil]];
  NSDictionary *stanza = [WABinary node:@"message" attrs:sa content:content];
  if ([[job objectForKey:@"stype"] isEqualToString:@"reaction"] || [[job objectForKey:@"stype"] isEqualToString:@"poll"]) LiveLog([NSString stringWithFormat:@"%@ %@: room for %@ (%lu devices)", [job objectForKey:@"stype"], mid, peerJid, (unsigned long)[all count]]);
  [self sendNode:stanza];
  [job setObject:[NSNumber numberWithInt:3] forKey:@"stage"];
  LiveLog([NSString stringWithFormat:@"sent %@ to %lu devices%@", mid, (unsigned long)[parts count], needIdentity ? @" (with device-identity)" : @""]);
}

- (void)markState:(WAMsgState)st forId:(NSString *)mid {
  if (![mid length]) return;
  dispatch_async(dispatch_get_main_queue(), ^{ [[WAStore shared] updateState:st forMsgId:mid]; });
}

- (void)handleServerAck:(NSDictionary *)node {
  if (![Attr(node, @"class") isEqualToString:@"message"]) return;
  NSString *mid = Attr(node, @"id"); NSMutableDictionary *job = mid ? [_jobs objectForKey:mid] : nil;
  if (!job) return;
  if (Attr(node, @"error")) {
    NSString *pu = [job objectForKey:@"user"]; NSString *la = [pu length] ? [[WASignal shared] lidAliasForUser:pu] : nil;
    NSMutableDictionary *rec = [_sent objectForKey:mid];
    LiveLog([NSString stringWithFormat:@"ack with error: %@", [self attrSummary:node]]);
    if (rec && ![job objectForKey:@"fresh"] && !(la && ![job objectForKey:@"toLid"])) {      // second chance: drop the old sessions and start from fresh keys
      LiveLog(@"server error: resetting the sessions and retrying with new keys");
      for (NSString *dj in [rec objectForKey:@"usedDevs"]) [[WASignal shared] forgetSession:dj];
      NSMutableDictionary *nj = [NSMutableDictionary dictionaryWithDictionary:rec];
      [nj setObject:[NSNumber numberWithInt:0] forKey:@"stage"]; [nj setObject:[NSDate date] forKey:@"t0"]; [nj setObject:@"1" forKey:@"fresh"];
      [_jobs removeObjectForKey:mid]; [_outLock lock]; [_outbox addObject:nj]; [_outLock unlock];
      return;
    }
    if (rec && la && ![job objectForKey:@"toLid"]) {                      // retry once addressing the chat by LID
      LiveLog([NSString stringWithFormat:@"the server refused (error %@): retrying with the LID address", Attr(node, @"error")]);
      NSMutableDictionary *nj = [NSMutableDictionary dictionaryWithDictionary:rec];
      [nj setObject:[NSNumber numberWithInt:0] forKey:@"stage"]; [nj setObject:[NSDate date] forKey:@"t0"]; [nj setObject:@"1" forKey:@"toLid"];
      [_jobs removeObjectForKey:mid]; [_outLock lock]; [_outbox addObject:nj]; [_outLock unlock];
      return;
    }
    [self failJob:job why:[NSString stringWithFormat:WAT(@"il server ha rifiutato il messaggio (errore %@)"), Attr(node, @"error")]]; return;
  }
  LiveLog([NSString stringWithFormat:@"server received %@ (ack: %@)", mid, [self attrSummary:node]]);
  { NSMutableDictionary *rec = [_sent objectForKey:mid]; if (rec) [rec setObject:[NSDate date] forKey:@"sentAt"]; }
  [self markState:WAMsgSent forId:mid];
  [_jobs removeObjectForKey:mid];
}

- (void)handleReceipt:(NSDictionary *)node {
  NSString *type = Attr(node, @"type");
  LiveLog([NSString stringWithFormat:@"receipt: %@", [self attrSummary:node]]);
  if ([type isEqualToString:@"retry"]) {
    NSDictionary *rn = [WABinary child:node tag:@"retry"];
    LiveLog([NSString stringWithFormat:@"the recipient could NOT decrypt: retry (%@)", [self attrSummary:rn]]);
    [self handleRetryReceipt:node]; return;
  }
  if ([type isEqualToString:@"read-self"] || [type isEqualToString:@"played-self"]) {   // I read these on another device (phone, WhatsApp Web): read here too
    NSMutableArray *rids = [NSMutableArray array];
    if (Attr(node, @"id")) [rids addObject:Attr(node, @"id")];
    for (NSDictionary *it in [WABinary children:[WABinary child:node tag:@"list"] tag:@"item"]) if (Attr(it, @"id")) [rids addObject:Attr(it, @"id")];
    if ([rids count]) dispatch_async(dispatch_get_main_queue(), ^{
      NSSet *want = [NSSet setWithArray:rids];
      for (WAChat *c in [WAStore shared].chats) {
        if (c.unread <= 0) continue;
        NSInteger n = [c.messages count], i, lastRead = -1;
        for (i = n - 1; i >= 0 && i >= n - 300; i--) { WAMessage *m = [c.messages objectAtIndex:i]; if (!m.outgoing && [m.msgId length] && [want containsObject:m.msgId]) { lastRead = i; break; } }
        if (lastRead < 0) continue;
        NSInteger left = 0; for (i = lastRead + 1; i < n; i++) { WAMessage *m = [c.messages objectAtIndex:i]; if (!m.outgoing && m.kind != WAKindSystem) left++; }   // newer ones stay unread
        if (left < c.unread) { c.unread = left; [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:c]; }
      }
      [UIApplication sharedApplication].applicationIconBadgeNumber = [[WAStore shared] totalUnread];
      [[WAStore shared] scheduleSave];
    });
    LiveLog([NSString stringWithFormat:@"read on another device: %lu messages", (unsigned long)[rids count]]);
    return;
  }
  WAMsgState st = WAMsgDelivered;
  if ([type isEqualToString:@"read"] || [type isEqualToString:@"played"]) st = WAMsgRead;
  else if ([type length] && ![type isEqualToString:@"delivery"]) return;       // retry, inactive, sender... are not delivery news
  if ([UserOf(Attr(node, @"from")) isEqualToString:UserOf(_jid)] && ![Attr(node, @"recipient") length]) return;
  NSMutableArray *ids = [NSMutableArray array];
  if (Attr(node, @"id")) [ids addObject:Attr(node, @"id")];
  NSDictionary *lst = [WABinary child:node tag:@"list"];
  for (NSDictionary *it in [WABinary children:lst tag:@"item"]) if (Attr(it, @"id")) [ids addObject:Attr(it, @"id")];
  { NSString *par = Attr(node, @"participant"); if ([par length]) { NSString *ph = ResolvePhone(par, Attr(node, @"participant_pn")); BOOL rd = st == WAMsgRead; if ([ph length]) { NSArray *cp = [NSArray arrayWithArray:ids]; dispatch_async(dispatch_get_main_queue(), ^{ for (NSString *i in cp) [[WAStore shared] noteReceiptFor:i phone:ph read:rd]; }); } } }
  BOOL perMember = [Attr(node, @"participant") length] && [Attr(node, @"from") hasSuffix:@"@g.us"];   // group: the ticks follow ALL members (noteReceiptFor)
  for (NSString *i in ids) { if (!perMember) [self markState:st forId:i]; [_jobs removeObjectForKey:i]; [[_sent objectForKey:i] setObject:[NSNumber numberWithBool:YES] forKey:@"recv"]; }
  if ([ids count]) LiveLog([NSString stringWithFormat:@"receipt %@ for %lu messages", type ? type : @"delivery", (unsigned long)[ids count]]);
}

// First ref lives 60 s, each following one 20 s (same cadence as WhatsApp Web). Call from any thread.
// Returns NO when no ref is left (the code expired).
- (BOOL)advanceQR {
  [_lock lock];
  if (![_refs count]) { [_lock unlock]; return NO; }
  NSString *ref = [_refs objectAtIndex:0]; [_refs removeObjectAtIndex:0];
  NSTimeInterval ttl = (_shown++ == 0) ? 60 : 20;
  [_lock unlock];
  char nb[64], ib[64], ab[64]; size_t n1 = wa_base64_encode(_noisePub, 32, nb), n2 = wa_base64_encode(_idPub, 32, ib), n3 = wa_base64_encode(_adv, 32, ab);
  nb[n1] = 0; ib[n2] = 0; ab[n3] = 0;
  NSString *qr = [NSString stringWithFormat:@"%@,%s,%s,%s", ref, nb, ib, ab];
  [self ui:^(id<WAPairingDelegate> d) { [d pairing:self showQR:qr ttl:ttl]; }];
  return YES;
}

- (NSString *)handlePairSuccess:(NSDictionary *)iq pairSuccess:(NSDictionary *)ps iqId:(NSString *)iid {
  NSDictionary *devId = [WABinary child:ps tag:@"device-identity"], *platform = [WABinary child:ps tag:@"platform"],
               *device = [WABinary child:ps tag:@"device"], *biz = [WABinary child:ps tag:@"biz"];
  NSData *hmacMsg = [devId objectForKey:@"content"];
  if (![hmacMsg isKindOfClass:[NSData class]] || !device) return @"pair-success incompleto.";
  NSData *details = PBGetBytes(hmacMsg, 1), *hmac = PBGetBytes(hmacMsg, 2);
  uint64_t acctType = 0; PBGetUInt(hmacMsg, 3, &acctType);
  if (![details length] || [hmac length] != 32) return @"pair-success: firma HMAC mancante.";
  NSMutableData *toSign = [NSMutableData data];
  if (acctType == 1) { uint8_t pf[2] = {6, 5}; [toSign appendBytes:pf length:2]; }
  [toSign appendData:details];
  uint8_t mac[32]; wa_n_hmac_sha256(_adv, 32, [toSign bytes], [toSign length], mac);
  if (!wa_ct_equal(mac, [hmac bytes], 32)) return @"Firma HMAC dell'account non valida (QR non corrispondente).";
  NSData *accountSigKey = PBGetBytes(details, 2), *accountSig = PBGetBytes(details, 3), *devDetails = PBGetBytes(details, 1);
  if ([accountSigKey length] != 32 || [accountSig length] != 64 || ![devDetails length]) return @"Identità del dispositivo incompleta.";
  uint64_t devType = 0, keyIndex = 0; PBGetUInt(devDetails, 5, &devType); PBGetUInt(devDetails, 3, &keyIndex);
  uint8_t pf1[2] = {6, (uint8_t)(devType == 1 ? 5 : 0)};
  NSMutableData *am = [NSMutableData dataWithBytes:pf1 length:2]; [am appendData:devDetails]; [am appendBytes:_idPub length:32];
  if (!wa_xed_verify([accountSigKey bytes], [am bytes], [am length], [accountSig bytes])) return @"Firma dell'account non valida.";
  uint8_t pf2[2] = {6, 1};
  NSMutableData *dm = [NSMutableData dataWithBytes:pf2 length:2]; [dm appendData:devDetails]; [dm appendBytes:_idPub length:32]; [dm appendData:accountSigKey];
  uint8_t rnd[64], devSig[64]; RandBytes(rnd, 64); wa_xed_sign(devSig, _idPriv, [dm bytes], [dm length], rnd);
  PBW *acc = [PBW new]; [acc bytes:1 data:devDetails]; [acc bytes:3 data:accountSig]; [acc bytes:4 data:[NSData dataWithBytes:devSig length:64]];
  NSData *accountEnc = acc->d;
  NSDictionary *dnode = [WABinary node:@"device-identity" attrs:[NSDictionary dictionaryWithObject:[NSString stringWithFormat:@"%llu", (unsigned long long)keyIndex] forKey:@"key-index"] content:accountEnc];
  NSDictionary *reply = [WABinary node:@"iq" attrs:[NSDictionary dictionaryWithObjectsAndKeys:@"s.whatsapp.net", @"to", @"result", @"type", (iid ? iid : @""), @"id", nil]
                                 content:[NSArray arrayWithObject:[WABinary node:@"pair-device-sign" attrs:nil content:[NSArray arrayWithObject:dnode]]]];
  if (![self sendNode:reply]) return @"Invio pair-device-sign fallito.";
  _jid = [[device objectForKey:@"attrs"] objectForKey:@"jid"]; _lid = [[device objectForKey:@"attrs"] objectForKey:@"lid"];
  _platform = [[platform objectForKey:@"attrs"] objectForKey:@"name"]; _accountEnc = accountEnc; _accKey = accountSigKey;
  [self saveCreds];
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  if (_jid) [info setObject:_jid forKey:@"jid"]; if (_lid) [info setObject:_lid forKey:@"lid"]; if (_platform) [info setObject:_platform forKey:@"platform"];
  NSString *bn = [[biz objectForKey:@"attrs"] objectForKey:@"name"]; if (bn) [info setObject:bn forKey:@"businessName"];
  [self ui:^(id<WAPairingDelegate> d) { [d pairing:self succeeded:info]; }];
  return nil;                                         // keep reading: the server now sends stream:error 515
}
@end

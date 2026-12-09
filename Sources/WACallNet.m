#import "WACallNet.h"
#import <CommonCrypto/CommonCryptor.h>
#import <CommonCrypto/CommonHMAC.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <netdb.h>
#import <unistd.h>
#import <fcntl.h>
#import <zlib.h>

#pragma mark - SRTP

static void AesEcbBlock(const uint8_t *key, const uint8_t in[16], uint8_t out[16]) {
  size_t moved = 0;
  CCCrypt(kCCEncrypt, kCCAlgorithmAES128, kCCOptionECBMode, key, 16, NULL, in, 16, out, 16, &moved);
}
// AES in counter mode: iv is the 16-byte initial counter block, the last two bytes are the block counter.
static void AesCtr(const uint8_t *key, const uint8_t iv[16], const uint8_t *in, uint8_t *out, size_t n) {
  uint8_t ctr[16], ks[16]; memcpy(ctr, iv, 16); size_t off = 0; unsigned blk = ((unsigned)ctr[14] << 8) | ctr[15];
  while (off < n) {
    ctr[14] = (uint8_t)(blk >> 8); ctr[15] = (uint8_t)blk; AesEcbBlock(key, ctr, ks);
    size_t c = n - off < 16 ? n - off : 16, i;
    for (i = 0; i < c; i++) out[off + i] = (in ? in[off + i] : 0) ^ ks[i];
    off += c; blk++;
  }
}
// RFC 3711 4.3.1: key = AES-CTR(masterKey, (label || r) XOR masterSalt) with r = 0 (key_derivation_rate = 0)
static void SrtpDerive(const uint8_t *mk, const uint8_t *ms, uint8_t label, uint8_t *out, size_t n) {
  uint8_t iv[16]; memset(iv, 0, 16); memcpy(iv, ms, 14); iv[7] ^= label;
  AesCtr(mk, iv, NULL, out, n);
}

@implementation WASrtp {
  uint8_t _ek[16], _ak[20], _salt[14];
  uint32_t _sendRoc, _recvRoc; uint16_t _sendLast, _recvLast; BOOL _sendStarted, _recvStarted;
}
- (id)initWithMasterKey:(NSData *)key salt:(NSData *)salt {
  if ((self = [super init])) {
    if ([key length] != 16 || [salt length] != 14) return nil;
    SrtpDerive([key bytes], [salt bytes], 0, _ek, 16);
    SrtpDerive([key bytes], [salt bytes], 1, _ak, 20);
    SrtpDerive([key bytes], [salt bytes], 2, _salt, 14);
  }
  return self;
}
- (void)ivFor:(uint32_t)ssrc index:(uint64_t)idx into:(uint8_t *)iv {
  memset(iv, 0, 16); memcpy(iv, _salt, 14);
  iv[4] ^= (uint8_t)(ssrc >> 24); iv[5] ^= (uint8_t)(ssrc >> 16); iv[6] ^= (uint8_t)(ssrc >> 8); iv[7] ^= (uint8_t)ssrc;
  iv[8] ^= (uint8_t)(idx >> 40); iv[9] ^= (uint8_t)(idx >> 32); iv[10] ^= (uint8_t)(idx >> 24); iv[11] ^= (uint8_t)(idx >> 16); iv[12] ^= (uint8_t)(idx >> 8); iv[13] ^= (uint8_t)idx;
}
static size_t RtpHeaderLen(const uint8_t *p, size_t n) {
  if (n < 12 || (p[0] >> 6) != 2) return 0;
  size_t h = 12 + 4 * (p[0] & 0x0f);
  if (p[0] & 0x10) { if (n < h + 4) return 0; h += 4 + 4 * (((size_t)p[h + 2] << 8) | p[h + 3]); }
  return h <= n ? h : 0;
}
- (NSData *)protectRtp:(NSData *)rtp {
  const uint8_t *p = [rtp bytes]; size_t n = [rtp length], h = RtpHeaderLen(p, n); if (!h) return nil;
  uint16_t seq = ((uint16_t)p[2] << 8) | p[3]; uint32_t ssrc = ((uint32_t)p[8] << 24) | ((uint32_t)p[9] << 16) | ((uint32_t)p[10] << 8) | p[11];
  if (_sendStarted && seq < _sendLast && (uint16_t)(_sendLast - seq) > 0x8000) _sendRoc++;       // sequence number wrapped
  _sendLast = seq; _sendStarted = YES;
  uint64_t idx = ((uint64_t)_sendRoc << 16) | seq; uint8_t iv[16]; [self ivFor:ssrc index:idx into:iv];
  NSMutableData *o = [NSMutableData dataWithLength:n + 10]; uint8_t *q = [o mutableBytes];
  memcpy(q, p, h); AesCtr(_ek, iv, p + h, q + h, n - h);
  uint8_t roc[4] = { (uint8_t)(_sendRoc >> 24), (uint8_t)(_sendRoc >> 16), (uint8_t)(_sendRoc >> 8), (uint8_t)_sendRoc };
  CCHmacContext ctx; CCHmacInit(&ctx, kCCHmacAlgSHA1, _ak, 20); CCHmacUpdate(&ctx, q, n); CCHmacUpdate(&ctx, roc, 4);
  uint8_t tag[20]; CCHmacFinal(&ctx, tag); memcpy(q + n, tag, 10);
  return o;
}
- (NSData *)unprotectSrtp:(NSData *)srtp {
  const uint8_t *p = [srtp bytes]; size_t total = [srtp length]; if (total < 12 + 10) return nil;
  size_t n = total - 10, h = RtpHeaderLen(p, n); if (!h) return nil;
  uint16_t seq = ((uint16_t)p[2] << 8) | p[3]; uint32_t ssrc = ((uint32_t)p[8] << 24) | ((uint32_t)p[9] << 16) | ((uint32_t)p[10] << 8) | p[11];
  uint32_t roc = _recvRoc;                                                                       // RFC 3711 appendix A: guess the rollover counter
  if (_recvStarted) {
    if (_recvLast < 0x8000) { if (seq > _recvLast && (uint16_t)(seq - _recvLast) > 0x8000 && roc > 0) roc = _recvRoc - 1; }
    else if (seq < _recvLast && (uint16_t)(_recvLast - seq) > 0x8000) roc = _recvRoc + 1;
  }
  uint8_t rb[4] = { (uint8_t)(roc >> 24), (uint8_t)(roc >> 16), (uint8_t)(roc >> 8), (uint8_t)roc };
  CCHmacContext ctx; CCHmacInit(&ctx, kCCHmacAlgSHA1, _ak, 20); CCHmacUpdate(&ctx, p, n); CCHmacUpdate(&ctx, rb, 4);
  uint8_t tag[20]; CCHmacFinal(&ctx, tag);
  uint8_t diff = 0; int i; for (i = 0; i < 10; i++) diff |= tag[i] ^ p[n + i];
  if (diff) return nil;
  if (!_recvStarted || roc > _recvRoc || (roc == _recvRoc && seq > _recvLast)) { _recvRoc = roc; _recvLast = seq; _recvStarted = YES; }
  uint64_t idx = ((uint64_t)roc << 16) | seq; uint8_t iv[16]; [self ivFor:ssrc index:idx into:iv];
  NSMutableData *o = [NSMutableData dataWithLength:n]; uint8_t *q = [o mutableBytes];
  memcpy(q, p, h); AesCtr(_ek, iv, p + h, q + h, n - h);
  return o;
}
@end

#pragma mark - STUN

#define STUN_MAGIC 0x2112A442u
enum { kBindReq = 0x0001, kBindOk = 0x0101, kAttrUser = 0x0006, kAttrInteg = 0x0008, kAttrXorMapped = 0x0020, kAttrPrio = 0x0024, kAttrUseCand = 0x0025,
       kAttrFinger = 0x8028, kAttrControlled = 0x8029, kAttrControlling = 0x802A };

static void Put16(NSMutableData *d, uint16_t v) { uint8_t b[2] = { (uint8_t)(v >> 8), (uint8_t)v }; [d appendBytes:b length:2]; }
static void Put32(NSMutableData *d, uint32_t v) { uint8_t b[4] = { (uint8_t)(v >> 24), (uint8_t)(v >> 16), (uint8_t)(v >> 8), (uint8_t)v }; [d appendBytes:b length:4]; }
static void SetLen(NSMutableData *m, uint16_t len) { uint8_t *p = [m mutableBytes]; p[2] = (uint8_t)(len >> 8); p[3] = (uint8_t)len; }
static void AddAttr(NSMutableData *m, uint16_t type, const void *v, uint16_t len) {
  Put16(m, type); Put16(m, len); [m appendBytes:v length:len];
  while ([m length] % 4) { uint8_t z = 0; [m appendBytes:&z length:1]; }
}
// Builds a STUN message. Attributes are added by `fill`; then MESSAGE-INTEGRITY (when key given) and FINGERPRINT.
static NSData *StunBuild(uint16_t type, NSData *tid, NSData *key, void (^fill)(NSMutableData *m)) {
  NSMutableData *m = [NSMutableData data]; Put16(m, type); Put16(m, 0); Put32(m, STUN_MAGIC); [m appendData:tid];
  if (fill) fill(m);
  if ([key length]) {
    SetLen(m, (uint16_t)([m length] - 20 + 24));
    uint8_t mac[20]; CCHmac(kCCHmacAlgSHA1, [key bytes], [key length], [m bytes], [m length], mac);
    AddAttr(m, kAttrInteg, mac, 20);
  }
  SetLen(m, (uint16_t)([m length] - 20 + 8));
  uint32_t crc = (uint32_t)crc32(0L, [m bytes], (uInt)[m length]) ^ 0x5354554Eu; uint8_t cb[4] = { (uint8_t)(crc >> 24), (uint8_t)(crc >> 16), (uint8_t)(crc >> 8), (uint8_t)crc };
  AddAttr(m, kAttrFinger, cb, 4);
  return m;
}
// Finds an attribute; returns its value pointer and fills offset (start of the attribute header) and length.
static const uint8_t *StunFind(const uint8_t *p, size_t n, uint16_t want, size_t *off, size_t *len) {
  size_t i = 20;
  while (i + 4 <= n) {
    uint16_t t = ((uint16_t)p[i] << 8) | p[i + 1], l = ((uint16_t)p[i + 2] << 8) | p[i + 3];
    if (i + 4 + l > n) return NULL;
    if (t == want) { if (off) *off = i; if (len) *len = l; return p + i + 4; }
    i += 4 + ((l + 3) & ~3u);
  }
  return NULL;
}
static BOOL StunCheckIntegrity(const uint8_t *p, size_t n, NSData *key) {
  size_t off = 0, len = 0; const uint8_t *mac = StunFind(p, n, kAttrInteg, &off, &len); if (!mac || len != 20 || ![key length]) return NO;
  NSMutableData *c = [NSMutableData dataWithBytes:p length:off]; SetLen(c, (uint16_t)(off - 20 + 24));
  uint8_t calc[20]; CCHmac(kCCHmacAlgSHA1, [key bytes], [key length], [c bytes], [c length], calc);
  uint8_t d = 0; int i; for (i = 0; i < 20; i++) d |= calc[i] ^ mac[i];
  return d == 0;
}
static BOOL StunIsMessage(const uint8_t *p, size_t n) { return n >= 20 && p[0] < 4 && p[4] == 0x21 && p[5] == 0x12 && p[6] == 0xA4 && p[7] == 0x42; }
static NSDictionary *StunMapped(const uint8_t *p, size_t n) {
  size_t len = 0; const uint8_t *v = StunFind(p, n, kAttrXorMapped, NULL, &len); if (!v || len < 8 || v[1] != 1) return nil;
  uint16_t port = (((uint16_t)v[2] << 8) | v[3]) ^ (STUN_MAGIC >> 16);
  uint8_t ip[4] = { v[4] ^ 0x21, v[5] ^ 0x12, v[6] ^ 0xA4, v[7] ^ 0x42 };
  return [NSDictionary dictionaryWithObjectsAndKeys:[NSString stringWithFormat:@"%d.%d.%d.%d", ip[0], ip[1], ip[2], ip[3]], @"ip", [NSNumber numberWithInt:port], @"port", nil];
}

#pragma mark - WACallNet

@implementation WACallNet {
  int _fd; dispatch_queue_t _q; dispatch_source_t _rd, _tm;
  WASrtp *_tx, *_rx;
  struct sockaddr_in _sel; BOOL _hasSel;
  NSMutableArray *_remote;               // sockaddr_in wrapped in NSData
  NSMutableSet *_pending;                // transaction ids of our checks
  NSData *_gatherTid; void (^_gatherDone)(NSArray *); NSMutableArray *_gathered;
  uint16_t _seq; uint32_t _ssrc; BOOL _connected, _closed; NSDate *_deadline; int _tick;
}
@synthesize onMedia, onConnected, onFailed, localUfrag, localPwd, remoteUfrag, remotePwd, controlling;
- (BOOL)connected { return _connected; }
- (uint32_t)ssrc { return _ssrc; }
+ (NSData *)randomBytes:(int)n { NSMutableData *d = [NSMutableData dataWithLength:n]; uint8_t *p = [d mutableBytes]; int i; for (i = 0; i < n; i++) p[i] = (uint8_t)arc4random(); return d; }

- (BOOL)open {
  _fd = socket(AF_INET, SOCK_DGRAM, 0); if (_fd < 0) return NO;
  struct sockaddr_in a; memset(&a, 0, sizeof a); a.sin_family = AF_INET; a.sin_addr.s_addr = htonl(INADDR_ANY); a.sin_port = 0;
  if (bind(_fd, (struct sockaddr *)&a, sizeof a) < 0) { close(_fd); _fd = -1; return NO; }
  fcntl(_fd, F_SETFL, fcntl(_fd, F_GETFL) | O_NONBLOCK);
  int tos = 0xB8; setsockopt(_fd, IPPROTO_IP, IP_TOS, &tos, sizeof tos);                   // DSCP EF: voice priority on networks that honour it
  _q = dispatch_queue_create("walegacy.callnet", DISPATCH_QUEUE_SERIAL);
  _remote = [NSMutableArray array]; _pending = [NSMutableSet set]; _gathered = [NSMutableArray array];
  _ssrc = arc4random(); _seq = (uint16_t)arc4random();
  int fd = _fd;
  _rd = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, _q);
  dispatch_source_set_event_handler(_rd, ^{ [self drain]; });
  dispatch_resume(_rd);
  return YES;
}
- (int)localPort { struct sockaddr_in a; socklen_t l = sizeof a; if (getsockname(_fd, (struct sockaddr *)&a, &l) < 0) return 0; return ntohs(a.sin_port); }

- (void)gatherCandidates:(NSString *)host port:(int)port completion:(void (^)(NSArray *))done {
  int lp = [self localPort]; NSMutableArray *out = [NSMutableArray array];
  struct ifaddrs *ifa = NULL, *it;                                                         // host candidates: Wi-Fi first, then cellular
  if (getifaddrs(&ifa) == 0) {
    for (it = ifa; it; it = it->ifa_next) {
      if (!it->ifa_addr || it->ifa_addr->sa_family != AF_INET || !(it->ifa_flags & IFF_UP) || (it->ifa_flags & IFF_LOOPBACK)) continue;
      char buf[32]; inet_ntop(AF_INET, &((struct sockaddr_in *)it->ifa_addr)->sin_addr, buf, sizeof buf);
      NSString *ip = [NSString stringWithUTF8String:buf]; if ([ip hasPrefix:@"169.254."]) continue;
      NSDictionary *c = [NSDictionary dictionaryWithObjectsAndKeys:ip, @"ip", [NSNumber numberWithInt:lp], @"port", @"host", @"type", nil];
      if (strncmp(it->ifa_name, "en", 2) == 0) [out insertObject:c atIndex:0]; else [out addObject:c];
    }
    freeifaddrs(ifa);
  }
  if (![host length]) { dispatch_async(dispatch_get_main_queue(), ^{ done(out); }); return; }
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{        // DNS can block: keep it off the main thread
    struct hostent *he = gethostbyname([host UTF8String]);
    if (!he || he->h_addrtype != AF_INET || !he->h_addr_list[0]) { dispatch_async(dispatch_get_main_queue(), ^{ done(out); }); return; }
    struct sockaddr_in sv; memset(&sv, 0, sizeof sv); sv.sin_family = AF_INET; sv.sin_port = htons(port); memcpy(&sv.sin_addr, he->h_addr_list[0], 4);
    NSData *tid = [WACallNet randomBytes:12];
    dispatch_async(self->_q, ^{
      self->_gatherTid = tid; self->_gathered = out; self->_gatherDone = done;
      NSData *req = StunBuild(kBindReq, tid, nil, nil);
      int k; for (k = 0; k < 3; k++) sendto(self->_fd, [req bytes], [req length], 0, (struct sockaddr *)&sv, sizeof sv);
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), self->_q, ^{ [self finishGather]; });          // never wait longer than 2 s
    });
  });
}
- (void)finishGather {
  if (!_gatherDone) return;
  void (^d)(NSArray *) = _gatherDone; NSArray *r = [_gathered copy]; _gatherDone = nil; _gatherTid = nil;
  dispatch_async(dispatch_get_main_queue(), ^{ d(r); });
}

- (void)addRemoteCandidates:(NSArray *)cands {
  dispatch_async(_q, ^{
    for (NSDictionary *c in cands) {
      NSString *ip = [c objectForKey:@"ip"]; int port = [[c objectForKey:@"port"] intValue]; if (![ip length] || port <= 0) continue;
      struct sockaddr_in a; memset(&a, 0, sizeof a); a.sin_family = AF_INET; a.sin_port = htons(port);
      if (inet_pton(AF_INET, [ip UTF8String], &a.sin_addr) != 1) continue;
      NSData *d = [NSData dataWithBytes:&a length:sizeof a]; if (![self->_remote containsObject:d]) [self->_remote addObject:d];
    }
  });
}
- (void)startChecksWithTimeout:(NSTimeInterval)seconds {
  dispatch_async(_q, ^{
    if (self->_tm) return;
    self->_deadline = [NSDate dateWithTimeIntervalSinceNow:seconds]; self->_tick = 0;
    self->_tm = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->_q);
    dispatch_source_set_timer(self->_tm, dispatch_time(DISPATCH_TIME_NOW, 0), 250 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(self->_tm, ^{ [self checkTick]; });
    dispatch_resume(self->_tm);
  });
}
- (void)sendCheckTo:(NSData *)addr {
  if (![remoteUfrag length] || ![remotePwd length]) return;
  NSData *tid = [WACallNet randomBytes:12]; [_pending addObject:tid]; if ([_pending count] > 64) [_pending removeAllObjects];
  NSString *user = [NSString stringWithFormat:@"%@:%@", remoteUfrag, localUfrag]; NSData *ud = [user dataUsingEncoding:NSUTF8StringEncoding];
  BOOL ctl = controlling;
  NSData *req = StunBuild(kBindReq, tid, [remotePwd dataUsingEncoding:NSUTF8StringEncoding], ^(NSMutableData *m) {
    AddAttr(m, kAttrUser, [ud bytes], (uint16_t)[ud length]);
    uint32_t pr = htonl(1853817087u); AddAttr(m, kAttrPrio, &pr, 4);
    uint8_t tb[8]; int i; for (i = 0; i < 8; i++) tb[i] = (uint8_t)arc4random(); AddAttr(m, ctl ? kAttrControlling : kAttrControlled, tb, 8);
    if (ctl) AddAttr(m, kAttrUseCand, NULL, 0);
  });
  sendto(_fd, [req bytes], [req length], 0, (const struct sockaddr *)[addr bytes], sizeof(struct sockaddr_in));
}
- (void)checkTick {
  if (_closed) return;
  _tick++;
  if (_hasSel) {                                                                           // connected: a check every ~5 s keeps the NAT mapping open
    if (_tick % 20 == 0) { NSData *d = [NSData dataWithBytes:&_sel length:sizeof _sel]; [self sendCheckTo:d]; }
    return;
  }
  for (NSData *a in _remote) [self sendCheckTo:a];
  if ([_deadline timeIntervalSinceNow] < 0) {
    dispatch_source_cancel(_tm); _tm = nil;
    if (onFailed) { void (^f)(void) = onFailed; dispatch_async(dispatch_get_main_queue(), ^{ f(); }); }
  }
}
- (void)markConnected:(const struct sockaddr_in *)from {
  if (_hasSel) return;
  _sel = *from; _hasSel = YES; _connected = YES;
  if (onConnected) { void (^c)(void) = onConnected; dispatch_async(dispatch_get_main_queue(), ^{ c(); }); }
}

- (void)drain {
  uint8_t buf[1600]; int guard = 0;
  while (guard++ < 64) {
    struct sockaddr_in from; socklen_t fl = sizeof from;
    ssize_t n = recvfrom(_fd, buf, sizeof buf, 0, (struct sockaddr *)&from, &fl);
    if (n <= 0) break;
    if (StunIsMessage(buf, (size_t)n)) [self onStun:buf len:(size_t)n from:&from];
    else if (buf[0] >= 128 && buf[0] < 192) [self onRtp:buf len:(size_t)n];
  }
}
- (void)onStun:(const uint8_t *)p len:(size_t)n from:(const struct sockaddr_in *)from {
  uint16_t type = ((uint16_t)p[0] << 8) | p[1];
  NSData *tid = [NSData dataWithBytes:p + 8 length:12];
  if (type == kBindOk) {
    if (_gatherTid && [tid isEqualToData:_gatherTid]) {                                    // answer from the STUN server: our public address
      NSDictionary *m = StunMapped(p, n);
      if (m) { NSMutableDictionary *c = [NSMutableDictionary dictionaryWithDictionary:m]; [c setObject:@"srflx" forKey:@"type"]; [_gathered addObject:c]; }
      [self finishGather]; return;
    }
    if ([_pending containsObject:tid] && StunCheckIntegrity(p, n, [remotePwd dataUsingEncoding:NSUTF8StringEncoding])) { [_pending removeObject:tid]; [self markConnected:from]; }
  } else if (type == kBindReq) {                                                           // the peer's check: answer it and the path is proven both ways
    NSData *key = [localPwd dataUsingEncoding:NSUTF8StringEncoding];
    if (!StunCheckIntegrity(p, n, key)) return;
    uint16_t port = ntohs(from->sin_port) ^ (STUN_MAGIC >> 16); uint32_t ip = ntohl(from->sin_addr.s_addr) ^ STUN_MAGIC;
    NSData *rsp = StunBuild(kBindOk, tid, key, ^(NSMutableData *m) {
      uint8_t v[8] = { 0, 1, (uint8_t)(port >> 8), (uint8_t)port, (uint8_t)(ip >> 24), (uint8_t)(ip >> 16), (uint8_t)(ip >> 8), (uint8_t)ip };
      AddAttr(m, kAttrXorMapped, v, 8);
    });
    sendto(_fd, [rsp bytes], [rsp length], 0, (const struct sockaddr *)from, sizeof *from);
    [self markConnected:from];
  }
}
- (void)onRtp:(const uint8_t *)p len:(size_t)n {
  if (!_rx || !_hasSel) return;
  NSData *plain = [_rx unprotectSrtp:[NSData dataWithBytes:p length:n]]; if (!plain) return;
  const uint8_t *r = [plain bytes]; size_t h = 12 + 4 * (r[0] & 0x0f); if (r[0] & 0x10) h += 4 + 4 * (((size_t)r[h + 2] << 8) | r[h + 3]);
  if (h > [plain length]) return;
  uint16_t seq = ((uint16_t)r[2] << 8) | r[3]; uint32_t ts = ((uint32_t)r[4] << 24) | ((uint32_t)r[5] << 16) | ((uint32_t)r[6] << 8) | r[7];
  if (onMedia) onMedia(r[1] & 0x7f, seq, ts, (r[1] & 0x80) != 0, [NSData dataWithBytes:r + h length:[plain length] - h]);
}

- (void)setSendKey:(NSData *)key salt:(NSData *)salt recvKey:(NSData *)rkey recvSalt:(NSData *)rsalt {
  WASrtp *t = [[WASrtp alloc] initWithMasterKey:key salt:salt], *r = [[WASrtp alloc] initWithMasterKey:rkey salt:rsalt];
  dispatch_async(_q, ^{ self->_tx = t; self->_rx = r; });
}
- (void)sendMedia:(NSData *)payload pt:(uint8_t)pt timestamp:(uint32_t)ts marker:(BOOL)marker {
  dispatch_async(_q, ^{
    if (!self->_tx || !self->_hasSel || self->_closed) return;
    NSMutableData *pk = [NSMutableData dataWithLength:12]; uint8_t *h = [pk mutableBytes];
    h[0] = 0x80; h[1] = (uint8_t)((marker ? 0x80 : 0) | (pt & 0x7f));
    uint16_t s = self->_seq++; h[2] = (uint8_t)(s >> 8); h[3] = (uint8_t)s;
    h[4] = (uint8_t)(ts >> 24); h[5] = (uint8_t)(ts >> 16); h[6] = (uint8_t)(ts >> 8); h[7] = (uint8_t)ts;
    h[8] = (uint8_t)(self->_ssrc >> 24); h[9] = (uint8_t)(self->_ssrc >> 16); h[10] = (uint8_t)(self->_ssrc >> 8); h[11] = (uint8_t)self->_ssrc;
    [pk appendData:payload];
    NSData *sr = [self->_tx protectRtp:pk]; if (!sr) return;
    sendto(self->_fd, [sr bytes], [sr length], 0, (const struct sockaddr *)&self->_sel, sizeof self->_sel);
  });
}
- (void)close {
  if (_closed) return; _closed = YES;
  dispatch_async(_q, ^{
    if (self->_tm) { dispatch_source_cancel(self->_tm); self->_tm = nil; }
    if (self->_rd) { dispatch_source_cancel(self->_rd); self->_rd = nil; }
    if (self->_fd >= 0) { close(self->_fd); self->_fd = -1; }
    self->_gatherDone = nil; self.onMedia = nil; self.onConnected = nil; self.onFailed = nil;
  });
}
@end

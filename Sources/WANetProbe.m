#import "WAUI.h"
#import "WANetProbe.h"
#import "WANoise.h"
#import "WACryptoCore.h"
#import <Security/Security.h>
#import <Security/SecureTransport.h>
#import <sys/socket.h>
#import <sys/time.h>
#import <netdb.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>

static NSString *const kHost = @"web.whatsapp.com";
static NSString *const kPath = @"/ws/chat";

#pragma mark - SecureTransport I/O over a blocking BSD socket

static OSStatus WAReadCb(SSLConnectionRef c, void *data, size_t *len) {
  int fd = (int)(intptr_t)c; size_t want = *len, got = 0;
  while (got < want) {
    ssize_t r = read(fd, (char *)data + got, want - got);
    if (r > 0) got += (size_t)r;
    else if (r == 0) { *len = got; return errSSLClosedGraceful; }
    else {
      if (errno == EINTR) continue;
      *len = got;
      return (errno == EAGAIN || errno == EWOULDBLOCK) ? errSSLWouldBlock : errSSLClosedAbort;
    }
  }
  *len = got; return noErr;
}
static OSStatus WAWriteCb(SSLConnectionRef c, const void *data, size_t *len) {
  int fd = (int)(intptr_t)c; size_t want = *len, put = 0;
  while (put < want) {
    ssize_t r = write(fd, (const char *)data + put, want - put);
    if (r > 0) put += (size_t)r;
    else {
      if (r < 0 && errno == EINTR) continue;
      *len = put;
      return (r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) ? errSSLWouldBlock : errSSLClosedAbort;
    }
  }
  *len = put; return noErr;
}

static NSString *CipherName(SSLCipherSuite c) {
  switch (c) {
    case 0x002F: return @"TLS_RSA_WITH_AES_128_CBC_SHA";
    case 0x0035: return @"TLS_RSA_WITH_AES_256_CBC_SHA";
    case 0x003C: return @"TLS_RSA_WITH_AES_128_CBC_SHA256";
    case 0x009C: return @"TLS_RSA_WITH_AES_128_GCM_SHA256";
    case 0xC009: return @"ECDHE_ECDSA_AES_128_CBC_SHA";
    case 0xC00A: return @"ECDHE_ECDSA_AES_256_CBC_SHA";
    case 0xC013: return @"ECDHE_RSA_AES_128_CBC_SHA";
    case 0xC014: return @"ECDHE_RSA_AES_256_CBC_SHA";
    case 0xC023: return @"ECDHE_ECDSA_AES_128_CBC_SHA256";
    case 0xC027: return @"ECDHE_RSA_AES_128_CBC_SHA256";
    case 0xC02B: return @"ECDHE_ECDSA_AES_128_GCM_SHA256";
    case 0xC02F: return @"ECDHE_RSA_AES_128_GCM_SHA256";
    case 0xC02C: return @"ECDHE_ECDSA_AES_256_GCM_SHA384";
    case 0xC030: return @"ECDHE_RSA_AES_256_GCM_SHA384";
    default: return [NSString stringWithFormat:@"0x%04X", (unsigned)c];
  }
}
static BOOL IsGCM(SSLCipherSuite c) { return c == 0x009C || c == 0x009D || c == 0xC02B || c == 0xC02C || c == 0xC02F || c == 0xC030; }

#pragma mark - tiny protobuf reader

static BOOL PBVarint(const uint8_t *p, size_t n, size_t *pos, uint64_t *out) {
  uint64_t v = 0; int shift = 0;
  while (*pos < n && shift < 64) { uint8_t b = p[(*pos)++]; v |= (uint64_t)(b & 0x7f) << shift; if (!(b & 0x80)) { *out = v; return YES; } shift += 7; }
  return NO;
}
// Finds length-delimited field `want` in a message; returns its range.
static BOOL PBField(const uint8_t *p, size_t n, uint32_t want, const uint8_t **val, size_t *vlen) {
  size_t pos = 0;
  while (pos < n) {
    uint64_t key; if (!PBVarint(p, n, &pos, &key)) return NO;
    uint32_t field = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!PBVarint(p, n, &pos, &d)) return NO; }
    else if (wt == 2) {
      uint64_t l; if (!PBVarint(p, n, &pos, &l) || l > n - pos) return NO;
      if (field == want) { *val = p + pos; *vlen = (size_t)l; return YES; }
      pos += (size_t)l;
    } else if (wt == 1) { if (n - pos < 8) return NO; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) return NO; pos += 4; }
    else return NO;
  }
  return NO;
}

#pragma mark - probe

@implementation WANetProbe

static BOOL TLSWriteAll(SSLContextRef ctx, const uint8_t *d, size_t n) {
  size_t off = 0;
  while (off < n) { size_t w = 0; OSStatus s = SSLWrite(ctx, d + off, n - off, &w); off += w; if (s != noErr && s != errSSLWouldBlock) return NO; if (s == errSSLWouldBlock && w == 0) return NO; }
  return YES;
}
static BOOL TLSReadExact(SSLContextRef ctx, uint8_t *d, size_t n) {
  size_t off = 0;
  while (off < n) { size_t r = 0; OSStatus s = SSLRead(ctx, d + off, n - off, &r); off += r; if (s != noErr && !(s == errSSLWouldBlock && r > 0)) { if (off >= n) break; return NO; } }
  return YES;
}

// One WebSocket binary frame from the server (no fragmentation support needed for the handshake).
static NSData *WSReadFrame(SSLContextRef ctx, int *opcode) {
  uint8_t h[2]; if (!TLSReadExact(ctx, h, 2)) return nil;
  *opcode = h[0] & 0x0f;
  uint64_t len = h[1] & 0x7f;
  if (len == 126) { uint8_t e[2]; if (!TLSReadExact(ctx, e, 2)) return nil; len = ((uint64_t)e[0] << 8) | e[1]; }
  else if (len == 127) { uint8_t e[8]; if (!TLSReadExact(ctx, e, 8)) return nil; len = 0; for (int i = 0; i < 8; i++) len = (len << 8) | e[i]; }
  if (len > 1 << 20) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)len];
  if (len && !TLSReadExact(ctx, [d mutableBytes], (size_t)len)) return nil;
  return d;
}
static BOOL WSWriteBinary(SSLContextRef ctx, const uint8_t *p, size_t n) {
  NSMutableData *f = [NSMutableData data];
  uint8_t b0 = 0x82; [f appendBytes:&b0 length:1];
  if (n < 126) { uint8_t l = (uint8_t)(0x80 | n); [f appendBytes:&l length:1]; }
  else { uint8_t l[3] = {0x80 | 126, (uint8_t)(n >> 8), (uint8_t)n}; [f appendBytes:l length:3]; }
  uint8_t mask[4]; SecRandomCopyBytes(kSecRandomDefault, 4, mask); [f appendBytes:mask length:4];
  NSMutableData *body = [NSMutableData dataWithBytes:p length:n];
  uint8_t *bp = [body mutableBytes]; for (size_t i = 0; i < n; i++) bp[i] ^= mask[i & 3];
  [f appendData:body];
  return TLSWriteAll(ctx, [f bytes], [f length]);
}

static NSString *Hex(const uint8_t *p, size_t n) {
  NSMutableString *s = [NSMutableString string]; for (size_t i = 0; i < n; i++) [s appendFormat:@"%02x", p[i]]; return s;
}

// Returns 0 on success; otherwise a negative stage number. dictVersion is the 4th byte of the "WA" header.
static int RunOnce(int dictVersion, void (^L)(NSString *)) {
  // ---- TCP ----
  struct addrinfo hints, *res = NULL; memset(&hints, 0, sizeof hints); hints.ai_socktype = SOCK_STREAM;
  int gai = getaddrinfo([kHost UTF8String], "443", &hints, &res);
  if (gai != 0 || !res) { L([NSString stringWithFormat:@"DNS: failed (%d)", gai]); return -1; }
  int fd = -1;
  for (struct addrinfo *a = res; a; a = a->ai_next) {
    fd = socket(a->ai_family, a->ai_socktype, a->ai_protocol); if (fd < 0) continue;
    struct timeval tv = {12, 0}; setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv); setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
    int one = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one); setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
    if (connect(fd, a->ai_addr, a->ai_addrlen) == 0) break;
    close(fd); fd = -1;
  }
  freeaddrinfo(res);
  if (fd < 0) { L(@"TCP: connect failed (network down or blocked)"); return -1; }
  L(@"TCP: connected to port 443");

  // ---- TLS (SecureTransport, max TLS 1.2, system certificate validation stays ON) ----
  SSLContextRef ctx = SSLCreateContext(NULL, kSSLClientSide, kSSLStreamType);
  if (!ctx) { close(fd); L(@"TLS: SSLCreateContext failed"); return -2; }
  SSLSetIOFuncs(ctx, WAReadCb, WAWriteCb);
  SSLSetConnection(ctx, (SSLConnectionRef)(intptr_t)fd);
  SSLSetPeerDomainName(ctx, [kHost UTF8String], [kHost length]);
  OSStatus ps = SSLSetProtocolVersionMax(ctx, kTLSProtocol12);
  if (ps != noErr) L([NSString stringWithFormat:@"TLS: cannot cap version to 1.2 (%d)", (int)ps]);

  size_t nsup = 0; SSLGetNumberSupportedCiphers(ctx, &nsup);
  SSLCipherSuite *sup = calloc(nsup ? nsup : 1, sizeof(SSLCipherSuite));
  SSLGetSupportedCiphers(ctx, sup, &nsup);
  BOOL anyGCM = NO; NSMutableString *names = [NSMutableString string];
  for (size_t i = 0; i < nsup; i++) { if (IsGCM(sup[i])) { anyGCM = YES; [names appendFormat:@" %@", CipherName(sup[i])]; } }
  L([NSString stringWithFormat:@"TLS: %lu cipher suites supported; AES-GCM suites: %@", (unsigned long)nsup, anyGCM ? names : @"NONE (iOS 6 has no GCM)"]);
  free(sup);

  OSStatus hs; int tries = 0;
  do { hs = SSLHandshake(ctx); } while (hs == errSSLWouldBlock && ++tries < 3);
  if (hs != noErr) {
    L([NSString stringWithFormat:@"TLS: handshake FAILED, OSStatus %d%@", (int)hs,
       hs == errSSLXCertChainInvalid || hs == errSSLUnknownRootCert || hs == errSSLNoRootCert || hs == errSSLCertExpired
         ? @" (certificate chain not trusted: the device lacks the issuing root CA; bundle it and use SSLSetTrustedRoots / do not disable validation)"
         : (hs == errSSLProtocol || hs == errSSLNegotiation || hs == errSSLClosedAbort || hs == errSSLPeerHandshakeFail
            ? @" (likely no common TLS version / cipher suite with the server)" : @"")]);
    SSLClose(ctx); CFRelease(ctx); close(fd); return -2;
  }
  SSLProtocol pv = kSSLProtocolUnknown; SSLCipherSuite cs = 0;
  SSLGetNegotiatedProtocolVersion(ctx, &pv); SSLGetNegotiatedCipher(ctx, &cs);
  L([NSString stringWithFormat:@"TLS: OK  protocol=%@  cipher=%@", pv == kTLSProtocol12 ? @"TLS 1.2" : (pv == kTLSProtocol11 ? @"TLS 1.1" : (pv == kTLSProtocol1 ? @"TLS 1.0" : [NSString stringWithFormat:@"%d", (int)pv])), CipherName(cs)]);

  // ---- WebSocket upgrade ----
  uint8_t kraw[16]; SecRandomCopyBytes(kSecRandomDefault, 16, kraw);
  char k64[40]; size_t kl = wa_base64_encode(kraw, 16, k64); k64[kl] = 0;
  NSString *req = [NSString stringWithFormat:
    @"GET %@ HTTP/1.1\r\nHost: %@\r\nOrigin: https://web.whatsapp.com\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n", kPath, kHost, k64];
  NSData *rd = [req dataUsingEncoding:NSUTF8StringEncoding];
  if (!TLSWriteAll(ctx, [rd bytes], [rd length])) { L(@"WS: write failed"); SSLClose(ctx); CFRelease(ctx); close(fd); return -3; }
  NSMutableData *resp = [NSMutableData data];
  while ([resp length] < 8192) {
    uint8_t ch; size_t got = 0; OSStatus s = SSLRead(ctx, &ch, 1, &got);
    if (got) { [resp appendBytes:&ch length:1]; if ([resp length] >= 4 && memcmp((const char *)[resp bytes] + [resp length] - 4, "\r\n\r\n", 4) == 0) break; }
    else if (s != noErr && s != errSSLWouldBlock) break;
    else if (s == errSSLWouldBlock) break;
  }
  NSString *head = [[NSString alloc] initWithData:resp encoding:NSISOLatin1StringEncoding];
  NSString *first = [[head componentsSeparatedByString:@"\r\n"] firstObject];
  L([NSString stringWithFormat:@"WS: %@", [first length] ? first : @"(no answer)"]);
  if (![first hasPrefix:@"HTTP/1.1 101"]) { SSLClose(ctx); CFRelease(ctx); close(fd); return -3; }

  // ---- Noise XX: ClientHello -> ServerHello ----
  uint8_t pro[4] = {'W', 'A', 6, (uint8_t)dictVersion}, ep[32], sp[32];
  SecRandomCopyBytes(kSecRandomDefault, 32, ep); SecRandomCopyBytes(kSecRandomDefault, 32, sp);
  wa_xx_client_t c; wa_xx_client_start(&c, pro, ep, sp);
  uint8_t msg[3 + 4 + 36]; // 4-byte WA header + 3-byte length + HandshakeMessage{clientHello{ephemeral}}
  uint8_t hm[36] = {0x12, 0x22, 0x0a, 0x20}; memcpy(hm + 4, c.ePub, 32);
  memcpy(msg, pro, 4); msg[4] = 0; msg[5] = 0; msg[6] = 36; memcpy(msg + 7, hm, 36);
  if (!WSWriteBinary(ctx, msg, sizeof msg)) { L(@"Noise: could not send ClientHello"); SSLClose(ctx); CFRelease(ctx); close(fd); return -4; }
  L([NSString stringWithFormat:@"Noise: ClientHello sent (header WA 6 %d)", dictVersion]);

  int op = 0; NSData *fr = nil;
  for (int i = 0; i < 4; i++) { fr = WSReadFrame(ctx, &op); if (!fr || op == 2) break; if (op == 8) break; }
  if (!fr || op != 2) { L([NSString stringWithFormat:@"Noise: no ServerHello (%@)", fr ? [NSString stringWithFormat:@"WS opcode %d - the server closed the connection", op] : @"timeout / closed"]); SSLClose(ctx); CFRelease(ctx); close(fd); return -4; }
  const uint8_t *p = [fr bytes]; size_t n = [fr length];
  if (n < 3) { L(@"Noise: short answer"); SSLClose(ctx); CFRelease(ctx); close(fd); return -4; }
  size_t blen = ((size_t)p[0] << 16) | ((size_t)p[1] << 8) | p[2];
  L([NSString stringWithFormat:@"Noise: ServerHello frame received (%lu bytes)", (unsigned long)blen]);
  if (blen > n - 3) { L(@"Noise: ServerHello is split across WS frames (not handled in this probe)"); SSLClose(ctx); CFRelease(ctx); close(fd); return -4; }
  const uint8_t *sh = NULL, *eph = NULL, *st = NULL, *pay = NULL; size_t shl = 0, el = 0, stl = 0, pl = 0;
  if (!PBField(p + 3, blen, 3, &sh, &shl) || !PBField(sh, shl, 1, &eph, &el) || !PBField(sh, shl, 2, &st, &stl) || !PBField(sh, shl, 3, &pay, &pl) || el != 32 || stl != 48) {
    L(@"Noise: ServerHello protobuf not understood"); SSLClose(ctx); CFRelease(ctx); close(fd); return -5;
  }
  uint8_t *cert = malloc(pl + 1); size_t certLen = 0; uint8_t srvStatic[32];
  int r = wa_xx_client_server_hello(&c, eph, st, pay, pl, cert, &certLen, srvStatic);
  if (r != 0) {
    L([NSString stringWithFormat:@"Noise: AES-GCM check FAILED at step %d -> handshake constants/prologue differ from the real server", r]);
    free(cert); SSLClose(ctx); CFRelease(ctx); close(fd); return -6;
  }
  L([NSString stringWithFormat:@"Noise: SERVER HELLO VERIFIED. server static key %@..., certificate chain %lu bytes", Hex(srvStatic, 6), (unsigned long)certLen]);
  free(cert);
  SSLClose(ctx); CFRelease(ctx); close(fd);
  return 0;
}

+ (void)runWithLog:(void (^)(NSString *))log done:(void (^)(void))done {
  void (^L)(NSString *) = ^(NSString *s) { dispatch_async(dispatch_get_main_queue(), ^{ if (log) log(s); }); };
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    int st = wa_noise_selftest();
    L(st == 0 ? @"Crypto self-test: OK (SHA-256, HMAC, HKDF, AES-GCM, X25519, Noise XX round trip)" : [NSString stringWithFormat:@"Crypto self-test FAILED at check %d", st]);
    int result = -9;
    if (st == 0) {
      const int versions[2] = {3, 2};
      for (int i = 0; i < 2 && result != 0; i++) {
        L([NSString stringWithFormat:@"--- attempt %d: WA header version %d ---", i + 1, versions[i]]);
        result = RunOnce(versions[i], L);
        if (result == -1 || result == -2 || result == -3) break;        // network/TLS/WS errors do not depend on the header version
      }
    }
    L(result == 0 ? @"RESULT: transport layer and Noise handshake work. Next phase: protobuf ClientPayload + pairing." : [NSString stringWithFormat:@"RESULT: stopped at stage %d (see the line above). Send me this log.", result]);
    dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(); });
  });
}
@end

#pragma mark - UI

@implementation WADiagViewController {
  UITextView *_tv;
  UIButton *_btn;
  BOOL _running;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = WAT(@"Diagnostica rete");
  self.view.backgroundColor = [UIColor whiteColor];
  CGRect b = self.view.bounds;
  _tv = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - 60)];
  _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _tv.editable = NO; _tv.font = [UIFont fontWithName:@"Courier" size:12];
  _tv.text = @"Premi \"Esegui test\": verifica TLS 1.2, WebSocket e handshake Noise con i server WhatsApp.\n";
  [self.view addSubview:_tv];
  _btn = [UIButton buttonWithType:UIButtonTypeRoundedRect];
  _btn.frame = CGRectMake(20, b.size.height - 54, b.size.width - 40, 44);
  _btn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  [_btn setTitle:@"Esegui test" forState:UIControlStateNormal];
  [_btn addTarget:self action:@selector(run) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_btn];
}
- (void)run {
  if (_running) return;
  _running = YES; _btn.enabled = NO; _tv.text = @"";
  WADiagViewController *w = self;
  [WANetProbe runWithLog:^(NSString *l) {
    WADiagViewController *s = w; if (!s) return;
    s->_tv.text = [s->_tv.text stringByAppendingFormat:@"%@\n", l];
    [s->_tv scrollRangeToVisible:NSMakeRange([s->_tv.text length], 0)];
  } done:^{ WADiagViewController *s = w; if (s) { s->_running = NO; s->_btn.enabled = YES; } }];
}
@end

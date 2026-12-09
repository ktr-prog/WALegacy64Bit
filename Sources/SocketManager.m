#import "WAUI.h"
#import "SocketManager.h"
#import "WACrypto.h"
#import <CommonCrypto/CommonDigest.h>
#import <UIKit/UIKit.h>

NSString *const SocketManagerErrorDomain = @"SocketManagerErrorDomain";

NSString *const WASessionKeyMode = @"mode";
NSString *const WASessionKeyClientId = @"clientId";
NSString *const WASessionKeyClientToken = @"clientToken";
NSString *const WASessionKeyServerToken = @"serverToken";
NSString *const WASessionKeyBrowserToken = @"browserToken";
NSString *const WASessionKeyEncKey = @"encKey";
NSString *const WASessionKeyMacKey = @"macKey";
NSString *const WASessionKeyWID = @"wid";
NSString *const WASessionKeyPushName = @"pushName";
NSString *const WASessionKeyCreated = @"created";

static NSString *const kWSGUID = @"258EAFA5-E914-47DA-95CA-C5AB0DC85B11";

enum {
  WSOpContinuation = 0x0,
  WSOpText = 0x1,
  WSOpBinary = 0x2,
  WSOpClose = 0x8,
  WSOpPing = 0x9,
  WSOpPong = 0xA
};

static NSError *SMError(NSInteger code, NSString *msg, NSError *underlying) {
  NSMutableDictionary *ui = [NSMutableDictionary dictionaryWithObject:(msg ? msg : @"Errore di rete.") forKey:NSLocalizedDescriptionKey];
  if (underlying) [ui setObject:underlying forKey:NSUnderlyingErrorKey];
  return [NSError errorWithDomain:SocketManagerErrorDomain code:code userInfo:ui];
}

@interface SocketManager () <NSStreamDelegate>
@end

@implementation SocketManager {
  NSInputStream *_in;
  NSOutputStream *_out;
  NSMutableData *_readBuf;
  NSUInteger _readOff;
  NSMutableData *_writeBuf;
  NSUInteger _writeOff;
  SocketManagerState _state;
  BOOL _upgradeSent;
  BOOL _closeSent;
  NSString *_wsKey;
  NSTimer *_connectTimer, *_keepAliveTimer, *_closeTimer;
  NSInteger _fragOpcode;               // 0 = no fragmented message in progress
  NSMutableData *_fragBuf;
  NSUInteger _tagCounter;
  // session resume (legacy login/takeover)
  NSDictionary *_resumeSession;
  int _resumePhase;                    // 0 idle, 1 waiting init answer, 2 waiting login answer, 3 done
  NSString *_initTag, *_loginTag;
}

@synthesize delegate, url, origin, connectTimeout, keepAliveInterval, keepAliveMessage, maxMessageSize;
@synthesize waVersion, browserDescription, browserShortName;
@synthesize state = _state;

+ (SocketManager *)shared {
  static SocketManager *m = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ m = [[SocketManager alloc] init]; });
  return m;
}

- (id)init {
  if ((self = [super init])) {
    self.url = [NSURL URLWithString:@"wss://web.whatsapp.com/ws/chat"];
    self.origin = @"https://web.whatsapp.com";
    self.connectTimeout = 20;
    self.keepAliveInterval = 20;
    self.keepAliveMessage = @"?,,";
    self.maxMessageSize = 16 * 1024 * 1024;
    self.waVersion = [NSArray arrayWithObjects:[NSNumber numberWithInt:0], [NSNumber numberWithInt:3], [NSNumber numberWithInt:2390], nil];
    self.browserDescription = [NSString stringWithFormat:@"WALegacy on %@", [[UIDevice currentDevice] model]];
    self.browserShortName = @"WALegacy";
    _readBuf = [[NSMutableData alloc] init];
    _writeBuf = [[NSMutableData alloc] init];
    _state = SocketManagerStateDisconnected;
  }
  return self;
}

#pragma mark - Connection lifecycle

- (NSTimer *)scheduleTimer:(NSTimeInterval)t selector:(SEL)sel repeats:(BOOL)repeats {
  NSTimer *timer = [NSTimer timerWithTimeInterval:t target:self selector:sel userInfo:nil repeats:repeats];
  [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
  return timer;
}

- (void)connect {
  if (_state != SocketManagerStateDisconnected) return;
  NSURL *u = self.url;
  NSString *scheme = [[u scheme] lowercaseString];
  BOOL secure = [scheme isEqualToString:@"wss"];
  if ([[u host] length] == 0 || !(secure || [scheme isEqualToString:@"ws"])) {
    [self finishWithCode:1006 reason:nil error:SMError(SocketManagerErrorBadURL, @"URL WebSocket non valido.", nil)];
    return;
  }
  NSInteger port = [u port] ? [[u port] integerValue] : (secure ? 443 : 80);

  [_readBuf setLength:0]; _readOff = 0;
  [_writeBuf setLength:0]; _writeOff = 0;
  _fragOpcode = 0; _fragBuf = nil;
  _upgradeSent = NO; _closeSent = NO;

  CFReadStreamRef rs = NULL;
  CFWriteStreamRef ws = NULL;
  CFStreamCreatePairWithSocketToHost(kCFAllocatorDefault, (__bridge CFStringRef)[u host], (UInt32)port, &rs, &ws);
  if (!rs || !ws) {
    if (rs) CFRelease(rs);
    if (ws) CFRelease(ws);
    [self finishWithCode:1006 reason:nil error:SMError(SocketManagerErrorStreamSetup, @"Impossibile creare gli stream di rete.", nil)];
    return;
  }
  CFReadStreamSetProperty(rs, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
  CFWriteStreamSetProperty(ws, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
  _in = (__bridge_transfer NSInputStream *)rs;
  _out = (__bridge_transfer NSOutputStream *)ws;

  if (secure) {   // default settings keep full certificate-chain and host-name validation enabled
    [_in setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey];
    [_out setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey];
  }
  // VoIP socket: with UIBackgroundModes "voip" iOS keeps this connection alive while the app is suspended and wakes the app the moment
  // data (a new message) arrives, so notifications come in almost instantly even with the app closed (not force-quit).
  [_in setProperty:NSStreamNetworkServiceTypeVoIP forKey:NSStreamNetworkServiceType];
  [_out setProperty:NSStreamNetworkServiceTypeVoIP forKey:NSStreamNetworkServiceType];
  _in.delegate = self;
  _out.delegate = self;
  NSRunLoop *rl = [NSRunLoop mainRunLoop];
  [_in scheduleInRunLoop:rl forMode:NSRunLoopCommonModes];
  [_out scheduleInRunLoop:rl forMode:NSRunLoopCommonModes];

  _state = SocketManagerStateConnecting;
  _connectTimer = [self scheduleTimer:self.connectTimeout selector:@selector(connectTimedOut) repeats:NO];
  [_in open];
  [_out open];
}

- (void)connectTimedOut {
  _connectTimer = nil;
  if (_state == SocketManagerStateConnecting || _state == SocketManagerStateHandshaking)
    [self finishWithCode:1006 reason:nil error:SMError(SocketManagerErrorTimeout, @"Timeout della connessione.", nil)];
}

- (void)disconnect {
  switch (_state) {
    case SocketManagerStateDisconnected: return;
    case SocketManagerStateOpen:
      [self sendCloseWithCode:1000 reason:nil];
      _state = SocketManagerStateClosing;
      [_closeTimer invalidate];
      _closeTimer = [self scheduleTimer:2.0 selector:@selector(closeTimedOut) repeats:NO];
      break;
    case SocketManagerStateClosing: break;
    default:
      [self finishWithCode:1000 reason:nil error:nil];
  }
}

- (void)closeTimedOut {
  _closeTimer = nil;
  if (_state == SocketManagerStateClosing) [self finishWithCode:1000 reason:nil error:nil];
}

// Closes the streams and clears all per-connection state. Idempotent.
- (void)teardown {
  [_connectTimer invalidate]; _connectTimer = nil;
  [_keepAliveTimer invalidate]; _keepAliveTimer = nil;
  [_closeTimer invalidate]; _closeTimer = nil;
  NSRunLoop *rl = [NSRunLoop mainRunLoop];
  if (_in) { _in.delegate = nil; [_in removeFromRunLoop:rl forMode:NSRunLoopCommonModes]; [_in close]; _in = nil; }
  if (_out) { _out.delegate = nil; [_out removeFromRunLoop:rl forMode:NSRunLoopCommonModes]; [_out close]; _out = nil; }
  _state = SocketManagerStateDisconnected;
  [_readBuf setLength:0]; _readOff = 0;
  [_writeBuf setLength:0]; _writeOff = 0;
  _fragOpcode = 0; _fragBuf = nil;
  _resumeSession = nil; _resumePhase = 0; _initTag = nil; _loginTag = nil;
}

- (void)finishWithCode:(NSInteger)code reason:(NSString *)reason error:(NSError *)error {
  [self teardown];
  id<SocketManagerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(socketManager:didCloseWithCode:reason:error:)])
    [d socketManager:self didCloseWithCode:code reason:reason error:error];
}

// Sends a close frame (best effort) when possible, then ends the connection with an error.
- (void)failWithWSCode:(NSInteger)wsCode errorCode:(NSInteger)errorCode message:(NSString *)message underlying:(NSError *)underlying {
  if (_state == SocketManagerStateDisconnected) return;
  if (_state == SocketManagerStateOpen && wsCode > 0 && !_closeSent) [self sendCloseWithCode:wsCode reason:nil];
  [self finishWithCode:(wsCode > 0 ? wsCode : 1006) reason:message error:SMError(errorCode, message, underlying)];
}

#pragma mark - NSStreamDelegate

- (void)stream:(NSStream *)s handleEvent:(NSStreamEvent)event {
  if (s != _in && s != _out) return;
  switch (event) {
    case NSStreamEventHasBytesAvailable:
      if (s == _in) [self readAvailable];
      break;
    case NSStreamEventHasSpaceAvailable:
      if (s == _out) {
        if (!_upgradeSent && _state == SocketManagerStateConnecting) [self sendUpgradeRequest];
        [self flush];
      }
      break;
    case NSStreamEventErrorOccurred: {
      NSError *e = [s streamError];
      [self failWithWSCode:0 errorCode:SocketManagerErrorIO
                   message:[NSString stringWithFormat:@"Errore di rete: %@", [e localizedDescription]] underlying:e];
      break;
    }
    case NSStreamEventEndEncountered:
      if (_state == SocketManagerStateClosing) [self finishWithCode:1000 reason:nil error:nil];
      else [self failWithWSCode:0 errorCode:SocketManagerErrorIO message:WAT(@"Connessione chiusa dal server.") underlying:nil];
      break;
    default:
      break;
  }
}

- (void)readAvailable {
  uint8_t buf[8192];
  while (_in && [_in hasBytesAvailable]) {
    NSInteger n = [_in read:buf maxLength:sizeof buf];
    if (n > 0) {
      [_readBuf appendBytes:buf length:(NSUInteger)n];
    } else if (n < 0) {
      NSError *e = [_in streamError];
      [self failWithWSCode:0 errorCode:SocketManagerErrorIO
                   message:[NSString stringWithFormat:@"Errore di lettura: %@", [e localizedDescription]] underlying:e];
      return;
    } else {
      break;
    }
  }
  if (_state != SocketManagerStateDisconnected) [self processInput];
}

#pragma mark - Output

- (void)enqueue:(NSData *)data {
  [_writeBuf appendData:data];
  [self flush];
}

- (void)flush {
  while (_out && _writeOff < [_writeBuf length] && [_out hasSpaceAvailable]) {
    NSInteger n = [_out write:((const uint8_t *)[_writeBuf bytes]) + _writeOff maxLength:[_writeBuf length] - _writeOff];
    if (n > 0) {
      _writeOff += (NSUInteger)n;
    } else if (n < 0) {
      NSError *e = [_out streamError];
      [self failWithWSCode:0 errorCode:SocketManagerErrorIO
                   message:[NSString stringWithFormat:@"Errore di scrittura: %@", [e localizedDescription]] underlying:e];
      return;
    } else {
      break;
    }
  }
  if (_writeOff >= [_writeBuf length]) {
    [_writeBuf setLength:0]; _writeOff = 0;
  } else if (_writeOff > 65536) {
    [_writeBuf replaceBytesInRange:NSMakeRange(0, _writeOff) withBytes:NULL length:0];
    _writeOff = 0;
  }
}

// Builds a masked client frame (RFC 6455 §5.2/§5.3) and queues it. No state checks.
- (void)writeFrameOpcode:(uint8_t)opcode payload:(NSData *)payload {
  if (!_out) return;
  NSUInteger n = [payload length];
  NSMutableData *f = [NSMutableData dataWithCapacity:n + 14];
  uint8_t b0 = (uint8_t)(0x80 | (opcode & 0x0F));
  [f appendBytes:&b0 length:1];
  if (n < 126) {
    uint8_t b1 = (uint8_t)(0x80 | n);
    [f appendBytes:&b1 length:1];
  } else if (n <= 0xFFFF) {
    uint8_t h[3] = {0x80 | 126, (uint8_t)(n >> 8), (uint8_t)n};
    [f appendBytes:h length:3];
  } else {
    uint8_t h[9];
    h[0] = 0x80 | 127;
    uint64_t len64 = (uint64_t)n;
    for (int i = 0; i < 8; i++) h[1 + i] = (uint8_t)(len64 >> (56 - 8 * i));
    [f appendBytes:h length:9];
  }
  uint8_t mask[4];
  arc4random_buf(mask, 4);
  [f appendBytes:mask length:4];
  NSUInteger off = [f length];
  [f increaseLengthBy:n];
  uint8_t *dst = (uint8_t *)[f mutableBytes] + off;
  const uint8_t *src = (const uint8_t *)[payload bytes];
  for (NSUInteger i = 0; i < n; i++) dst[i] = src[i] ^ mask[i & 3];
  [self enqueue:f];
}

- (void)sendCloseWithCode:(NSInteger)code reason:(NSString *)reason {
  if (_closeSent) return;
  _closeSent = YES;
  NSMutableData *p = [NSMutableData data];
  if (code > 0) {
    uint8_t c[2] = {(uint8_t)(code >> 8), (uint8_t)code};
    [p appendBytes:c length:2];
    NSData *r = [reason dataUsingEncoding:NSUTF8StringEncoding];
    if ([r length] > 0 && [r length] <= 123) [p appendData:r];
  }
  [self writeFrameOpcode:WSOpClose payload:p];
}

- (BOOL)sendFrameOpcode:(uint8_t)opcode payload:(NSData *)payload {
  if (_state != SocketManagerStateOpen || !payload) return NO;
  [self writeFrameOpcode:opcode payload:payload];
  return _state == SocketManagerStateOpen;   // a write error inside flush closes the socket
}

- (BOOL)sendText:(NSString *)text {
  NSData *d = [text dataUsingEncoding:NSUTF8StringEncoding];
  return d ? [self sendFrameOpcode:WSOpText payload:d] : NO;
}

- (BOOL)sendData:(NSData *)data { return [self sendFrameOpcode:WSOpBinary payload:data]; }

- (NSString *)nextTag {
  return [NSString stringWithFormat:@"%ld.--%lu", (long)[[NSDate date] timeIntervalSince1970], (unsigned long)(_tagCounter++)];
}

- (NSString *)sendJSON:(id)object tag:(NSString *)tag {
  if (!object || ![NSJSONSerialization isValidJSONObject:object]) return nil;
  NSData *json = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
  if (!json) return nil;
  if ([tag length] == 0) tag = [self nextTag];
  NSMutableData *p = [NSMutableData dataWithData:[[tag stringByAppendingString:@","] dataUsingEncoding:NSUTF8StringEncoding]];
  [p appendData:json];
  return [self sendFrameOpcode:WSOpText payload:p] ? tag : nil;
}

- (NSString *)sendBinary:(NSData *)payload tag:(NSString *)tag {
  if (!payload) return nil;
  if ([tag length] == 0) tag = [self nextTag];
  NSMutableData *p = [NSMutableData dataWithData:[[tag stringByAppendingString:@","] dataUsingEncoding:NSUTF8StringEncoding]];
  [p appendData:payload];
  return [self sendFrameOpcode:WSOpBinary payload:p] ? tag : nil;
}

- (void)keepAliveFired {
  if (_state != SocketManagerStateOpen) return;
  if ([self.keepAliveMessage length]) [self sendText:self.keepAliveMessage];
  else [self writeFrameOpcode:WSOpPing payload:[NSData data]];
}

#pragma mark - HTTP Upgrade handshake

- (void)sendUpgradeRequest {
  _upgradeSent = YES;
  NSURL *u = self.url;
  BOOL secure = [[[u scheme] lowercaseString] isEqualToString:@"wss"];
  NSInteger port = [u port] ? [[u port] integerValue] : (secure ? 443 : 80);
  NSString *host = (port == (secure ? 443 : 80)) ? [u host] : [NSString stringWithFormat:@"%@:%ld", [u host], (long)port];
  NSString *path = [[u path] length] ? [u path] : @"/";
  if ([[u query] length]) path = [path stringByAppendingFormat:@"?%@", [u query]];
  NSData *keyBytes = [WACrypto randomBytes:16];
  if (!keyBytes) {
    [self failWithWSCode:0 errorCode:SocketManagerErrorHandshake message:@"Generatore casuale non disponibile." underlying:nil];
    return;
  }
  _wsKey = [WACrypto base64Encode:keyBytes];
  NSMutableString *req = [NSMutableString string];
  [req appendFormat:@"GET %@ HTTP/1.1\r\n", path];
  [req appendFormat:@"Host: %@\r\n", host];
  [req appendString:@"Upgrade: websocket\r\nConnection: Upgrade\r\n"];
  [req appendFormat:@"Sec-WebSocket-Key: %@\r\nSec-WebSocket-Version: 13\r\n", _wsKey];
  if ([self.origin length]) [req appendFormat:@"Origin: %@\r\n", self.origin];
  [req appendString:@"User-Agent: WALegacyNative/1.0 (iOS)\r\n\r\n"];
  _state = SocketManagerStateHandshaking;
  [self enqueue:[req dataUsingEncoding:NSUTF8StringEncoding]];
}

- (NSString *)expectedAccept {
  NSData *in = [[_wsKey stringByAppendingString:kWSGUID] dataUsingEncoding:NSASCIIStringEncoding];
  uint8_t digest[CC_SHA1_DIGEST_LENGTH];
  CC_SHA1([in bytes], (CC_LONG)[in length], digest);
  return [WACrypto base64Encode:[NSData dataWithBytes:digest length:sizeof digest]];
}

- (void)failHandshake:(NSString *)msg {
  [self failWithWSCode:0 errorCode:SocketManagerErrorHandshake message:msg underlying:nil];
}

// Returns YES once the upgrade was accepted (state becomes Open); NO if more bytes are needed or on failure.
- (BOOL)processHandshake {
  static const uint8_t crlf2[4] = {13, 10, 13, 10};
  NSData *term = [NSData dataWithBytes:crlf2 length:4];
  NSRange r = [_readBuf rangeOfData:term options:0 range:NSMakeRange(0, [_readBuf length])];
  if (r.location == NSNotFound) {
    if ([_readBuf length] > 16384) [self failHandshake:@"Risposta HTTP troppo lunga."];
    return NO;
  }
  NSString *head = [[NSString alloc] initWithBytes:[_readBuf bytes] length:r.location encoding:NSISOLatin1StringEncoding];
  NSArray *lines = [head componentsSeparatedByString:@"\r\n"];
  NSArray *status = [[lines objectAtIndex:0] componentsSeparatedByString:@" "];
  if ([status count] < 2 || ![[status objectAtIndex:0] hasPrefix:@"HTTP/1."]) { [self failHandshake:@"Risposta HTTP non valida."]; return NO; }
  if ([[status objectAtIndex:1] integerValue] != 101) {
    [self failHandshake:[NSString stringWithFormat:@"Upgrade WebSocket rifiutato dal server (%@).", [lines objectAtIndex:0]]];
    return NO;
  }
  NSMutableDictionary *h = [NSMutableDictionary dictionary];
  for (NSUInteger i = 1; i < [lines count]; i++) {
    NSString *line = [lines objectAtIndex:i];
    NSRange c = [line rangeOfString:@":"];
    if (c.location == NSNotFound) continue;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSString *k = [[[line substringToIndex:c.location] stringByTrimmingCharactersInSet:ws] lowercaseString];
    NSString *v = [[line substringFromIndex:NSMaxRange(c)] stringByTrimmingCharactersInSet:ws];
    [h setObject:v forKey:k];
  }
  if ([[[h objectForKey:@"upgrade"] lowercaseString] rangeOfString:@"websocket"].location == NSNotFound ||
      [[[h objectForKey:@"connection"] lowercaseString] rangeOfString:@"upgrade"].location == NSNotFound) {
    [self failHandshake:@"Intestazioni Upgrade/Connection mancanti."]; return NO;
  }
  if (![[h objectForKey:@"sec-websocket-accept"] isEqualToString:[self expectedAccept]]) {
    [self failHandshake:@"Sec-WebSocket-Accept non valido."]; return NO;
  }
  if ([[h objectForKey:@"sec-websocket-extensions"] length] > 0) {   // none was offered, so none may be used
    [self failHandshake:@"Il server ha attivato estensioni WebSocket non richieste."]; return NO;
  }
  [_readBuf replaceBytesInRange:NSMakeRange(0, r.location + 4) withBytes:NULL length:0];
  _readOff = 0;
  [self opened];
  return YES;
}

- (void)opened {
  _state = SocketManagerStateOpen;
  [_connectTimer invalidate]; _connectTimer = nil;
  if (self.keepAliveInterval > 0)
    _keepAliveTimer = [self scheduleTimer:self.keepAliveInterval selector:@selector(keepAliveFired) repeats:YES];
  if (_resumeSession) {
    _resumePhase = 1;
    _initTag = [self sendAdminInitWithClientId:[_resumeSession objectForKey:WASessionKeyClientId]];
  }
  id<SocketManagerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(socketManagerDidOpen:)]) [d socketManagerDidOpen:self];
}

#pragma mark - Frame parser

- (void)processInput {
  if (_state == SocketManagerStateHandshaking && ![self processHandshake]) return;
  [self parseFrames];
}

- (void)parseFrames {
  while (_state == SocketManagerStateOpen || _state == SocketManagerStateClosing) {
    const uint8_t *b = (const uint8_t *)[_readBuf bytes] + _readOff;
    NSUInteger avail = [_readBuf length] - _readOff;
    if (avail < 2) break;

    BOOL fin = (b[0] & 0x80) != 0;
    uint8_t opcode = b[0] & 0x0F;
    if (b[0] & 0x70) { [self failWithWSCode:1002 errorCode:SocketManagerErrorProtocol message:@"Bit RSV inattesi." underlying:nil]; return; }
    if (b[1] & 0x80) { [self failWithWSCode:1002 errorCode:SocketManagerErrorProtocol message:@"Frame del server mascherato." underlying:nil]; return; }

    uint64_t plen = b[1] & 0x7F;
    NSUInteger hdr = 2;
    if (plen == 126) {
      if (avail < 4) break;
      plen = ((uint64_t)b[2] << 8) | b[3];
      hdr = 4;
    } else if (plen == 127) {
      if (avail < 10) break;
      plen = 0;
      for (int i = 0; i < 8; i++) plen = (plen << 8) | b[2 + i];
      hdr = 10;
      if (plen >> 63) { [self failWithWSCode:1002 errorCode:SocketManagerErrorProtocol message:@"Lunghezza frame non valida." underlying:nil]; return; }
    }
    BOOL control = (opcode & 0x08) != 0;
    if (control && (!fin || plen > 125)) { [self failWithWSCode:1002 errorCode:SocketManagerErrorProtocol message:@"Frame di controllo non valido." underlying:nil]; return; }
    if (plen > (uint64_t)self.maxMessageSize) { [self failWithWSCode:1009 errorCode:SocketManagerErrorMessageTooLarge message:@"Messaggio troppo grande." underlying:nil]; return; }
    if (avail < hdr + (NSUInteger)plen) break;

    NSData *payload = [NSData dataWithBytes:b + hdr length:(NSUInteger)plen];
    _readOff += hdr + (NSUInteger)plen;
    [self handleFrameOpcode:opcode fin:fin payload:payload];
    if (_state == SocketManagerStateDisconnected) return;   // the handler (or the delegate) closed the socket
  }
  if (_readOff > 0 && _readOff == [_readBuf length]) {
    [_readBuf setLength:0]; _readOff = 0;
  } else if (_readOff > 65536) {
    [_readBuf replaceBytesInRange:NSMakeRange(0, _readOff) withBytes:NULL length:0];
    _readOff = 0;
  }
}

- (void)handleFrameOpcode:(uint8_t)opcode fin:(BOOL)fin payload:(NSData *)payload {
  switch (opcode) {
    case WSOpPing:
      if (_state == SocketManagerStateOpen) [self writeFrameOpcode:WSOpPong payload:payload];
      return;
    case WSOpPong:
      return;
    case WSOpClose:
      [self handleClosePayload:payload];
      return;
    case WSOpText:
    case WSOpBinary:
      if (_fragOpcode != 0) { [self failWithWSCode:1002 errorCode:SocketManagerErrorProtocol message:@"Frame dati durante un messaggio frammentato." underlying:nil]; return; }
      if (_state != SocketManagerStateOpen) return;   // data after we started closing is ignored
      if (fin) { [self deliverMessageOpcode:opcode data:payload]; }
      else { _fragOpcode = opcode; _fragBuf = [NSMutableData dataWithData:payload]; }
      return;
    case WSOpContinuation:
      if (_fragOpcode == 0) { [self failWithWSCode:1002 errorCode:SocketManagerErrorProtocol message:@"Frame di continuazione inatteso." underlying:nil]; return; }
      if ([_fragBuf length] + [payload length] > self.maxMessageSize) {
        [self failWithWSCode:1009 errorCode:SocketManagerErrorMessageTooLarge message:@"Messaggio troppo grande." underlying:nil];
        return;
      }
      [_fragBuf appendData:payload];
      if (fin) {
        NSData *whole = _fragBuf; uint8_t op = (uint8_t)_fragOpcode;
        _fragBuf = nil; _fragOpcode = 0;
        if (_state == SocketManagerStateOpen) [self deliverMessageOpcode:op data:whole];
      }
      return;
    default:
      [self failWithWSCode:1002 errorCode:SocketManagerErrorProtocol message:@"Opcode WebSocket sconosciuto." underlying:nil];
  }
}

- (void)handleClosePayload:(NSData *)payload {
  const uint8_t *p = (const uint8_t *)[payload bytes];
  NSUInteger n = [payload length];
  NSInteger code = 1005;
  NSString *reason = nil;
  if (n == 1) { [self failWithWSCode:1002 errorCode:SocketManagerErrorProtocol message:@"Frame di chiusura non valido." underlying:nil]; return; }
  if (n >= 2) {
    code = ((NSInteger)p[0] << 8) | p[1];
    if (n > 2) reason = [[NSString alloc] initWithBytes:p + 2 length:n - 2 encoding:NSUTF8StringEncoding];
  }
  if (!_closeSent) {
    NSInteger echo = (code >= 1000 && code <= 4999 && code != 1005 && code != 1006) ? code : (code == 1005 ? 0 : 1002);
    [self sendCloseWithCode:echo reason:nil];
  }
  BOOL clean = (code == 1000 || code == 1001 || code == 1005);
  [self finishWithCode:code reason:reason
                 error:clean ? nil : SMError(SocketManagerErrorIO, [NSString stringWithFormat:@"Il server ha chiuso la connessione (codice %ld%@%@).", (long)code, reason ? @": " : @"", reason ? reason : @""], nil)];
}

#pragma mark - Message dispatch (legacy "tag,payload" framing)

- (void)deliverMessageOpcode:(uint8_t)opcode data:(NSData *)data {
  if (opcode == WSOpText) {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) { [self failWithWSCode:1007 errorCode:SocketManagerErrorInvalidUTF8 message:@"Frame di testo non UTF-8." underlying:nil]; return; }
    [self handleText:text];
  } else {
    [self handleBinary:data];
  }
}

- (void)deliverRawText:(NSString *)text {
  id<SocketManagerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(socketManager:didReceiveText:)]) [d socketManager:self didReceiveText:text];
}

- (void)handleText:(NSString *)text {
  NSRange c = [text rangeOfString:@","];
  if (c.location == NSNotFound || c.location == 0 || c.location > 64) { [self deliverRawText:text]; return; }
  NSString *tag = [text substringToIndex:c.location];
  NSString *body = [text substringFromIndex:NSMaxRange(c)];
  id json = nil;
  if ([body length]) {
    json = [NSJSONSerialization JSONObjectWithData:[body dataUsingEncoding:NSUTF8StringEncoding]
                                           options:NSJSONReadingAllowFragments error:NULL];
  }
  if (!json) { [self deliverRawText:text]; return; }
  [self processResumeJSON:json tag:tag];
  if (_state == SocketManagerStateDisconnected) return;
  id<SocketManagerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(socketManager:didReceiveJSON:tag:)]) [d socketManager:self didReceiveJSON:json tag:tag];
}

- (void)handleBinary:(NSData *)data {
  const uint8_t *p = (const uint8_t *)[data bytes];
  NSUInteger n = [data length];
  NSUInteger limit = n < 65 ? n : 65;
  NSUInteger i = 0;
  BOOL tagOK = NO;
  for (; i < limit; i++) {
    if (p[i] == ',') { tagOK = (i > 0); break; }
    if (p[i] < 0x20 || p[i] > 0x7E) break;
  }
  NSString *tag = nil;
  NSData *payload = data;
  if (tagOK) {
    tag = [[NSString alloc] initWithBytes:p length:i encoding:NSASCIIStringEncoding];
    payload = [data subdataWithRange:NSMakeRange(i + 1, n - i - 1)];
  }
  id<SocketManagerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(socketManager:didReceiveBinary:tag:)]) [d socketManager:self didReceiveBinary:payload tag:tag];
}

#pragma mark - Legacy protocol messages

- (NSString *)sendAdminInitWithClientId:(NSString *)clientId {
  if ([clientId length] == 0) return nil;
  NSArray *browser = [NSArray arrayWithObjects:(self.browserDescription ? self.browserDescription : @"WALegacy"),
                                               (self.browserShortName ? self.browserShortName : @"WALegacy"), nil];
  NSArray *msg = [NSArray arrayWithObjects:@"admin", @"init", self.waVersion, browser, clientId, [NSNumber numberWithBool:YES], nil];
  return [self sendJSON:msg tag:nil];
}

- (NSString *)requestNewRef {
  return [self sendJSON:[NSArray arrayWithObjects:@"admin", @"Conn", @"reref", nil] tag:nil];
}

- (NSString *)loginWithClientToken:(NSString *)clientToken serverToken:(NSString *)serverToken clientId:(NSString *)clientId {
  if (!clientToken || !serverToken || !clientId) return nil;
  return [self sendJSON:[NSArray arrayWithObjects:@"admin", @"login", clientToken, serverToken, clientId, @"takeover", nil] tag:nil];
}

- (NSString *)answerChallenge:(NSData *)challenge macKey:(NSData *)macKey serverToken:(NSString *)serverToken clientId:(NSString *)clientId {
  NSString *sig = [WACrypto challengeResponseForChallenge:challenge macKey:macKey];
  if (!sig || !serverToken || !clientId) return nil;
  return [self sendJSON:[NSArray arrayWithObjects:@"admin", @"challenge", sig, serverToken, clientId, nil] tag:nil];
}

#pragma mark - Session resume

- (BOOL)resumeSession:(NSDictionary *)session {
  if (_state != SocketManagerStateDisconnected || ![session isKindOfClass:[NSDictionary class]]) return NO;
  NSString *keys[] = {WASessionKeyClientId, WASessionKeyClientToken, WASessionKeyServerToken};
  for (int i = 0; i < 3; i++) {
    id v = [session objectForKey:keys[i]];
    if (![v isKindOfClass:[NSString class]] || [v length] == 0) return NO;
  }
  id mk = [session objectForKey:WASessionKeyMacKey];
  if (![mk isKindOfClass:[NSData class]] || [mk length] != 32) return NO;
  _resumeSession = [session copy];
  _resumePhase = 0;
  [self connect];
  return YES;
}

- (void)endResumeWithStatus:(NSInteger)status {
  _resumePhase = 3;
  id<SocketManagerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(socketManager:didResumeSessionWithStatus:)]) [d socketManager:self didResumeSessionWithStatus:status];
}

- (void)processResumeJSON:(id)json tag:(NSString *)tag {
  if (!_resumeSession) return;
  if ([json isKindOfClass:[NSDictionary class]]) {
    NSInteger status = [[json objectForKey:@"status"] integerValue];
    if (_resumePhase == 1 && [tag isEqualToString:_initTag]) {
      if (status == 200) {
        _resumePhase = 2;
        _loginTag = [self loginWithClientToken:[_resumeSession objectForKey:WASessionKeyClientToken]
                                   serverToken:[_resumeSession objectForKey:WASessionKeyServerToken]
                                      clientId:[_resumeSession objectForKey:WASessionKeyClientId]];
        if (!_loginTag) [self endResumeWithStatus:0];
      } else {
        [self endResumeWithStatus:status];
      }
    } else if (_resumePhase == 2 && [tag isEqualToString:_loginTag]) {
      [self endResumeWithStatus:status];
    }
  } else if ([json isKindOfClass:[NSArray class]] && [json count] >= 2 && [[json objectAtIndex:0] isEqual:@"Cmd"]) {
    NSDictionary *cmd = [json objectAtIndex:1];
    if ([cmd isKindOfClass:[NSDictionary class]] && [[cmd objectForKey:@"type"] isEqual:@"challenge"]) {
      NSString *b64 = [cmd objectForKey:@"challenge"];
      NSData *challenge = [b64 isKindOfClass:[NSString class]] ? [WACrypto base64Decode:b64] : nil;
      if (challenge) {
        [self answerChallenge:challenge macKey:[_resumeSession objectForKey:WASessionKeyMacKey]
                  serverToken:[_resumeSession objectForKey:WASessionKeyServerToken]
                     clientId:[_resumeSession objectForKey:WASessionKeyClientId]];
      }
    }
  }
}

@end

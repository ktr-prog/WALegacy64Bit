#import "WACallManager.h"
#import "WACallNet.h"
#import "WACallAudio.h"
#import "WACallVideo.h"
#import "WACrypto.h"
#import <UIKit/UIKit.h>

NSString *const WACallStateDidChangeNotification = @"WACallStateDidChange";
enum { kPtAudio = 111, kPtVideo = 97 };

static NSString *Rand(int n, NSString *alphabet) { NSMutableString *s = [NSMutableString string]; int i; for (i = 0; i < n; i++) [s appendFormat:@"%C", [alphabet characterAtIndex:arc4random() % [alphabet length]]]; return s; }
static NSString *B64(NSData *d) { return [WACrypto base64Encode:d]; }                  // NSData's own base64 API only exists from iOS 7
static NSData *Unb64(NSString *s) { return [s length] ? [WACrypto base64Decode:s] : nil; }

@implementation WACallManager {
  WACallState _state; NSString *_peer, *_callId, *_endReason; BOOL _video, _incoming;
  WACallNet *_net; WACallAudio *_audio; WACallVideo *_vid; AVCaptureSession *_cap;
  NSDictionary *_offer; NSData *_myKey, *_mySalt; NSTimer *_ring; NSDate *_connectedAt; BOOL _gathered, _remoteSet;
  UILocalNotification *_ln; BOOL _muted, _speaker; UIBackgroundTaskIdentifier _bg;
}
@synthesize signaling, stunHost, stunPort;
- (WACallState)state { return _state; }
- (NSString *)peer { return _peer; } - (NSString *)callId { return _callId; } - (NSString *)endReason { return _endReason; }
- (BOOL)video { return _video; } - (BOOL)incoming { return _incoming; }
- (BOOL)muted { return _muted; } - (BOOL)speaker { return _speaker; }
- (void)setMuted:(BOOL)m { _muted = m; _audio.muted = m; }
- (void)setSpeaker:(BOOL)s { _speaker = s; [_audio setSpeaker:s]; }
- (NSTimeInterval)duration { return _connectedAt ? -[_connectedAt timeIntervalSinceNow] : 0; }
- (CALayer *)remoteVideoLayer { return _video ? _vid.remoteLayer : nil; }

+ (WACallManager *)shared { static WACallManager *m = nil; static dispatch_once_t once; dispatch_once(&once, ^{ m = [[WACallManager alloc] init]; }); return m; }
- (id)init { if ((self = [super init])) { stunHost = @"stun.l.google.com"; stunPort = 19302; _bg = UIBackgroundTaskInvalid; } return self; }

+ (NSData *)encodeSignal:(NSDictionary *)s { return [NSJSONSerialization dataWithJSONObject:s options:0 error:NULL]; }
+ (NSDictionary *)decodeSignal:(NSData *)d { id o = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil; return [o isKindOfClass:[NSDictionary class]] ? o : nil; }

#pragma mark state machine

- (BOOL)canGo:(WACallState)to {
  switch (_state) {
    case WACallStateIdle: return to == WACallStateOutgoing || to == WACallStateIncoming;
    case WACallStateOutgoing: return to == WACallStateConnecting || to == WACallStateEnded;
    case WACallStateIncoming: return to == WACallStateConnecting || to == WACallStateEnded;
    case WACallStateConnecting: return to == WACallStateConnected || to == WACallStateEnded;
    case WACallStateConnected: return to == WACallStateEnded;
    case WACallStateEnded: return to == WACallStateIdle;
  }
  return NO;
}
- (BOOL)go:(WACallState)to reason:(NSString *)why {
  if (![self canGo:to]) return NO;
  _state = to; if (why) _endReason = why;
  NSMutableDictionary *u = [NSMutableDictionary dictionaryWithObject:[NSNumber numberWithInt:to] forKey:@"state"]; if (why) [u setObject:why forKey:@"reason"];
  [[NSNotificationCenter defaultCenter] postNotificationName:WACallStateDidChangeNotification object:self userInfo:u];
  return YES;
}
- (void)send:(NSDictionary *)m { id<WACallSignaling> s = self.signaling; if (s) [s callManager:self sendSignal:m]; }
- (NSDictionary *)base:(NSString *)type { return [NSDictionary dictionaryWithObjectsAndKeys:type, @"type", _callId, @"callId", nil]; }

#pragma mark outgoing

- (BOOL)startCallTo:(NSString *)peer video:(BOOL)video {
  if (_state != WACallStateIdle || ![peer length]) return NO;
  _peer = [peer copy]; _callId = Rand(16, @"0123456789ABCDEF"); _video = video; _incoming = NO; _endReason = nil; _connectedAt = nil; _remoteSet = NO;
  [self go:WACallStateOutgoing reason:nil];
  [self beginBackgroundTask];
  [self prepareNet:YES];
  [self startRing:45];
  WACallNet *n = _net; NSString *cid = _callId;
  [n gatherCandidates:stunHost port:stunPort completion:^(NSArray *cands) {
    if (n != self->_net || ![cid isEqualToString:self->_callId]) return;
    NSMutableDictionary *o = [NSMutableDictionary dictionaryWithDictionary:[self base:@"offer"]];
    [o setObject:[NSNumber numberWithBool:self->_video] forKey:@"video"]; [o setObject:n.localUfrag forKey:@"ufrag"]; [o setObject:n.localPwd forKey:@"pwd"];
    NSMutableData *k = [NSMutableData dataWithData:self->_myKey]; [k appendData:self->_mySalt]; [o setObject:B64(k) forKey:@"key"]; [o setObject:cands forKey:@"cands"];
    [self send:o];
  }];
  return YES;
}
- (void)prepareNet:(BOOL)controlling {
  _net = [[WACallNet alloc] init]; _net.controlling = controlling;
  _net.localUfrag = Rand(8, @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"); _net.localPwd = Rand(24, @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789");
  _myKey = [WACallNet randomBytes:16]; _mySalt = [WACallNet randomBytes:14];
  if (![_net open]) { [self endWithReason:@"error" notify:YES]; return; }
  __unsafe_unretained WACallManager *me = self;
  _net.onConnected = ^{ [me iceConnected]; };
  _net.onFailed = ^{ [me endWithReason:@"noroute" notify:YES]; };
  _net.onMedia = ^(uint8_t pt, uint16_t seq, uint32_t ts, BOOL marker, NSData *payload) {
    if (pt == kPtAudio) [me->_audio receiveOpus:payload seq:seq]; else if (pt == kPtVideo) [me->_vid receivePacket:payload timestamp:ts marker:marker];
  };
}

#pragma mark incoming

- (void)receiveSignal:(NSDictionary *)m fromPeer:(NSString *)peer {
  NSString *t = [m objectForKey:@"type"], *cid = [m objectForKey:@"callId"]; if (![t length] || ![cid length]) return;
  if ([t isEqualToString:@"offer"]) {
    if (_state != WACallStateIdle) { [self sendRaw:@"hangup" callId:cid reason:@"busy"]; return; }
    _peer = [peer copy]; _callId = [cid copy]; _video = [[m objectForKey:@"video"] boolValue]; _incoming = YES; _offer = m; _endReason = nil; _connectedAt = nil; _remoteSet = NO;
    [self go:WACallStateIncoming reason:nil]; [self beginBackgroundTask];
    [self startRing:45]; [self notifyIncoming];
    return;
  }
  if (![cid isEqualToString:_callId]) return;
  if ([t isEqualToString:@"answer"] && !_incoming && !_remoteSet && (_state == WACallStateOutgoing || _state == WACallStateConnecting || _state == WACallStateConnected)) {
    NSData *k = Unb64([m objectForKey:@"key"]); if ([k length] != 30) { [self endWithReason:@"error" notify:YES]; return; }
    [self applyRemote:m keyBlob:k];
    [_ring invalidate]; _ring = nil;
    if (_state == WACallStateOutgoing) [self go:WACallStateConnecting reason:nil];
    [_net startChecksWithTimeout:20];
  } else if ([t isEqualToString:@"candidates"]) {
    NSArray *c = [m objectForKey:@"cands"]; if ([c count]) [_net addRemoteCandidates:c];
  } else if ([t isEqualToString:@"hangup"]) {
    [self endWithReason:[m objectForKey:@"reason"] ? [m objectForKey:@"reason"] : @"hangup" notify:NO];
  }
}
- (void)applyRemote:(NSDictionary *)m keyBlob:(NSData *)k {
  _net.remoteUfrag = [m objectForKey:@"ufrag"]; _net.remotePwd = [m objectForKey:@"pwd"];
  [_net setSendKey:_myKey salt:_mySalt recvKey:[k subdataWithRange:NSMakeRange(0, 16)] recvSalt:[k subdataWithRange:NSMakeRange(16, 14)]];
  [_net addRemoteCandidates:[m objectForKey:@"cands"]]; _remoteSet = YES;
}
- (void)accept {
  if (_state != WACallStateIncoming) return;
  NSData *k = Unb64([_offer objectForKey:@"key"]); if ([k length] != 30) { [self endWithReason:@"error" notify:YES]; return; }
  [_ring invalidate]; _ring = nil; [self cancelNotification];
  [self prepareNet:NO]; if (!_net) return;
  [self applyRemote:_offer keyBlob:k];
  [self go:WACallStateConnecting reason:nil];
  WACallNet *n = _net; NSString *cid = _callId;
  [n gatherCandidates:stunHost port:stunPort completion:^(NSArray *cands) {
    if (n != self->_net || ![cid isEqualToString:self->_callId]) return;
    NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary:[self base:@"answer"]];
    [a setObject:n.localUfrag forKey:@"ufrag"]; [a setObject:n.localPwd forKey:@"pwd"];
    NSMutableData *kb = [NSMutableData dataWithData:self->_myKey]; [kb appendData:self->_mySalt]; [a setObject:B64(kb) forKey:@"key"]; [a setObject:cands forKey:@"cands"];
    [self send:a];
    [n startChecksWithTimeout:20];
  }];
}
- (void)reject { if (_state == WACallStateIncoming) { [self sendRaw:@"hangup" callId:_callId reason:@"reject"]; [self endWithReason:@"reject" notify:NO]; } }
- (void)hangup { if (_state == WACallStateIdle || _state == WACallStateEnded) return; [self endWithReason:@"hangup" notify:YES]; }
- (void)sendRaw:(NSString *)type callId:(NSString *)cid reason:(NSString *)why {
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObjectsAndKeys:type, @"type", cid, @"callId", nil]; if (why) [d setObject:why forKey:@"reason"]; [self send:d];
}

#pragma mark media

- (void)iceConnected {
  if (_state != WACallStateConnecting && _state != WACallStateOutgoing) return;
  if (_state == WACallStateOutgoing) [self go:WACallStateConnecting reason:nil];
  if (![self go:WACallStateConnected reason:nil]) return;
  _connectedAt = [NSDate date];
  _audio = [[WACallAudio alloc] init]; _audio.muted = _muted;
  __unsafe_unretained WACallManager *me = self;
  _audio.onEncoded = ^(NSData *f, uint32_t ts) { [me->_net sendMedia:f pt:kPtAudio timestamp:ts marker:NO]; };
  if (![_audio start]) { [self endWithReason:@"error" notify:YES]; return; }
  [_audio setSpeaker:_speaker || _video];
  if (_video) {
    _vid = [[WACallVideo alloc] init];
    _vid.onPacket = ^(NSData *p, uint32_t ts, BOOL mk) { [me->_net sendMedia:p pt:kPtVideo timestamp:ts marker:mk]; };
    if (_cap) [_vid attachToSession:_cap];
  }
}
- (void)attachCaptureSession:(AVCaptureSession *)s { _cap = s; if (_vid) [_vid attachToSession:s]; }

#pragma mark end / timers / background

- (void)startRing:(NSTimeInterval)sec { [_ring invalidate]; _ring = [NSTimer scheduledTimerWithTimeInterval:sec target:self selector:@selector(ringTimeout) userInfo:nil repeats:NO]; }
- (void)ringTimeout { _ring = nil; if (_state == WACallStateOutgoing || _state == WACallStateIncoming) [self endWithReason:@"timeout" notify:YES]; }
- (void)endWithReason:(NSString *)why notify:(BOOL)tell {
  if (_state == WACallStateIdle || _state == WACallStateEnded) return;
  if (tell && _callId) [self sendRaw:@"hangup" callId:_callId reason:why];
  [_ring invalidate]; _ring = nil; [self cancelNotification];
  [_audio stop]; _audio = nil; [_vid detach]; _vid = nil; [_net close]; _net = nil; _offer = nil;
  [self go:WACallStateEnded reason:why];
  [self endBackgroundTask];
  [self performSelector:@selector(toIdle) withObject:nil afterDelay:1.0];
}
- (void)toIdle { if (_state == WACallStateEnded) { _state = WACallStateIdle; _peer = nil; _callId = nil; [[NSNotificationCenter defaultCenter] postNotificationName:WACallStateDidChangeNotification object:self userInfo:[NSDictionary dictionaryWithObject:[NSNumber numberWithInt:WACallStateIdle] forKey:@"state"]]; } }
- (void)notifyIncoming {                                                          // locked screen / background: the app was woken by the VoIP socket
  if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive) return;
  _ln = [[UILocalNotification alloc] init];
  _ln.alertBody = [NSString stringWithFormat:@"%@ – %@", _peer, _video ? @"Videochiamata in arrivo" : @"Chiamata in arrivo"]; _ln.alertAction = @"Rispondi";
  _ln.soundName = UILocalNotificationDefaultSoundName; _ln.userInfo = [NSDictionary dictionaryWithObject:_callId forKey:@"callId"];
  [[UIApplication sharedApplication] presentLocalNotificationNow:_ln];
}
- (void)cancelNotification { if (_ln) { [[UIApplication sharedApplication] cancelLocalNotification:_ln]; _ln = nil; } }
- (void)beginBackgroundTask {                                                     // keeps signalling + audio alive if the user presses Home during the call
  if (_bg != UIBackgroundTaskInvalid) return;
  _bg = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{ [self endBackgroundTask]; }];
}
- (void)endBackgroundTask { if (_bg != UIBackgroundTaskInvalid) { [[UIApplication sharedApplication] endBackgroundTask:_bg]; _bg = UIBackgroundTaskInvalid; } }

#pragma mark self test

+ (void)runSelfTest:(NSTimeInterval)seconds completion:(void (^)(NSString *))done {
  WACallNet *a = [[WACallNet alloc] init], *b = [[WACallNet alloc] init];
  if (![a open] || ![b open]) { done(@"socket UDP: errore"); return; }
  a.controlling = YES; b.controlling = NO; a.localUfrag = @"aaaa1111"; a.localPwd = @"passwordpasswordpassworA"; b.localUfrag = @"bbbb2222"; b.localPwd = @"passwordpasswordpassworB";
  a.remoteUfrag = b.localUfrag; a.remotePwd = b.localPwd; b.remoteUfrag = a.localUfrag; b.remotePwd = a.localPwd;
  NSData *k = [WACallNet randomBytes:16], *s = [WACallNet randomBytes:14]; [a setSendKey:k salt:s recvKey:k recvSalt:s]; [b setSendKey:k salt:s recvKey:k recvSalt:s];
  __block int sent = 0, got = 0; __block BOOL connected = NO; WACallAudio *au = [[WACallAudio alloc] init];
  b.onMedia = ^(uint8_t pt, uint16_t seq, uint32_t ts, BOOL m, NSData *p) { got++; [au receiveOpus:p seq:seq]; };          // B's packets are A's microphone, played back
  b.onConnected = ^{ connected = YES; };
  au.onEncoded = ^(NSData *f, uint32_t ts) { sent++; [a sendMedia:f pt:kPtAudio timestamp:ts marker:NO]; };
  NSMutableArray *ca = [NSMutableArray array], *cb = [NSMutableArray array];
  [a gatherCandidates:nil port:0 completion:^(NSArray *x) { [ca addObjectsFromArray:x]; }];
  [b gatherCandidates:nil port:0 completion:^(NSArray *x) { [cb addObjectsFromArray:x]; }];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    NSMutableArray *la = [NSMutableArray array], *lb = [NSMutableArray array];       // loop back through 127.0.0.1 with each socket's own port
    for (NSDictionary *c in ca) [la addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"127.0.0.1", @"ip", [c objectForKey:@"port"], @"port", nil]];
    for (NSDictionary *c in cb) [lb addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"127.0.0.1", @"ip", [c objectForKey:@"port"], @"port", nil]];
    [a addRemoteCandidates:lb]; [b addRemoteCandidates:la]; [a startChecksWithTimeout:5]; [b startChecksWithTimeout:5];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      BOOL audioOk = [au start];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ((int64_t)(int)(seconds * 1000)) * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [au stop]; [a close]; [b close];
        done([NSString stringWithFormat:@"ICE: %@\nAudio (VoiceProcessingIO + Opus): %@\nPacchetti Opus inviati: %d, ricevuti e decifrati (SRTP): %d", connected ? @"ok" : @"NESSUNA ROUTE", audioOk ? @"ok" : @"ERRORE", sent, got]);
      });
    });
  });
}
@end

// WACallManager: call state machine, signalling and glue between the transport (WACallNet) and the media (WACallAudio / WACallVideo).
//
//   idle -> outgoing -> connecting -> connected -> ended -> idle        (caller)
//   idle -> incoming -> connecting -> connected -> ended -> idle        (callee)
//
// Signalling messages (NSDictionary, JSON-serialisable) are carried by whatever secure channel the app already has: implement WACallSignaling.
//   offer      {type, callId, video, ufrag, pwd, key (base64, 16-byte key + 14-byte salt), cands:[{ip,port,type}]}
//   answer     {type, callId, ufrag, pwd, key, cands}
//   candidates {type, callId, cands}
//   hangup     {type, callId, reason: hangup|reject|busy|timeout|noroute|error}
// The SRTP keys travel inside the offer/answer, so that channel MUST be end-to-end encrypted (the app's Signal sessions are).
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

typedef enum { WACallStateIdle = 0, WACallStateOutgoing, WACallStateIncoming, WACallStateConnecting, WACallStateConnected, WACallStateEnded } WACallState;
extern NSString *const WACallStateDidChangeNotification;      // object: WACallManager, userInfo: {state: NSNumber, reason: NSString?}

@class WACallManager;
@protocol WACallSignaling <NSObject>
- (void)callManager:(WACallManager *)m sendSignal:(NSDictionary *)signal;
@end

@interface WACallManager : NSObject
@property (nonatomic, assign) id<WACallSignaling> signaling;               // not retained: the owner outlives the call
@property (nonatomic, copy) NSString *stunHost; @property (nonatomic, assign) int stunPort;   // default stun.l.google.com:19302
@property (nonatomic, readonly) WACallState state;
@property (nonatomic, readonly, copy) NSString *peer, *callId, *endReason;
@property (nonatomic, readonly) BOOL video, incoming;
@property (nonatomic, readonly) NSTimeInterval duration;                   // seconds since connected
@property (nonatomic, assign) BOOL muted, speaker;
@property (nonatomic, readonly) CALayer *remoteVideoLayer;                  // nil for voice calls

+ (WACallManager *)shared;
- (BOOL)startCallTo:(NSString *)peer video:(BOOL)video;
- (void)receiveSignal:(NSDictionary *)signal fromPeer:(NSString *)peer;
- (void)accept;
- (void)reject;
- (void)hangup;
- (void)attachCaptureSession:(AVCaptureSession *)session;                  // video calls: the call screen's camera session
+ (NSData *)encodeSignal:(NSDictionary *)s;                                  // JSON bytes, for channels that carry data
+ (NSDictionary *)decodeSignal:(NSData *)d;

// Pipeline check with no peer: microphone -> Opus -> SRTP -> UDP on 127.0.0.1 -> SRTP -> jitter buffer -> Opus -> speaker, for `seconds`. Use headphones.
+ (void)runSelfTest:(NSTimeInterval)seconds completion:(void (^)(NSString *report))done;
@end

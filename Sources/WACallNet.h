// WACallNet: UDP transport for calls on iOS 6 / armv7.
//   - STUN (RFC 5389) binding requests: server-reflexive address discovery + ICE-style connectivity checks
//     (USERNAME, MESSAGE-INTEGRITY, FINGERPRINT), so the NAT pinhole is opened in both directions
//   - RTP (RFC 3550) framing and SRTP AES_CM_128_HMAC_SHA1_80 (RFC 3711) built on CommonCrypto only
// No TURN relay: if both peers are behind symmetric NATs the checks time out and the call fails ("no route").
#import <Foundation/Foundation.h>

@interface WASrtp : NSObject
- (id)initWithMasterKey:(NSData *)key16 salt:(NSData *)salt14;              // derives the session keys (RFC 3711 section 4.3, kdr = 0)
- (NSData *)protectRtp:(NSData *)rtp;                                        // plain RTP packet -> SRTP packet (adds the 10-byte tag)
- (NSData *)unprotectSrtp:(NSData *)srtp;                                    // SRTP packet -> plain RTP packet, nil if authentication fails
@end

@interface WACallNet : NSObject
@property (nonatomic, copy) void (^onMedia)(uint8_t pt, uint16_t seq, uint32_t ts, BOOL marker, NSData *payload);   // runs on the network queue
@property (nonatomic, copy) void (^onConnected)(void);                      // first valid STUN check answered (main queue)
@property (nonatomic, copy) void (^onFailed)(void);                         // no route after the timeout (main queue)
@property (nonatomic, readonly) BOOL connected;
@property (nonatomic, copy) NSString *localUfrag, *localPwd, *remoteUfrag, *remotePwd;
@property (nonatomic, assign) BOOL controlling;
@property (nonatomic, readonly) uint32_t ssrc;

- (BOOL)open;                                                                // binds a UDP socket on an ephemeral port
- (void)gatherCandidates:(NSString *)stunHost port:(int)port completion:(void (^)(NSArray *cands))done;   // [{ip, port, type: host|srflx}], main queue
- (void)addRemoteCandidates:(NSArray *)cands;
- (void)startChecksWithTimeout:(NSTimeInterval)seconds;
- (void)setSendKey:(NSData *)key salt:(NSData *)salt recvKey:(NSData *)rkey recvSalt:(NSData *)rsalt;
- (void)sendMedia:(NSData *)payload pt:(uint8_t)pt timestamp:(uint32_t)ts marker:(BOOL)marker;
- (void)close;
+ (NSData *)randomBytes:(int)n;
@end

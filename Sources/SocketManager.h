#import <Foundation/Foundation.h>

// WebSocket client (RFC 6455) built directly on NSInputStream / NSOutputStream, with TLS for wss://.
// Everything runs on the main run loop: call every method from the main thread; all delegate
// callbacks arrive on the main thread as well.
//
// On top of the transport it understands the "legacy WhatsApp Web" framing:
//   text frame   :  <tag>,<json>
//   binary frame :  <tag>,<raw bytes>      (payload handed over untouched; see WACrypto to decrypt)

typedef enum {
  SocketManagerStateDisconnected = 0,
  SocketManagerStateConnecting,     // TCP/TLS in progress
  SocketManagerStateHandshaking,    // HTTP Upgrade sent, waiting for 101
  SocketManagerStateOpen,
  SocketManagerStateClosing         // close frame sent, waiting for the peer
} SocketManagerState;

extern NSString *const SocketManagerErrorDomain;
enum {
  SocketManagerErrorBadURL = 1,
  SocketManagerErrorStreamSetup,
  SocketManagerErrorTimeout,
  SocketManagerErrorHandshake,
  SocketManagerErrorProtocol,
  SocketManagerErrorMessageTooLarge,
  SocketManagerErrorInvalidUTF8,
  SocketManagerErrorIO
};

// Keys of the persisted legacy session (dictionary stored by WASession in the Keychain).
extern NSString *const WASessionKeyMode;           // @"legacy"
extern NSString *const WASessionKeyClientId;       // Base64 of the 16-byte client id
extern NSString *const WASessionKeyClientToken;
extern NSString *const WASessionKeyServerToken;
extern NSString *const WASessionKeyBrowserToken;
extern NSString *const WASessionKeyEncKey;         // NSData, 32 bytes
extern NSString *const WASessionKeyMacKey;         // NSData, 32 bytes
extern NSString *const WASessionKeyWID;
extern NSString *const WASessionKeyPushName;
extern NSString *const WASessionKeyCreated;

@class SocketManager;

@protocol SocketManagerDelegate <NSObject>
@optional
// The HTTP Upgrade completed; frames can be sent.
- (void)socketManagerDidOpen:(SocketManager *)manager;
// Always called exactly once per connection attempt that ends. `error` is nil for a clean close.
- (void)socketManager:(SocketManager *)manager didCloseWithCode:(NSInteger)code reason:(NSString *)reason error:(NSError *)error;
// Text frame of the form  tag,json  (json = NSDictionary / NSArray / fragment object).
- (void)socketManager:(SocketManager *)manager didReceiveJSON:(id)json tag:(NSString *)tag;
// Binary frame of the form  tag,<bytes>. `tag` is nil when the frame has no recognisable tag, and
// `payload` is then the whole frame.
- (void)socketManager:(SocketManager *)manager didReceiveBinary:(NSData *)payload tag:(NSString *)tag;
// Any text frame that is not  tag,json  (for instance the server's "!<timestamp>" keep-alive answers).
- (void)socketManager:(SocketManager *)manager didReceiveText:(NSString *)text;
// Result of -resumeSession: (status 200 = the server accepted the stored tokens).
- (void)socketManager:(SocketManager *)manager didResumeSessionWithStatus:(NSInteger)status;
@end

@interface SocketManager : NSObject

+ (SocketManager *)shared;

@property (nonatomic, weak) id<SocketManagerDelegate> delegate;
@property (nonatomic, readonly) SocketManagerState state;

@property (nonatomic, copy) NSURL *url;                       // default wss://web.whatsapp.com/ws
@property (nonatomic, copy) NSString *origin;                 // default https://web.whatsapp.com
@property (nonatomic, assign) NSTimeInterval connectTimeout;  // TCP + TLS + Upgrade, default 20 s
@property (nonatomic, assign) NSTimeInterval keepAliveInterval; // default 20 s, 0 disables
@property (nonatomic, copy) NSString *keepAliveMessage;       // default "?,,"; nil/empty = WebSocket ping frames
@property (nonatomic, assign) NSUInteger maxMessageSize;      // default 16 MB (frames and reassembled messages)

// Values announced in the legacy "admin init" message.
@property (nonatomic, copy) NSArray *waVersion;               // default [0,3,2390]
@property (nonatomic, copy) NSString *browserDescription;     // shown in the phone's "linked devices" list
@property (nonatomic, copy) NSString *browserShortName;

- (void)connect;
- (void)disconnect;                                           // sends a close frame, then closes (2 s grace)

// Raw sends. All return NO if the socket is not open.
- (BOOL)sendText:(NSString *)text;
- (BOOL)sendData:(NSData *)data;                              // one binary frame, as is
- (NSString *)nextTag;                                        // "<unix time>.--<counter>"
- (NSString *)sendJSON:(id)object tag:(NSString *)tag;        // writes  tag,json ; returns the tag or nil
- (NSString *)sendBinary:(NSData *)payload tag:(NSString *)tag; // writes  tag,<payload> ; returns the tag or nil

// Legacy Web protocol messages. Each returns the tag used (the server answers with the same tag).
- (NSString *)sendAdminInitWithClientId:(NSString *)clientIdBase64;
- (NSString *)requestNewRef;
- (NSString *)loginWithClientToken:(NSString *)clientToken serverToken:(NSString *)serverToken clientId:(NSString *)clientId;
- (NSString *)answerChallenge:(NSData *)challenge macKey:(NSData *)macKey serverToken:(NSString *)serverToken clientId:(NSString *)clientId;

// Reconnects with a session previously stored by WASession: opens the socket, sends init, then
// login/takeover, and answers the server's challenge automatically with the stored macKey.
// Returns NO if the dictionary is incomplete or the socket is not idle.
- (BOOL)resumeSession:(NSDictionary *)session;

@end

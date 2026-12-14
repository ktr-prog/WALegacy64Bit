#import <Foundation/Foundation.h>

// Multi-device ("companion") pairing over wss://web.whatsapp.com/ws/chat:
// TLS 1.2 (SecureTransport) -> WebSocket -> Noise XX -> ClientPayload(registration) -> pair-device
// (QR refs) -> pair-success (HMAC + XEdDSA) -> pair-device-sign -> reconnect with the login payload.
// Protocol constants/field numbers come from Baileys (WAProto.proto, WABinary/constants.ts).
@class WAPairing;
@class UIImage;
@class WAMessage;
@class WAChat;
@protocol WAPairingDelegate <NSObject>
- (void)pairing:(WAPairing *)p status:(NSString *)text;            // progress line for the UI
- (void)pairing:(WAPairing *)p showQR:(NSString *)qr ttl:(NSTimeInterval)ttl;
- (void)pairing:(WAPairing *)p succeeded:(NSDictionary *)info;      // keys: jid, lid, platform, businessName
- (void)pairing:(WAPairing *)p loggedIn:(NSDictionary *)info;       // server accepted the stored login (<success>)
- (void)pairing:(WAPairing *)p failed:(NSString *)reason;
@end

@interface WAPairing : NSObject
@property (nonatomic, assign) id<WAPairingDelegate> delegate;       // callbacks arrive on the main thread
- (void)start;                                                      // new pairing (or login when creds are stored)
- (void)stop;
- (BOOL)advanceQR;      // show the next QR ref (call when the current one expires); NO = none left
- (void)kick;                                                       // reconnect now (network back / app active)
- (BOOL)isConnected;
- (void)resyncNow;                                                   // reconnect immediately and fetch everything missed
- (BOOL)resyncDone;                                                  // connected and the queued messages have all arrived
- (BOOL)sendMedia:(NSDictionary *)media toUser:(NSString *)user group:(NSString *)gjid msgId:(NSString *)mid;   // media: kind (image/audio), data, mime, seconds, width, height, thumb
- (BOOL)publishStatusImage:(NSData *)jpg width:(int)w height:(int)h caption:(NSString *)cap msgId:(NSString *)mid recipients:(NSArray *)phones;   // real status (status@broadcast)
- (void)fetchLinkedDevices:(void (^)(NSArray *devs, NSString *err))cb;   // each: {id:NSNumber, me:BOOL}
- (void)removeLinkedDevice:(int)dev completion:(void (^)(BOOL ok))cb;
- (BOOL)sendText:(NSString *)text toGroup:(NSString *)gjid msgId:(NSString *)mid quote:(NSDictionary *)q;
- (BOOL)sendText:(NSString *)text toUser:(NSString *)user msgId:(NSString *)mid quote:(NSDictionary *)q;
- (BOOL)sendText:(NSString *)text toGroup:(NSString *)gjid msgId:(NSString *)mid;   // real group text, any thread
- (BOOL)sendText:(NSString *)text toUser:(NSString *)user msgId:(NSString *)mid;   // 1:1 text, any thread; YES = queued
+ (NSDictionary *)presenceForPhone:(NSString *)digits;     // @{online: NSNumber, last: NSDate} or nil
+ (NSString *)aboutForPhone:(NSString *)digits;              // real WhatsApp "Info" text (nil until fetched)
+ (BOOL)notifyOnlineForPhone:(NSString *)digits;
+ (void)setNotifyOnline:(BOOL)on forPhone:(NSString *)digits;
- (void)subscribePresenceOf:(NSString *)digits;
- (void)sendReadFor:(WAChat *)c messages:(NSArray *)msgs;   // blue ticks for the sender (and "read" on the phone / WhatsApp Web)
- (void)fetchAboutOf:(NSString *)digits;
+ (void)appendLog:(NSString *)s;
+ (NSString *)resolveMentions:(NSString *)text;   // "@4917..." / "@<lid>" -> "@Name" when the person is known
- (void)rejectCall:(NSString *)cid creator:(NSString *)creator;
- (void)resumePendingMedia;
- (void)startMediaDownload:(WAMessage *)m chat:(WAChat *)c media:(NSDictionary *)media;   // also for old media from the history, when it is shown
- (void)downloadDocument:(WAMessage *)m chat:(WAChat *)c;     // tap on a document bubble: download + decrypt + save to Documents/WALegacy Downloads
- (BOOL)sendPollVote:(NSArray *)idxs forPoll:(WAMessage *)pm toUser:(NSString *)user group:(NSString *)gjid;
- (BOOL)sendReaction:(NSString *)emoji toMessageId:(NSString *)orig fromMe:(BOOL)fm participant:(NSString *)part toUser:(NSString *)user group:(NSString *)gjid;   // empty emoji removes the reaction
- (BOOL)revokeStatusId:(NSString *)orig;   // removes one of our statuses for everybody
- (BOOL)editMessageId:(NSString *)orig text:(NSString *)text toUser:(NSString *)user group:(NSString *)gjid;   // edit the text of one of our own messages
- (BOOL)revokeMessageId:(NSString *)orig toUser:(NSString *)user group:(NSString *)gjid;   // "delete for everyone" of one of our own messages
- (BOOL)sendPlain:(NSData *)plainMessage toUser:(NSString *)user group:(NSString *)gjid msgId:(NSString *)mid;   // pre-built WAProto Message (location, contact card)
- (void)createGroupNamed:(NSString *)subject phones:(NSArray *)phones chatId:(NSString *)cid;
- (void)groupAdd:(NSArray *)phones to:(NSString *)gjid;
- (void)groupRemove:(NSArray *)phones from:(NSString *)gjid;
- (void)groupLeave:(NSString *)gjid;
- (void)refreshGroup:(NSString *)gjid;
+ (NSString *)newMessageId;
+ (NSString *)recipientUserForChatName:(NSString *)name;                          // phone digits for a chat, nil if unknown
- (void)blockUser:(NSString *)phone block:(BOOL)b;                // real WhatsApp block / unblock of a phone number
+ (void)pushMyAbout:(NSString *)text;                              // publishes the "Info" text so contacts see it
+ (void)pushMyPhoto:(UIImage *)img;                                // publishes the profile picture
+ (WAPairing *)live;                                                // the persistent connection (survives the QR screen)
+ (void)setLive:(WAPairing *)p;
+ (NSString *)recentLog:(int)n;                                     // last n lines of the live connection log
+ (BOOL)hasStoredLogin;
+ (void)logLoginState;
+ (void)clearStoredLogin;
- (void)sendChatState:(BOOL)typing toChat:(WAChat *)c;   // typing… / stopped
+ (void)appBecameActive:(BOOL)active;   // presence: available only while the app is on screen
- (void)sendPresenceForState;
@end

extern NSString *const WALiveLogChanged;
extern NSString *const WAPresenceChanged;      // object: phone digits (main thread); also posted when an About text arrives

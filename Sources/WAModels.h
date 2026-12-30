#import <UIKit/UIKit.h>

typedef enum { WAKindText = 0, WAKindImage, WAKindAudio, WAKindSystem, WAKindLocation, WAKindUnsupported, WAKindDate, WAKindContact, WAKindAlbum, WAKindPoll, WAKindDocument } WAKind;

// Delivery state of an outgoing message, shown as ticks next to the time:
//   Sending   = small clock
//   Sent      = 1 grey tick   (reached the server; recipient offline / no connection)
//   Delivered = 2 grey ticks  (reached the recipient's device, not read yet)
//   Read      = 2 blue ticks  (read by the recipient)
typedef enum { WAMsgSending = 0, WAMsgSent, WAMsgDelivered, WAMsgRead } WAMsgState;

@interface WAMessage : NSObject
@property (nonatomic, assign) WAKind kind;
@property (nonatomic, assign) BOOL outgoing;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, copy) NSString *audioPath;   // file path or ipod-library:// URL string
@property (nonatomic, copy) NSString *audioTitle;
@property (nonatomic, copy) NSString *audioArtist;
@property (nonatomic, copy) NSString *audioAlbum;
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, copy) NSString *lazyImagePath;        // photo still being decoded in the background (m.image is a flat placeholder of the right size)
- (void)ensureImage;                                         // decode it now (call before using m.image as real content)
@property (nonatomic, strong) NSMutableArray *reactions;  // NSDictionary: who, emoji
@property (nonatomic, strong) id audioView;               // cached WAAudioView
@property (nonatomic, assign) WAMsgState state;           // outgoing messages only
@property (nonatomic, copy) NSString *replyName;          // quoted message (Reply), nil if none
@property (nonatomic, copy) NSString *replyText;
@property (nonatomic, copy) NSString *replyId;             // WhatsApp id of the quoted message / status (sent on the wire)
@property (nonatomic, copy) NSString *replyParticipant;    // digits of the quoted message author
@property (nonatomic, assign) BOOL replyFromMe;
@property (nonatomic, assign) BOOL starred;                // starred by the user ("Messaggi con stella")
@property (nonatomic, assign) BOOL expanded;               // very long text shown in full (not saved)
@property (nonatomic, assign) BOOL edited;                 // text was edited by the sender ("Modificato")
@property (nonatomic, strong) NSMutableArray *readBy;      // group: phones that read it
@property (nonatomic, strong) NSMutableArray *deliveredTo; // group: phones it was delivered to
@property (nonatomic, assign) BOOL replyStatus;            // quoted item is a status
@property (nonatomic, assign) double latitude;            // WAKindLocation
@property (nonatomic, assign) double longitude;
@property (nonatomic, assign) BOOL showSender;              // group chat: show the author name above the bubble
@property (nonatomic, strong) NSArray *albumItems;          // WAKindAlbum: the photos/videos grouped in this bubble (display only, never saved)
@property (nonatomic, copy) NSString *stickerSrc;           // outgoing sticker: path of the original WebP file
@property (nonatomic, assign) BOOL sticker;                 // WebP sticker (shown without a bubble)
@property (nonatomic, assign) BOOL viewOnce;                // voice note that can be heard a single time
@property (nonatomic, copy) NSString *senderPhone;         // group incoming: digits of the author (thumbnail)
@property (nonatomic, copy) NSString *senderName;          // incoming: contact name (audio thumbnail)
@property (nonatomic, assign) BOOL mapRequested;          // snapshot already being loaded
@property (nonatomic, assign) float audioSpeed;           // playback rate: 1, 1.5 or 2 (0 = 1)
@property (nonatomic, copy) NSString *videoPath;          // WAKindImage with a video: file in Documents (image = poster frame)
- (BOOL)isVideo;                                            // a video, also before its file has arrived
@property (nonatomic, copy) NSString *mediaFile;             // photo / voice note file name in Documents (persisted)
@property (nonatomic, copy) NSString *msgId;                // WhatsApp message id of a sent message (receipts match on it)
@property (nonatomic, assign) int mediaTag;               // text placeholder for media: 1 photo, 2 video, 3 voice, 4 place (shows a classic icon)
@property (nonatomic, copy) NSString *docName, *docMime, *docFile;   // WAKindDocument: shown name, mime type, saved path relative to Documents ("WALegacy Downloads/name.pdf"), nil until downloaded
@property (nonatomic, assign) double docSize;                        // bytes
@property (nonatomic, copy) NSString *docError;                      // last download error, shown on the bubble
@property (nonatomic, copy) NSString *contactName;        // WAKindContact
@property (nonatomic, copy) NSString *contactPhone;
@property (nonatomic, assign) BOOL timeInline;
@property (nonatomic, assign) BOOL deletedByOther;          // the sender deleted it for everyone after it arrived: kept, shown red and struck through
@property (nonatomic, copy) NSString *prevText;              // the text before the sender edited it               // (layout) short text: time and ticks on the same line
@property (nonatomic, strong) NSDictionary *dlKeep;           // how it was downloaded: kept, so a lost file can be fetched again
@property (nonatomic, strong) NSDictionary *pendingDl;        // media still to download (kept in the saved chats)
@property (nonatomic, assign) BOOL dlBusy;
@property (nonatomic, copy) NSString *pollQuestion;
@property (nonatomic, strong) NSData *pollSecret;
@property (nonatomic, strong) NSMutableDictionary *pollVotes;   // voter key -> {name, opts:[NSNumber]}; "me" = this account
@property (nonatomic, copy) NSString *pollCreator;             // creator jid as seen on the wire (incoming)
+ (WAMessage *)pollQuestion:(NSString *)q options:(NSArray *)opts secret:(NSData *)sec outgoing:(BOOL)o;
@property (nonatomic, strong) NSArray *pollOptions;        // outgoing poll (transient): question is .text
@property (nonatomic, strong) NSNumber *contactSaved;     // nil = not checked yet
+ (WAMessage *)text:(NSString *)t outgoing:(BOOL)o;
+ (WAMessage *)system:(NSString *)t;
+ (WAMessage *)location:(double)lat lon:(double)lon outgoing:(BOOL)o;
+ (WAMessage *)contact:(NSString *)name phone:(NSString *)phone outgoing:(BOOL)o;
+ (WAMessage *)document:(NSString *)name mime:(NSString *)mime size:(double)size outgoing:(BOOL)o;
- (NSString *)docKindLabel;                                          // "PDF", "ZIP", "RAR", "Word"... from the extension / mime type
- (NSString *)docFullPath;                                           // absolute path of the downloaded file, nil if not on disk
+ (WAMessage *)unsupportedIncoming;                       // "This message is not compatible with this WhatsApp version."
+ (WAMessage *)dateSeparator:(NSDate *)d;                 // transient, only used by the chat list of rows
@end

@interface WAChat : NSObject
@property (nonatomic, copy) NSString *chatId;
@property (nonatomic, copy) NSString *groupJid;            // real groups: "1203...@g.us"
@property (nonatomic, copy) NSString *phone;               // digits of the WhatsApp number (real chats)
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL isGroup;
@property (nonatomic, assign) BOOL archived;
@property (nonatomic, assign) double pinned;
@property (nonatomic, assign) BOOL favorite;
@property (nonatomic, copy) NSString *draft;              // text typed but not sent, kept when the chat is closed             // in the Favourites filter of the chat list
@property (nonatomic, copy) NSString *reactPreview;    // "You reacted 😂 to: …" while it is the latest thing in the chat
- (void)noteReaction:(NSString *)emoji by:(NSString *)who to:(WAMessage *)m;   // who nil = me
- (BOOL)showsReaction;
@property (nonatomic, strong) NSDate *reactDate;        // when it was pinned (0 = not pinned); pinned chats stay on top
@property (nonatomic, assign) BOOL muted;
- (BOOL)isSilenced;                                        // muted, also when muted under another copy of this chat
@property (nonatomic, assign) NSInteger unread;
@property (nonatomic, strong) NSMutableArray *members;
@property (nonatomic, strong) NSMutableArray *memberPhones;   // digits, parallel to members ("" = me)
@property (nonatomic, strong) NSMutableArray *messages;
@property (nonatomic, strong) UIImage *groupPhoto;          // groups: chosen in the creation flow
@property (nonatomic, copy) NSString *groupDescription;
- (WAMessage *)lastMessage;
- (NSString *)preview;
- (NSDate *)lastDate;
@end

extern NSString *const WAStoreChanged;
extern NSString *const WATypingChanged;   // object: WAChat, userInfo: typing (NSNumber BOOL)

@interface WAStore : NSObject
@property (nonatomic, strong) NSMutableArray *chats;
@property (nonatomic, copy) NSString *openChatId;
@property (nonatomic, assign) BOOL syncing;          // initial history sync running (chat list title)
@property (nonatomic, copy) NSString *syncText;        // what the initial sync is doing right now
@property (nonatomic, assign) BOOL hideWhileSync;    // first sync on this device: show the list only when complete
- (void)scheduleSave;
+ (UIImage *)loadPhotoFile:(NSString *)path;
- (void)noteReceiptFor:(NSString *)mid phone:(NSString *)phone read:(BOOL)read;   // group receipts per participant
- (void)applyEditToMessageId:(NSString *)mid text:(NSString *)text;
- (void)applyReaction:(NSString *)emoji toMessageId:(NSString *)mid who:(NSString *)who phone:(NSString *)phone;
- (BOOL)hasMessageId:(NSString *)mid;
- (void)voteOnPoll:(WAMessage *)m option:(int)idx;
- (void)applyPollVote:(NSArray *)idxs voter:(NSString *)key name:(NSString *)name toMessageId:(NSString *)mid;
- (WAMessage *)pollMessageWithId:(NSString *)mid;
- (void)applyReaction:(NSString *)emoji toMessageId:(NSString *)mid who:(NSString *)who;   // incoming reaction (empty emoji = removed)
- (void)trimMemory;                                  // drop decoded photos of chats that are not open
- (void)mergeAliasChats;                              // fold chats keyed by a LID into the chat of the real number
+ (WAStore *)shared;
- (WAChat *)chatNamed:(NSString *)name create:(BOOL)create;
- (WAChat *)chatWithId:(NSString *)cid;
- (WAChat *)chatForPhone:(NSString *)digits create:(BOOL)create;   // real chat by number; shows the address-book name when saved
- (WAChat *)chatForGroupJid:(NSString *)jid create:(BOOL)create;      // real group by JID
- (void)refreshNames;
+ (UIImage *)personPhotoForPhone:(NSString *)digits;
+ (UIImage *)fullPhotoForChat:(WAChat *)c phone:(NSString *)digits;
+ (void)setPersonPhoto:(UIImage *)img forPhone:(NSString *)digits;
- (void)clearPhotoForPhone:(NSString *)digits;                       // the contact removed / hid the picture, or blocked us
- (void)clearChat:(WAChat *)c;                                         // delete every message, keep the chat
- (void)setPhoto:(UIImage *)img forChat:(WAChat *)c;                  // profile / group picture (saved on disk)                                               // re-apply address-book names to number chats
- (WAChat *)createGroup:(NSString *)name members:(NSArray *)members;
- (void)addMessage:(WAMessage *)m toChat:(WAChat *)c;
- (NSInteger)totalUnread;
- (void)updateState:(WAMsgState)st forMsgId:(NSString *)mid;   // from server ack / receipts (any thread-safe: call on main)
- (void)reloadSavedIfEmpty;           // re-read the saved chats when the login became known after the store was created
- (void)saveNow;                       // persist chats of a real account now
- (void)resetForLogout;
- (void)removeChat:(WAChat *)c;
- (void)removeMessage:(WAMessage *)m fromChat:(WAChat *)c;                 // "delete for me": local only
- (void)revokeMessage:(WAMessage *)m inChat:(WAChat *)c;
- (void)markRevokedId:(NSString *)mid;                 // a sender deleted this message for everyone
- (WAChat *)createGroup:(NSString *)name members:(NSArray *)members photo:(UIImage *)photo description:(NSString *)desc;
@end

@interface WASettings : NSObject
+ (UIImage *)chatWallpaperForId:(NSString *)cid;                 // per-chat custom wallpaper (nil = default)
+ (void)setChatWallpaper:(UIImage *)img forId:(NSString *)cid;    // nil removes it
+ (BOOL)flag:(NSString *)key def:(BOOL)def;
+ (void)setFlag:(BOOL)v key:(NSString *)key;
+ (NSString *)string:(NSString *)key def:(NSString *)def;
+ (void)setString:(NSString *)s key:(NSString *)key;
+ (BOOL)isBlocked:(NSString *)name;
+ (BOOL)isChatBlocked:(WAChat *)c;                                   // blocked by name or by phone number (1:1 chats only)
+ (void)setBlocked:(BOOL)b name:(NSString *)name phone:(NSString *)phone;   // local + real WhatsApp block / unblock
+ (BOOL)isBlockedPhone:(NSString *)digits;
+ (void)replaceBlockedPhones:(NSArray *)digits;                       // list received from the server
+ (void)setBlocked:(BOOL)b name:(NSString *)name;
+ (UIImage *)profilePhoto;
+ (void)setProfilePhoto:(UIImage *)img;
+ (NSString *)documentsPath;
@end

typedef void (^WAContactsBlock)(NSArray *contacts);

@interface WAContacts : NSObject
+ (void)checkSaved:(NSString *)identifier completion:(void (^)(BOOL saved))done;   // real ABAddressBook lookup by phone number
+ (BOOL)looksLikePhoneNumber:(NSString *)s;
+ (void)load:(WAContactsBlock)done;   // reads the real Address Book (asks permission on iOS 6)
+ (NSArray *)cached;                  // array of NSDictionary: name, phone
+ (NSString *)pushNameForPhone:(NSString *)digits;
+ (void)setPushName:(NSString *)n forPhone:(NSString *)digits;
+ (void)setWAName:(NSString *)n forPhone:(NSString *)digits;   // the name WhatsApp on the phone shows (history)
+ (NSString *)waNameForPhone:(NSString *)digits;
+ (NSString *)decorate:(NSString *)shown;     // "+49 151 …" alone -> "+49 151 … (their WhatsApp name)"
+ (NSString *)nameForPhone:(NSString *)digits;   // address-book name for a phone number, nil if not saved
@end

// Connection layer: sends through the real WhatsApp transport (WAPairing) and receives incoming messages.
@interface WAConnection : NSObject
+ (WAConnection *)shared;
@property (nonatomic, readonly) BOOL paired;
- (void)sendMessage:(WAMessage *)m inChat:(WAChat *)c;
- (void)deliverIncoming:(WAMessage *)m inChat:(WAChat *)c;
- (void)setState:(WAMsgState)st forMessage:(WAMessage *)m inChat:(WAChat *)c;
- (void)deliverIncomingCallFrom:(NSString *)name video:(BOOL)video callId:(NSString *)cid creator:(NSString *)creator;
- (void)deliverIncomingCallFrom:(NSString *)name video:(BOOL)video;   // transport calls this; shows the incoming call screen   // call from the transport on receipts
@end

// Secure session persistence: Keychain only (WAKeychain), no plaintext fallback. -save: returns NO if the Keychain refuses the write.
@interface WASession : NSObject
+ (NSDictionary *)load;
+ (BOOL)save:(NSDictionary *)session;
+ (void)clear;
@end

// 24-hour status updates.
@interface WAStatus : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic, copy) NSString *path;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, assign) BOOL mine;
@property (nonatomic, assign) BOOL viewed;
@property (nonatomic, copy) NSString *sid;                 // WhatsApp id of the status (for replies)
@property (nonatomic, copy) NSString *phone;               // digits of the poster
@property (nonatomic, copy) NSString *videoPath;           // full path of the video file (video statuses); image = poster frame
@end

NSString *WAChatFolder(WAChat *c);
NSString *WARelPathInChat(WAChat *c, NSString *name);
NSString *WAPathInChat(WAChat *c, NSString *name);
void WAMoveMediaIntoChatFolders(void);
NSString *WAImagePrint(UIImage *im);
BOOL WAImageSimilar(UIImage *a, UIImage *b);
@interface WAStatusStore : NSObject
@property (nonatomic, strong) NSMutableArray *items;   // newest first, expired items removed
+ (WAStatusStore *)shared;
- (void)purgeExpired;
- (void)persist;
+ (UIImage *)sampleImage:(int)i caption:(NSString *)cap;
- (void)addMine:(UIImage *)img;
- (void)addMine:(UIImage *)img sid:(NSString *)sid;
- (void)deleteStatus:(WAStatus *)s;   // removes the item and its file
- (void)addFromName:(NSString *)name image:(UIImage *)img caption:(NSString *)cap date:(NSDate *)d sid:(NSString *)sid phone:(NSString *)phone;
- (void)addFromName:(NSString *)name image:(UIImage *)img caption:(NSString *)cap date:(NSDate *)d sid:(NSString *)sid phone:(NSString *)phone video:(NSString *)videoPath;
- (void)addFromName:(NSString *)name image:(UIImage *)img caption:(NSString *)cap date:(NSDate *)d;   // a contact's status (received)
- (NSArray *)statusesForPhone:(NSString *)phone;     // that person's current statuses, oldest first (for the ring in the chat list)
- (int)ringForPhone:(NSString *)phone;               // 0 none, 1 all seen (grey ring), 2 something new (green ring)
@end

// Call history (Calls tab). Persisted in NSUserDefaults.
@interface WACallLog : NSObject
+ (NSArray *)entries;     // newest first; NSDictionary: name, video (NSNumber BOOL), date, duration (NSNumber)
+ (void)addName:(NSString *)name video:(BOOL)video duration:(NSTimeInterval)d;
+ (void)addName:(NSString *)name video:(BOOL)video incoming:(BOOL)incoming missed:(BOOL)missed duration:(NSTimeInterval)d;
+ (void)clear;
@end

@interface WASounds : NSObject
+ (void)playSent;                               // airy whoosh + ping when a message goes out
+ (void)playIncomingInOpenChat:(BOOL)open;     // soft pop inside the open chat, two-note chime for other chats (synthesised, no audio files)
@end

// Pop-up shown on top of the current screen when another chat writes while a conversation is open.
@interface WABanner : NSObject
+ (void)showForChat:(WAChat *)c message:(WAMessage *)m;
+ (void)showForChat:(WAChat *)c message:(WAMessage *)m text:(NSString *)custom;
+ (void)dismissNow;
@end

NSString *WARelPathForFile(NSString *name);   // "Media/Received/rx_..." etc. (folder created)
NSString *WAPathForFile(NSString *name);
NSString *WAFindFile(NSString *p);           // existing file for a stored path, also after tidying
void WATidyDocuments(void);

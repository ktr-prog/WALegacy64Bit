#import <Foundation/Foundation.h>

// Signal protocol (libsignal "WhisperText" v3, as used by WhatsApp multi-device):
// one-time pre-keys, X3DH for incoming PreKeyWhisperMessages, Double Ratchet decryption.
// Ported from WhiskeySockets/libsignal-node (session_builder.js / session_cipher.js).
// All calls must come from the same (connection) thread.
@interface WASignal : NSObject
+ (WASignal *)shared;
+ (void)flushKeychainCopy;        // write the pending Keychain copy of the store now
+ (BOOL)hasKeychainCopy;          // a copy of the store survives in the Keychain (reinstall)
+ (void)dropKeychainCopy;
+ (void)mirrorToKeychain:(NSData *)b;

// Our identity: Curve25519 identity pair, signed pre-key (id 1) and registration id.
- (void)setIdentityPriv:(const uint8_t *)idPriv pub:(const uint8_t *)idPub
          signedPreKeyPriv:(const uint8_t *)spkPriv pub:(const uint8_t *)spkPub registrationId:(uint32_t)regId;

// Creates `n` fresh one-time pre-keys (private halves stay on the device). Each item: @{@"id":NSNumber, @"pub":NSData(32)}.
- (NSArray *)generatePreKeys:(int)n;
- (int)preKeyCount;
- (BOOL)prekeysUploaded;
- (void)setPrekeysUploaded:(BOOL)v;

// Decrypts an <enc> payload from `address` (the sender's full JID string). type: @"pkmsg" or @"msg".
// Returns the unpadded WAProto Message bytes, or nil with *error set.
- (NSData *)decrypt:(NSData *)ciphertext type:(NSString *)type from:(NSString *)address error:(NSString **)error;

- (BOOL)hasSessionWith:(NSString *)address;

// Outgoing side. Builds a session from a downloaded pre-key bundle (X3DH as initiator). Returns an error text or nil.
- (NSString *)startSessionWith:(NSString *)address registrationId:(uint32_t)reg identity:(NSData *)identity
                signedPreKeyId:(uint32_t)spkId signedPreKey:(NSData *)spk signature:(NSData *)sig
                      preKeyId:(int)pkId preKey:(NSData *)pk;   // pkId < 0 / pk nil = no one-time key
// Encrypts padded-or-not plaintext (padding is added here). *type = @"pkmsg" or @"msg".
- (NSData *)encrypt:(NSData *)plain to:(NSString *)address type:(NSString **)type error:(NSString **)error;
- (NSString *)userForLid:(NSString *)lidUser;                     // phone number for a known @lid user
- (NSString *)lidAliasForUser:(NSString *)pnUser;               // known @lid user for a phone number (from received messages)
- (void)setLidAlias:(NSString *)lidUser forUser:(NSString *)pnUser;
// Group (sender key) encryption — "skmsg".
- (BOOL)processSenderKeyDistribution:(NSData *)skdm group:(NSString *)gid sender:(NSString *)addr;   // skdm = axolotlSenderKeyDistributionMessage bytes
- (NSData *)groupDecrypt:(NSData *)data group:(NSString *)gid sender:(NSString *)addr error:(NSString **)error;
- (NSData *)groupEncrypt:(NSData *)plain group:(NSString *)gid error:(NSString **)error;               // skmsg bytes (creates our sender key if needed)
- (NSData *)distributionForGroup:(NSString *)gid;          // current SenderKeyDistributionMessage bytes of our sender key (call BEFORE groupEncrypt)
- (BOOL)group:(NSString *)gid alreadySentKeyTo:(NSString *)deviceJid;
- (void)group:(NSString *)gid markKeySentTo:(NSArray *)deviceJids;
- (void)forgetSession:(NSString *)address;                      // drop the Signal session with one device (peer asked a retry)
- (void)group:(NSString *)gid unmarkKeySentTo:(NSString *)deviceJid;
- (void)wipe;   // forget every session and pre-key (used on logout)
@end

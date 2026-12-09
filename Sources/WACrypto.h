#import <Foundation/Foundation.h>

extern NSString *const WACryptoErrorDomain;

// Curve25519 key pair. The private key never leaves the process except through WASession (Keychain).
@interface WAKeyPair : NSObject
@property (nonatomic, readonly, copy) NSData *privateKey;   // 32 bytes
@property (nonatomic, readonly, copy) NSData *publicKey;    // 32 bytes
+ (WAKeyPair *)generate;                                    // nil only if the system RNG fails
- (instancetype)initWithPrivateKey:(NSData *)privateKey;    // nil if the key is not 32 bytes
@end

@interface WACrypto : NSObject
+ (NSData *)randomBytes:(NSUInteger)count;                  // SecRandomCopyBytes; nil on failure
+ (NSString *)base64Encode:(NSData *)data;
+ (NSData *)base64Decode:(NSString *)string;                // nil if the string is not valid Base64

// Legacy Web handshake: decodes the 144-byte `secret` of the Conn message (see WACryptoCore.h).
+ (BOOL)deriveSessionKeysFromSecret:(NSData *)secret keyPair:(WAKeyPair *)keyPair
                             encKey:(NSData **)encKey macKey:(NSData **)macKey error:(NSError **)error;

// Binary frame body: HMAC(32) || IV(16) || AES-256-CBC. Verified before decrypting.
+ (NSData *)decryptFrame:(NSData *)frame encKey:(NSData *)encKey macKey:(NSData *)macKey error:(NSError **)error;
+ (NSData *)encryptPayload:(NSData *)payload encKey:(NSData *)encKey macKey:(NSData *)macKey error:(NSError **)error;

// Base64( HMAC-SHA256(macKey, challenge) ) for the session-restore challenge.
+ (NSString *)challengeResponseForChallenge:(NSData *)challenge macKey:(NSData *)macKey;
@end

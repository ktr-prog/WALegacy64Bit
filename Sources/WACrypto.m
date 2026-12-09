#import "WACrypto.h"
#import "WACryptoCore.h"
#import "Curve25519.h"
#import <Security/Security.h>

NSString *const WACryptoErrorDomain = @"WACryptoErrorDomain";

static NSError *CryptoError(int rc) {
  NSString *msg;
  switch (rc) {
    case WA_CRYPTO_BAD_LENGTH:     msg = @"Dati cifrati di lunghezza non valida."; break;
    case WA_CRYPTO_MAC_MISMATCH:   msg = @"Verifica HMAC fallita: dati alterati o chiavi errate."; break;
    case WA_CRYPTO_CIPHER_FAILURE: msg = @"Decifratura AES fallita."; break;
    default:                       msg = @"Parametri crittografici non validi."; break;
  }
  return [NSError errorWithDomain:WACryptoErrorDomain code:rc
                         userInfo:[NSDictionary dictionaryWithObject:msg forKey:NSLocalizedDescriptionKey]];
}

@implementation WAKeyPair
@synthesize privateKey = _privateKey, publicKey = _publicKey;

- (instancetype)initWithPrivateKey:(NSData *)priv {
  if ([priv length] != 32) return nil;
  if ((self = [super init])) {
    uint8_t pub[32];
    wa_curve25519_base(pub, (const uint8_t *)[priv bytes]);
    _privateKey = [priv copy];
    _publicKey = [NSData dataWithBytes:pub length:32];
  }
  return self;
}

+ (WAKeyPair *)generate {
  NSData *r = [WACrypto randomBytes:32];
  return r ? [[WAKeyPair alloc] initWithPrivateKey:r] : nil;
}
@end

@implementation WACrypto

+ (NSData *)randomBytes:(NSUInteger)count {
  NSMutableData *d = [NSMutableData dataWithLength:count];
  if (SecRandomCopyBytes(kSecRandomDefault, count, [d mutableBytes]) != 0) return nil;
  return d;
}

+ (NSString *)base64Encode:(NSData *)data {
  size_t cap = wa_base64_encoded_length([data length]);
  char *buf = (char *)malloc(cap + 1);
  size_t n = wa_base64_encode((const uint8_t *)[data bytes], [data length], buf);
  NSString *s = [[NSString alloc] initWithBytes:buf length:n encoding:NSASCIIStringEncoding];
  free(buf);
  return s;
}

+ (NSData *)base64Decode:(NSString *)string {
  NSData *ascii = [string dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:NO];
  if (!ascii) return nil;
  NSMutableData *out = [NSMutableData dataWithLength:[ascii length] / 4 * 3 + 3];
  size_t n = wa_base64_decode((const char *)[ascii bytes], [ascii length], [out mutableBytes]);
  if (n == (size_t)-1) return nil;
  [out setLength:n];
  return out;
}

+ (BOOL)deriveSessionKeysFromSecret:(NSData *)secret keyPair:(WAKeyPair *)keyPair
                             encKey:(NSData **)encKey macKey:(NSData **)macKey error:(NSError **)error {
  if (!secret || !keyPair) { if (error) *error = CryptoError(WA_CRYPTO_BAD_ARGUMENT); return NO; }
  uint8_t e[32], m[32];
  int rc = wa_session_derive((const uint8_t *)[keyPair.privateKey bytes], (const uint8_t *)[secret bytes], [secret length], e, m);
  if (rc != WA_CRYPTO_OK) { if (error) *error = CryptoError(rc); return NO; }
  if (encKey) *encKey = [NSData dataWithBytes:e length:32];
  if (macKey) *macKey = [NSData dataWithBytes:m length:32];
  memset(e, 0, sizeof e); memset(m, 0, sizeof m);
  return YES;
}

+ (NSData *)decryptFrame:(NSData *)frame encKey:(NSData *)encKey macKey:(NSData *)macKey error:(NSError **)error {
  if ([encKey length] != 32 || [macKey length] != 32 || !frame) { if (error) *error = CryptoError(WA_CRYPTO_BAD_ARGUMENT); return nil; }
  NSMutableData *out = [NSMutableData dataWithLength:[frame length]];
  size_t n = 0;
  int rc = wa_message_decrypt((const uint8_t *)[encKey bytes], (const uint8_t *)[macKey bytes],
                              (const uint8_t *)[frame bytes], [frame length], [out mutableBytes], [out length], &n);
  if (rc != WA_CRYPTO_OK) { if (error) *error = CryptoError(rc); return nil; }
  [out setLength:n];
  return out;
}

+ (NSData *)encryptPayload:(NSData *)payload encKey:(NSData *)encKey macKey:(NSData *)macKey error:(NSError **)error {
  if ([encKey length] != 32 || [macKey length] != 32 || !payload) { if (error) *error = CryptoError(WA_CRYPTO_BAD_ARGUMENT); return nil; }
  NSData *iv = [self randomBytes:16];
  if (!iv) { if (error) *error = CryptoError(WA_CRYPTO_BAD_ARGUMENT); return nil; }
  NSMutableData *out = [NSMutableData dataWithLength:48 + ([payload length] / 16 + 1) * 16];
  size_t n = 0;
  int rc = wa_message_encrypt((const uint8_t *)[encKey bytes], (const uint8_t *)[macKey bytes], (const uint8_t *)[iv bytes],
                              (const uint8_t *)[payload bytes], [payload length], [out mutableBytes], [out length], &n);
  if (rc != WA_CRYPTO_OK) { if (error) *error = CryptoError(rc); return nil; }
  [out setLength:n];
  return out;
}

+ (NSString *)challengeResponseForChallenge:(NSData *)challenge macKey:(NSData *)macKey {
  if ([macKey length] != 32 || !challenge) return nil;
  uint8_t sig[32];
  wa_hmac_sha256((const uint8_t *)[macKey bytes], 32, (const uint8_t *)[challenge bytes], [challenge length], sig);
  return [self base64Encode:[NSData dataWithBytes:sig length:32]];
}
@end

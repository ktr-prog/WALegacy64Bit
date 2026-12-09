// Session cryptography for the WhatsApp Web "legacy" handshake, in plain C on top of CommonCrypto.
// Primitives used: Curve25519 (Curve25519.c), HKDF-SHA256, HMAC-SHA256, AES-256-CBC (PKCS#7).
#ifndef WA_CRYPTOCORE_H
#define WA_CRYPTOCORE_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
  WA_CRYPTO_OK = 0,
  WA_CRYPTO_BAD_ARGUMENT = -1,
  WA_CRYPTO_BAD_LENGTH = -2,
  WA_CRYPTO_MAC_MISMATCH = -3,
  WA_CRYPTO_CIPHER_FAILURE = -4
};

#define WA_SECRET_LENGTH 144    /* decoded "secret" field of the Conn message */
#define WA_KEY_LENGTH 32

// HKDF (RFC 5869) with SHA-256. salt == NULL means a zero-filled salt of 32 bytes.
int wa_hkdf_sha256(const uint8_t *ikm, size_t ikmLen, const uint8_t *salt, size_t saltLen,
                   const uint8_t *info, size_t infoLen, uint8_t *out, size_t outLen);

void wa_hmac_sha256(const uint8_t *key, size_t keyLen, const uint8_t *data, size_t dataLen, uint8_t out[32]);
void wa_hmac_sha256_2(const uint8_t *key, size_t keyLen, const uint8_t *a, size_t aLen,
                      const uint8_t *b, size_t bLen, uint8_t out[32]);
int wa_ct_equal(const uint8_t *a, const uint8_t *b, size_t n);   /* 1 if equal, constant time */

// AES-256-CBC + PKCS#7. `out` must have room for inLen + 16 bytes.
int wa_aes256cbc_encrypt(const uint8_t key[32], const uint8_t iv[16], const uint8_t *in, size_t inLen,
                         uint8_t *out, size_t outCap, size_t *outLen);
int wa_aes256cbc_decrypt(const uint8_t key[32], const uint8_t iv[16], const uint8_t *in, size_t inLen,
                         uint8_t *out, size_t outCap, size_t *outLen);

// Derives the session keys from the 144-byte `secret` the phone sends in the Conn message:
//   shared   = X25519(privateKey, secret[0..32])
//   expanded = HKDF(shared, 80 bytes)
//   check    : HMAC-SHA256(expanded[32..64], secret[0..32] || secret[64..144]) == secret[32..64]
//   keys     = AES-256-CBC-decrypt(key = expanded[0..32], iv = expanded[64..80], data = secret[64..144])
//   encKey = keys[0..32], macKey = keys[32..64]
int wa_session_derive(const uint8_t privateKey[32], const uint8_t *secret, size_t secretLen,
                      uint8_t encKey[32], uint8_t macKey[32]);

// Binary frame body: HMAC-SHA256(macKey, iv || ciphertext) (32 bytes) || iv (16) || AES-256-CBC ciphertext.
int wa_message_decrypt(const uint8_t encKey[32], const uint8_t macKey[32], const uint8_t *in, size_t inLen,
                       uint8_t *out, size_t outCap, size_t *outLen);
int wa_message_encrypt(const uint8_t encKey[32], const uint8_t macKey[32], const uint8_t iv[16],
                       const uint8_t *in, size_t inLen, uint8_t *out, size_t outCap, size_t *outLen);

// Standard Base64 (RFC 4648, with padding). NSData's base64 API only exists from iOS 7.
size_t wa_base64_encoded_length(size_t n);
size_t wa_base64_encode(const uint8_t *in, size_t n, char *out);      /* returns chars written, no NUL */
// Returns decoded byte count, or (size_t)-1 on invalid input. `out` needs 3*len/4 bytes.
size_t wa_base64_decode(const char *in, size_t len, uint8_t *out);

#ifdef __cplusplus
}
#endif
#endif

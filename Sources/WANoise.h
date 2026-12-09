// Portable crypto + Noise_XX_25519_AESGCM_SHA256 as used by the WhatsApp multi-device WebSocket.
// Self-contained C (no CommonCrypto: iOS 6 has no public AES-GCM), host-tested against known vectors.
// Uses Curve25519.c for the DH.
#ifndef WA_NOISE_H
#define WA_NOISE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// ---- primitives ----
void wa_n_sha256(const uint8_t *data, size_t len, uint8_t out[32]);
void wa_n_hmac_sha256(const uint8_t *key, size_t keyLen, const uint8_t *data, size_t len, uint8_t out[32]);
// RFC 5869 HKDF-SHA256. salt may be NULL (-> 32 zero bytes). outLen <= 255*32.
int wa_n_hkdf(const uint8_t *ikm, size_t ikmLen, const uint8_t *salt, size_t saltLen,
              const uint8_t *info, size_t infoLen, uint8_t *out, size_t outLen);
// AES-256-GCM, 12-byte IV, 16-byte tag appended to the ciphertext. out needs ptLen+16.
void wa_n_gcm_encrypt(const uint8_t key[32], const uint8_t iv[12], const uint8_t *aad, size_t aadLen,
                      const uint8_t *pt, size_t ptLen, uint8_t *out);
// in = ciphertext||tag (inLen >= 16). Returns 0 on success, -1 if the tag does not match. out needs inLen-16.
int wa_n_gcm_decrypt(const uint8_t key[32], const uint8_t iv[12], const uint8_t *aad, size_t aadLen,
                     const uint8_t *in, size_t inLen, uint8_t *out);

// ---- Noise symmetric state ----
typedef struct {
  uint8_t hash[32];
  uint8_t salt[32];
  uint8_t key[32];
  uint32_t counter;
} wa_noise_t;

void wa_noise_init(wa_noise_t *n, const uint8_t *prologue, size_t prologueLen);
void wa_noise_authenticate(wa_noise_t *n, const uint8_t *data, size_t len);
void wa_noise_mix(wa_noise_t *n, const uint8_t *data, size_t len);                 // MixKey
void wa_noise_encrypt(wa_noise_t *n, const uint8_t *pt, size_t len, uint8_t *out);  // out: len+16
int wa_noise_decrypt(wa_noise_t *n, const uint8_t *in, size_t len, uint8_t *out);   // out: len-16, 0 = ok
void wa_noise_split(wa_noise_t *n, uint8_t writeKey[32], uint8_t readKey[32]);

// ---- transport (after the handshake): AES-GCM, IV = 8 zero bytes || big-endian counter, empty AAD ----
typedef struct { uint8_t key[32]; uint32_t counter; } wa_noise_cipher_t;
void wa_noise_cipher_init(wa_noise_cipher_t *c, const uint8_t key[32]);
void wa_noise_seal(wa_noise_cipher_t *c, const uint8_t *pt, size_t len, uint8_t *out);   // out: len+16
int wa_noise_open(wa_noise_cipher_t *c, const uint8_t *in, size_t len, uint8_t *out);    // 0 = ok

// ---- XX initiator (client) ----
#define WA_NOISE_PROLOGUE_LEN 4
typedef struct {
  wa_noise_t n;
  uint8_t ePriv[32], ePub[32];
  uint8_t sPriv[32], sPub[32];
  uint8_t serverEphemeral[32];
} wa_xx_client_t;

// Step 1: starts the handshake; ePub receives the ephemeral public key to send in ClientHello.
// prologue is the 4-byte "WA" 6 <dict version> header.
void wa_xx_client_start(wa_xx_client_t *c, const uint8_t prologue[WA_NOISE_PROLOGUE_LEN],
                        const uint8_t ePriv[32], const uint8_t sPriv[32]);
// Step 2: process ServerHello {ephemeral(32), staticEnc(48), payloadEnc(payloadLen)}.
// certOut (>= payloadLen-16) receives the decrypted certificate chain, serverStaticOut the server static key.
// Returns 0 on success; <0 when an AES-GCM tag check fails (= wrong constants / not the real server).
int wa_xx_client_server_hello(wa_xx_client_t *c, const uint8_t serverEphemeral[32],
                              const uint8_t staticEnc[48], const uint8_t *payloadEnc, size_t payloadLen,
                              uint8_t *certOut, size_t *certLen, uint8_t serverStaticOut[32]);
// Step 3: build ClientFinish. staticEncOut = 48 bytes, payloadEncOut = payloadLen+16 bytes.
// Afterwards writeKey/readKey are the transport keys.
void wa_xx_client_finish(wa_xx_client_t *c, const uint8_t *payload, size_t payloadLen,
                         uint8_t staticEncOut[48], uint8_t *payloadEncOut,
                         uint8_t writeKey[32], uint8_t readKey[32]);

// Built-in self test (vectors + full client/server round trip). Returns 0 when everything passes,
// otherwise the number of the failing check.
int wa_noise_selftest(void);

#ifdef __cplusplus
}
#endif
#endif

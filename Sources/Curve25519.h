// Curve25519 (X25519, RFC 7748) in portable C. Derived from the public-domain TweetNaCl
// reference (Bernstein, van Gastel, Janssen, Lange, Schwabe, Smetsers). No external deps,
// uses only int64_t arithmetic, so it builds unchanged on armv7 / arm64.
#ifndef WA_CURVE25519_H
#define WA_CURVE25519_H
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// out = X25519(scalar, point). The scalar is clamped internally. All buffers are 32 bytes.
void wa_curve25519_scalarmult(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32]);

// out = X25519(scalar, 9): the public key matching a 32-byte private key.
void wa_curve25519_base(uint8_t out[32], const uint8_t scalar[32]);

#ifdef __cplusplus
}
#endif
#endif

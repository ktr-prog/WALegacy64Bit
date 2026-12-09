// XEdDSA (Signal "curve25519 sign/verify") on top of a TweetNaCl-derived Ed25519 core + SHA-512.
#ifndef WA_XED_H
#define WA_XED_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
void wa_sha512(uint8_t out[64], const uint8_t *m, size_t n);
// priv: 32-byte Curve25519 private key; random64: 64 fresh random bytes; sig: 64 bytes out.
void wa_xed_sign(uint8_t sig[64], const uint8_t priv[32], const uint8_t *msg, size_t len, const uint8_t random64[64]);
// pub: 32-byte Montgomery (Curve25519) public key. Returns 1 if valid.
int wa_xed_verify(const uint8_t pub[32], const uint8_t *msg, size_t len, const uint8_t sig[64]);
#ifdef __cplusplus
}
#endif
#endif

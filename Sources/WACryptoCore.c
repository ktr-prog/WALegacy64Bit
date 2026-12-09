#include "WACryptoCore.h"
#include "Curve25519.h"
#include <CommonCrypto/CommonCryptor.h>
#include <CommonCrypto/CommonHMAC.h>
#include <stdlib.h>
#include <string.h>

void wa_hmac_sha256(const uint8_t *key, size_t keyLen, const uint8_t *data, size_t dataLen, uint8_t out[32]) {
  CCHmac(kCCHmacAlgSHA256, key, keyLen, data, dataLen, out);
}

void wa_hmac_sha256_2(const uint8_t *key, size_t keyLen, const uint8_t *a, size_t aLen,
                      const uint8_t *b, size_t bLen, uint8_t out[32]) {
  CCHmacContext ctx;
  CCHmacInit(&ctx, kCCHmacAlgSHA256, key, keyLen);
  if (aLen) CCHmacUpdate(&ctx, a, aLen);
  if (bLen) CCHmacUpdate(&ctx, b, bLen);
  CCHmacFinal(&ctx, out);
}

int wa_ct_equal(const uint8_t *a, const uint8_t *b, size_t n) {
  uint8_t d = 0;
  for (size_t i = 0; i < n; i++) d |= (uint8_t)(a[i] ^ b[i]);
  return d == 0;
}

int wa_hkdf_sha256(const uint8_t *ikm, size_t ikmLen, const uint8_t *salt, size_t saltLen,
                   const uint8_t *info, size_t infoLen, uint8_t *out, size_t outLen) {
  if (!ikm || !out || outLen == 0 || outLen > 255 * 32 || (infoLen && !info)) return WA_CRYPTO_BAD_ARGUMENT;
  static const uint8_t zeros[32] = {0};
  uint8_t prk[32];
  if (!salt || saltLen == 0) { salt = zeros; saltLen = sizeof zeros; }
  wa_hmac_sha256(salt, saltLen, ikm, ikmLen, prk);

  uint8_t t[32];
  size_t tLen = 0, done = 0;
  uint8_t counter = 1;
  while (done < outLen) {
    CCHmacContext ctx;
    CCHmacInit(&ctx, kCCHmacAlgSHA256, prk, sizeof prk);
    if (tLen) CCHmacUpdate(&ctx, t, tLen);
    if (infoLen) CCHmacUpdate(&ctx, info, infoLen);
    CCHmacUpdate(&ctx, &counter, 1);
    CCHmacFinal(&ctx, t);
    tLen = sizeof t;
    size_t n = outLen - done < sizeof t ? outLen - done : sizeof t;
    memcpy(out + done, t, n);
    done += n;
    counter++;
  }
  memset(prk, 0, sizeof prk);
  memset(t, 0, sizeof t);
  return WA_CRYPTO_OK;
}

static int aesCbc(CCOperation op, const uint8_t key[32], const uint8_t iv[16], const uint8_t *in, size_t inLen,
                  uint8_t *out, size_t outCap, size_t *outLen) {
  if (!key || !iv || (!in && inLen) || !out || !outLen) return WA_CRYPTO_BAD_ARGUMENT;
  if (op == kCCDecrypt && (inLen == 0 || inLen % 16 != 0)) return WA_CRYPTO_BAD_LENGTH;
  size_t moved = 0;
  CCCryptorStatus st = CCCrypt(op, kCCAlgorithmAES128, kCCOptionPKCS7Padding, key, kCCKeySizeAES256, iv,
                               in, inLen, out, outCap, &moved);
  if (st != kCCSuccess) return WA_CRYPTO_CIPHER_FAILURE;
  *outLen = moved;
  return WA_CRYPTO_OK;
}

int wa_aes256cbc_encrypt(const uint8_t key[32], const uint8_t iv[16], const uint8_t *in, size_t inLen,
                         uint8_t *out, size_t outCap, size_t *outLen) {
  return aesCbc(kCCEncrypt, key, iv, in, inLen, out, outCap, outLen);
}

int wa_aes256cbc_decrypt(const uint8_t key[32], const uint8_t iv[16], const uint8_t *in, size_t inLen,
                         uint8_t *out, size_t outCap, size_t *outLen) {
  return aesCbc(kCCDecrypt, key, iv, in, inLen, out, outCap, outLen);
}

int wa_session_derive(const uint8_t privateKey[32], const uint8_t *secret, size_t secretLen,
                      uint8_t encKey[32], uint8_t macKey[32]) {
  if (!privateKey || !secret || !encKey || !macKey) return WA_CRYPTO_BAD_ARGUMENT;
  if (secretLen != WA_SECRET_LENGTH) return WA_CRYPTO_BAD_LENGTH;

  uint8_t shared[32], expanded[80], mac[32], keys[WA_SECRET_LENGTH];
  size_t keysLen = 0;
  int rc;

  wa_curve25519_scalarmult(shared, privateKey, secret);                       /* peer public key = secret[0..32] */
  rc = wa_hkdf_sha256(shared, sizeof shared, NULL, 0, NULL, 0, expanded, sizeof expanded);
  if (rc != WA_CRYPTO_OK) goto done;

  wa_hmac_sha256_2(expanded + 32, 32, secret, 32, secret + 64, WA_SECRET_LENGTH - 64, mac);
  if (!wa_ct_equal(mac, secret + 32, 32)) { rc = WA_CRYPTO_MAC_MISMATCH; goto done; }

  rc = wa_aes256cbc_decrypt(expanded, expanded + 64, secret + 64, WA_SECRET_LENGTH - 64, keys, sizeof keys, &keysLen);
  if (rc != WA_CRYPTO_OK) goto done;
  if (keysLen != 64) { rc = WA_CRYPTO_CIPHER_FAILURE; goto done; }
  memcpy(encKey, keys, 32);
  memcpy(macKey, keys + 32, 32);
  rc = WA_CRYPTO_OK;
done:
  memset(shared, 0, sizeof shared);
  memset(expanded, 0, sizeof expanded);
  memset(keys, 0, sizeof keys);
  return rc;
}

int wa_message_decrypt(const uint8_t encKey[32], const uint8_t macKey[32], const uint8_t *in, size_t inLen,
                       uint8_t *out, size_t outCap, size_t *outLen) {
  if (!encKey || !macKey || !in || !out || !outLen) return WA_CRYPTO_BAD_ARGUMENT;
  if (inLen < 32 + 16 + 16 || (inLen - 32 - 16) % 16 != 0) return WA_CRYPTO_BAD_LENGTH;
  uint8_t mac[32];
  wa_hmac_sha256(macKey, 32, in + 32, inLen - 32, mac);
  if (!wa_ct_equal(mac, in, 32)) return WA_CRYPTO_MAC_MISMATCH;
  return wa_aes256cbc_decrypt(encKey, in + 32, in + 48, inLen - 48, out, outCap, outLen);
}

int wa_message_encrypt(const uint8_t encKey[32], const uint8_t macKey[32], const uint8_t iv[16],
                       const uint8_t *in, size_t inLen, uint8_t *out, size_t outCap, size_t *outLen) {
  if (!encKey || !macKey || !iv || (!in && inLen) || !out || !outLen) return WA_CRYPTO_BAD_ARGUMENT;
  size_t need = 32 + 16 + ((inLen / 16) + 1) * 16;
  if (outCap < need) return WA_CRYPTO_BAD_LENGTH;
  size_t cLen = 0;
  memcpy(out + 32, iv, 16);
  int rc = wa_aes256cbc_encrypt(encKey, iv, in, inLen, out + 48, outCap - 48, &cLen);
  if (rc != WA_CRYPTO_OK) return rc;
  wa_hmac_sha256(macKey, 32, out + 32, 16 + cLen, out);
  *outLen = 48 + cLen;
  return WA_CRYPTO_OK;
}

/* ---------------- Base64 ---------------- */
static const char B64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

size_t wa_base64_encoded_length(size_t n) { return ((n + 2) / 3) * 4; }

size_t wa_base64_encode(const uint8_t *in, size_t n, char *out) {
  size_t o = 0, i = 0;
  for (; i + 2 < n; i += 3) {
    uint32_t v = ((uint32_t)in[i] << 16) | ((uint32_t)in[i + 1] << 8) | in[i + 2];
    out[o++] = B64[(v >> 18) & 63]; out[o++] = B64[(v >> 12) & 63];
    out[o++] = B64[(v >> 6) & 63];  out[o++] = B64[v & 63];
  }
  if (n - i == 1) {
    uint32_t v = (uint32_t)in[i] << 16;
    out[o++] = B64[(v >> 18) & 63]; out[o++] = B64[(v >> 12) & 63]; out[o++] = '='; out[o++] = '=';
  } else if (n - i == 2) {
    uint32_t v = ((uint32_t)in[i] << 16) | ((uint32_t)in[i + 1] << 8);
    out[o++] = B64[(v >> 18) & 63]; out[o++] = B64[(v >> 12) & 63]; out[o++] = B64[(v >> 6) & 63]; out[o++] = '=';
  }
  return o;
}

static int b64val(char c) {
  if (c >= 'A' && c <= 'Z') return c - 'A';
  if (c >= 'a' && c <= 'z') return c - 'a' + 26;
  if (c >= '0' && c <= '9') return c - '0' + 52;
  if (c == '+') return 62;
  if (c == '/') return 63;
  return -1;
}

size_t wa_base64_decode(const char *in, size_t len, uint8_t *out) {
  size_t o = 0;
  uint32_t acc = 0;
  int bits = 0, pad = 0;
  for (size_t i = 0; i < len; i++) {
    char c = in[i];
    if (c == '\r' || c == '\n' || c == ' ') continue;
    if (c == '=') { pad++; continue; }
    if (pad) return (size_t)-1;                       /* data after padding */
    int v = b64val(c);
    if (v < 0) return (size_t)-1;
    acc = (acc << 6) | (uint32_t)v;
    bits += 6;
    if (bits >= 8) { bits -= 8; out[o++] = (uint8_t)((acc >> bits) & 0xFF); }
  }
  if (pad > 2) return (size_t)-1;
  return o;
}

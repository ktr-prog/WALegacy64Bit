#include "WANoise.h"
#include "Curve25519.h"
#include <string.h>

#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))

/* ===================== SHA-256 ===================== */
static const uint32_t K256[64] = {
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
  0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
  0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
  0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
  0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
  0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
  0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2 };

typedef struct { uint32_t h[8]; uint64_t total; uint8_t buf[64]; size_t n; } sha_t;

static void sha_block(sha_t *s, const uint8_t *p) {
  uint32_t w[64], a, b, c, d, e, f, g, h, t1, t2;
  int i;
  for (i = 0; i < 16; i++) w[i] = ((uint32_t)p[4*i] << 24) | ((uint32_t)p[4*i+1] << 16) | ((uint32_t)p[4*i+2] << 8) | p[4*i+3];
  for (i = 16; i < 64; i++) {
    uint32_t s0 = ROR(w[i-15], 7) ^ ROR(w[i-15], 18) ^ (w[i-15] >> 3);
    uint32_t s1 = ROR(w[i-2], 17) ^ ROR(w[i-2], 19) ^ (w[i-2] >> 10);
    w[i] = w[i-16] + s0 + w[i-7] + s1;
  }
  a = s->h[0]; b = s->h[1]; c = s->h[2]; d = s->h[3]; e = s->h[4]; f = s->h[5]; g = s->h[6]; h = s->h[7];
  for (i = 0; i < 64; i++) {
    t1 = h + (ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25)) + ((e & f) ^ (~e & g)) + K256[i] + w[i];
    t2 = (ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
    h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
  }
  s->h[0] += a; s->h[1] += b; s->h[2] += c; s->h[3] += d; s->h[4] += e; s->h[5] += f; s->h[6] += g; s->h[7] += h;
}
static void sha_init(sha_t *s) {
  static const uint32_t iv[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
  memcpy(s->h, iv, sizeof iv); s->total = 0; s->n = 0;
}
static void sha_update(sha_t *s, const uint8_t *d, size_t len) {
  s->total += len;
  while (len) {
    size_t k = 64 - s->n; if (k > len) k = len;
    memcpy(s->buf + s->n, d, k); s->n += k; d += k; len -= k;
    if (s->n == 64) { sha_block(s, s->buf); s->n = 0; }
  }
}
static void sha_final(sha_t *s, uint8_t out[32]) {
  uint64_t bits = s->total * 8; int i;
  uint8_t pad = 0x80; sha_update(s, &pad, 1);
  pad = 0; while (s->n != 56) sha_update(s, &pad, 1);
  uint8_t l[8]; for (i = 0; i < 8; i++) l[i] = (uint8_t)(bits >> (56 - 8 * i));
  sha_update(s, l, 8);
  for (i = 0; i < 8; i++) { out[4*i] = s->h[i] >> 24; out[4*i+1] = s->h[i] >> 16; out[4*i+2] = s->h[i] >> 8; out[4*i+3] = s->h[i]; }
}
void wa_n_sha256(const uint8_t *data, size_t len, uint8_t out[32]) { sha_t s; sha_init(&s); sha_update(&s, data, len); sha_final(&s, out); }

void wa_n_hmac_sha256(const uint8_t *key, size_t keyLen, const uint8_t *data, size_t len, uint8_t out[32]) {
  uint8_t k[64], ipad[64], opad[64], inner[32]; size_t i; sha_t s;
  memset(k, 0, 64);
  if (keyLen > 64) wa_n_sha256(key, keyLen, k); else if (keyLen) memcpy(k, key, keyLen);
  for (i = 0; i < 64; i++) { ipad[i] = k[i] ^ 0x36; opad[i] = k[i] ^ 0x5c; }
  sha_init(&s); sha_update(&s, ipad, 64); sha_update(&s, data, len); sha_final(&s, inner);
  sha_init(&s); sha_update(&s, opad, 64); sha_update(&s, inner, 32); sha_final(&s, out);
}

int wa_n_hkdf(const uint8_t *ikm, size_t ikmLen, const uint8_t *salt, size_t saltLen,
              const uint8_t *info, size_t infoLen, uint8_t *out, size_t outLen) {
  uint8_t zero[32], prk[32], t[32], buf[32 + 256 + 1]; size_t done = 0, tl = 0; uint8_t ctr = 1;
  if (outLen > 255 * 32 || infoLen > 256) return -1;
  memset(zero, 0, 32);
  if (!salt) { salt = zero; saltLen = 32; }
  wa_n_hmac_sha256(salt, saltLen, ikm, ikmLen, prk);
  while (done < outLen) {
    size_t m = 0;
    if (tl) { memcpy(buf, t, 32); m = 32; }
    if (infoLen) { memcpy(buf + m, info, infoLen); m += infoLen; }
    buf[m++] = ctr++;
    wa_n_hmac_sha256(prk, 32, buf, m, t); tl = 32;
    size_t k = outLen - done; if (k > 32) k = 32;
    memcpy(out + done, t, k); done += k;
  }
  return 0;
}

/* ===================== AES-256 (encrypt only) ===================== */
static uint8_t SBOX[256];
static int sbox_ready;
static void sbox_init(void) {
  if (sbox_ready) return;
  uint8_t p = 1, q = 1;
  do {
    p = (uint8_t)(p ^ (p << 1) ^ ((p & 0x80) ? 0x1b : 0));
    q ^= (uint8_t)(q << 1); q ^= (uint8_t)(q << 2); q ^= (uint8_t)(q << 4);
    if (q & 0x80) q ^= 0x09;
    uint8_t x = (uint8_t)(q ^ (uint8_t)((q << 1) | (q >> 7)) ^ (uint8_t)((q << 2) | (q >> 6)) ^ (uint8_t)((q << 3) | (q >> 5)) ^ (uint8_t)((q << 4) | (q >> 4)));
    SBOX[p] = (uint8_t)(x ^ 0x63);
  } while (p != 1);
  SBOX[0] = 0x63;
  sbox_ready = 1;
}
typedef struct { uint8_t rk[15][16]; } aes_t;
static uint8_t xtime(uint8_t x) { return (uint8_t)((x << 1) ^ ((x >> 7) * 0x1b)); }
static void aes_key(aes_t *a, const uint8_t key[32]) {
  uint8_t w[240]; int i; uint8_t rcon = 1;
  sbox_init();
  memcpy(w, key, 32);
  for (i = 32; i < 240; i += 4) {
    uint8_t t[4]; memcpy(t, w + i - 4, 4);
    if (i % 32 == 0) {
      uint8_t k = t[0]; t[0] = (uint8_t)(SBOX[t[1]] ^ rcon); t[1] = SBOX[t[2]]; t[2] = SBOX[t[3]]; t[3] = SBOX[k];
      rcon = xtime(rcon);
    } else if (i % 32 == 16) {
      t[0] = SBOX[t[0]]; t[1] = SBOX[t[1]]; t[2] = SBOX[t[2]]; t[3] = SBOX[t[3]];
    }
    w[i] = w[i - 32] ^ t[0]; w[i+1] = w[i - 31] ^ t[1]; w[i+2] = w[i - 30] ^ t[2]; w[i+3] = w[i - 29] ^ t[3];
  }
  for (i = 0; i < 15; i++) memcpy(a->rk[i], w + 16 * i, 16);
}
static void aes_encrypt(const aes_t *a, const uint8_t in[16], uint8_t out[16]) {
  uint8_t s[16], t[16]; int r, i;
  for (i = 0; i < 16; i++) s[i] = in[i] ^ a->rk[0][i];
  for (r = 1; r <= 14; r++) {
    for (i = 0; i < 16; i++) t[i] = SBOX[s[i]];
    /* ShiftRows (state is column-major: index = 4*col + row) */
    s[0] = t[0]; s[1] = t[5]; s[2] = t[10]; s[3] = t[15];
    s[4] = t[4]; s[5] = t[9]; s[6] = t[14]; s[7] = t[3];
    s[8] = t[8]; s[9] = t[13]; s[10] = t[2]; s[11] = t[7];
    s[12] = t[12]; s[13] = t[1]; s[14] = t[6]; s[15] = t[11];
    if (r != 14) {
      for (i = 0; i < 16; i += 4) {
        uint8_t a0 = s[i], a1 = s[i+1], a2 = s[i+2], a3 = s[i+3], x = a0 ^ a1 ^ a2 ^ a3;
        s[i]   = (uint8_t)(a0 ^ x ^ xtime(a0 ^ a1));
        s[i+1] = (uint8_t)(a1 ^ x ^ xtime(a1 ^ a2));
        s[i+2] = (uint8_t)(a2 ^ x ^ xtime(a2 ^ a3));
        s[i+3] = (uint8_t)(a3 ^ x ^ xtime(a3 ^ a0));
      }
    }
    for (i = 0; i < 16; i++) s[i] ^= a->rk[r][i];
  }
  memcpy(out, s, 16);
}

/* ===================== GCM ===================== */
static void gmul(uint8_t x[16], const uint8_t h[16]) {
  uint8_t z[16], v[16]; int i, j;
  memset(z, 0, 16); memcpy(v, h, 16);
  for (i = 0; i < 128; i++) {
    if ((x[i >> 3] >> (7 - (i & 7))) & 1) for (j = 0; j < 16; j++) z[j] ^= v[j];
    int lsb = v[15] & 1;
    for (j = 15; j > 0; j--) v[j] = (uint8_t)((v[j] >> 1) | (v[j-1] << 7));
    v[0] >>= 1;
    if (lsb) v[0] ^= 0xe1;
  }
  memcpy(x, z, 16);
}
static void ghash_update(uint8_t y[16], const uint8_t h[16], const uint8_t *d, size_t len) {
  while (len) {
    size_t k = len < 16 ? len : 16, i;
    for (i = 0; i < k; i++) y[i] ^= d[i];
    gmul(y, h);
    d += k; len -= k;
  }
}
static void gcm_core(const uint8_t key[32], const uint8_t iv[12], const uint8_t *aad, size_t aadLen,
                     const uint8_t *in, uint8_t *out, size_t len, int encrypt, uint8_t tag[16]) {
  aes_t a; uint8_t h[16] = {0}, z[16] = {0}, y[16] = {0}, ctr[16], ks[16], j0[16], lens[16]; size_t off, i; uint32_t c = 2;
  aes_key(&a, key);
  aes_encrypt(&a, z, h);
  memcpy(j0, iv, 12); j0[12] = 0; j0[13] = 0; j0[14] = 0; j0[15] = 1;
  ghash_update(y, h, aad, aadLen);
  if (!encrypt) ghash_update(y, h, in, len);
  for (off = 0; off < len; off += 16) {
    size_t k = len - off < 16 ? len - off : 16;
    memcpy(ctr, iv, 12); ctr[12] = (uint8_t)(c >> 24); ctr[13] = (uint8_t)(c >> 16); ctr[14] = (uint8_t)(c >> 8); ctr[15] = (uint8_t)c; c++;
    aes_encrypt(&a, ctr, ks);
    for (i = 0; i < k; i++) out[off + i] = in[off + i] ^ ks[i];
  }
  if (encrypt) ghash_update(y, h, out, len);
  { uint64_t ab = (uint64_t)aadLen * 8, cb = (uint64_t)len * 8;
    for (i = 0; i < 8; i++) { lens[i] = (uint8_t)(ab >> (56 - 8 * i)); lens[8 + i] = (uint8_t)(cb >> (56 - 8 * i)); } }
  ghash_update(y, h, lens, 16);
  aes_encrypt(&a, j0, ks);
  for (i = 0; i < 16; i++) tag[i] = y[i] ^ ks[i];
}
void wa_n_gcm_encrypt(const uint8_t key[32], const uint8_t iv[12], const uint8_t *aad, size_t aadLen,
                      const uint8_t *pt, size_t ptLen, uint8_t *out) {
  gcm_core(key, iv, aad, aadLen, pt, out, ptLen, 1, out + ptLen);
}
int wa_n_gcm_decrypt(const uint8_t key[32], const uint8_t iv[12], const uint8_t *aad, size_t aadLen,
                     const uint8_t *in, size_t inLen, uint8_t *out) {
  uint8_t tag[16]; size_t n, i; uint8_t diff = 0;
  if (inLen < 16) return -1;
  n = inLen - 16;
  gcm_core(key, iv, aad, aadLen, in, out, n, 0, tag);
  for (i = 0; i < 16; i++) diff |= tag[i] ^ in[n + i];
  if (diff) { memset(out, 0, n); return -1; }
  return 0;
}

/* ===================== Noise symmetric state ===================== */
static void make_iv(uint32_t counter, uint8_t iv[12]) {
  memset(iv, 0, 12);
  iv[8] = (uint8_t)(counter >> 24); iv[9] = (uint8_t)(counter >> 16); iv[10] = (uint8_t)(counter >> 8); iv[11] = (uint8_t)counter;
}
void wa_noise_authenticate(wa_noise_t *n, const uint8_t *data, size_t len) {
  sha_t s; sha_init(&s); sha_update(&s, n->hash, 32); sha_update(&s, data, len); sha_final(&s, n->hash);
}
void wa_noise_init(wa_noise_t *n, const uint8_t *prologue, size_t prologueLen) {
  /* "Noise_XX_25519_AESGCM_SHA256" + 4 NULs = exactly 32 bytes, so it is used directly as the initial hash */
  static const uint8_t name[32] = { 'N','o','i','s','e','_','X','X','_','2','5','5','1','9','_','A','E','S','G','C','M','_','S','H','A','2','5','6',0,0,0,0 };
  memcpy(n->hash, name, 32); memcpy(n->salt, name, 32); memcpy(n->key, name, 32); n->counter = 0;
  wa_noise_authenticate(n, prologue, prologueLen);
}
void wa_noise_mix(wa_noise_t *n, const uint8_t *data, size_t len) {
  uint8_t out[64];
  wa_n_hkdf(data, len, n->salt, 32, NULL, 0, out, 64);
  memcpy(n->salt, out, 32); memcpy(n->key, out + 32, 32); n->counter = 0;
}
void wa_noise_encrypt(wa_noise_t *n, const uint8_t *pt, size_t len, uint8_t *out) {
  uint8_t iv[12]; make_iv(n->counter++, iv);
  wa_n_gcm_encrypt(n->key, iv, n->hash, 32, pt, len, out);
  wa_noise_authenticate(n, out, len + 16);
}
int wa_noise_decrypt(wa_noise_t *n, const uint8_t *in, size_t len, uint8_t *out) {
  uint8_t iv[12]; make_iv(n->counter, iv);
  if (len < 16 || wa_n_gcm_decrypt(n->key, iv, n->hash, 32, in, len, out) != 0) return -1;
  n->counter++;
  wa_noise_authenticate(n, in, len);
  return 0;
}
void wa_noise_split(wa_noise_t *n, uint8_t writeKey[32], uint8_t readKey[32]) {
  uint8_t out[64];
  wa_n_hkdf(NULL, 0, n->salt, 32, NULL, 0, out, 64);
  memcpy(writeKey, out, 32); memcpy(readKey, out + 32, 32);
}
void wa_noise_cipher_init(wa_noise_cipher_t *c, const uint8_t key[32]) { memcpy(c->key, key, 32); c->counter = 0; }
void wa_noise_seal(wa_noise_cipher_t *c, const uint8_t *pt, size_t len, uint8_t *out) {
  uint8_t iv[12]; make_iv(c->counter++, iv);
  wa_n_gcm_encrypt(c->key, iv, NULL, 0, pt, len, out);
}
int wa_noise_open(wa_noise_cipher_t *c, const uint8_t *in, size_t len, uint8_t *out) {
  uint8_t iv[12]; make_iv(c->counter, iv);
  if (wa_n_gcm_decrypt(c->key, iv, NULL, 0, in, len, out) != 0) return -1;
  c->counter++;
  return 0;
}

/* ===================== XX initiator ===================== */
void wa_xx_client_start(wa_xx_client_t *c, const uint8_t prologue[WA_NOISE_PROLOGUE_LEN],
                        const uint8_t ePriv[32], const uint8_t sPriv[32]) {
  memcpy(c->ePriv, ePriv, 32); memcpy(c->sPriv, sPriv, 32);
  wa_curve25519_base(c->ePub, c->ePriv);
  wa_curve25519_base(c->sPub, c->sPriv);
  wa_noise_init(&c->n, prologue, WA_NOISE_PROLOGUE_LEN);
  wa_noise_authenticate(&c->n, c->ePub, 32);
}
int wa_xx_client_server_hello(wa_xx_client_t *c, const uint8_t se[32], const uint8_t staticEnc[48],
                              const uint8_t *payloadEnc, size_t payloadLen,
                              uint8_t *certOut, size_t *certLen, uint8_t serverStaticOut[32]) {
  uint8_t dh[32];
  memcpy(c->serverEphemeral, se, 32);
  wa_noise_authenticate(&c->n, se, 32);
  wa_curve25519_scalarmult(dh, c->ePriv, se);
  wa_noise_mix(&c->n, dh, 32);
  if (wa_noise_decrypt(&c->n, staticEnc, 48, serverStaticOut) != 0) return -1;
  wa_curve25519_scalarmult(dh, c->ePriv, serverStaticOut);
  wa_noise_mix(&c->n, dh, 32);
  if (payloadLen < 16) return -2;
  if (wa_noise_decrypt(&c->n, payloadEnc, payloadLen, certOut) != 0) return -2;
  *certLen = payloadLen - 16;
  return 0;
}
void wa_xx_client_finish(wa_xx_client_t *c, const uint8_t *payload, size_t payloadLen,
                         uint8_t staticEncOut[48], uint8_t *payloadEncOut, uint8_t writeKey[32], uint8_t readKey[32]) {
  uint8_t dh[32];
  wa_noise_encrypt(&c->n, c->sPub, 32, staticEncOut);
  wa_curve25519_scalarmult(dh, c->sPriv, c->serverEphemeral);
  wa_noise_mix(&c->n, dh, 32);
  wa_noise_encrypt(&c->n, payload, payloadLen, payloadEncOut);
  wa_noise_split(&c->n, writeKey, readKey);
}

/* ===================== self test ===================== */
static int eqhex(const uint8_t *b, size_t n, const char *hex) {
  size_t i;
  for (i = 0; i < n; i++) {
    unsigned v = 0; int k;
    for (k = 0; k < 2; k++) { char ch = hex[2*i+k]; v = v * 16 + (ch >= 'a' ? ch - 'a' + 10 : ch - '0'); }
    if (b[i] != v) return 0;
  }
  return 1;
}
int wa_noise_selftest(void) {
  uint8_t o[64], k[32], iv[12], buf[128], buf2[128]; size_t i;
  wa_n_sha256((const uint8_t *)"abc", 3, o);
  if (!eqhex(o, 32, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")) return 1;
  wa_n_hmac_sha256((const uint8_t *)"Jefe", 4, (const uint8_t *)"what do ya want for nothing?", 28, o);
  if (!eqhex(o, 32, "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")) return 2;
  { uint8_t ikm[22], salt[13], info[10]; uint8_t okm[42];
    memset(ikm, 0x0b, 22); for (i = 0; i < 13; i++) salt[i] = (uint8_t)i; for (i = 0; i < 10; i++) info[i] = (uint8_t)(0xf0 + i);
    wa_n_hkdf(ikm, 22, salt, 13, info, 10, okm, 42);
    if (!eqhex(okm, 42, "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")) return 3; }
  memset(k, 0, 32); memset(iv, 0, 12); memset(buf, 0, 16);
  wa_n_gcm_encrypt(k, iv, NULL, 0, buf, 16, buf2);
  if (!eqhex(buf2, 32, "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919")) return 4;
  if (wa_n_gcm_decrypt(k, iv, NULL, 0, buf2, 32, buf) != 0) return 5;
  buf2[3] ^= 1; if (wa_n_gcm_decrypt(k, iv, NULL, 0, buf2, 32, buf) == 0) return 6;
  { uint8_t pr[32], pu[32];
    for (i = 0; i < 32; i++) pr[i] = 0;
    { static const uint8_t a[32] = {0x77,0x07,0x6d,0x0a,0x73,0x18,0xa5,0x7d,0x3c,0x16,0xc1,0x72,0x51,0xb2,0x66,0x45,0xdf,0x4c,0x2f,0x87,0xeb,0xc0,0x99,0x2a,0xb1,0x77,0xfb,0xa5,0x1d,0xb9,0x2c,0x2a};
      memcpy(pr, a, 32); }
    wa_curve25519_base(pu, pr);
    if (!eqhex(pu, 32, "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")) return 7; }
  /* full XX handshake, client = real code, server = mirror written here */
  { static const uint8_t pro[4] = {'W','A',6,3};
    uint8_t ce[32], cs[32], se[32], ss[32], sePub[32], ssPub[32], dh[32];
    uint8_t staticEnc[48], payEnc[16 + 20], cert[64], srvStatic[32]; size_t certLen;
    uint8_t cStatEnc[48], cPayEnc[16 + 13], cw[32], cr[32], sw[32], sr[32];
    wa_xx_client_t c; wa_noise_t s; uint8_t rs[32], rp[13];
    for (i = 0; i < 32; i++) { ce[i] = (uint8_t)(i + 1); cs[i] = (uint8_t)(i + 50); se[i] = (uint8_t)(i + 100); ss[i] = (uint8_t)(i + 150); }
    wa_curve25519_base(sePub, se); wa_curve25519_base(ssPub, ss);
    wa_xx_client_start(&c, pro, ce, cs);
    wa_noise_init(&s, pro, 4);
    wa_noise_authenticate(&s, c.ePub, 32);
    wa_noise_authenticate(&s, sePub, 32);
    wa_curve25519_scalarmult(dh, se, c.ePub); wa_noise_mix(&s, dh, 32);
    wa_noise_encrypt(&s, ssPub, 32, staticEnc);
    wa_curve25519_scalarmult(dh, ss, c.ePub); wa_noise_mix(&s, dh, 32);
    wa_noise_encrypt(&s, (const uint8_t *)"certificate-chain-20", 20, payEnc);
    if (wa_xx_client_server_hello(&c, sePub, staticEnc, payEnc, sizeof payEnc, cert, &certLen, srvStatic) != 0) return 8;
    if (certLen != 20 || memcmp(cert, "certificate-chain-20", 20) != 0 || memcmp(srvStatic, ssPub, 32) != 0) return 9;
    wa_xx_client_finish(&c, (const uint8_t *)"client-payload", 13, cStatEnc, cPayEnc, cw, cr);
    if (wa_noise_decrypt(&s, cStatEnc, 48, rs) != 0) return 10;
    wa_curve25519_scalarmult(dh, se, rs); wa_noise_mix(&s, dh, 32);
    if (wa_noise_decrypt(&s, cPayEnc, sizeof cPayEnc, rp) != 0) return 11;
    if (memcmp(rp, "client-payload", 13) != 0) return 12;
    wa_noise_split(&s, sw, sr);
    if (memcmp(sw, cw, 32) != 0 || memcmp(sr, cr, 32) != 0) return 13;   /* split() output order is the same on both sides; the responder swaps roles */
    { wa_noise_cipher_t w, r; uint8_t ct[40], pt[24];
      wa_noise_cipher_init(&w, cw); wa_noise_cipher_init(&r, sw);
      wa_noise_seal(&w, (const uint8_t *)"hello transport", 15, ct);
      if (wa_noise_open(&r, ct, 31, pt) != 0 || memcmp(pt, "hello transport", 15) != 0) return 14; }
  }
  return 0;
}

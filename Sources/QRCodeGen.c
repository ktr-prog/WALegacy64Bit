#include "QRCodeGen.h"
#include <string.h>
#include <stdlib.h>

static const int8_t ECC_CODEWORDS_PER_BLOCK[4][41] = {
  {-1, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30},
  {-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28},
  {-1, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30},
  {-1, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30}};

static const int8_t NUM_ERROR_CORRECTION_BLOCKS[4][41] = {
  {-1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25},
  {-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49},
  {-1, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68},
  {-1, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81}};

static const int ECC_FORMAT_BITS[4] = {1, 0, 3, 2};  /* L, M, Q, H */

typedef struct {
  int ver, size;
  uint8_t *mod;   /* size*size */
  uint8_t *fn;    /* size*size, 1 = function module */
} QR;

static int getNumRawDataModules(int ver) {
  int result = (16 * ver + 128) * ver + 64;
  if (ver >= 2) {
    int numAlign = ver / 7 + 2;
    result -= (25 * numAlign - 10) * numAlign - 55;
    if (ver >= 7) result -= 36;
  }
  return result;
}

static int getNumDataCodewords(int ver, int ecl) {
  return getNumRawDataModules(ver) / 8 - ECC_CODEWORDS_PER_BLOCK[ecl][ver] * NUM_ERROR_CORRECTION_BLOCKS[ecl][ver];
}

static void setFn(QR *q, int x, int y, int dark) {
  q->mod[y * q->size + x] = (uint8_t)(dark != 0);
  q->fn[y * q->size + x] = 1;
}

static int getBit(int x, int i) { return (x >> i) & 1; }

static void drawFinder(QR *q, int cx, int cy) {
  for (int dy = -4; dy <= 4; dy++) {
    for (int dx = -4; dx <= 4; dx++) {
      int dist = abs(dx) > abs(dy) ? abs(dx) : abs(dy);
      int xx = cx + dx, yy = cy + dy;
      if (0 <= xx && xx < q->size && 0 <= yy && yy < q->size) setFn(q, xx, yy, dist != 2 && dist != 4);
    }
  }
}

static void drawAlignment(QR *q, int cx, int cy) {
  for (int dy = -2; dy <= 2; dy++)
    for (int dx = -2; dx <= 2; dx++) {
      int dist = abs(dx) > abs(dy) ? abs(dx) : abs(dy);
      setFn(q, cx + dx, cy + dy, dist != 1);
    }
}

static int alignPositions(int ver, int size, int *out) {
  if (ver == 1) return 0;
  int numAlign = ver / 7 + 2;
  int step = (ver == 32) ? 26 : ((ver * 4 + numAlign * 2 + 1) / (numAlign * 2 - 2)) * 2;
  out[0] = 6;
  int pos = size - 7;
  for (int i = numAlign - 1; i >= 1; i--, pos -= step) out[i] = pos;
  return numAlign;
}

static void drawFormatBits(QR *q, int ecl, int mask) {
  int data = (ECC_FORMAT_BITS[ecl] << 3) | mask;
  int rem = data;
  for (int i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >> 9) * 0x537);
  int bits = ((data << 10) | rem) ^ 0x5412;
  for (int i = 0; i <= 5; i++) setFn(q, 8, i, getBit(bits, i));
  setFn(q, 8, 7, getBit(bits, 6));
  setFn(q, 8, 8, getBit(bits, 7));
  setFn(q, 7, 8, getBit(bits, 8));
  for (int i = 9; i < 15; i++) setFn(q, 14 - i, 8, getBit(bits, i));
  for (int i = 0; i < 8; i++) setFn(q, q->size - 1 - i, 8, getBit(bits, i));
  for (int i = 8; i < 15; i++) setFn(q, 8, q->size - 15 + i, getBit(bits, i));
  setFn(q, 8, q->size - 8, 1);
}

static void drawVersion(QR *q) {
  if (q->ver < 7) return;
  int rem = q->ver;
  for (int i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
  long bits = ((long)q->ver << 12) | rem;
  for (int i = 0; i < 18; i++) {
    int color = (int)((bits >> i) & 1);
    int a = q->size - 11 + i % 3, b = i / 3;
    setFn(q, a, b, color);
    setFn(q, b, a, color);
  }
}

static void drawFunctionPatterns(QR *q) {
  for (int i = 0; i < q->size; i++) {
    setFn(q, 6, i, i % 2 == 0);
    setFn(q, i, 6, i % 2 == 0);
  }
  drawFinder(q, 3, 3);
  drawFinder(q, q->size - 4, 3);
  drawFinder(q, 3, q->size - 4);
  int pos[8];
  int n = alignPositions(q->ver, q->size, pos);
  for (int i = 0; i < n; i++)
    for (int j = 0; j < n; j++) {
      if ((i == 0 && j == 0) || (i == 0 && j == n - 1) || (i == n - 1 && j == 0)) continue;
      drawAlignment(q, pos[i], pos[j]);
    }
  drawFormatBits(q, 0, 0);   /* reserve the area; real bits are drawn after masking */
  drawVersion(q);
}

/* ---- Reed-Solomon over GF(2^8 / 0x11D) ---- */
static uint8_t rsMul(uint8_t x, uint8_t y) {
  int z = 0;
  for (int i = 7; i >= 0; i--) {
    z = (z << 1) ^ ((z >> 7) * 0x11D);
    z ^= ((y >> i) & 1) * x;
  }
  return (uint8_t)z;
}

static void rsDivisor(int degree, uint8_t *result) {
  memset(result, 0, (size_t)degree);
  result[degree - 1] = 1;
  uint8_t root = 1;
  for (int i = 0; i < degree; i++) {
    for (int j = 0; j < degree; j++) {
      result[j] = rsMul(result[j], root);
      if (j + 1 < degree) result[j] ^= result[j + 1];
    }
    root = rsMul(root, 0x02);
  }
}

static void rsRemainder(const uint8_t *data, int dataLen, const uint8_t *divisor, int degree, uint8_t *result) {
  memset(result, 0, (size_t)degree);
  for (int i = 0; i < dataLen; i++) {
    uint8_t factor = data[i] ^ result[0];
    memmove(result, result + 1, (size_t)degree - 1);
    result[degree - 1] = 0;
    for (int j = 0; j < degree; j++) result[j] ^= rsMul(divisor[j], factor);
  }
}

static void addEccAndInterleave(const uint8_t *data, int ver, int ecl, uint8_t *result) {
  int numBlocks = NUM_ERROR_CORRECTION_BLOCKS[ecl][ver];
  int blockEccLen = ECC_CODEWORDS_PER_BLOCK[ecl][ver];
  int rawCodewords = getNumRawDataModules(ver) / 8;
  int numShortBlocks = numBlocks - rawCodewords % numBlocks;
  int shortBlockLen = rawCodewords / numBlocks;
  uint8_t divisor[30];
  rsDivisor(blockEccLen, divisor);
  uint8_t *blocks = (uint8_t *)malloc((size_t)numBlocks * (size_t)(shortBlockLen + 1));
  int blockStride = shortBlockLen + 1;
  int k = 0;
  for (int i = 0; i < numBlocks; i++) {
    int datLen = shortBlockLen - blockEccLen + (i < numShortBlocks ? 0 : 1);
    uint8_t *b = blocks + i * blockStride;
    memcpy(b, data + k, (size_t)datLen);
    uint8_t ecc[30];
    rsRemainder(data + k, datLen, divisor, blockEccLen, ecc);
    k += datLen;
    int eccOff = shortBlockLen - blockEccLen;
    if (i < numShortBlocks) b[eccOff] = 0;              /* dummy slot, skipped when interleaving */
    memcpy(b + eccOff + 1, ecc, (size_t)blockEccLen);
  }
  int out = 0;
  for (int i = 0; i < blockStride; i++)
    for (int j = 0; j < numBlocks; j++)
      if (i != shortBlockLen - blockEccLen || j >= numShortBlocks) result[out++] = blocks[j * blockStride + i];
  free(blocks);
}

static void drawCodewords(QR *q, const uint8_t *data, int dataLen) {
  int i = 0;
  int totalBits = dataLen * 8;
  for (int right = q->size - 1; right >= 1; right -= 2) {
    if (right == 6) right = 5;
    for (int vert = 0; vert < q->size; vert++) {
      for (int j = 0; j < 2; j++) {
        int x = right - j;
        int upward = ((right + 1) & 2) == 0;
        int y = upward ? q->size - 1 - vert : vert;
        if (!q->fn[y * q->size + x] && i < totalBits) {
          q->mod[y * q->size + x] = (uint8_t)getBit(data[i >> 3], 7 - (i & 7));
          i++;
        }
      }
    }
  }
}

static void applyMask(QR *q, int mask) {
  for (int y = 0; y < q->size; y++)
    for (int x = 0; x < q->size; x++) {
      int inv;
      switch (mask) {
        case 0: inv = (x + y) % 2 == 0; break;
        case 1: inv = y % 2 == 0; break;
        case 2: inv = x % 3 == 0; break;
        case 3: inv = (x + y) % 3 == 0; break;
        case 4: inv = (x / 3 + y / 2) % 2 == 0; break;
        case 5: inv = x * y % 2 + x * y % 3 == 0; break;
        case 6: inv = (x * y % 2 + x * y % 3) % 2 == 0; break;
        default: inv = ((x + y) % 2 + x * y % 3) % 2 == 0; break;
      }
      if (!q->fn[y * q->size + x] && inv) q->mod[y * q->size + x] ^= 1;
    }
}

static void finderAddHistory(int runLen, int *h, int size) {
  if (h[0] == 0) runLen += size;
  memmove(h + 1, h, 6 * sizeof(int));
  h[0] = runLen;
}

static int finderCount(const int *h) {
  int n = h[1];
  int core = n > 0 && h[2] == n && h[3] == n * 3 && h[4] == n && h[5] == n;
  return (core && h[0] >= n * 4 && h[6] >= n ? 1 : 0) + (core && h[6] >= n * 4 && h[0] >= n ? 1 : 0);
}

static int finderTerminate(int runColor, int runLen, int *h, int size) {
  if (runColor) { finderAddHistory(runLen, h, size); runLen = 0; }
  runLen += size;
  finderAddHistory(runLen, h, size);
  return finderCount(h);
}

static long penaltyScore(const QR *q) {
  long result = 0;
  int size = q->size;
  for (int y = 0; y < size; y++) {
    int runColor = 0, runX = 0, h[7] = {0};
    for (int x = 0; x < size; x++) {
      int m = q->mod[y * size + x];
      if (m == runColor) {
        runX++;
        if (runX == 5) result += 3; else if (runX > 5) result++;
      } else {
        finderAddHistory(runX, h, size);
        if (!runColor) result += finderCount(h) * 40;
        runColor = m; runX = 1;
      }
    }
    result += finderTerminate(runColor, runX, h, size) * 40;
  }
  for (int x = 0; x < size; x++) {
    int runColor = 0, runY = 0, h[7] = {0};
    for (int y = 0; y < size; y++) {
      int m = q->mod[y * size + x];
      if (m == runColor) {
        runY++;
        if (runY == 5) result += 3; else if (runY > 5) result++;
      } else {
        finderAddHistory(runY, h, size);
        if (!runColor) result += finderCount(h) * 40;
        runColor = m; runY = 1;
      }
    }
    result += finderTerminate(runColor, runY, h, size) * 40;
  }
  for (int y = 0; y < size - 1; y++)
    for (int x = 0; x < size - 1; x++) {
      int c = q->mod[y * size + x];
      if (c == q->mod[y * size + x + 1] && c == q->mod[(y + 1) * size + x] && c == q->mod[(y + 1) * size + x + 1]) result += 3;
    }
  long dark = 0;
  for (int i = 0; i < size * size; i++) dark += q->mod[i];
  long total = (long)size * size;
  long diff = dark * 20 - total * 10;
  if (diff < 0) diff = -diff;
  long k = (diff + total - 1) / total - 1;
  result += k * 10;
  return result;
}

int wa_qr_encode(const uint8_t *data, size_t len, wa_qr_ecc ecc, uint8_t *modules) {
  int ecl = (int)ecc;
  if (ecl < 0 || ecl > 3 || !modules || (!data && len)) return 0;
  int ver, dataBits = 0, capacityBits = 0;
  for (ver = 1; ver <= WA_QR_MAX_VERSION; ver++) {
    capacityBits = getNumDataCodewords(ver, ecl) * 8;
    int ccBits = ver <= 9 ? 8 : 16;
    if (len >= (1u << ccBits)) continue;
    dataBits = 4 + ccBits + (int)len * 8;
    if (dataBits <= capacityBits) break;
  }
  if (ver > WA_QR_MAX_VERSION) return 0;

  int numData = getNumDataCodewords(ver, ecl);
  int rawCodewords = getNumRawDataModules(ver) / 8;
  uint8_t *dataCw = (uint8_t *)calloc((size_t)numData, 1);
  uint8_t *allCw = (uint8_t *)calloc((size_t)rawCodewords, 1);
  if (!dataCw || !allCw) { free(dataCw); free(allCw); return 0; }

  int bitLen = 0;
#define PUT_BITS(val, cnt) do { for (int _i = (cnt) - 1; _i >= 0; _i--) { \
    dataCw[bitLen >> 3] |= (uint8_t)((((val) >> _i) & 1) << (7 - (bitLen & 7))); bitLen++; } } while (0)
  PUT_BITS(0x4, 4);                                    /* byte mode */
  PUT_BITS((unsigned)len, ver <= 9 ? 8 : 16);
  for (size_t i = 0; i < len; i++) PUT_BITS(data[i], 8);
  int term = capacityBits - bitLen; if (term > 4) term = 4;
  bitLen += term;                                      /* terminator: zero bits already present */
  bitLen = (bitLen + 7) & ~7;
  for (uint8_t pad = 0xEC; bitLen < capacityBits; pad ^= 0xEC ^ 0x11) { dataCw[bitLen >> 3] = pad; bitLen += 8; }
#undef PUT_BITS

  addEccAndInterleave(dataCw, ver, ecl, allCw);

  QR q;
  q.ver = ver; q.size = ver * 4 + 17;
  q.mod = modules; q.fn = (uint8_t *)calloc((size_t)q.size * (size_t)q.size, 1);
  if (!q.fn) { free(dataCw); free(allCw); return 0; }
  memset(q.mod, 0, (size_t)q.size * (size_t)q.size);
  drawFunctionPatterns(&q);
  drawCodewords(&q, allCw, rawCodewords);

  int bestMask = 0; long bestPenalty = -1;
  for (int m = 0; m < 8; m++) {
    applyMask(&q, m);
    drawFormatBits(&q, ecl, m);
    long p = penaltyScore(&q);
    if (bestPenalty < 0 || p < bestPenalty) { bestPenalty = p; bestMask = m; }
    applyMask(&q, m);                                  /* XOR again = undo */
  }
  applyMask(&q, bestMask);
  drawFormatBits(&q, ecl, bestMask);

  int size = q.size;
  free(q.fn); free(dataCw); free(allCw);
  return size;
}

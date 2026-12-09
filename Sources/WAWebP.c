// Small WebP decoder (lossy VP8 key frames, lossless VP8L, alpha) for iOS 6, which cannot open WebP.
// Written from the public VP8 (RFC 6386) and WebP lossless specifications. No loop filter (the picture is slightly softer at block edges).
#include "WAWebP.h"
#include <stdlib.h>
#include <string.h>
#include "webp_tables.h"

#define CLIP8(v) ((v) < 0 ? 0 : ((v) > 255 ? 255 : (v)))

/* ------------------------------------------------------------------ VP8L (lossless) */

typedef struct { const uint8_t *p; size_t n, pos; uint64_t acc; int nb; int eos; } LBits;

static void lb_init(LBits *b, const uint8_t *p, size_t n) { b->p = p; b->n = n; b->pos = 0; b->acc = 0; b->nb = 0; b->eos = 0; }
static uint32_t lb_read(LBits *b, int n) {
  while (b->nb < n) {
    uint64_t byte = 0;
    if (b->pos < b->n) byte = b->p[b->pos++]; else if (++b->eos > 8) return 0;
    b->acc |= byte << b->nb; b->nb += 8;
  }
  uint32_t v = (uint32_t)(b->acc & ((n >= 32) ? 0xffffffffu : ((1u << n) - 1)));
  b->acc >>= n; b->nb -= n;
  return v;
}

typedef struct { int single; int sym; uint16_t count[16]; uint16_t *sorted; } Huff;

static void huff_free(Huff *h) { free(h->sorted); h->sorted = NULL; }

static int huff_build(Huff *h, const uint8_t *len, int n) {
  int i, nz = 0, last = 0;
  memset(h, 0, sizeof *h);
  for (i = 0; i < n; i++) if (len[i]) { nz++; last = i; h->count[len[i]]++; }
  if (nz == 0) return 0;
  if (nz == 1) { h->single = 1; h->sym = last; return 1; }
  h->sorted = (uint16_t *)malloc(sizeof(uint16_t) * (size_t)nz);
  if (!h->sorted) return 0;
  uint16_t offs[17]; offs[1] = 0;
  for (i = 1; i < 16; i++) offs[i + 1] = (uint16_t)(offs[i] + h->count[i]);
  for (i = 0; i < n; i++) if (len[i]) h->sorted[offs[len[i]]++] = (uint16_t)i;
  /* reject over-subscribed codes */
  int left = 1;
  for (i = 1; i < 16; i++) { left <<= 1; left -= h->count[i]; if (left < 0) { huff_free(h); return 0; } }
  return 1;
}

static int huff_read(const Huff *h, LBits *b) {
  if (h->single) return h->sym;
  int code = 0, first = 0, index = 0, l;
  for (l = 1; l < 16; l++) {
    code |= (int)lb_read(b, 1);
    int c = h->count[l];
    if (code - c < first) return h->sorted[index + (code - first)];
    index += c; first += c; first <<= 1; code <<= 1;
  }
  return -1;
}

static const uint8_t kCLOrder[19] = {17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};

static int read_code(Huff *h, LBits *b, int asize) {
  uint8_t *lens = (uint8_t *)calloc((size_t)asize, 1);
  if (!lens) return 0;
  int ok = 0;
  if (lb_read(b, 1)) {                       /* simple code */
    int ns = (int)lb_read(b, 1) + 1;
    int first8 = (int)lb_read(b, 1);
    int s0 = (int)lb_read(b, first8 ? 8 : 1);
    if (s0 < asize) lens[s0] = 1;
    if (ns == 2) { int s1 = (int)lb_read(b, 8); if (s1 < asize) lens[s1] = 1; }
    ok = huff_build(h, lens, asize);
    if (ok && ns == 1) { /* single symbol: zero-length code */ }
  } else {
    uint8_t cl[19]; int i, ncl = 4 + (int)lb_read(b, 4);
    memset(cl, 0, sizeof cl);
    for (i = 0; i < ncl && i < 19; i++) cl[kCLOrder[i]] = (uint8_t)lb_read(b, 3);
    Huff ch;
    if (!huff_build(&ch, cl, 19)) { free(lens); return 0; }
    int maxsym = asize;
    if (lb_read(b, 1)) { int nbits = 2 + 2 * (int)lb_read(b, 3); maxsym = 2 + (int)lb_read(b, nbits); }
    int sym = 0, prev = 8;
    while (sym < asize) {
      if (maxsym-- == 0) break;
      int c = huff_read(&ch, b);
      if (c < 0 || b->eos > 8) { huff_free(&ch); free(lens); return 0; }
      if (c < 16) { lens[sym++] = (uint8_t)c; if (c) prev = c; }
      else {
        int rep, val = 0;
        if (c == 16) { rep = 3 + (int)lb_read(b, 2); val = prev; }
        else if (c == 17) rep = 3 + (int)lb_read(b, 3);
        else rep = 11 + (int)lb_read(b, 7);
        if (sym + rep > asize) { huff_free(&ch); free(lens); return 0; }
        while (rep--) lens[sym++] = (uint8_t)val;
      }
    }
    huff_free(&ch);
    ok = huff_build(h, lens, asize);
  }
  free(lens);
  return ok;
}

static const signed char kPlane[120][2] = {
{0,1},{1,0},{1,1},{-1,1},{0,2},{2,0},{1,2},{-1,2},{2,1},{-2,1},{2,2},{-2,2},{0,3},{3,0},{1,3},{-1,3},{3,1},{-3,1},{2,3},{-2,3},{3,2},{-3,2},{0,4},{4,0},{1,4},{-1,4},{4,1},{-4,1},{3,3},{-3,3},{2,4},{-2,4},{4,2},{-4,2},{0,5},{3,4},{-3,4},{4,3},{-4,3},{5,0},{1,5},{-1,5},{5,1},{-5,1},{2,5},{-2,5},{5,2},{-5,2},{4,4},{-4,4},{3,5},{-3,5},{5,3},{-5,3},{0,6},{6,0},{1,6},{-1,6},{6,1},{-6,1},{2,6},{-2,6},{6,2},{-6,2},{4,5},{-4,5},{5,4},{-5,4},{3,6},{-3,6},{6,3},{-6,3},{0,7},{7,0},{1,7},{-1,7},{5,5},{-5,5},{7,1},{-7,1},{4,6},{-4,6},{6,4},{-6,4},{2,7},{-2,7},{7,2},{-7,2},{3,7},{-3,7},{7,3},{-7,3},{5,6},{-5,6},{6,5},{-6,5},{8,0},{4,7},{-4,7},{7,4},{-7,4},{8,1},{8,2},{6,6},{-6,6},{8,3},{5,7},{-5,7},{7,5},{-7,5},{8,4},{6,7},{-6,7},{7,6},{-7,6},{8,5},{7,7},{-7,7},{8,6},{8,7}};

static int copy_val(int sym, LBits *b) {
  if (sym < 4) return sym + 1;
  int eb = (sym - 2) >> 1, off = (2 + (sym & 1)) << eb;
  return off + (int)lb_read(b, eb) + 1;
}

typedef struct { int type, bits, xsize, ysize; uint32_t *data; } Xform;

static uint32_t *vp8l_stream(LBits *b, int xsize, int ysize, int level0, Xform *xf, int *nxf, int *outxsize);

#define ARGB(a, r, g, bb) (((uint32_t)(a) << 24) | ((uint32_t)(r) << 16) | ((uint32_t)(g) << 8) | (uint32_t)(bb))

static uint32_t add_px(uint32_t a, uint32_t b) {
  uint32_t ag = (a & 0xff00ff00u) + (b & 0xff00ff00u), rb = (a & 0x00ff00ffu) + (b & 0x00ff00ffu);
  return (ag & 0xff00ff00u) | (rb & 0x00ff00ffu);
}
static uint32_t avg2(uint32_t a, uint32_t b) { return (((a ^ b) & 0xfefefefeu) >> 1) + (a & b); }
static int ch(uint32_t v, int s) { return (int)((v >> s) & 0xff); }
static int iabs(int x) { return x < 0 ? -x : x; }
static uint32_t select_px(uint32_t L, uint32_t T, uint32_t TL) {
  int s, pl = 0, pt = 0;
  for (s = 0; s < 32; s += 8) { int p = ch(L, s) + ch(T, s) - ch(TL, s); pl += iabs(p - ch(L, s)); pt += iabs(p - ch(T, s)); }
  return pl < pt ? L : T;
}
static int clamp255(int v) { return v < 0 ? 0 : (v > 255 ? 255 : v); }
static uint32_t cas_full(uint32_t a, uint32_t b, uint32_t c) {
  uint32_t r = 0; int s; for (s = 0; s < 32; s += 8) r |= (uint32_t)clamp255(ch(a, s) + ch(b, s) - ch(c, s)) << s; return r;
}
static uint32_t cas_half(uint32_t a, uint32_t b) {
  uint32_t r = 0; int s; for (s = 0; s < 32; s += 8) r |= (uint32_t)clamp255(ch(a, s) + (ch(a, s) - ch(b, s)) / 2) << s; return r;
}

static uint32_t predict(int mode, const uint32_t *cur, int x, int w) {
  uint32_t L = cur[-1], T = cur[-w], TR = cur[-w + 1], TL = cur[-w - 1]; (void)x;
  switch (mode) {
    case 0: return 0xff000000u; case 1: return L; case 2: return T; case 3: return TR; case 4: return TL;
    case 5: return avg2(avg2(L, TR), T); case 6: return avg2(L, TL); case 7: return avg2(L, T); case 8: return avg2(TL, T);
    case 9: return avg2(T, TR); case 10: return avg2(avg2(L, TL), avg2(T, TR)); case 11: return select_px(L, T, TL);
    case 12: return cas_full(L, T, TL); case 13: return cas_half(avg2(L, T), TL);
  }
  return 0xff000000u;
}

static int sub_size(int s, int bits) { return (s + (1 << bits) - 1) >> bits; }

static void inverse_xform(Xform *x, uint32_t *px) {
  int w = x->xsize, h = x->ysize, i, j;
  if (x->type == 0) {              /* predictor */
    int tw = sub_size(w, x->bits);
    px[0] = add_px(px[0], 0xff000000u);
    for (i = 1; i < w; i++) px[i] = add_px(px[i], px[i - 1]);
    for (j = 1; j < h; j++) {
      uint32_t *row = px + (size_t)j * w;
      row[0] = add_px(row[0], row[-w]);
      for (i = 1; i < w; i++) {
        int mode = (int)((x->data[(size_t)(j >> x->bits) * tw + (i >> x->bits)] >> 8) & 0xf);
        row[i] = add_px(row[i], predict(mode, row + i, i, w));
      }
    }
  } else if (x->type == 1) {       /* cross-colour */
    int tw = sub_size(w, x->bits);
    for (j = 0; j < h; j++) for (i = 0; i < w; i++) {
      uint32_t t = x->data[(size_t)(j >> x->bits) * tw + (i >> x->bits)], p = px[(size_t)j * w + i];
      int g2r = (int)(signed char)(t & 0xff), g2b = (int)(signed char)((t >> 8) & 0xff), r2b = (int)(signed char)((t >> 16) & 0xff);
      int r = ch(p, 16), g = ch(p, 8), b = ch(p, 0);
      r = (r + ((g2r * (int)(signed char)g) >> 5)) & 0xff;
      b = (b + ((g2b * (int)(signed char)g) >> 5) + ((r2b * (int)(signed char)r) >> 5)) & 0xff;
      px[(size_t)j * w + i] = (p & 0xff00ff00u) | ((uint32_t)r << 16) | (uint32_t)b;
    }
  } else if (x->type == 2) {       /* subtract green */
    size_t n = (size_t)w * h, k;
    for (k = 0; k < n; k++) { uint32_t p = px[k], g = (p >> 8) & 0xff; uint32_t r = (((p >> 16) & 0xff) + g) & 0xff, b = ((p & 0xff) + g) & 0xff; px[k] = (p & 0xff00ff00u) | (r << 16) | b; }
  }
}

static uint32_t *vp8l_stream(LBits *b, int xsize, int ysize, int level0, Xform *xf, int *nxf, int *outxsize) {
  int i, cbits = 0, mbits = 0, ngroups = 1;
  uint32_t *meta = NULL, *img = NULL, *cache = NULL;
  Huff *hg = NULL;
  int curx = xsize;
  if (level0) {
    while (lb_read(b, 1)) {
      if (*nxf >= 4) return NULL;
      int type = (int)lb_read(b, 2);
      for (i = 0; i < *nxf; i++) if (xf[i].type == type) return NULL;
      Xform *x = &xf[*nxf]; memset(x, 0, sizeof *x); x->type = type; x->xsize = curx; x->ysize = ysize;
      if (type == 0 || type == 1) {
        x->bits = (int)lb_read(b, 3) + 2;
        int dummy; x->data = vp8l_stream(b, sub_size(curx, x->bits), sub_size(ysize, x->bits), 0, NULL, NULL, &dummy);
        if (!x->data) return NULL;
      } else if (type == 3) {
        int nc = (int)lb_read(b, 8) + 1, dummy;
        x->bits = nc > 16 ? 0 : (nc > 4 ? 1 : (nc > 2 ? 2 : 3));
        uint32_t *t = vp8l_stream(b, nc, 1, 0, NULL, NULL, &dummy);
        if (!t) return NULL;
        int full = 1 << (8 >> x->bits); if (nc > full) full = nc; if (full < 256 && x->bits == 0) full = 256;
        x->data = (uint32_t *)calloc(256 > full ? 256 : (size_t)full, 4);
        if (!x->data) { free(t); return NULL; }
        x->data[0] = t[0];
        for (i = 1; i < nc; i++) x->data[i] = add_px(t[i], x->data[i - 1]);
        free(t);
        x->ysize = ysize; x->xsize = curx;
        curx = sub_size(curx, x->bits);
      }
      (*nxf)++;
    }
  }
  if (lb_read(b, 1)) { cbits = (int)lb_read(b, 4); if (cbits < 1 || cbits > 11) return NULL; }
  if (level0 && lb_read(b, 1)) {
    mbits = (int)lb_read(b, 3) + 2;
    int mw = sub_size(curx, mbits), mh = sub_size(ysize, mbits), dummy;
    meta = vp8l_stream(b, mw, mh, 0, NULL, NULL, &dummy);
    if (!meta) return NULL;
    size_t k, n = (size_t)mw * mh;
    for (k = 0; k < n; k++) { meta[k] = (meta[k] >> 8) & 0xffff; if ((int)meta[k] + 1 > ngroups) ngroups = (int)meta[k] + 1; }
  }
  int csize = cbits ? (1 << cbits) : 0;
  hg = (Huff *)calloc((size_t)ngroups * 5, sizeof(Huff));
  if (!hg) { free(meta); return NULL; }
  int g, k;
  for (g = 0; g < ngroups; g++) for (k = 0; k < 5; k++) {
    int as = (k == 0) ? 256 + 24 + csize : (k == 4 ? 40 : 256);
    if (!read_code(&hg[g * 5 + k], b, as)) { for (i = 0; i < g * 5 + k; i++) huff_free(&hg[i]); free(hg); free(meta); return NULL; }
  }
  size_t total = (size_t)curx * ysize, pos = 0, cached = 0;
  img = (uint32_t *)malloc(total * 4 + 4);
  if (csize) cache = (uint32_t *)calloc((size_t)csize, 4);
  if (!img || (csize && !cache)) { free(img); free(cache); for (i = 0; i < ngroups * 5; i++) huff_free(&hg[i]); free(hg); free(meta); return NULL; }
  int mw = meta ? sub_size(curx, mbits) : 0, bad = 0;
  while (pos < total && !bad) {
    int x = (int)(pos % (size_t)curx), y = (int)(pos / (size_t)curx);
    Huff *H = hg + (meta ? meta[(size_t)(y >> mbits) * mw + (x >> mbits)] : 0) * 5;
    int s = huff_read(&H[0], b);
    if (s < 0 || b->eos > 8) { bad = 1; break; }
    if (s < 256) {
      int r = huff_read(&H[1], b), bl = huff_read(&H[2], b), a = huff_read(&H[3], b);
      if (r < 0 || bl < 0 || a < 0) { bad = 1; break; }
      img[pos++] = ARGB(a, r, s, bl);
    } else if (s < 280) {
      int len = copy_val(s - 256, b), ds = huff_read(&H[4], b);
      if (ds < 0) { bad = 1; break; }
      int dc = copy_val(ds, b), dist;
      if (dc > 120) dist = dc - 120; else { dist = kPlane[dc - 1][0] + kPlane[dc - 1][1] * curx; if (dist < 1) dist = 1; }
      if ((size_t)dist > pos || pos + (size_t)len > total) { bad = 1; break; }
      while (len--) { img[pos] = img[pos - dist]; pos++; }
    } else {
      int idx = s - 280;
      if (!cache || idx >= csize) { bad = 1; break; }
      img[pos] = cache[idx]; pos++;
    }
    if (cache) while (cached < pos) { uint32_t v = img[cached++]; cache[(0x1e35a7bdu * v) >> (32 - cbits)] = v; }
  }
  free(cache); free(meta);
  for (i = 0; i < ngroups * 5; i++) huff_free(&hg[i]);
  free(hg);
  if (bad) { free(img); return NULL; }
  *outxsize = curx;
  return img;
}

/* decodes a full lossless image; returns ARGB pixels (w*h) or NULL */
static uint32_t *vp8l_image(LBits *b, int w, int h) {
  Xform xf[4]; int nxf = 0, i, cx = w;
  uint32_t *px = vp8l_stream(b, w, h, 1, xf, &nxf, &cx);
  if (!px) { for (i = 0; i < nxf; i++) free(xf[i].data); return NULL; }
  for (i = nxf - 1; i >= 0; i--) {
    Xform *x = &xf[i];
    if (x->type == 3) {               /* colour indexing: expand */
      int fw = x->xsize, fh = x->ysize, j, ii;
      uint32_t *out = (uint32_t *)malloc((size_t)fw * fh * 4);
      if (!out) { free(px); px = NULL; break; }
      int bpp = 8 >> x->bits, pw = sub_size(fw, x->bits), mask = (1 << bpp) - 1;
      for (j = 0; j < fh; j++) for (ii = 0; ii < fw; ii++) {
        uint32_t g = (px[(size_t)j * pw + (ii >> x->bits)] >> 8) & 0xff;
        int idx = (int)((g >> ((ii & ((1 << x->bits) - 1)) * bpp)) & (uint32_t)mask);
        out[(size_t)j * fw + ii] = x->data[idx];       /* table is zero-filled beyond its size */
      }
      free(px); px = out;
    } else inverse_xform(x, px);
  }
  for (i = 0; i < nxf; i++) free(xf[i].data);
  return px;
}

/* ------------------------------------------------------------------ VP8 (lossy key frame) */

typedef struct { const uint8_t *p, *end; uint32_t value; int range, bits; } BD;

static void bd_init(BD *d, const uint8_t *p, size_t n) {
  d->p = p; d->end = p + n; d->range = 255; d->bits = 0; d->value = 0;
  d->value = (d->p < d->end ? *d->p++ : 0) << 8; d->value |= (d->p < d->end ? *d->p++ : 0);
}
static int bd_bit(BD *d, int prob) {
  uint32_t split = 1 + (((uint32_t)(d->range - 1) * (uint32_t)prob) >> 8), SPLIT = split << 8;
  int r;
  if (d->value >= SPLIT) { r = 1; d->range -= (int)split; d->value -= SPLIT; } else { r = 0; d->range = (int)split; }
  while (d->range < 128) {
    d->value <<= 1; d->range <<= 1;
    if (++d->bits == 8) { d->bits = 0; d->value |= (d->p < d->end ? *d->p++ : 0); }
  }
  return r;
}
static int bd_val(BD *d, int n) { int v = 0; while (n-- > 0) v = (v << 1) | bd_bit(d, 128); return v; }
static int bd_signed(BD *d, int n) { int v = bd_val(d, n); return bd_bit(d, 128) ? -v : v; }

static const uint8_t kZig[16] = {0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15};
static const uint8_t kBands[17] = {0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 0};
static const uint8_t kCat3[] = {173, 148, 140, 0}, kCat4[] = {176, 155, 140, 135, 0}, kCat5[] = {180, 157, 141, 134, 130, 0},
                     kCat6[] = {254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129, 0};
static const uint8_t *const kCat3456[4] = {kCat3, kCat4, kCat5, kCat6};
static const signed char kYModes4[18] = {0, 1, -1, 2, -2, 3, 4, 6, -3, 5, -4, -5, -6, 7, -7, 8, -8, -9};

typedef struct { uint8_t p[8][3][11]; } Proba;   /* [band][ctx][11] for one coefficient type */

static int get_large(BD *d, const uint8_t *p) {
  int v;
  if (!bd_bit(d, p[3])) { if (!bd_bit(d, p[4])) v = 2; else v = 3 + bd_bit(d, p[5]); }
  else if (!bd_bit(d, p[6])) {
    if (!bd_bit(d, p[7])) v = 5 + bd_bit(d, 159);
    else { v = 7 + 2 * bd_bit(d, 165); v += bd_bit(d, 145); }
  } else {
    int b1 = bd_bit(d, p[8]), b0 = bd_bit(d, p[9 + b1]), cat = 2 * b1 + b0; const uint8_t *t;
    v = 0; for (t = kCat3456[cat]; *t; ++t) v += v + bd_bit(d, *t);
    v += 3 + (8 << cat);
  }
  return v;
}

static int get_coeffs(BD *d, const Proba *pr, int ctx, const int *dq, int n, int16_t *out) {
  const uint8_t *p = pr->p[kBands[n]][ctx];
  for (; n < 16; ++n) {
    if (!bd_bit(d, p[0])) return n;
    while (!bd_bit(d, p[1])) { p = pr->p[kBands[++n]][0]; if (n == 16) return 16; }
    {
      int v;
      if (!bd_bit(d, p[2])) { v = 1; p = pr->p[kBands[n + 1]][1]; }
      else { v = get_large(d, p); p = pr->p[kBands[n + 1]][2]; }
      v = bd_bit(d, 128) ? -v : v;
      out[kZig[n]] = (int16_t)(v * dq[n > 0]);
    }
  }
  return 16;
}

#define MUL1(a) ((((a) * 20091) >> 16) + (a))
#define MUL2(a) (((a) * 35468) >> 16)
#define BPS 32

static void idct_add(const int16_t *in, uint8_t *dst) {
  int tmp[16], i; int *t = tmp;
  for (i = 0; i < 4; i++) {
    int a = in[0] + in[8], b = in[0] - in[8];
    int c = MUL2(in[4]) - MUL1(in[12]), dd = MUL1(in[4]) + MUL2(in[12]);
    t[0] = a + dd; t[1] = b + c; t[2] = b - c; t[3] = a - dd; t += 4; in++;
  }
  t = tmp;
  for (i = 0; i < 4; i++) {
    int dc = t[0] + 4, a = dc + t[8], b = dc - t[8];
    int c = MUL2(t[4]) - MUL1(t[12]), dd = MUL1(t[4]) + MUL2(t[12]);
    dst[0] = (uint8_t)CLIP8(dst[0] + ((a + dd) >> 3)); dst[1] = (uint8_t)CLIP8(dst[1] + ((b + c) >> 3));
    dst[2] = (uint8_t)CLIP8(dst[2] + ((b - c) >> 3)); dst[3] = (uint8_t)CLIP8(dst[3] + ((a - dd) >> 3));
    t++; dst += BPS;
  }
}

static void wht(const int16_t *in, int16_t *dst /* 16 blocks x16, DC of block k at dst[k*16] */) {
  int tmp[16], i;
  for (i = 0; i < 4; i++) {
    int a0 = in[0 + i] + in[12 + i], a1 = in[4 + i] + in[8 + i], a2 = in[4 + i] - in[8 + i], a3 = in[0 + i] - in[12 + i];
    tmp[0 + i] = a0 + a1; tmp[8 + i] = a0 - a1; tmp[4 + i] = a3 + a2; tmp[12 + i] = a3 - a2;
  }
  for (i = 0; i < 4; i++) {
    int dc = tmp[0 + i * 4] + 3, a0 = dc + tmp[3 + i * 4], a1 = tmp[1 + i * 4] + tmp[2 + i * 4], a2 = tmp[1 + i * 4] - tmp[2 + i * 4], a3 = dc - tmp[3 + i * 4];
    dst[0] = (int16_t)((a0 + a1) >> 3); dst[16] = (int16_t)((a3 + a2) >> 3); dst[32] = (int16_t)((a0 - a1) >> 3); dst[48] = (int16_t)((a3 - a2) >> 3);
    dst += 64;
  }
}

#define AVG3(a, b, c) ((uint8_t)(((a) + 2 * (b) + (c) + 2) >> 2))
#define AVG2(a, b) ((uint8_t)(((a) + (b) + 1) >> 1))
#define DST(x, y) dst[(x) + (y) * BPS]

static void pred4(int mode, uint8_t *dst) {
  const uint8_t *top = dst - BPS;
  int I = dst[-1], J = dst[-1 + BPS], K = dst[-1 + 2 * BPS], L = dst[-1 + 3 * BPS], X = dst[-1 - BPS];
  int A = top[0], B = top[1], C = top[2], D = top[3], E = top[4], F = top[5], G = top[6], H = top[7];
  int x, y;
  switch (mode) {
    case 0: { int dc = 4; for (x = 0; x < 4; x++) dc += top[x] + dst[-1 + x * BPS]; dc >>= 3; for (y = 0; y < 4; y++) for (x = 0; x < 4; x++) DST(x, y) = (uint8_t)dc; break; }
    case 1: for (y = 0; y < 4; y++) for (x = 0; x < 4; x++) DST(x, y) = (uint8_t)CLIP8(top[x] + dst[-1 + y * BPS] - X); break;
    case 2: { uint8_t v[4] = {AVG3(X, A, B), AVG3(A, B, C), AVG3(B, C, D), AVG3(C, D, E)}; for (y = 0; y < 4; y++) for (x = 0; x < 4; x++) DST(x, y) = v[x]; break; }
    case 3: { uint8_t v[4] = {AVG3(X, I, J), AVG3(I, J, K), AVG3(J, K, L), AVG3(K, L, L)}; for (y = 0; y < 4; y++) for (x = 0; x < 4; x++) DST(x, y) = v[y]; break; }
    case 4:
      DST(0, 3) = AVG3(J, K, L); DST(1, 3) = DST(0, 2) = AVG3(I, J, K); DST(2, 3) = DST(1, 2) = DST(0, 1) = AVG3(X, I, J);
      DST(3, 3) = DST(2, 2) = DST(1, 1) = DST(0, 0) = AVG3(A, X, I); DST(3, 2) = DST(2, 1) = DST(1, 0) = AVG3(B, A, X);
      DST(3, 1) = DST(2, 0) = AVG3(C, B, A); DST(3, 0) = AVG3(D, C, B); break;
    case 5:
      DST(0, 0) = DST(1, 2) = AVG2(X, A); DST(1, 0) = DST(2, 2) = AVG2(A, B); DST(2, 0) = DST(3, 2) = AVG2(B, C); DST(3, 0) = AVG2(C, D);
      DST(0, 3) = AVG3(K, J, I); DST(0, 2) = AVG3(J, I, X); DST(0, 1) = DST(1, 3) = AVG3(I, X, A); DST(1, 1) = DST(2, 3) = AVG3(X, A, B);
      DST(2, 1) = DST(3, 3) = AVG3(A, B, C); DST(3, 1) = AVG3(B, C, D); break;
    case 6:
      DST(0, 0) = AVG3(A, B, C); DST(1, 0) = DST(0, 1) = AVG3(B, C, D); DST(2, 0) = DST(1, 1) = DST(0, 2) = AVG3(C, D, E);
      DST(3, 0) = DST(2, 1) = DST(1, 2) = DST(0, 3) = AVG3(D, E, F); DST(3, 1) = DST(2, 2) = DST(1, 3) = AVG3(E, F, G);
      DST(3, 2) = DST(2, 3) = AVG3(F, G, H); DST(3, 3) = AVG3(G, H, H); break;
    case 7:
      DST(0, 0) = AVG2(A, B); DST(1, 0) = DST(0, 2) = AVG2(B, C); DST(2, 0) = DST(1, 2) = AVG2(C, D); DST(3, 0) = DST(2, 2) = AVG2(D, E);
      DST(0, 1) = AVG3(A, B, C); DST(1, 1) = DST(0, 3) = AVG3(B, C, D); DST(2, 1) = DST(1, 3) = AVG3(C, D, E); DST(3, 1) = DST(2, 3) = AVG3(D, E, F);
      DST(3, 2) = AVG3(E, F, G); DST(3, 3) = AVG3(F, G, H); break;
    case 8:
      DST(0, 0) = DST(2, 1) = AVG2(I, X); DST(0, 1) = DST(2, 2) = AVG2(J, I); DST(0, 2) = DST(2, 3) = AVG2(K, J); DST(0, 3) = AVG2(L, K);
      DST(3, 0) = AVG3(A, B, C); DST(2, 0) = AVG3(X, A, B); DST(1, 0) = DST(3, 1) = AVG3(I, X, A); DST(1, 1) = DST(3, 2) = AVG3(J, I, X);
      DST(1, 2) = DST(3, 3) = AVG3(K, J, I); DST(1, 3) = AVG3(L, K, J); break;
    default:
      DST(0, 0) = AVG2(I, J); DST(2, 0) = DST(0, 1) = AVG2(J, K); DST(2, 1) = DST(0, 2) = AVG2(K, L); DST(1, 0) = AVG3(I, J, K);
      DST(3, 0) = DST(1, 1) = AVG3(J, K, L); DST(3, 1) = DST(1, 2) = AVG3(K, L, L);
      DST(3, 2) = DST(2, 2) = DST(0, 3) = DST(1, 3) = DST(2, 3) = DST(3, 3) = (uint8_t)L; break;
  }
}

static void pred_block(int mode, uint8_t *dst, int size, int mbx, int mby) {
  int x, y, i;
  const uint8_t *top = dst - BPS;
  if (mode == 0) {                      /* DC with edge availability */
    int dc = 0, sh = (size == 16) ? 3 : 2;
    if (mbx > 0 && mby > 0) { for (i = 0; i < size; i++) dc += top[i] + dst[-1 + i * BPS]; dc = (dc + size) >> (sh + 2); }
    else if (mby > 0) { for (i = 0; i < size; i++) dc += top[i]; dc = (dc + (size >> 1)) >> (sh + 1); }
    else if (mbx > 0) { for (i = 0; i < size; i++) dc += dst[-1 + i * BPS]; dc = (dc + (size >> 1)) >> (sh + 1); }
    else dc = 0x80;
    for (y = 0; y < size; y++) for (x = 0; x < size; x++) dst[x + y * BPS] = (uint8_t)dc;
  } else if (mode == 1) {               /* TrueMotion */
    int tl = top[-1];
    for (y = 0; y < size; y++) for (x = 0; x < size; x++) dst[x + y * BPS] = (uint8_t)CLIP8(top[x] + dst[-1 + y * BPS] - tl);
  } else if (mode == 2) {               /* vertical */
    for (y = 0; y < size; y++) for (x = 0; x < size; x++) dst[x + y * BPS] = top[x];
  } else {                              /* horizontal */
    for (y = 0; y < size; y++) for (x = 0; x < size; x++) dst[x + y * BPS] = dst[-1 + y * BPS];
  }
}

typedef struct {
  int use_seg, upd_map, seg_abs, seg_q[4], seg_f[4], seg_p[3];
  int dq[4][3][2];                     /* [segment][y1,y2,uv][dc,ac] */
} Hdr;

static uint8_t *vp8_decode(const uint8_t *data, size_t size, int *outw, int *outh, uint8_t **ay, uint8_t **au, uint8_t **av, int *ystride, int *cstride) {
  if (size < 10) return NULL;
  uint32_t tag = data[0] | (data[1] << 8) | (data[2] << 16);
  if (tag & 1) return NULL;                                /* not a key frame */
  uint32_t p0len = tag >> 5;
  if (data[3] != 0x9d || data[4] != 0x01 || data[5] != 0x2a) return NULL;
  int w = (data[6] | (data[7] << 8)) & 0x3fff, h = (data[8] | (data[9] << 8)) & 0x3fff;
  if (w < 1 || h < 1 || w > 8192 || h > 8192) return NULL;
  if (10 + (size_t)p0len > size) return NULL;
  BD br; bd_init(&br, data + 10, p0len);
  Hdr H; memset(&H, 0, sizeof H);
  int i, j, k, t, b, c, p;
  bd_val(&br, 1); bd_val(&br, 1);                          /* colorspace, clamp */
  H.use_seg = bd_val(&br, 1);
  for (i = 0; i < 3; i++) H.seg_p[i] = 255;
  if (H.use_seg) {
    H.upd_map = bd_val(&br, 1);
    if (bd_val(&br, 1)) {
      H.seg_abs = bd_val(&br, 1);
      for (i = 0; i < 4; i++) H.seg_q[i] = bd_val(&br, 1) ? bd_signed(&br, 7) : 0;
      for (i = 0; i < 4; i++) H.seg_f[i] = bd_val(&br, 1) ? bd_signed(&br, 6) : 0;
    }
    if (H.upd_map) for (i = 0; i < 3; i++) H.seg_p[i] = bd_val(&br, 1) ? bd_val(&br, 8) : 255;
  }
  /* loop filter header (parsed, not applied) */
  bd_val(&br, 1); bd_val(&br, 6); bd_val(&br, 3);
  if (bd_val(&br, 1)) { if (bd_val(&br, 1)) { for (i = 0; i < 4; i++) if (bd_val(&br, 1)) bd_signed(&br, 6); for (i = 0; i < 4; i++) if (bd_val(&br, 1)) bd_signed(&br, 6); } }
  int nparts = 1 << bd_val(&br, 2);
  /* partitions */
  const uint8_t *pp = data + 10 + p0len, *pend = data + size;
  if (pp + 3 * (nparts - 1) > pend) return NULL;
  BD parts[8]; const uint8_t *sz = pp, *start = pp + 3 * (nparts - 1);
  for (i = 0; i < nparts; i++) {
    size_t len;
    if (i < nparts - 1) { len = (size_t)(sz[0] | (sz[1] << 8) | (sz[2] << 16)); sz += 3; if (start + len > pend) len = (size_t)(pend - start); }
    else len = (size_t)(pend - start);
    bd_init(&parts[i], start, len); start += len;
  }
  /* quantizer */
  int base = bd_val(&br, 7), dqy1dc = bd_val(&br, 1) ? bd_signed(&br, 4) : 0, dqy2dc = bd_val(&br, 1) ? bd_signed(&br, 4) : 0, dqy2ac = bd_val(&br, 1) ? bd_signed(&br, 4) : 0,
      dquvdc = bd_val(&br, 1) ? bd_signed(&br, 4) : 0, dquvac = bd_val(&br, 1) ? bd_signed(&br, 4) : 0;
  for (i = 0; i < 4; i++) {
    int q = base;
    if (H.use_seg) q = H.seg_abs ? H.seg_q[i] : base + H.seg_q[i];
    #define CL(v, m) ((v) < 0 ? 0 : ((v) > (m) ? (m) : (v)))
    H.dq[i][0][0] = kDcTable[CL(q + dqy1dc, 127)]; H.dq[i][0][1] = kAcTable[CL(q, 127)];
    H.dq[i][1][0] = kDcTable[CL(q + dqy2dc, 127)] * 2; H.dq[i][1][1] = (kAcTable[CL(q + dqy2ac, 127)] * 101581) >> 16; if (H.dq[i][1][1] < 8) H.dq[i][1][1] = 8;
    H.dq[i][2][0] = kDcTable[CL(q + dquvdc, 117)]; H.dq[i][2][1] = kAcTable[CL(q + dquvac, 127)];
  }
  bd_val(&br, 1);                                          /* refresh entropy probs */
  static Proba pr[4];
  for (t = 0; t < 4; t++) for (b = 0; b < 8; b++) for (c = 0; c < 3; c++) for (p = 0; p < 11; p++) {
    int idx = ((t * 8 + b) * 3 + c) * 11 + p;
    pr[t].p[b][c][p] = bd_bit(&br, kCoeffsUpdate[idx]) ? (uint8_t)bd_val(&br, 8) : kCoeffsProba0[idx];
  }
  int use_skip = bd_val(&br, 1), skip_p = use_skip ? bd_val(&br, 8) : 0;

  int mbw = (w + 15) >> 4, mbh = (h + 15) >> 4;
  int ys = mbw * 16, cs = mbw * 8;
  uint8_t *Y = (uint8_t *)malloc((size_t)ys * mbh * 16), *U = (uint8_t *)malloc((size_t)cs * mbh * 8), *V = (uint8_t *)malloc((size_t)cs * mbh * 8);
  uint8_t *topY = (uint8_t *)malloc((size_t)mbw * 16 + 4), *topU = (uint8_t *)malloc((size_t)mbw * 8), *topV = (uint8_t *)malloc((size_t)mbw * 8);
  uint8_t *tmodes = (uint8_t *)calloc((size_t)mbw * 4, 1), *tnz = (uint8_t *)calloc((size_t)mbw * 9, 1);
  if (!Y || !U || !V || !topY || !topU || !topV || !tmodes || !tnz) { free(Y); free(U); free(V); free(topY); free(topU); free(topV); free(tmodes); free(tnz); return NULL; }
  uint8_t work[BPS * 40];                                  /* y: rows -1..15 at offset BPS; u,v after */
  #define YW (work + 1 + BPS)
  #define UW (work + BPS * 18 + 1 + 0)
  #define VW (work + BPS * 28 + 1 + 0)
  /* UW/VW: 8x8 blocks with a border row above them: rows 17..25 and 27..35 */
  for (j = 0; j < mbh; j++) {
    uint8_t lmodes[4] = {0, 0, 0, 0}, lnz[9]; memset(lnz, 0, sizeof lnz);
    BD *tb = &parts[j & (nparts - 1)];
    uint8_t lefty[16], leftu[8], leftv[8]; uint8_t tl_y, tl_u, tl_v;
    for (i = 0; i < mbw; i++) {
      /* ---- header */
      int seg = 0;
      if (H.upd_map) seg = !bd_bit(&br, H.seg_p[0]) ? bd_bit(&br, H.seg_p[1]) : bd_bit(&br, H.seg_p[2]) + 2;
      int skip = use_skip ? bd_bit(&br, skip_p) : 0;
      int is4 = !bd_bit(&br, 145), ymode = 0, imodes[16], uvmode;
      if (!is4) {
        ymode = bd_bit(&br, 156) ? (bd_bit(&br, 128) ? 1 : 3) : (bd_bit(&br, 163) ? 2 : 0);
        memset(&tmodes[i * 4], ymode, 4); memset(lmodes, ymode, 4);
      } else {
        for (int y = 0; y < 4; y++) {
          int lm = lmodes[y];
          for (int x = 0; x < 4; x++) {
            const uint8_t *pb = &kBModesProba[(tmodes[i * 4 + x] * 10 + lm) * 9];
            int ii = kYModes4[bd_bit(&br, pb[0])];
            while (ii > 0) ii = kYModes4[2 * ii + bd_bit(&br, pb[ii])];
            lm = -ii; tmodes[i * 4 + x] = (uint8_t)lm; imodes[y * 4 + x] = lm;
          }
          lmodes[y] = (uint8_t)lm;
        }
      }
      uvmode = !bd_bit(&br, 142) ? 0 : (!bd_bit(&br, 114) ? 2 : (bd_bit(&br, 183) ? 1 : 3));
      /* ---- residuals */
      int16_t co[25 * 16]; memset(co, 0, sizeof co);   /* 16 Y blocks, 4 U, 4 V, Y2 at [24] */
      int nzy[16], nzc[8];
      memset(nzy, 0, sizeof nzy); memset(nzc, 0, sizeof nzc);
      uint8_t *mnz = &tnz[i * 9];                      /* 0-3 Y, 4-5 U, 6-7 V, 8 DC */
      if (!skip) {
        int first = 0; const Proba *yp;
        if (!is4) {
          int ctx = mnz[8] + lnz[8];
          int nz = get_coeffs(tb, &pr[1], ctx, H.dq[seg][1], 0, &co[24 * 16]);
          mnz[8] = lnz[8] = (uint8_t)(nz > 0);
          if (nz > 1) wht(&co[24 * 16], co);
          else { int dc0 = (co[24 * 16] + 3) >> 3; for (k = 0; k < 16; k++) co[k * 16] = (int16_t)dc0; }
          first = 1; yp = &pr[0];
        } else yp = &pr[3];
        for (int y = 0; y < 4; y++) {
          int l = lnz[y];
          for (int x = 0; x < 4; x++) {
            int ctx = l + mnz[x];
            int nz = get_coeffs(tb, yp, ctx, H.dq[seg][0], first, &co[(y * 4 + x) * 16]);
            l = nz > first; mnz[x] = (uint8_t)l; nzy[y * 4 + x] = nz > first || co[(y * 4 + x) * 16] != 0;
          }
          lnz[y] = (uint8_t)l;
        }
        for (int ch2 = 0; ch2 < 2; ch2++) {
          for (int y = 0; y < 2; y++) {
            int l = lnz[4 + ch2 * 2 + y];
            for (int x = 0; x < 2; x++) {
              int ctx = l + mnz[4 + ch2 * 2 + x];
              int nz = get_coeffs(tb, &pr[2], ctx, H.dq[seg][2], 0, &co[(16 + ch2 * 4 + y * 2 + x) * 16]);
              l = nz > 0; mnz[4 + ch2 * 2 + x] = (uint8_t)l; nzc[ch2 * 4 + y * 2 + x] = nz > 0;
            }
            lnz[4 + ch2 * 2 + y] = (uint8_t)l;
          }
        }
      } else {
        for (k = 0; k < 8; k++) mnz[k] = lnz[k] = 0;
        if (!is4) mnz[8] = lnz[8] = 0;
      }
      /* ---- prepare work buffer borders */
      uint8_t *yw = YW, *uw = UW, *vw = VW;
      if (j > 0) {
        memcpy(yw - BPS, topY + i * 16, 16);
        memcpy(uw - BPS, topU + i * 8, 8); memcpy(vw - BPS, topV + i * 8, 8);
        if (i < mbw - 1) memcpy(yw - BPS + 16, topY + (i + 1) * 16, 4); else memset(yw - BPS + 16, topY[i * 16 + 15], 4);
      } else { memset(yw - BPS - 1, 127, 16 + 4 + 1); memset(uw - BPS - 1, 127, 8 + 1); memset(vw - BPS - 1, 127, 8 + 1); }
      if (i == 0) {
        for (k = 0; k < 16; k++) yw[k * BPS - 1] = 129;
        for (k = 0; k < 8; k++) { uw[k * BPS - 1] = 129; vw[k * BPS - 1] = 129; }
        if (j > 0) { yw[-1 - BPS] = 129; uw[-1 - BPS] = 129; vw[-1 - BPS] = 129; }
      } else {
        for (k = 0; k < 16; k++) yw[k * BPS - 1] = lefty[k];
        for (k = 0; k < 8; k++) { uw[k * BPS - 1] = leftu[k]; vw[k * BPS - 1] = leftv[k]; }
        yw[-1 - BPS] = tl_y; uw[-1 - BPS] = tl_u; vw[-1 - BPS] = tl_v;
      }
      /* ---- reconstruct luma */
      if (!is4) {
        pred_block(ymode, yw, 16, i, j);
        for (k = 0; k < 16; k++) if (nzy[k]) idct_add(&co[k * 16], yw + (k >> 2) * 4 * BPS + (k & 3) * 4);
      } else {
        uint32_t tr; memcpy(&tr, yw - BPS + 16, 4);
        memcpy(yw + 3 * BPS + 16, &tr, 4); memcpy(yw + 7 * BPS + 16, &tr, 4); memcpy(yw + 11 * BPS + 16, &tr, 4);
        for (k = 0; k < 16; k++) {
          uint8_t *d = yw + (k >> 2) * 4 * BPS + (k & 3) * 4;
          pred4(imodes[k], d);
          if (nzy[k]) idct_add(&co[k * 16], d);
        }
      }
      pred_block(uvmode, uw, 8, i, j); pred_block(uvmode, vw, 8, i, j);
      for (k = 0; k < 4; k++) {
        if (nzc[k]) idct_add(&co[(16 + k) * 16], uw + (k >> 1) * 4 * BPS + (k & 1) * 4);
        if (nzc[4 + k]) idct_add(&co[(20 + k) * 16], vw + (k >> 1) * 4 * BPS + (k & 1) * 4);
      }
      /* ---- store, save borders */
      for (k = 0; k < 16; k++) memcpy(Y + ((size_t)j * 16 + k) * ys + i * 16, yw + k * BPS, 16);
      for (k = 0; k < 8; k++) { memcpy(U + ((size_t)j * 8 + k) * cs + i * 8, uw + k * BPS, 8); memcpy(V + ((size_t)j * 8 + k) * cs + i * 8, vw + k * BPS, 8); }
      memcpy(topY + i * 16, yw + 15 * BPS, 16); memcpy(topU + i * 8, uw + 7 * BPS, 8); memcpy(topV + i * 8, vw + 7 * BPS, 8);
      tl_y = yw[-BPS + 15]; tl_u = uw[-BPS + 7]; tl_v = vw[-BPS + 7];
      for (k = 0; k < 16; k++) lefty[k] = yw[k * BPS + 15];
      for (k = 0; k < 8; k++) { leftu[k] = uw[k * BPS + 7]; leftv[k] = vw[k * BPS + 7]; }
    }
  }
  free(topY); free(topU); free(topV); free(tmodes); free(tnz);
  *outw = w; *outh = h; *ay = Y; *au = U; *av = V; *ystride = ys; *cstride = cs;
  return Y;
}

/* ------------------------------------------------------------------ container */

static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }

static int alpha_decode(const uint8_t *a, size_t n, int w, int h, uint8_t *out) {
  if (n < 1) return 0;
  int comp = a[0] & 3, filt = (a[0] >> 2) & 3, x, y;
  size_t total = (size_t)w * h;
  if (comp == 0) { if (n - 1 < total) return 0; memcpy(out, a + 1, total); }
  else if (comp == 1) {
    LBits b; lb_init(&b, a + 1, n - 1);
    uint32_t *px = vp8l_image(&b, w, h);
    if (!px) return 0;
    size_t k; for (k = 0; k < total; k++) out[k] = (uint8_t)((px[k] >> 8) & 0xff);
    free(px);
  } else return 0;
  if (filt) {
    for (y = 0; y < h; y++) for (x = 0; x < w; x++) {
      size_t i = (size_t)y * w + x; int pred;
      if (y == 0 && x == 0) pred = 0;
      else if (y == 0) pred = out[i - 1];
      else if (x == 0) pred = out[i - w];
      else if (filt == 1) pred = out[i - 1];
      else if (filt == 2) pred = out[i - w];
      else { pred = out[i - 1] + out[i - w] - out[i - w - 1]; pred = CLIP8(pred); }
      out[i] = (uint8_t)(out[i] + pred);
    }
  }
  return 1;
}

static int decode_chunks(const uint8_t *vp8, size_t vp8n, const uint8_t *vp8l, size_t vp8ln, const uint8_t *alph, size_t alphn, int *ow, int *oh, uint8_t **rgba) {
  if (vp8l && vp8ln > 5 && vp8l[0] == 0x2f) {
    LBits b; lb_init(&b, vp8l + 1, vp8ln - 1);
    int w = (int)lb_read(&b, 14) + 1, h = (int)lb_read(&b, 14) + 1; lb_read(&b, 1); lb_read(&b, 3);
    if (w * (long)h > 4096 * 4096) return 0;
    uint32_t *px = vp8l_image(&b, w, h);
    if (!px) return 0;
    size_t total = (size_t)w * h, k;
    uint8_t *out = (uint8_t *)malloc(total * 4);
    if (!out) { free(px); return 0; }
    for (k = 0; k < total; k++) { uint32_t v = px[k]; out[k * 4] = (uint8_t)(v >> 16); out[k * 4 + 1] = (uint8_t)(v >> 8); out[k * 4 + 2] = (uint8_t)v; out[k * 4 + 3] = (uint8_t)(v >> 24); }
    free(px); *ow = w; *oh = h; *rgba = out; return 1;
  }
  if (vp8) {
    int w, h, ys, cs; uint8_t *Y, *U, *V;
    if (!vp8_decode(vp8, vp8n, &w, &h, &Y, &U, &V, &ys, &cs)) return 0;
    uint8_t *out = (uint8_t *)malloc((size_t)w * h * 4), *al = NULL;
    if (!out) { free(Y); free(U); free(V); return 0; }
    if (alph) { al = (uint8_t *)malloc((size_t)w * h); if (al && !alpha_decode(alph, alphn, w, h, al)) { free(al); al = NULL; } }
    int x, y;
    for (y = 0; y < h; y++) for (x = 0; x < w; x++) {
      int yy = Y[(size_t)y * ys + x], u = U[(size_t)(y >> 1) * cs + (x >> 1)], v = V[(size_t)(y >> 1) * cs + (x >> 1)];
      int ym = (yy * 19077) >> 8;
      int r = (ym + ((v * 26149) >> 8) - 14234) >> 6, g = (ym - ((u * 6419) >> 8) - ((v * 13320) >> 8) + 8708) >> 6, bb = (ym + ((u * 33050) >> 8) - 17685) >> 6;
      uint8_t *o = out + ((size_t)y * w + x) * 4;
      o[0] = (uint8_t)CLIP8(r); o[1] = (uint8_t)CLIP8(g); o[2] = (uint8_t)CLIP8(bb); o[3] = al ? al[(size_t)y * w + x] : 255;
    }
    free(Y); free(U); free(V); free(al);
    *ow = w; *oh = h; *rgba = out; return 1;
  }
  return 0;
}

int WAWebPDecode(const uint8_t *d, size_t n, int *ow, int *oh, uint8_t **rgba) {
  const uint8_t *vp8 = NULL, *vp8l = NULL, *alph = NULL; size_t vp8n = 0, vp8ln = 0, alphn = 0;
  *rgba = NULL;
  if (n >= 12 && memcmp(d, "RIFF", 4) == 0 && memcmp(d + 8, "WEBP", 4) == 0) {
    size_t pos = 12;
    while (pos + 8 <= n) {
      uint32_t len = rd32(d + pos + 4); const uint8_t *body = d + pos + 8;
      if (pos + 8 + len > n) len = (uint32_t)(n - pos - 8);
      if (!memcmp(d + pos, "VP8 ", 4) && !vp8) { vp8 = body; vp8n = len; }
      else if (!memcmp(d + pos, "VP8L", 4) && !vp8l) { vp8l = body; vp8ln = len; }
      else if (!memcmp(d + pos, "ALPH", 4) && !alph) { alph = body; alphn = len; }
      else if (!memcmp(d + pos, "ANMF", 4) && len > 16) {            /* animated: use the first frame */
        size_t q = 16;
        while (q + 8 <= len) {
          uint32_t l2 = rd32(body + q + 4); if (q + 8 + l2 > len) l2 = (uint32_t)(len - q - 8);
          if (!memcmp(body + q, "VP8 ", 4) && !vp8) { vp8 = body + q + 8; vp8n = l2; }
          else if (!memcmp(body + q, "VP8L", 4) && !vp8l) { vp8l = body + q + 8; vp8ln = l2; }
          else if (!memcmp(body + q, "ALPH", 4) && !alph) { alph = body + q + 8; alphn = l2; }
          q += 8 + l2 + (l2 & 1);
        }
        if (vp8 || vp8l) break;
      }
      pos += 8 + len + (len & 1);
    }
  } else if (n > 5 && d[0] == 0x2f) { vp8l = d; vp8ln = n; } else { vp8 = d; vp8n = n; }

  return decode_chunks(vp8, vp8n, vp8l, vp8ln, alph, alphn, ow, oh, rgba);
}

static uint32_t rd24(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16); }

int WAWebPAnimate(const uint8_t *d, size_t n, int maxSide, int maxFrames, WAFrameCB cb, void *ctx) {
  if (n < 30 || memcmp(d, "RIFF", 4) || memcmp(d + 8, "WEBP", 4)) return 0;
  int cw = 0, ch = 0, count = 0;
  size_t pos = 12;
  uint8_t *canvas = NULL, *small = NULL;
  while (pos + 8 <= n) {
    uint32_t len = rd32(d + pos + 4); const uint8_t *body = d + pos + 8;
    if (pos + 8 + len > n) len = (uint32_t)(n - pos - 8);
    if (!memcmp(d + pos, "VP8X", 4) && len >= 10) { cw = (int)rd24(body + 4) + 1; ch = (int)rd24(body + 7) + 1; }
    else if (!memcmp(d + pos, "ANMF", 4) && len > 16 && cw > 0 && ch > 0 && count < maxFrames) {
      if (!canvas) { if ((long)cw * ch > 1024 * 1024) break; canvas = (uint8_t *)calloc((size_t)cw * ch, 4); if (!canvas) break; }
      int fx = (int)rd24(body) * 2, fy = (int)rd24(body + 3) * 2, fw = (int)rd24(body + 6) + 1, fh = (int)rd24(body + 9) + 1;
      int dur = (int)rd24(body + 12); int flags = body[15];
      const uint8_t *vp8 = NULL, *vp8l = NULL, *alph = NULL; size_t vp8n = 0, vp8ln = 0, alphn = 0; size_t q = 16;
      while (q + 8 <= len) {
        uint32_t l2 = rd32(body + q + 4); if (q + 8 + l2 > len) l2 = (uint32_t)(len - q - 8);
        if (!memcmp(body + q, "VP8 ", 4) && !vp8) { vp8 = body + q + 8; vp8n = l2; }
        else if (!memcmp(body + q, "VP8L", 4) && !vp8l) { vp8l = body + q + 8; vp8ln = l2; }
        else if (!memcmp(body + q, "ALPH", 4) && !alph) { alph = body + q + 8; alphn = l2; }
        q += 8 + l2 + (l2 & 1);
      }
      int w2 = 0, h2 = 0; uint8_t *px = NULL;
      if ((vp8 || vp8l) && decode_chunks(vp8, vp8n, vp8l, vp8ln, alph, alphn, &w2, &h2, &px) && px) {
        int x, y;
        for (y = 0; y < h2 && fy + y < ch; y++) for (x = 0; x < w2 && fx + x < cw; x++) {
          const uint8_t *s = px + ((size_t)y * w2 + x) * 4; uint8_t *t = canvas + ((size_t)(fy + y) * cw + fx + x) * 4;
          int sa = s[3];
          if ((flags & 2) || sa == 255) { memcpy(t, s, 4); }
          else if (sa > 0) {
            int da = t[3]; int ta = sa + da * (255 - sa) / 255;
            if (ta > 0) { int k; for (k = 0; k < 3; k++) t[k] = (uint8_t)((s[k] * sa + t[k] * (da * (255 - sa) / 255)) / ta); t[3] = (uint8_t)ta; }
          }
        }
        free(px);
        int sw = cw, sh = ch;
        if (cw > maxSide || ch > maxSide) { if (cw >= ch) { sw = maxSide; sh = ch * maxSide / cw; } else { sh = maxSide; sw = cw * maxSide / ch; } if (sh < 1) sh = 1; if (sw < 1) sw = 1; }
        if (!small) small = (uint8_t *)malloc((size_t)sw * sh * 4);
        if (!small) break;
        for (y = 0; y < sh; y++) {
          int y0 = y * ch / sh, y1 = (y + 1) * ch / sh; if (y1 <= y0) y1 = y0 + 1; if (y1 > ch) y1 = ch;
          for (x = 0; x < sw; x++) {
            int x0 = x * cw / sw, x1 = (x + 1) * cw / sw; if (x1 <= x0) x1 = x0 + 1; if (x1 > cw) x1 = cw;
            unsigned sr = 0, sg = 0, sb = 0, sa2 = 0, cnt = 0; int yy, xx;
            for (yy = y0; yy < y1; yy++) for (xx = x0; xx < x1; xx++) {
              const uint8_t *c = canvas + ((size_t)yy * cw + xx) * 4; unsigned a = c[3];
              sr += c[0] * a; sg += c[1] * a; sb += c[2] * a; sa2 += a; cnt++;
            }
            uint8_t *o = small + ((size_t)y * sw + x) * 4;
            if (sa2 == 0) { o[0] = o[1] = o[2] = o[3] = 0; }
            else { o[0] = (uint8_t)(sr / sa2); o[1] = (uint8_t)(sg / sa2); o[2] = (uint8_t)(sb / sa2); o[3] = (uint8_t)(sa2 / cnt); }
          }
        }
        cb(ctx, small, sw, sh, dur < 20 ? 100 : dur);
        count++;
      }
      if (flags & 1) { int y; for (y = 0; y < fh && fy + y < ch; y++) { int wlim = fw; if (fx + wlim > cw) wlim = cw - fx; if (wlim > 0) memset(canvas + ((size_t)(fy + y) * cw + fx) * 4, 0, (size_t)wlim * 4); } }
    }
    pos += 8 + len + (len & 1);
  }
  free(canvas); free(small);
  return count;
}

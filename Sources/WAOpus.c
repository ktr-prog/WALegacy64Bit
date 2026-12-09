// Ogg/Opus <-> PCM glue around the bundled libopus (fixed point). Plain C, no Foundation.
#include "WAOpus.h"
#include <stdlib.h>
#include <string.h>
#include "opus.h"

#define WA_RATE 16000

// ---------------------------------------------------------------- helpers
static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static void wr16(uint8_t *p, uint32_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void wr32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24); }

typedef struct { uint8_t *d; size_t n, cap; } Buf;
static int bput(Buf *b, const void *p, size_t n) {
  if (b->n + n > b->cap) {
    size_t nc = b->cap ? b->cap : 4096; while (nc < b->n + n) nc *= 2;
    uint8_t *nd = (uint8_t *)realloc(b->d, nc); if (!nd) return -1;
    b->d = nd; b->cap = nc;
  }
  if (n) memcpy(b->d + b->n, p, n);
  b->n += n; return 0;
}

// ---------------------------------------------------------------- decoder
typedef struct { int16_t *pcm; size_t n, cap; } PcmBuf;
static int pput(PcmBuf *b, const int16_t *p, size_t n) {
  if (b->n + n > b->cap) {
    size_t nc = b->cap ? b->cap : 16000; while (nc < b->n + n) nc *= 2;
    int16_t *nd = (int16_t *)realloc(b->pcm, nc * sizeof(int16_t)); if (!nd) return -1;
    b->pcm = nd; b->cap = nc;
  }
  memcpy(b->pcm + b->n, p, n * sizeof(int16_t)); b->n += n; return 0;
}

int wa_opus_ogg_to_pcm(const uint8_t *ogg, size_t n, int16_t **pcm, size_t *samples) {
  if (!ogg || n < 27 || !pcm || !samples) return -1;
  Buf pkt = {0, 0, 0}; PcmBuf out = {0, 0, 0}; OpusDecoder *dec = NULL;
  int idx = 0, rc = -2; unsigned preskip = 0; size_t pos = 0;
  while (pos + 27 <= n) {
    if (memcmp(ogg + pos, "OggS", 4) != 0) { pos++; continue; }
    int nseg = ogg[pos + 26];
    if (pos + 27 + (size_t)nseg > n) break;
    const uint8_t *seg = ogg + pos + 27; size_t dp = pos + 27 + nseg, total = 0; int i;
    for (i = 0; i < nseg; i++) total += seg[i];
    if (dp + total > n) total = n - dp;
    size_t off = dp; int broke = 0;
    for (i = 0; i < nseg; i++) {
      size_t l = seg[i]; if (off + l > n) l = n - off;
      if (bput(&pkt, ogg + off, l) != 0) { rc = -3; goto done; }
      off += l;
      if (seg[i] < 255) {                       // packet complete
        if (idx == 0) {
          if (pkt.n < 19 || memcmp(pkt.d, "OpusHead", 8) != 0) { rc = -4; goto done; }
          preskip = rd16(pkt.d + 10);
          int err = 0; dec = opus_decoder_create(WA_RATE, 1, &err);
          if (!dec || err != OPUS_OK) { rc = -5; goto done; }
        } else if (idx >= 2 && dec && pkt.n > 0) {
          int16_t frame[2880];
          int r = opus_decode(dec, pkt.d, (opus_int32)pkt.n, frame, 2880, 0);
          if (r > 0) { if (pput(&out, frame, (size_t)r) != 0) { rc = -3; goto done; } }
        }
        idx++; pkt.n = 0;
      }
    }
    (void)broke;
    pos = dp + total;
  }
  if (!dec || !out.n) { rc = -6; goto done; }
  {
    size_t skip = (size_t)preskip * WA_RATE / 48000;
    if (skip >= out.n) skip = 0;
    if (skip) memmove(out.pcm, out.pcm + skip, (out.n - skip) * sizeof(int16_t));
    out.n -= skip;
    *pcm = out.pcm; *samples = out.n; out.pcm = NULL; rc = 0;
  }
done:
  if (dec) opus_decoder_destroy(dec);
  free(pkt.d); free(out.pcm);
  return rc;
}

// ---------------------------------------------------------------- Ogg writer
static uint32_t crc_table[256]; static int crc_ready = 0;
static void crc_init(void) {
  uint32_t i, j;
  for (i = 0; i < 256; i++) { uint32_t r = i << 24; for (j = 0; j < 8; j++) r = (r & 0x80000000u) ? ((r << 1) ^ 0x04c11db7u) : (r << 1); crc_table[i] = r; }
  crc_ready = 1;
}
static uint32_t ogg_crc(const uint8_t *p, size_t n) {
  uint32_t c = 0; size_t i;
  for (i = 0; i < n; i++) c = (c << 8) ^ crc_table[((c >> 24) & 0xff) ^ p[i]];
  return c;
}

// pkts: concatenated packets, sizes[] each; writes one Ogg page.
static int put_page(Buf *o, uint8_t type, uint64_t granule, uint32_t serial, uint32_t seq, const uint8_t *data, const int *sizes, int np) {
  uint8_t hdr[27 + 255]; int nseg = 0, i; size_t total = 0;
  memcpy(hdr, "OggS", 4); hdr[4] = 0; hdr[5] = type;
  wr32(hdr + 6, (uint32_t)(granule & 0xffffffffu)); wr32(hdr + 10, (uint32_t)(granule >> 32));
  wr32(hdr + 14, serial); wr32(hdr + 18, seq); wr32(hdr + 22, 0);
  for (i = 0; i < np; i++) {
    int l = sizes[i];
    while (l >= 255) { hdr[27 + nseg++] = 255; l -= 255; }
    hdr[27 + nseg++] = (uint8_t)l; total += (size_t)sizes[i];
  }
  hdr[26] = (uint8_t)nseg;
  size_t hl = 27 + (size_t)nseg;
  uint8_t *page = (uint8_t *)malloc(hl + total); if (!page) return -1;
  memcpy(page, hdr, hl); memcpy(page + hl, data, total);
  wr32(page + 22, ogg_crc(page, hl + total));
  int r = bput(o, page, hl + total); free(page); return r;
}

#define FRAME 320   /* 20 ms at 16 kHz */

int wa_opus_pcm_to_ogg(const int16_t *pcm, size_t samples, uint8_t **out, size_t *outLen) {
  if (!pcm || !samples || !out || !outLen) return -1;
  if (!crc_ready) crc_init();
  int err = 0; OpusEncoder *enc = opus_encoder_create(WA_RATE, 1, OPUS_APPLICATION_VOIP, &err);
  if (!enc || err != OPUS_OK) return -2;
  opus_encoder_ctl(enc, OPUS_SET_BITRATE(24000));
  opus_encoder_ctl(enc, OPUS_SET_VBR(1));
  opus_encoder_ctl(enc, OPUS_SET_COMPLEXITY(5));
  opus_encoder_ctl(enc, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
  opus_int32 look = 0; opus_encoder_ctl(enc, OPUS_GET_LOOKAHEAD(&look));
  uint32_t preskip = (uint32_t)look * 3;                       // 16 kHz -> 48 kHz units
  Buf o = {0, 0, 0}; int rc = -3;
  uint32_t serial = 0x57414C47u ^ (uint32_t)samples, seq = 0;
  uint8_t head[19]; memcpy(head, "OpusHead", 8); head[8] = 1; head[9] = 1; wr16(head + 10, preskip); wr32(head + 12, WA_RATE); wr16(head + 16, 0); head[18] = 0;
  int hs = 19; if (put_page(&o, 0x02, 0, serial, seq++, head, &hs, 1) != 0) goto done;
  const char *vendor = "WALegacy"; uint8_t tags[8 + 4 + 8 + 4]; memcpy(tags, "OpusTags", 8); wr32(tags + 8, 8); memcpy(tags + 12, vendor, 8); wr32(tags + 20, 0);
  hs = (int)sizeof tags; if (put_page(&o, 0, 0, serial, seq++, tags, &hs, 1) != 0) goto done;

  size_t frames = (samples + FRAME - 1) / FRAME, f;
  uint8_t pagedata[255 * 255]; int sizes[255]; size_t pd = 0; int np = 0, segs = 0; size_t pagepk = 0;
  uint64_t endGranule = (uint64_t)preskip + (uint64_t)samples * 3;
  for (f = 0; f < frames; f++) {
    int16_t fr[FRAME]; size_t have = samples - f * FRAME; if (have > FRAME) have = FRAME;
    memcpy(fr, pcm + f * FRAME, have * sizeof(int16_t)); if (have < FRAME) memset(fr + have, 0, (FRAME - have) * sizeof(int16_t));
    uint8_t pk[1276]; int l = opus_encode(enc, fr, FRAME, pk, 1275);
    if (l < 0) goto done;
    int need = l / 255 + 1;
    if (segs + need > 250 || np >= 50) {                       // flush a page
      if (put_page(&o, 0, (uint64_t)(pagepk) * 960, serial, seq++, pagedata, sizes, np) != 0) goto done;
      pd = 0; np = 0; segs = 0;
    }
    memcpy(pagedata + pd, pk, (size_t)l); pd += (size_t)l; sizes[np++] = l; segs += need; pagepk++;
  }
  {
    uint64_t g = (uint64_t)pagepk * 960; if (endGranule < g) g = endGranule;
    if (put_page(&o, 0x04, g, serial, seq++, pagedata, sizes, np) != 0) goto done;
  }
  *out = o.d; *outLen = o.n; o.d = NULL; rc = 0;
done:
  opus_encoder_destroy(enc); free(o.d);
  return rc;
}

// ---------------------------------------------------------------- WAV
int wa_wav_to_pcm16k(const uint8_t *w, size_t n, int16_t **pcm, size_t *samples) {
  if (!w || n < 44 || memcmp(w, "RIFF", 4) != 0 || memcmp(w + 8, "WAVE", 4) != 0) return -1;
  size_t p = 12; int ch = 1, bits = 16, fmtTag = 1; uint32_t rate = 16000; const uint8_t *data = NULL; size_t dlen = 0;
  while (p + 8 <= n) {
    uint32_t cl = rd32(w + p + 4); const uint8_t *c = w + p + 8;
    if (memcmp(w + p, "fmt ", 4) == 0 && p + 8 + 16 <= n) { fmtTag = rd16(c); ch = rd16(c + 2); rate = rd32(c + 4); bits = rd16(c + 14); }
    else if (memcmp(w + p, "data", 4) == 0) { data = c; dlen = cl; if (p + 8 + dlen > n) dlen = n - p - 8; break; }
    p += 8 + (size_t)cl + (cl & 1);
  }
  if (!data || bits != 16 || ch < 1 || rate < 4000 || (fmtTag != 1 && fmtTag != 0xFFFE)) return -2;
  size_t frames = dlen / (2 * (size_t)ch);
  size_t outN = (size_t)((double)frames * WA_RATE / rate) + 1;
  int16_t *o = (int16_t *)malloc(outN * sizeof(int16_t)); if (!o) return -3;
  size_t i;
  for (i = 0; i < outN; i++) {                                  // linear resample, channels averaged
    double src = (double)i * rate / WA_RATE; size_t i0 = (size_t)src; double fr = src - (double)i0;
    if (i0 >= frames) { o[i] = 0; continue; }
    size_t i1 = i0 + 1 < frames ? i0 + 1 : i0; int c; double a = 0, b = 0;
    for (c = 0; c < ch; c++) { a += (int16_t)rd16(data + (i0 * ch + c) * 2); b += (int16_t)rd16(data + (i1 * ch + c) * 2); }
    a /= ch; b /= ch; double v = a + (b - a) * fr; if (v > 32767) v = 32767; if (v < -32768) v = -32768;
    o[i] = (int16_t)v;
  }
  *pcm = o; *samples = outN; return 0;
}

int wa_pcm16k_to_wav(const int16_t *pcm, size_t samples, uint8_t **out, size_t *outLen) {
  size_t dl = samples * 2; uint8_t *w = (uint8_t *)malloc(44 + dl); if (!w) return -1;
  memcpy(w, "RIFF", 4); wr32(w + 4, (uint32_t)(36 + dl)); memcpy(w + 8, "WAVEfmt ", 8); wr32(w + 16, 16); wr16(w + 20, 1); wr16(w + 22, 1);
  wr32(w + 24, WA_RATE); wr32(w + 28, WA_RATE * 2); wr16(w + 32, 2); wr16(w + 34, 16); memcpy(w + 36, "data", 4); wr32(w + 40, (uint32_t)dl);
  size_t i; for (i = 0; i < samples; i++) wr16(w + 44 + i * 2, (uint16_t)pcm[i]);
  *out = w; *outLen = 44 + dl; return 0;
}

#ifndef WA_OPUS_H
#define WA_OPUS_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
// Ogg/Opus  ->  16 kHz mono 16-bit PCM (malloc'ed, caller free()s). Returns 0 on success.
int wa_opus_ogg_to_pcm(const uint8_t *ogg, size_t n, int16_t **pcm, size_t *samples);
// 16 kHz mono 16-bit PCM  ->  Ogg/Opus voice note (malloc'ed, caller free()s). Returns 0 on success.
int wa_opus_pcm_to_ogg(const int16_t *pcm, size_t samples, uint8_t **out, size_t *outLen);
// RIFF/WAVE (PCM 16-bit, any rate/channels) -> 16 kHz mono PCM. Returns 0 on success.
int wa_wav_to_pcm16k(const uint8_t *wav, size_t n, int16_t **pcm, size_t *samples);
// 16 kHz mono PCM -> WAVE file bytes (malloc'ed).
int wa_pcm16k_to_wav(const int16_t *pcm, size_t samples, uint8_t **out, size_t *outLen);
#ifdef __cplusplus
}
#endif
#endif

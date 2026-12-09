// Integer division helpers for armv7 (iOS 6 CPUs have no hardware divide and the
// SDK's compiler-rt stub provides no real code). Only built for 32-bit ARM.
#if defined(__arm__)
#include <stdint.h>

static uint32_t wa_udivmod(uint32_t n, uint32_t d, uint32_t *rem) {
  uint32_t q = 0, r = 0;
  if (d == 0) { if (rem) *rem = 0; return 0; }
  for (int i = 31; i >= 0; i--) {
    r = (r << 1) | ((n >> i) & 1u);
    if (r >= d) { r -= d; q |= (1u << i); }
  }
  if (rem) *rem = r;
  return q;
}

uint32_t __udivsi3(uint32_t n, uint32_t d) { return wa_udivmod(n, d, 0); }
uint32_t __umodsi3(uint32_t n, uint32_t d) { uint32_t r; wa_udivmod(n, d, &r); return r; }

int32_t __divsi3(int32_t n, int32_t d) {
  uint32_t un = n < 0 ? 0u - (uint32_t)n : (uint32_t)n;
  uint32_t ud = d < 0 ? 0u - (uint32_t)d : (uint32_t)d;
  uint32_t q = wa_udivmod(un, ud, 0);
  return ((n < 0) != (d < 0)) ? (int32_t)(0u - q) : (int32_t)q;
}

int32_t __modsi3(int32_t n, int32_t d) {
  uint32_t un = n < 0 ? 0u - (uint32_t)n : (uint32_t)n;
  uint32_t ud = d < 0 ? 0u - (uint32_t)d : (uint32_t)d;
  uint32_t r; wa_udivmod(un, ud, &r);
  return n < 0 ? (int32_t)(0u - r) : (int32_t)r;
}
// 64-bit division (needed by libopus / silk on armv7)
static uint64_t wa_udivmod64(uint64_t n, uint64_t d, uint64_t *rem) {
  uint64_t q = 0, r = 0;
  if (d == 0) { if (rem) *rem = 0; return 0; }
  for (int i = 63; i >= 0; i--) {
    r = (r << 1) | ((n >> i) & 1u);
    if (r >= d) { r -= d; q |= ((uint64_t)1 << i); }
  }
  if (rem) *rem = r;
  return q;
}
uint64_t __udivdi3(uint64_t n, uint64_t d) { return wa_udivmod64(n, d, 0); }
uint64_t __umoddi3(uint64_t n, uint64_t d) { uint64_t r; wa_udivmod64(n, d, &r); return r; }
int64_t __divdi3(int64_t n, int64_t d) {
  uint64_t un = n < 0 ? 0u - (uint64_t)n : (uint64_t)n, ud = d < 0 ? 0u - (uint64_t)d : (uint64_t)d;
  uint64_t q = wa_udivmod64(un, ud, 0);
  return ((n < 0) != (d < 0)) ? (int64_t)(0u - q) : (int64_t)q;
}
int64_t __moddi3(int64_t n, int64_t d) {
  uint64_t un = n < 0 ? 0u - (uint64_t)n : (uint64_t)n, ud = d < 0 ? 0u - (uint64_t)d : (uint64_t)d;
  uint64_t r; wa_udivmod64(un, ud, &r);
  return n < 0 ? (int64_t)(0u - r) : (int64_t)r;
}
// The cleanup attribute used by the WASignal lock makes clang emit SjLj unwinder calls; the SDK has no libgcc to provide them.
// Nothing here ever unwinds through those frames on purpose (an uncaught exception ends the app anyway), so no-op stubs are enough.
#include <stdlib.h>
void _Unwind_SjLj_Register(void *fc) { (void)fc; }
void _Unwind_SjLj_Unregister(void *fc) { (void)fc; }
void _Unwind_SjLj_Resume(void *ex) { (void)ex; abort(); }
#endif

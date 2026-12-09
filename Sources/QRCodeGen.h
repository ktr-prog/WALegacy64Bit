// Minimal QR Code encoder (ISO/IEC 18004), byte mode, versions 1-40, ECC L/M/Q/H.
// iOS 6 has no CIQRCodeGenerator (iOS 7+), so the code is generated here in plain C.
// The algorithm follows the structure of Project Nayuki's QR Code generator (MIT).
#ifndef WA_QRCODEGEN_H
#define WA_QRCODEGEN_H
#include <stddef.h>
#include <stdint.h>

#define WA_QR_MAX_VERSION 40
#define WA_QR_MAX_SIZE 177                       /* modules per side at version 40 */
#define WA_QR_BUFFER_BYTES (WA_QR_MAX_SIZE * WA_QR_MAX_SIZE)

typedef enum { WA_QR_ECC_L = 0, WA_QR_ECC_M = 1, WA_QR_ECC_Q = 2, WA_QR_ECC_H = 3 } wa_qr_ecc;

#ifdef __cplusplus
extern "C" {
#endif

// Encodes `data` (arbitrary bytes). On success returns the side length in modules (21..177)
// and fills `modules` (size*size bytes, row-major, 1 = dark, 0 = light). `modules` must hold
// WA_QR_BUFFER_BYTES bytes. Returns 0 if the data does not fit in any version.
int wa_qr_encode(const uint8_t *data, size_t len, wa_qr_ecc ecc, uint8_t *modules);

#ifdef __cplusplus
}
#endif
#endif

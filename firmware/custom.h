#ifndef RV32_CUSTOM_H
#define RV32_CUSTOM_H
#include "soc.h"

// Requires a FAST core. shift is encoded in funct7 and must be constant.
#define rv_requant(acc, bias, shift) __extension__ ({ \
    _Static_assert((shift) >= 0 && (shift) <= 31, "shift must be 0..31"); \
    unsigned result_; \
    __asm__(".insn r %3, %4, %5, %0, %1, %2" \
        : "=r"(result_) : "r"(acc), "r"(bias), "i"(SOC_INSN_MAX4), \
          "i"(SOC_REQUANT_F3), "i"(shift)); \
    result_; \
})

// Concatenate the low byte of each of four halfwords, least significant first.
static inline unsigned rv_pack4(unsigned lo, unsigned hi) {
    unsigned result;
    __asm__(".insn r %3, %4, 0, %0, %1, %2"
        : "=r"(result) : "r"(lo), "r"(hi), "i"(SOC_INSN_MAX4), "i"(SOC_PACK4_F3));
    return result;
}
#endif

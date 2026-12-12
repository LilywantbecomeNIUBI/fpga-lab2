# Pure software GEMM, no accelerator or MMIO access except the test exit.
# Kernel parameters are absolute constants injected by software.py.
#include "riscv_test.h"
RVTEST_CODE_BEGIN
    li s0, BASE_A
    li s1, BASE_B
    li s2, BASE_C
    li s3, ROWS
    li s4, INNER
    li s5, COLS
row:
    li t0, 0
column:
    mv t1, s0
    add t2, s1, t0
    mv t3, s4
    li t4, 0
dot:
    lb a0, 0(t1)
    lb a1, 0(t2)
    addi t1, t1, 1
    add t2, t2, s5
    mul a2, a0, a1
    addi t3, t3, -1
    add t4, t4, a2
    bnez t3, dot
    sw t4, 0(s2)
    addi s2, s2, 4
    addi t0, t0, 1
    bltu t0, s5, column
    add s0, s0, s4
    addi s3, s3, -1
    bnez s3, row
    RVTEST_PASS
RVTEST_CODE_END

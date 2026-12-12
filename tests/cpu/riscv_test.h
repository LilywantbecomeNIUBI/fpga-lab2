#ifndef EXP2_RISCV_TEST_H
#define EXP2_RISCV_TEST_H
#define RVTEST_RV32U
#define TESTNUM gp
#define RVTEST_CODE_BEGIN .section .text; .balign 4; .globl _start; _start:
#define RVTEST_CODE_END
#define RVTEST_DATA_BEGIN .balign 16
#define RVTEST_DATA_END
#define RVTEST_PASS li t6, 1; sw t6, -16(zero); 9: j 9b
#define RVTEST_FAIL slli t6, TESTNUM, 1; addi t6, t6, 3; sw t6, -16(zero); 9: j 9b
#endif

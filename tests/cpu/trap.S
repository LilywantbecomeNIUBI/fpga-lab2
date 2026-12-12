# Directed tests for exceptions, CSR forwarding, trap return, and IRQ.
#include "riscv_test.h"
RVTEST_CODE_BEGIN
  li TESTNUM, 1
  la s0, handler
  csrw mtvec, s0
  li s4, 0
  li t0, 0x42
  csrw mscratch,t0
  csrrsi t1,mscratch,1
  bne t1,t0,fail
  csrrci t1,mscratch,2
  li t2,0x43
  bne t1,t2,fail
  csrrwi t1,mscratch,4
  li t2,0x41
  bne t1,t2,fail
  csrci mscratch,4
  csrr t1,mscratch
  bnez t1,fail

  # s1/s2/s3 carry expected cause, EPC and tval.
  li TESTNUM, 2
  li s1,11
  li s3,0
  la s2,1f
1:ecall
  li s1,3
  la s2,1f
  mv s3,s2
1:ebreak
  li s1,2
  la s2,1f
  li s3,-1
1:.word 0xffffffff
  la s2,1f
  li s3,0x02004033
1:.word 0x02004033  # DIV x0,x0,x0 must trap on Zmmul

  li TESTNUM, 3
  li s1,4
  li s3,1
  li a1,123
  la s2,1f
1:lw a1,1(zero)
  li a2,123
  bne a1,a2,fail
  li s1,6
  la s2,1f
1:sh a1,1(zero)
  li s1,0
  la s2,1f
  li s3,2
1:jalr a1,3(zero)
  bne a1,a2,fail
  # Taken B/J targets +2 fault. A not-taken B with +2 must not.
  .word 0x00001163  # bne zero,zero,+2
  la s2,1f
  addi s3,s2,2
1:.word 0x00000163  # beq zero,zero,+2
  la s2,1f
  addi s3,s2,2
1:.word 0x0020006f  # jal zero,+2
  li TESTNUM, 4
  li a2,9
  bne s4,a2,fail

  # Once the trigger store is accepted, the following instruction is in
  # EX. IRQ is observed on the cycle after that transfer.
  li s1,0x8000000b
  li s3,0
  la s2,resume
  li t0,0x800
  csrw mie,t0
  csrsi mstatus,8
  li a1,1
  sw a1,-12(zero)
  addi a1,a1,2
resume:
  addi a1,a1,4
  li a2,7
  bne a1,a2,fail
  li a2,10
  bne s4,a2,fail
  csrr t0,mstatus
  andi t0,t0,8
  beqz t0,fail
  RVTEST_PASS
fail:
  RVTEST_FAIL

handler:
  csrr t0,mcause
  bne t0,s1,fail
  csrr t1,mepc
  bne t1,s2,fail
  csrr t2,mtval
  bne t2,s3,fail
  csrr t3,mstatus
  andi t3,t3,8
  bnez t3,fail
  addi s4,s4,1
  bltz t0,do_irq
  addi t1,t1,4
  csrw mepc,t1
  mret
  j fail
do_irq:
  sw zero,-12(zero)
  mret
  j fail
RVTEST_CODE_END

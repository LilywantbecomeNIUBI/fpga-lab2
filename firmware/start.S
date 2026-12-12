.section .init,"ax"
.globl _start
_start:
  li sp, 0x8000
  call infer
  j .
.org 0x100
  li t0, 0x40000048
  li t1, -1
  sw t1,0(t0)
  j .

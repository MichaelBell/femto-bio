.include "macros.s"

.section .text,"ax"

_start:
    li a1, 1
    wrevmsk a1
    srli a0, x31, 30           # Core ID in the request tag
    slli a0, a0, 16
    li a2, 0x13500000
    or a0, a0, a2
    addi a2, a0, 32           # Exclusive end after 32 words
    waitev a1

send:
    wrf0 a0
    addi a0, a0, 1
    bne a0, a2, send

halt:
    j halt

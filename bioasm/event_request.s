.include "macros.s"

.equ REQUEST, 1 << 0
.equ ACK, 1 << 1
.equ DONE, 1 << 3

.section .text,"ax"

_start:
    li a0, REQUEST
    li a1, ACK
    li a2, 0x13570000          # Tagged request with sequence number 0
    li a3, 0x13570040          # Exclusive end after 64 requests
    wrevmsk a1

request_loop:
    wrf0 a2
    setev a0
    waitev a4
    and a4, a4, a1
    beqz a4, halt             # Leave DONE clear if x30 woke without ACK.
    clrev a1
    addi a2, a2, 1
    bne a2, a3, request_loop

    li a4, DONE
    setev a4

halt:
    j halt

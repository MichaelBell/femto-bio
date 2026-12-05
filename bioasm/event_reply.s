.include "macros.s"

.equ REQUEST, 1 << 0
.equ ACK, 1 << 1

.section .text,"ax"

_start:
    li a0, REQUEST
    li a1, ACK
    li a2, 0xa5a55a5a
    wrevmsk a0

reply_loop:
    waitev a3
    and a3, a3, a0
    beqz a3, halt             # An unrelated event must leave x30 blocked.
    rdf0 a3
    xor a3, a3, a2
    wrf1 a3
    clrev a0                  # Retire this request before the sender can post another.
    setev a1
    j reply_loop

halt:
    j halt

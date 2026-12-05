.include "macros.s"

.section .text,"ax"

_start:
    li a0, 0xa5a55a5a

transform:
    rdf1 a1
    xor a1, a1, a0
    wrf2 a1
    j transform

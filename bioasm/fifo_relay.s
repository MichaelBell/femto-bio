.include "macros.s"

.section .text,"ax"

_start:
    mv x17, x16              # Pop FIFO 0 and push FIFO 1 in one instruction.
    j _start

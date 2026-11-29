.include "macros.s"

.section .text,"ax"

_start: 
   rdf0 a1             # Positive loop count for each half-period
   rdf0 a2             # GPIO pin number (0-31)
   li  a0, 1
   sll a0, a0, a2      # GPIO pin mask
   wriomsk a0          # GPIO mask = output pin
   setoe   a0          # pin = output
1:
   setio   a0          # set pin HIGH
   mv  a2, a1
2:
   addi a2, a2, -1
   bnez a2, 2b

   clrio   x0          # clear pin LOW
   mv  a2, a1
3:
   addi a2, a2, -1
   bnez a2, 3b

   j   1b              # loop

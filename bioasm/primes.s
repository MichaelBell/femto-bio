.include "macros.s"

.equ PRIME_LIMIT, 65536
.equ BLOCK_SIZE, 256

.section .text,"ax"

# Stream out the primes to FIFO 1
_start:
    # 2 is the only even prime; the sieve handles odd values from 3 onward.
    li a0, 2
    wrf1 a0

    # Each 128-bit block represents 128 odd numbers spanning 256 integers.
    la a3, sieve_bits
    li s0, 3                   # First odd value in this segment

segment:
    addi t0, s0, BLOCK_SIZE    # Exclusive end of this segment

    # Start with every odd value marked prime.
    mv a0, a3
    li a1, 4
    li a2, -1
clear_bits:
    sw a2, 0(a0)
    addi a0, a0, 4
    addi a1, a1, -1
    bnez a1, clear_bits

    # Clear odd multiples of every odd divisor <= sqrt(65536).  Clearing
    # multiples of composite divisors too is harmless and avoids a prime table.
    li s1, 3
divisor:
    slli a5, s1, 1            # Step between odd multiples
    mv t1, s1                 # First odd multiple at or above segment start
find_multiple:
    bge t1, s0, multiple_ready
    add t1, t1, a5
    j find_multiple
multiple_ready:
    # Keep the divisor itself marked.
    bne t1, s1, mark_multiple
    add t1, t1, a5
mark_multiple:
    bge t1, t0, next_divisor
    sub a0, t1, s0
    srli a0, a0, 1            # Bit index among odd values
    andi a1, a0, 31           # Bit within its word
    srli a0, a0, 5            # Word index
    slli a0, a0, 2
    add a0, a0, a3
    lw a4, 0(a0)
    li a2, 1
    sll a2, a2, a1
    not a2, a2
    and a4, a4, a2
    sw a4, 0(a0)
    add t1, t1, a5
    j mark_multiple

next_divisor:
    addi s1, s1, 2
    li a0, 257
    blt s1, a0, divisor

    # Emit each remaining set bit as its odd value.
    mv a0, s0
scan:
    bge a0, t0, next_segment
    sub a1, a0, s0
    srli a1, a1, 1
    andi a2, a1, 31
    srli a1, a1, 5
    slli a1, a1, 2
    add a1, a1, a3
    lw a1, 0(a1)
    srl a1, a1, a2
    andi a1, a1, 1
    beqz a1, skip_value
    wrf1 a0
skip_value:
    addi a0, a0, 2
    j scan

next_segment:
    addi s0, s0, BLOCK_SIZE
    li a0, PRIME_LIMIT
    addi a0, a0, 1
    blt s0, a0, segment

done:
    j done

.section .data,"aw"
sieve_bits:
    .space 16

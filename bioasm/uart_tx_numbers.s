.include "macros.s"

.section .text,"ax"

# Emit one decimal digit for the current power of ten in t1.  t0 contains the
# remaining value, and a2 records whether a non-zero digit has been emitted.
.macro emit_digit power
    li t1, \power
    li t2, 0
.Lemit_loop\@:
    bltu t0, t1, .Lemit_done\@
    sub t0, t0, t1
    addi t2, t2, 1
    j .Lemit_loop\@
.Lemit_done\@:
    bnez t2, .Lemit_send\@
    beqz a2, .Lemit_skip\@
.Lemit_send\@:
    li a2, 1
    addi a0, t2, 48
    jal ra, tx_char
.Lemit_skip\@:
.endm

_start:
    li a4, 3                   # TX on pin 3

    # Set up the GPIO mask and make the TX pin an output.
    li a5, 1
    sll a5, a5, a4
    wriomsk a5
    setoe a5

number_loop:
    setio a5                  # UART idle state is high
    rdf1 t0                   # Read one 32-bit unsigned value from FIFO 1
    li a2, 0                  # No significant digit emitted yet

    emit_digit 1000000000
    emit_digit 100000000
    emit_digit 10000000
    emit_digit 1000000
    emit_digit 100000
    emit_digit 10000
    emit_digit 1000
    emit_digit 100
    emit_digit 10

    # Always emit the units digit, including for zero itself.
    addi a0, t0, 48
    jal ra, tx_char

    # Line feed after each number.
    li a0, 10
    jal ra, tx_char
    j number_loop

# Transmit the low byte in a0, least-significant bit first, using one quantum
# per UART bit.  This routine leaves the number-conversion registers intact.
tx_char:
    waitq                       # Give the start bit a full period
    clrio x0                   # Start bit
    rol a0, a0, a4
    li a3, 8

tx_bit:
    waitq
    wrio a0
    rori a0, a0, 1
    addi a3, a3, -1
    bnez a3, tx_bit

    waitq                       # Stop bit
    setio a5
    waitq
    ret

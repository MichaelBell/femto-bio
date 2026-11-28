.include "macros.s"

.section .text,"ax"

# Pass one value from FIFO 1 to FIFO 2 every time event 1 is set, then clear the event.
_start:
    li a0, 2                  # Event 1 mask
    wrevmsk a0

event_loop:
    waitev a1                 # Wait for event 1
    rdf1 a2                   # Read one value from FIFO 1
    wrf2 a2                   # Forward it to FIFO 2
    clrev a0                  # Acknowledge event 1
    j event_loop

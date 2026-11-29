from pio_spi import PIOSPI
from ttcontrol import *
import struct

set_clock_hz(25_000_000)
reset_project()

spi = PIOSPI(1, GPIO_UIO[3], GPIO_UIO[0], GPIO_UIO[2], freq=1000000)
cs = Pin(GPIO_UIO[1], Pin.OUT)
cs.on()

def read_reg(addr):
    cs.off()
    spi.write(struct.pack(">I", addr))
    result = struct.unpack(">I", spi.read(4))[0]
    cs.on()
    return result

def write_reg(addr, val):
    cs.off()
    spi.write(struct.pack(">II", addr | 0x80000000, val))
    cs.on()

print(f"{read_reg(4):08x}")

write_reg(0x10, 500_000)  # FIFO 0: delay count for each half-period
write_reg(0x10, 31)       # FIFO 0: GPIO connected to the board LED
write_reg(0, 1)

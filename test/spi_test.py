import cocotb
from cocotb.clock import Clock
from cocotb.triggers import Timer


def half_cycle():
    return Timer(500, unit="ns")


async def reset(dut):
    dut.rst_n.value = 0
    dut.spi_cs_n.value = 1
    dut.spi_sck.value = 0
    dut.spi_mosi.value = 0
    cocotb.start_soon(Clock(dut.clk, 41666, unit="ps").start())
    await half_cycle()
    dut.rst_n.value = 1
    await half_cycle()
    assert str(dut.spi_miso.value) == "Z"


async def shift(dut, value, bits=32):
    received = 0
    for bit in reversed(range(bits)):
        dut.spi_mosi.value = (value >> bit) & 1
        await half_cycle()
        received = (received << 1) | int(dut.spi_miso.value)
        dut.spi_sck.value = 1
        await half_cycle()
        dut.spi_sck.value = 0
    return received


async def deselect(dut):
    await half_cycle()
    dut.spi_cs_n.value = 1
    await half_cycle()
    assert str(dut.spi_miso.value) == "Z"


async def transfer(dut, address, data=None):
    dut.spi_cs_n.value = 0
    command = address | (0x80000000 if data is not None else 0)
    await shift(dut, command)
    received = await shift(dut, 0 if data is None else data)
    await deselect(dut)
    return received


@cocotb.test()
async def test_apb_over_spi(dut):
    await reset(dut)
    assert await transfer(dut, 0x0000) == 0
    assert await transfer(dut, 0x0004) == 0x08000280

    # Distinct words exercise both RAM windows and the read response's first bit.
    await transfer(dut, 0x8120, 0x89ABCDEF)
    await transfer(dut, 0xA120, 0xFEDCBA98)
    await transfer(dut, 0xC120, 0xFFFFFFFF)
    assert await transfer(dut, 0xC120) == 0
    assert await transfer(dut, 0x8120) == 0x89ABCDEF
    assert await transfer(dut, 0xA120) == 0xFEDCBA98

    # An incomplete command or payload must not enqueue a word.
    for bits in (16, 32):
        dut.spi_cs_n.value = 0
        command = 0x80000010
        await shift(dut, command >> (32 - bits), bits)
        if bits == 32:
            await shift(dut, 0xFFFF, 16)
        await deselect(dut)
        assert await transfer(dut, 0x000C) == 0

    dut.spi_cs_n.value = 0
    await shift(dut, 0x8120)
    await shift(dut, 0, 7)
    await deselect(dut)

    await transfer(dut, 0x0010, 0x80000001)
    assert await transfer(dut, 0x000C) == 1
    assert await transfer(dut, 0x0020) == 0x80000001
    assert await transfer(dut, 0x000C) == 0


@cocotb.test()
async def test_run_program_loaded_over_spi(dut):
    await reset(dut)
    program = (
        0x000020B7,  # lui x1, 2
        0xF0008093,  # addi x1, x1, -256 (bits 12:8)
        0x00008D13,  # addi x26, x1, 0 (GPIO mask)
        0x00008B13,  # addi x22, x1, 0 (GPIO set)
        0x00008C13,  # addi x24, x1, 0 (GPIO output enable)
        0x0000006F,  # jal x0, 0
    )
    for index, instruction in enumerate(program):
        await transfer(dut, 0x8000 + 4 * index, instruction)
    assert str(dut.gpio12.value) == "Z"
    await transfer(dut, 0x0000, 1)
    assert await transfer(dut, 0x0000) == 1
    assert int(dut.gpio12.value) == 1
    assert await transfer(dut, 0x8014) == program[-1]
    await transfer(dut, 0x0000, 0)
    assert await transfer(dut, 0x0000) == 0

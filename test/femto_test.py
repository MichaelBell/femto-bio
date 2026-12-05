import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer, FallingEdge, RisingEdge
from cocotb.utils import get_sim_time
from cocotb.types import LogicArray

async def reset(dut):
    dut.rst_n.value = 0
    dut.paddr.value = 0
    dut.psel.value = 0
    dut.penable.value = 0
    dut.pwrite.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 5)

async def apb_write(dut, addr, data, max_delay=1):
    dut.paddr.value = addr
    dut.psel.value = 1
    dut.penable.value = 0
    dut.pwrite.value = 1
    dut.pwdata.value = data
    await ClockCycles(dut.clk, 1)
    dut.penable.value = 1
    await ClockCycles(dut.clk, 1)
    delay_count = 1
    await Timer(1, unit="ns")
    while not dut.pready.value and delay_count < max_delay:
        await ClockCycles(dut.clk, 1)
        await Timer(1, unit="ns")
        delay_count += 1
    assert dut.pready.value
    assert dut.pslverr.value == 0
    dut.psel.value = 0
    dut.penable.value = 0
    dut.pwrite.value = 0

async def apb_read(dut, addr, max_delay=1):
    dut.paddr.value = addr
    dut.psel.value = 1
    dut.penable.value = 0
    dut.pwrite.value = 0
    await ClockCycles(dut.clk, 1)
    dut.penable.value = 1
    await ClockCycles(dut.clk, 1)
    prdata = dut.prdata.value.to_unsigned()
    delay_count = 1
    while not dut.pready.value and delay_count < max_delay:
        await ClockCycles(dut.clk, 1)
        prdata = dut.prdata.value.to_unsigned()
        delay_count += 1
    assert dut.pready.value
    assert dut.pslverr.value == 0
    dut.psel.value = 0
    dut.penable.value = 0
    dut.pwrite.value = 0
    return prdata

async def wait_for_value(clk, signal, value, cycles=16):
    for _ in range(cycles):
        await FallingEdge(clk)
        if signal.value == value:
            return
    assert False, f"Timed out waiting for {signal._name} to become {value}"

async def read_fifo_when_ready(dut, fifo, description):
    for _ in range(256):
        levels = await apb_read(dut, 0x0C)
        if (levels >> (4 * fifo)) & 0xF:
            return await apb_read(dut, 0x20 + 4 * fifo)
    status = await apb_read(dut, 0x40)
    assert False, (f"Timed out waiting for {description} in FIFO {fifo}: "
                   f"FLEVEL={levels:#06x}, EVENT_STATUS={status:#010x}")

async def fill_fifo0(dut):
    queued = []
    for value in range(16):
        await apb_write(dut, 0x10, value)
        queued.append(value)
        if await apb_read(dut, 0x40) & (1 << 25):
            return queued
    assert False, "FIFO 0 never became full"

async def load_program(dut, addr, hex_file):
    even = False
    with open(hex_file, "r") as f:
        for line in f:
            if even:
                data = data | (int(line.strip(), 16) << 16)
                await apb_write(dut, addr, data, 2)
                addr += 4
            else:
                data = int(line.strip(), 16)
            even = not even

async def configure_blink(dut, count, pin):
    await apb_write(dut, 0x10, count)
    await apb_write(dut, 0x10, pin)

@cocotb.test()
async def test_start(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())

    await reset(dut)

    core0_pin = 31
    core1_pin = 12
    core0_mask = 1 << core0_pin
    core1_mask = 1 << core1_pin
    count = 8

    # Blink waits for both FIFO words before configuring GPIO.
    await apb_write(dut, 0x0, 0x1)
    await ClockCycles(dut.clk, 16)
    assert dut.gpio_oe.value == dut.gpio_out.value == 0
    await apb_write(dut, 0x10, count)
    await ClockCycles(dut.clk, 16)
    assert dut.gpio_oe.value == dut.gpio_out.value == 0
    await apb_write(dut, 0x10, core0_pin)

    await wait_for_value(dut.clk, dut.gpio_oe, core0_mask, cycles=100)

    for _ in range(10):
        await wait_for_value(dut.clk, dut.gpio_out, core0_mask, cycles=100)
        await wait_for_value(dut.clk, dut.gpio_out, 0, cycles=100)

    # Disable the core
    await apb_write(dut, 0x0, 0x0)

    for _ in range(100):
        await ClockCycles(dut.clk, 1)
        assert dut.gpio_out.value == 0

    # Configure and enable core 1 on a different pin.
    await configure_blink(dut, count, core1_pin)
    await apb_write(dut, 0x0, 0x2)

    for _ in range(10):
        await wait_for_value(dut.clk, dut.gpio_out, core1_mask, cycles=100)
        await wait_for_value(dut.clk, dut.gpio_out, 0, cycles=100)

    # Restart core 0 while core 1 keeps blinking.
    await configure_blink(dut, count, core0_pin)
    await apb_write(dut, 0x0, 0x3)

    for _ in range(10):
        await wait_for_value(dut.clk, dut.gpio_out, core0_mask | core1_mask, cycles=100)
        await wait_for_value(dut.clk, dut.gpio_out, 0, cycles=100)


@cocotb.test()
async def test_mem_access(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())

    await reset(dut)

    assert await apb_read(dut, 0x0) == 0
    assert await apb_read(dut, 0x4) == 0x08000280 # Default config 2kB, 2 cores
    assert await apb_read(dut, 0xc) == 0
    assert await apb_read(dut, 0x40) == 0x55000000

    await apb_write(dut, 0x38, 0x1)
    assert await apb_read(dut, 0x40) == 0x55000001
    await apb_write(dut, 0x3c, 0x1)
    assert await apb_read(dut, 0x40) == 0x55000000
    await apb_write(dut, 0x38, 0xFFFFFF)
    assert await apb_read(dut, 0x40) == 0x55FFFFFF
    await apb_write(dut, 0x3c, 0xFFF000)
    assert await apb_read(dut, 0x40) == 0x55000FFF
    await apb_write(dut, 0x3c, 0xFFF)
    assert await apb_read(dut, 0x40) == 0x55000000

    await apb_write(dut, 0x8100, 0x12345678, 2)
    assert await apb_read(dut, 0x8100, 3) == 0x12345678

    # Start blink on a GPIO different from the FPGA LED.
    pin = 13
    mask = 1 << pin
    await configure_blink(dut, 8, pin)
    await apb_write(dut, 0x0, 0x1)
    assert await apb_read(dut, 0x0) == 1

    await wait_for_value(dut.clk, dut.gpio_oe, mask, cycles=100)

    for _ in range(10):
        # Check access still works while program is running
        addr = random.randint(0x8100, 0x83FC) & ~0x3  # Align to word boundary
        data = random.randint(0, 0xFFFFFFFF)
        await apb_write(dut, addr, data, 6)

        await wait_for_value(dut.clk, dut.gpio_out, mask, cycles=100)
        assert await apb_read(dut, addr, 6) == data
        await wait_for_value(dut.clk, dut.gpio_out, 0, cycles=100)

@cocotb.test()
@cocotb.parametrize(back_to_back=[False, True], access_delay_ns=[1, 13])
async def test_apb_valid_cycles(dut, back_to_back, access_delay_ns):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await Timer(1, unit="ns")  # Let the SRAM models start before asserting reset.
    await reset(dut)
    await Timer(1, unit="ns")

    first_word, second_word, third_word = 0x11, 0x22, 0x33
    initial_ram0 = 0xFEEDCAFE
    ram0, ram1 = 0x12345678, 0xABCDEF01
    # Address, optional write data, expected read data.
    transfers = [
        (0x0010, first_word, None),
        (0x0010, second_word, None),
        (0x8100, initial_ram0, None),
        (0x8100, None, initial_ram0),
        (0x8104, 0xDEADBEEF, None),
        (0x8100, ram0, None),
        (0xA100, ram1, None),
        (0x8100, None, ram0),
        (0x8104, None, 0xDEADBEEF),
        (0xA100, None, ram1),
        (0x0010, third_word, None),
        (0x0020, None, first_word),
        (0x0020, None, second_word),
        (0x0020, None, third_word),
        (0x000C, None, 0),  # Every FIFO write and pop happened once.
    ]

    for addr, write_data, expected in transfers:
        # Set up immediately after the previous completion or idle edge.
        dut.psel.value = 1
        dut.penable.value = 0
        dut.paddr.value = addr
        dut.pwrite.value = write_data is not None
        dut.pwdata.value = write_data if write_data is not None else 0
        await RisingEdge(dut.clk)
        # Seed SRAM with early PENABLE, then exercise accesses on both sides
        # of the falling edge so readback exposes any stale halfword.
        delay_ns = 1 if write_data == initial_ram0 else access_delay_ns
        await Timer(delay_ns, unit="ns")
        assert dut.apb_complete.value == 0, f"APB completion in setup for {addr:#06x}"

        dut.penable.value = 1
        # Hold the request through wait states. The bench samples the response
        # on the rising edge, before the slave advances to its next state.
        for wait_cycles in range(6):
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
            if dut.apb_complete.value:
                break
        else:
            assert False, f"APB access to {addr:#06x} did not complete"

        assert dut.apb_error.value == 0, f"APB error for {addr:#06x}"
        assert (wait_cycles > 0) == (addr >= 0x8000), f"{addr:#06x} had {wait_cycles} wait cycles"
        if write_data is None:
            actual = dut.apb_read_data.value.to_unsigned()
            assert actual == expected, f"Read {actual:#010x} from {addr:#06x}, expected {expected:#010x}"

        if not back_to_back:
            dut.psel.value = 0
            dut.penable.value = 0
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
            assert dut.apb_complete.value == 0, "APB completion in idle"

    dut.psel.value = 0
    dut.penable.value = 0


@cocotb.test()
async def test_apb_address_errors(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    config_word = 0x08000280
    ram_size = config_word >> 16
    ram_addr = 0x8100
    ram_word = 0x12345678
    updated_word = 0xABCDEF01
    transfers = [
        # Each entry gives the address, optional write data, and expected read
        # data. A missing expected value denotes an unimplemented address.
        (ram_addr, ram_word, 0),
        (ram_addr + ram_size, None, ram_word),  # RAM repeats across the 8 KiB window
        (ram_addr + 2 * ram_size, None, ram_word),
        (ram_addr + 3 * ram_size, updated_word, 0),
        (0xC000, None, None),  # Absent core 2 RAM
        (0xC100, 0xFFFFFFFF, None),
        (ram_addr, None, updated_word),
        (0x0004, 0xFFFFFFFF, 0),  # Writes to this mapped read-only register are ignored
        (0x0008, None, None),  # Unlisted global register
        (0x0008, 0xFFFFFFFF, None),
        (0x0004, None, config_word),
        (0x0038, None, 0),  # Mapped write-only register
        (0x0054, 0x00234500, 0),
        (0x0058, None, None),  # Absent core 2 divider
        (0x0058, 0xFFFFFFFF, None),
        (0x0054, None, 0x00234500),
    ]

    dut.psel.value = 1
    for addr, write_data, expected in transfers:
        dut.paddr.value = addr
        dut.penable.value = 0
        dut.pwrite.value = write_data is not None
        dut.pwdata.value = write_data if write_data is not None else 0
        await Timer(1, unit="ns")
        assert dut.pslverr.value == 0, f"Error during setup for {addr:#06x}"
        await RisingEdge(dut.clk)
        dut.penable.value = 1

        for wait_cycles in range(6):
            await FallingEdge(dut.clk)
            if dut.pready.value:
                break
            assert dut.pslverr.value == 0, f"Error before ready for {addr:#06x}"
        else:
            assert False, f"APB access to {addr:#06x} did not complete"

        assert dut.pslverr.value == (expected is None), f"Unexpected response for {addr:#06x}"
        if expected is None:
            assert wait_cycles == 0, f"Error response was delayed for {addr:#06x}"
        if write_data is None:
            assert dut.prdata.value == (expected if expected is not None else 0)
        await RisingEdge(dut.clk)

    dut.psel.value = 0
    dut.paddr.value = 0xC000
    await FallingEdge(dut.clk)
    assert dut.pslverr.value == 0
    assert dut.pready.value == 0
    dut.penable.value = 0


@cocotb.test()
async def test_host_event_status(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())

    await reset(dut)

    empty_events = 0x55000000
    event_mask = 0xFF000000
    assert await apb_read(dut, 0x40) & event_mask == empty_events

    for fifo in range(4):
        full_event = 1 << (25 + 2 * fifo)
        empty_event = 1 << (24 + 2 * fifo)
        tx_addr = 0x10 + 4 * fifo
        rx_addr = 0x20 + 4 * fifo
        values = [0xF1F00000 | (fifo << 8) | index for index in range(9)]

        # A single entry clears empty while leaving full clear.
        await apb_write(dut, tx_addr, values[0])
        expected_status = empty_events & ~empty_event
        assert await apb_read(dut, 0x40) & event_mask == expected_status

        # Fill the remaining entries and check the full flag.
        for value in values[1:]:
            await apb_write(dut, tx_addr, value)
        expected_status |= full_event
        assert await apb_read(dut, 0x40) & event_mask == expected_status

        # One pop clears full, and the final pop restores empty.
        assert await apb_read(dut, rx_addr) == values[0]
        expected_status &= ~full_event
        assert await apb_read(dut, 0x40) & event_mask == expected_status

        for value in values[1:]:
            assert await apb_read(dut, rx_addr) == value
        assert await apb_read(dut, 0x40) & event_mask == empty_events

    for event in range(24):
        await apb_write(dut, 0x38, 1 << event)  # Set the event
        assert await apb_read(dut, 0x40) == (empty_events | ((1 << (event + 1)) - 1))

    for event in range(24):
        await apb_write(dut, 0x3c, 1 << event)  # Clear the event
        assert await apb_read(dut, 0x40) == (empty_events | (0xFFFFFF & ~((1 << (event + 1)) - 1)))

@cocotb.test()
@cocotb.parametrize(operation=["auipc", "jal", "jalr"], stalled=[False, True])
async def test_pc_relative_fifo_write(dut, operation, stalled):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    # Instruction encoding, next PC and result for an instruction at 0x04.
    instruction, next_pc, expected = {
        "auipc": (0x12345817, 0x08, 0x12345004),  # auipc x16, 0x12345
        "jal":   (0x00C0086F, 0x10, 0x00000008),  # jal   x16, +12
        "jalr":  (0x00808867, 0x18, 0x00000008),  # jalr  x16, 8(x1)
    }[operation]
    program = [0x0000006F] * 8          # jal x0, 0 (stop in place)
    program[0] = 0x01000093             # addi x1, x0, 16
    program[1] = instruction
    program[next_pc // 4] = 0x05A00893  # addi x17, x0, 0x5a (FIFO 1 marker)
    for index, word in enumerate(program):
        await apb_write(dut, 0x8000 + 4 * index, word, 2)

    queued = await fill_fifo0(dut) if stalled else []

    await apb_write(dut, 0x00, 1)
    await ClockCycles(dut.clk, 32)
    if stalled:
        assert await apb_read(dut, 0x0C) == len(queued)
        assert await apb_read(dut, 0x20) == queued.pop(0)
        await ClockCycles(dut.clk, 32)

    assert await apb_read(dut, 0x0C) == (1 << 4) + len(queued) + 1
    assert await apb_read(dut, 0x24) == 0x5A
    for value in [*queued, expected]:
        assert await apb_read(dut, 0x20) == value
    assert await apb_read(dut, 0x0C) == 0


@cocotb.test()
@cocotb.parametrize(scenario=["cores", "host_and_cores", "full", "different_fifos"])
async def test_fifo_write_arbitration(dut, scenario):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    separate_fifos = scenario == "different_fifos"
    host_contends = scenario == "host_and_cores"
    core0_word, core1_word, host_word = 0x11, 0x12345000, 0x33
    await apb_write(dut, 0x8000, 0x01100813, 2)  # addi x16, x0, 0x11
    await apb_write(dut, 0xA000, 0x12345817 | (separate_fifos << 7), 2)  # auipc x16 or x17
    for addr in (0x8004, 0xA004):
        await apb_write(dut, addr, 0x0000006F, 2)  # jal x0, 0
    queued = await fill_fifo0(dut) if scenario == "full" else []
    await apb_write(dut, 0x00, 3)

    # Find the cycle before both cores execute their write to align APB setup.
    cores = [dut.dut.cores[core_id].i_femto_bio_core for core_id in range(2)]
    for _ in range(16):
        await FallingEdge(dut.clk)
        if all(core.femto_rinstr.value and not core.femto_rstrb.value and
               not core.femto_rbusy.value for core in cores):
            break
    else:
        assert False, "The cores did not fetch their first instruction together"

    if host_contends:
        dut.paddr.value = 0x10
        dut.psel.value = 1
        dut.pwrite.value = 1
        dut.pwdata.value = host_word

    await FallingEdge(dut.clk)
    assert all(core.femto_rd_write.value for core in cores)
    if host_contends:
        dut.penable.value = 1
        await Timer(1, unit="ns")
        assert dut.pready.value
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        dut.psel.value = 0
        dut.penable.value = 0
        dut.pwrite.value = 0
        queued.append(host_word)

    if separate_fifos:
        assert dut.dut.fifos[0].fifo_wr.value == 1
        assert dut.dut.fifos[1].fifo_wr.value == 1
    elif scenario == "full":
        await apb_write(dut, 0x10, host_word)  # A full FIFO discards the host write.
        assert await apb_read(dut, 0x0C) == len(queued)
        assert await apb_read(dut, 0x20) == queued.pop(0)
        await ClockCycles(dut.clk, 4)
        assert await apb_read(dut, 0x0C) == len(queued) + 1

    await ClockCycles(dut.clk, 4)
    queued.append(core0_word)
    if separate_fifos:
        assert await apb_read(dut, 0x24) == core1_word
    else:
        queued.append(core1_word)
    for value in queued:
        assert await apb_read(dut, 0x20) == value
    assert await apb_read(dut, 0x0C) == 0


@cocotb.test()
@cocotb.parametrize(stalled=[False, True])
async def test_fifo_load_writeback(dut, stalled):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    expected = 0x9234AB78
    await apb_write(dut, 0x8000, 0x10002803, 2)  # lw x16, 256(x0)
    await apb_write(dut, 0x8004, 0x0000006F, 2)  # jal x0, 0
    await apb_write(dut, 0x8100, expected, 2)
    await apb_write(dut, 0x8104, 0xDEADBEEF, 2)
    queued = await fill_fifo0(dut) if stalled else []
    await apb_write(dut, 0x00, 1)
    await ClockCycles(dut.clk, 16)

    if stalled:
        # APB replaces the live RAM read data while the loaded word waits for a grant.
        assert await apb_read(dut, 0x8104, 6) == 0xDEADBEEF
        assert await apb_read(dut, 0x20) == queued.pop(0)
        await ClockCycles(dut.clk, 4)

    assert await apb_read(dut, 0x0C) == len(queued) + 1
    for value in [*queued, expected]:
        assert await apb_read(dut, 0x20) == value
    assert await apb_read(dut, 0x0C) == 0


@cocotb.test()
async def test_gpio_and_event_load_writeback(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    program = [
        0x10002D03,  # lw x26, 256(x0)  GPIO action mask
        0x10402C03,  # lw x24, 260(x0)  GPIO output enable
        0x10802A83,  # lw x21, 264(x0)  GPIO output data
        0x10C02D83,  # lw x27, 268(x0)  Event sensitivity mask
        0x11002E03,  # lw x28, 272(x0)  Set software events
        0x11402E83,  # lw x29, 276(x0)  Clear software events
        0x000D8813,  # mv x16, x27      Read back the event mask via FIFO 0
        0x000D0893,  # mv x17, x26      Read back the GPIO mask via FIFO 1
        0x0000006F,  # jal x0, 0
    ]
    for index, word in enumerate(program):
        await apb_write(dut, 0x8000 + 4 * index, word, 2)
    for index, word in enumerate([0x3, 0x2, 0x2, 0x80, 0x82, 0x02]):
        await apb_write(dut, 0x8100 + 4 * index, word, 2)

    await apb_write(dut, 0x00, 1)
    for _ in range(64):
        await FallingEdge(dut.clk)
        assert dut.gpio_out.value in (0, 0x2)
        assert dut.gpio_oe.value in (0, 0x2)
    assert dut.gpio_out.value == 0x2
    assert dut.gpio_oe.value == 0x2
    assert await apb_read(dut, 0x40) & 0x00FFFFFF == 0x80
    assert await apb_read(dut, 0x20) == 0x80
    assert await apb_read(dut, 0x24) == 0x3


@cocotb.test()
async def test_fifo_read_broadcast(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    await apb_write(dut, 0x8000, 0x00080893, 2)  # mv x17, x16
    await apb_write(dut, 0xA000, 0x00080913, 2)  # mv x18, x16
    for addr in (0x8004, 0xA004):
        await apb_write(dut, addr, 0x0000006F, 2)  # jal x0, 0
    await apb_write(dut, 0x10, 0xA5)
    await apb_write(dut, 0x10, 0x5A)
    await apb_write(dut, 0x00, 3)
    await ClockCycles(dut.clk, 16)

    assert await apb_read(dut, 0x0C) == 0x111
    assert await apb_read(dut, 0x24) == 0xA5
    assert await apb_read(dut, 0x28) == 0xA5
    assert await apb_read(dut, 0x20) == 0x5A
    assert await apb_read(dut, 0x0C) == 0


@cocotb.test()
@cocotb.parametrize(source=[16, 17, 18, 19, 30])
async def test_apb_read_during_operand_stall(dut, source):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)
    event_wait = source == 30
    dest = 16 if source == 19 else (17 if event_wait else source + 1)
    program = [0x00100D93] if event_wait else []  # addi x27, x0, 1
    program += [
        0x13 | (source << 15) | (dest << 7),  # mv dest, source
        0x0000006F,  # jal x0, 0
    ]
    poison = 0x05500013 | (dest << 7)  # addi dest, x0, 0x55
    for index, word in enumerate(program):
        await apb_write(dut, 0x8000 + 4 * index, word, 2)
    await apb_write(dut, 0x8100, poison, 2)
    await apb_write(dut, 0x00, 1)

    core = dut.dut.cores[0].i_femto_bio_core
    await wait_for_value(dut.clk, core.femto_reg_rbusy, 1)
    assert core.femto_rs1_id.value == source
    assert await apb_read(dut, 0x8100, 6) == poison
    assert core.femto_rs1_id.value == source
    await ClockCycles(dut.clk, 4)
    assert await apb_read(dut, 0x0C) == 0

    if event_wait:
        await apb_write(dut, 0x38, 1)
        expected = 0x55000001  # All four FIFOs empty, plus software event 0.
    else:
        expected = 0x13579BDF
        tx_addr = 0x10 + 4 * (source - 16)
        await apb_write(dut, tx_addr, expected)
        await apb_write(dut, tx_addr, 0xCAFE)
    await ClockCycles(dut.clk, 8)
    assert await apb_read(dut, 0x20 + 4 * (dest - 16)) == expected
    if not event_wait:
        assert await apb_read(dut, 0x20 + 4 * (source - 16)) == 0xCAFE
    assert await apb_read(dut, 0x0C) == 0


@cocotb.test()
@cocotb.parametrize(second_source=[17, 30])
async def test_apb_read_when_second_operand_becomes_ready(dut, second_source):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)
    event_wait = second_source == 30
    program = [0x00100D93] if event_wait else []  # addi x27, x0, 1
    program += [
        0x00080933 | (second_source << 20),  # add x18, x16, second_source
        0x0000006F,  # jal x0, 0
    ]
    for index, word in enumerate(program):
        await apb_write(dut, 0x8000 + 4 * index, word, 2)
    await apb_write(dut, 0xA000, 0x00100E13 if event_wait else 0x01200893, 2)
    await apb_write(dut, 0xA004, 0x0000006F, 2)
    poison = 0x05500913  # addi x18, x0, 0x55
    await apb_write(dut, 0x8100, poison, 2)
    await apb_write(dut, 0x10, 0xA5)
    await apb_write(dut, 0x10, 0x5A)
    await apb_write(dut, 0x00, 1)

    core = dut.dut.cores[0].i_femto_bio_core
    producer = dut.dut.cores[1].i_femto_bio_core
    await wait_for_value(dut.clk, core.femto_reg_rbusy, 1)
    assert await apb_read(dut, 0x0C) == 2
    await apb_write(dut, 0x00, 3)
    await wait_for_value(dut.clk, producer.femto_rd_write, 1)

    # Start APB setup on the edge that the other core supplies the second operand.
    read = cocotb.start_soon(apb_read(dut, 0x8100, 6))
    ready_during_apb = False
    while not read.done():
        await FallingEdge(dut.clk)
        if core.femto_rbusy.value:
            assert core.femto_rs1_id.value == 16
            assert core.femto_rs2_id.value == second_source
            assert core.fifo_rd.value == 0
            if event_wait:
                ready_during_apb |= bool(int(core.event_flags.value) & 1)
            else:
                ready_during_apb |= bool(int(core.fifo_readable.value) & 2)
    assert await read == poison
    assert ready_during_apb

    await ClockCycles(dut.clk, 8)
    # The event word sees FIFO 0 nonempty since it is sampled before the pop.
    assert await apb_read(dut, 0x28) == 0xA5 + (0x54000001 if event_wait else 0x12)
    assert await apb_read(dut, 0x20) == 0x5A
    assert await apb_read(dut, 0x0C) == 0


@cocotb.test()
async def test_apb_read_on_fifo_grant_and_prefetch_completion(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)
    await apb_write(dut, 0x8000, 0x01100813, 2)  # addi x16, x0, 0x11
    await apb_write(dut, 0x8004, 0x0000006F, 2)  # jal x0, 0
    await apb_write(dut, 0xA000, 0x02200813, 2)  # addi x16, x0, 0x22
    await apb_write(dut, 0xA004, 0x05500893, 2)  # addi x17, x0, 0x55
    await apb_write(dut, 0xA008, 0x0000006F, 2)
    poison = 0x06300893  # addi x17, x0, 0x63
    await apb_write(dut, 0xA100, poison, 2)
    await apb_write(dut, 0x00, 3)

    core = dut.dut.cores[1].i_femto_bio_core
    await wait_for_value(dut.clk, core.femto_rd_write, 1)
    assert core.femto_reg_wbusy.value == 1
    assert core.femto_rbusy.value == 1
    await FallingEdge(dut.clk)
    assert core.femto_rd_write_waiting.value == 1
    assert core.fifo_wr_grant.value == 1
    assert core.femto_rbusy.value == 0
    assert core.femto_rdata.value == 0x05500893
    assert await apb_read(dut, 0xA100, 6) == poison

    await ClockCycles(dut.clk, 8)
    assert await apb_read(dut, 0x20) == 0x11
    assert await apb_read(dut, 0x20) == 0x22
    assert await apb_read(dut, 0x24) == 0x55
    assert await apb_read(dut, 0x0C) == 0


@cocotb.test()
@cocotb.parametrize(scenario=["fetch", "fifo_read", "fifo_write", "quantum", "word_store"])
async def test_core_disable_reset(dut, scenario):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    target_pc = 0x40
    target_instruction = {
        "fetch":      0x0000006F,  # jal x0, 0
        "fifo_read":  0x00080913,  # mv x18, x16
        "fifo_write": 0x05500813,  # addi x16, x0, 0x55
        "quantum":    0x00000A13,  # mv x20, x0
        "word_store": 0x10102023,  # sw x1, 256(x0)
    }[scenario]
    program = [
        0x05A00893,  # addi x17, x0, 0x5a (boot marker in FIFO 1)
        0x00100D13,  # addi x26, x0, 1 (GPIO mask)
        0x00200D93,  # addi x27, x0, 2 (event mask)
        0x00100C13,  # addi x24, x0, 1 (GPIO output enable)
        0x00100A93,  # addi x21, x0, 1 (GPIO output data)
        0x112230B7,  # lui x1, 0x11223
        0x34408093,  # addi x1, x1, 0x344
        0x0240006F,  # jal x0, +36 (uncached target at 0x40)
    ]
    for index, word in enumerate(program):
        await apb_write(dut, 0x8000 + 4 * index, word, 2)
    await apb_write(dut, 0x8000 + target_pc, target_instruction, 2)
    await apb_write(dut, 0x8004 + target_pc, 0x0000006F, 2)  # jal x0, 0
    await apb_write(dut, 0x8100, 0xFEEDCAFE, 2)
    queued = await fill_fifo0(dut) if scenario == "fifo_write" else []
    await apb_write(dut, 0x1C, 0x12345678)  # Shared FIFO 3
    await apb_write(dut, 0x38, 0x80)  # Shared event
    await apb_write(dut, 0x50, 0x04000000)  # Keep the quantum wait blocked
    await apb_write(dut, 0x00, 1)

    core = dut.dut.cores[0].i_femto_bio_core
    cpu = core.i_femtorv
    for _ in range(64):
        await FallingEdge(dut.clk)
        if scenario == "fetch":
            ready = core.femto_rstrb.value and core.femto_addr.value == target_pc
        elif scenario == "word_store":
            ready = (cpu.PC.value == target_pc and core.femto_rbusy.value and
                     not core.femto_rstrb.value)
        elif scenario == "fifo_read":
            ready = core.femto_reg_rbusy.value
        else:
            ready = core.femto_rd_write_waiting.value
        if ready:
            break
    else:
        assert False, f"Core did not reach the {scenario} disable point"

    assert cpu.PC.value != 0
    assert core.clk_count.value != 0
    assert core.gpio_action_mask.value == 1
    assert core.event_mask.value == 2
    assert dut.gpio_out.value == dut.gpio_oe.value == 1
    await apb_write(dut, 0x00, 0)
    assert core.core_enable.value == 0

    if scenario == "word_store":
        assert core.femto_wstrb.value == 1
        await ClockCycles(dut.clk, 2)
        await Timer(1, unit="ns")
        # The re-enable transfer completes four clocks after the clear.
        enable = cocotb.start_soon(apb_write(dut, 0x00, 1))
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        assert cpu.PC.value != 0  # The upper halfword just committed.
        await enable
    else:
        if scenario == "fetch":
            assert core.femto_rinstr.value == 1
        elif scenario == "quantum":
            assert core.quantum.value == 0
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")

    assert cpu.PC.value == 0
    assert core.clk_count.value == 0
    assert core.gpio_action_mask.value == 0
    assert core.event_mask.value == 0
    assert core.femto_rd_write_waiting.value == 0
    assert dut.gpio_out.value == dut.gpio_oe.value == 1

    ram_read = cocotb.start_soon(apb_read(dut, 0x8100, 6))
    if scenario != "word_store":
        await wait_for_value(dut.clk, core.i_femtoram_mux.sel_core, 0)
        assert core.femto_rst_n.value == 0  # APB owns RAM while the core is disabled.
    assert await ram_read == (0x11223344 if scenario == "word_store" else 0xFEEDCAFE)
    assert await apb_read(dut, 0x40) & 0xFFFFFF == 0x80
    assert await apb_read(dut, 0x2C) == 0x12345678

    if scenario != "word_store":
        assert await apb_read(dut, 0x0C) == (1 << 4) + len(queued)
        for word in queued:
            assert await apb_read(dut, 0x20) == word
        assert await apb_read(dut, 0x0C) == 1 << 4
        if scenario == "fifo_read":
            await apb_write(dut, 0x10, 0xA5)
            assert await apb_read(dut, 0x0C) == 0x11
        await apb_write(dut, 0x00, 1)

    await ClockCycles(dut.clk, 16)
    assert (await apb_read(dut, 0x0C) >> 4) & 0xF == 2
    assert await apb_read(dut, 0x24) == 0x5A  # Original boot marker survived.
    assert await apb_read(dut, 0x24) == 0x5A  # Restart executed at PC 0.
    if scenario == "fifo_read":
        await wait_for_value(dut.clk, core.fifo_readable, 0b0100)
        assert await apb_read(dut, 0x28) == 0xA5


@cocotb.test()
async def test_external_quantum(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    num_cores = (await apb_read(dut, 0x04) >> 8) & 0xFF
    core_mask = (1 << num_cores) - 1
    extclock_mask = (((1 << (5 * num_cores)) - 1) << 4) | core_mask
    extclock = 0x44
    assert await apb_read(dut, extclock) == 0
    await apb_write(dut, extclock, 0xFFFFFFFF)
    assert await apb_read(dut, extclock) == extclock_mask

    pins = [31, 0, 19, 7][:num_cores]
    config = core_mask | sum(pin << (4 + 5 * core) for core, pin in enumerate(pins))
    await apb_write(dut, extclock, config)
    assert await apb_read(dut, extclock) == config
    await apb_write(dut, 0x50, 8 << 16)

    for core in range(num_cores):
        ram = 0x8000 + 0x2000 * core
        await apb_write(dut, ram, 0x00000A13, 2)  # mv x20, x0
        await apb_write(dut, ram + 4, 0x00100813 + (core << 7), 2)  # li x16+core, 1
        await apb_write(dut, ram + 8, 0xFF9FF06F, 2)  # jal x0, -8

    async def check_levels(expected):
        await ClockCycles(dut.clk, 24)
        assert await apb_read(dut, 0x0C) == expected

    async def drive_pins(value, expected):
        await FallingEdge(dut.clk)
        dut.gpio_drive.value = value
        await check_levels(expected)

    await apb_write(dut, 0x00, core_mask)
    await check_levels(0)  # Even a running divider cannot release an external wait.
    held_high = 1 << 28
    await drive_pins(held_high, 0)  # This pin is initially unselected.
    gpio = held_high
    levels = 0
    for core, pin in enumerate(pins):
        gpio |= 1 << pin
        levels |= 1 << (4 * core)
        await drive_pins(gpio, levels)  # Each rising edge releases only its own core, once.
    await drive_pins(held_high, levels)  # Falling edges release no waits.

    # Move core 0 from its low pin to the already-high pin.
    config = (config & ~(0x1F << 4)) | (28 << 4)
    await apb_write(dut, extclock, config)
    await check_levels(levels)
    old_pin = 1 << pins[0]
    await drive_pins(old_pin, levels)  # Old pin rises as the selected pin falls.
    await drive_pins(old_pin | held_high, levels + 1)

    await apb_write(dut, extclock, config & ~1)
    await ClockCycles(dut.clk, 48)
    divider_levels = await apb_read(dut, 0x0C)
    assert divider_levels & 0xF > 2  # Core 0 resumes from its divider while the pin is held high.
    assert divider_levels >> 4 == levels >> 4
    assert await apb_read(dut, 0x50) == 8 << 16

    await reset(dut)
    assert await apb_read(dut, extclock) == 0


@cocotb.test()
async def test_primes_via_event_fifo(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())

    await reset(dut)

    # Core 0 generates primes on FIFO 1. Core 1 forwards one value to FIFO 2
    # for each event 1 notification from the host.
    await load_program(dut, 0x8000, "../bioasm/primes.hex")
    await load_program(dut, 0xA000, "../bioasm/event.hex")
    await apb_write(dut, 0x0, 0x3)

    # Generate an independent reference list for comparison.
    expected_primes = []
    candidate = 2
    while len(expected_primes) < 200:
        if all(candidate % divisor for divisor in range(2, candidate)):
            expected_primes.append(candidate)
        candidate += 1

    for index, expected in enumerate(expected_primes):
        # Event bit 1 is host-set at EVENT_SET (0x38).
        await apb_write(dut, 0x38, 1 << 1)

        # FIFO 2's level is bits 11:8 in FLEVEL.
        for _ in range(30_000):
            levels = int(await apb_read(dut, 0x0C))
            if (levels >> 8) & 0xF:
                break
        else:
            assert False, f"Timeout waiting for prime {index + 1} in FIFO 2"

        # Check again after giving any duplicate time to reach FIFO 2.
        await ClockCycles(dut.clk, 100)
        levels = await apb_read(dut, 0x0C)
        assert (levels >> 8) & 0xF == 1, f"Prime {index + 1}: FLEVEL={levels:#06x}"

        actual = int(await apb_read(dut, 0x28))
        assert actual == expected, f"Prime {index + 1}: expected {expected}, got {actual}"

        # Clear is the forwarder's acknowledgement that it wrote FIFO 2.
        # Wait for it before setting the same event for the next prime.
        for _ in range(1000):
            status = int(await apb_read(dut, 0x40))
            if not status & (1 << 1):
                break
        else:
            assert False, f"Timeout waiting for event 1 to clear after prime {index + 1}"


@cocotb.test()
@cocotb.parametrize(first_core=[0, 1])
async def test_multicore_event_request_reply(dut, first_core):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    request_event = 1 << 0
    unrelated_event = 1 << 2
    done_event = 1 << 3
    await load_program(dut, 0x8000, "../bioasm/event_request.hex")
    await load_program(dut, 0xA000, "../bioasm/event_reply.hex")
    await apb_write(dut, 0x38, unrelated_event)
    await apb_write(dut, 0x00, 1 << first_core)

    # The requester can post before the receiver starts. The receiver can also
    # reach its event wait before there is a request. Neither waits on bit 2.
    core = dut.dut.cores[first_core].i_femto_bio_core
    await wait_for_value(dut.clk, core.femto_reg_rbusy, 1, cycles=128)
    await ClockCycles(dut.clk, 16)
    assert core.femto_rs1_id.value == 30 and core.femto_reg_rbusy.value == 1
    pending_request = request_event if first_core == 0 else 0
    assert await apb_read(dut, 0x0C) == (1 if first_core == 0 else 0)
    assert (await apb_read(dut, 0x40)) & 0xFFFFFF == unrelated_event | pending_request
    await apb_write(dut, 0x00, 0x3)

    # Both cores own the handshake from this point. The host only collects replies.
    for sequence in range(64):
        for _ in range(128):
            levels = await apb_read(dut, 0x0C)
            if (levels >> 4) & 0xF:
                break
        else:
            status = await apb_read(dut, 0x40)
            assert False, (f"Timeout waiting for reply {sequence}: "
                           f"FLEVEL={levels:#06x}, EVENT_STATUS={status:#010x}")
        expected = (0x13570000 | sequence) ^ 0xA5A55A5A
        actual = await apb_read(dut, 0x24)
        assert actual == expected, f"Reply {sequence}: expected {expected:#010x}, got {actual:#010x}"

    # DONE follows the requester's final ACK clear.
    for _ in range(128):
        status = await apb_read(dut, 0x40)
        if status & done_event:
            break
    else:
        levels = await apb_read(dut, 0x0C)
        assert False, (f"Timeout waiting for DONE after 64 replies: "
                       f"FLEVEL={levels:#06x}, EVENT_STATUS={status:#010x}")

    assert await apb_read(dut, 0x0C) == 0
    assert status == 0x55000000 | unrelated_event | done_event


@cocotb.test()
@cocotb.parametrize(producer_first=[False, True])
async def test_multicore_fifo_backpressure(dut, producer_first):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)
    await load_program(dut, 0x8000, "../bioasm/fifo_producer.hex")
    await load_program(dut, 0xA000, "../bioasm/fifo_relay.hex")
    await apb_write(dut, 0x38, 1)  # Let the producer run as soon as it is enabled.

    producer = dut.dut.cores[0].i_femto_bio_core
    relay = dut.dut.cores[1].i_femto_bio_core
    if producer_first:
        await apb_write(dut, 0x00, 0x1)
        await wait_for_value(dut.clk, producer.femto_rd_write_waiting, 1, cycles=256)
        assert producer.fifo_wr_req.value == 0b0001
        assert (await apb_read(dut, 0x40)) & (1 << 25)  # FIFO 0 full
    else:
        await apb_write(dut, 0x00, 0x2)
        await wait_for_value(dut.clk, relay.femto_reg_rbusy, 1, cycles=64)
        assert relay.femto_rs1_id.value == 16
        assert await apb_read(dut, 0x0C) == 0
    await apb_write(dut, 0x00, 0x3)

    # Hold off APB reads until the relay has popped its next input and is
    # blocked writing that word. The held write must not pop another input.
    await wait_for_value(dut.clk, relay.femto_rd_write_waiting, 1, cycles=512)
    assert (await apb_read(dut, 0x40)) & (1 << 27)  # FIFO 1 full
    for _ in range(16):
        await FallingEdge(dut.clk)
        assert relay.fifo_wr_req.value == 0b0010
        assert relay.fifo_rd.value == 0

    for sequence in range(32):
        expected = 0x13500000 | sequence
        actual = await read_fifo_when_ready(dut, 1, f"burst word {sequence}")
        assert actual == expected, f"Burst word {sequence}: expected {expected:#010x}, got {actual:#010x}"

    await ClockCycles(dut.clk, 16)
    assert await apb_read(dut, 0x0C) == 0
    assert await apb_read(dut, 0x40) == 0x55000001


async def expect_byte(dut, uart_byte, tx_pin=None, bit_time=8680):
    if tx_pin is None:
        tx_pin = dut.uart_tx

    await Timer(bit_time // 2, "ns")
    assert tx_pin.value == 0
    for i in range(8):
        await Timer(bit_time, "ns")
        assert tx_pin.value == (uart_byte & 1)
        uart_byte >>= 1
    await Timer(bit_time, "ns")
    assert tx_pin.value == 1
    await Timer(bit_time // 2, "ns")
    assert tx_pin.value == 1

async def send_byte(dut, val, rx_pin=None, bit_time=8680):
    if rx_pin is None:
        rx_pin = dut.uart_rx

    rx_pin.value = 0
    await Timer(bit_time, "ns")
    for i in range(8):
        rx_pin.value = val & 1
        await Timer(bit_time, "ns")
        val >>= 1
    rx_pin.value = 1
    await Timer(bit_time, "ns")

@cocotb.test()
async def test_uart_tx_program(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())

    await reset(dut)

    # Load UART TX program into core 0
    await load_program(dut, 0x8000, "../bioasm/uart_tx.hex")

    # Set quantum for core 0 to 115200 baud assuming 50MHz clock
    await apb_write(dut, 0x50, ((50_000_000 * 256) // 115200) << 8)

    # Start core 0
    await apb_write(dut, 0x0, 0x1)

    # Wait for GPIO 3 to go high
    for _ in range(100):
        await ClockCycles(dut.clk, 1)
        if dut.gpio_out.value[3] == 1:  # GPIO 3 corresponds to bit 3
            break
    else:
        assert False, "Timeout waiting for GPIO 3 to go high"

    # Push data to UART TX FIFO
    await apb_write(dut, 0x10, 0x5A)

    # Wait for GPIO 3 to go low
    for _ in range(1000):
        await ClockCycles(dut.clk, 1)
        if dut.gpio_out.value[3] == 0:  # GPIO 3 corresponds to bit 3
            break
    else:
        assert False, "Timeout waiting for GPIO 3 to go low"

    # Expect UART TX to transmit the byte 0x5A
    await expect_byte(dut, 0x5A)

@cocotb.test()
async def test_primes_to_uart(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())

    await reset(dut)

    # Core 0 generates primes into FIFO 1; core 1 converts FIFO values to
    # decimal and sends them on UART TX (GPIO 3).
    await load_program(dut, 0x8000, "../bioasm/primes.hex")
    await load_program(dut, 0xA000, "../bioasm/uart_tx_numbers.hex")

    # Set core 1's quantum for 115200 baud at a 50 MHz clock.
    await apb_write(dut, 0x54, ((50_000_000 * 256) // 115200) << 8)

    # Start both cores together.
    await apb_write(dut, 0x0, 0x3)

    for _ in range(100):
        await ClockCycles(dut.clk, 1)
        if dut.uart_tx.value == 1:
            break
    else:
        assert False, "Timeout waiting for UART TX GPIO to become an output"

    # Synchronize to the first start bit.
    for _ in range(1000):
        await ClockCycles(dut.clk, 1)
        if dut.uart_tx.value == 0:
            break
    else:
        assert False, "Timeout waiting for the first prime on UART"

    # Expect 2 quickly
    await expect_byte(dut, 0x32, bit_time=8680)
    for _ in range(1000):
        await ClockCycles(dut.clk, 1)
        if dut.uart_tx.value == 0:
            break
    else:
        assert False, "Timeout waiting for the first line feed on UART"
    await expect_byte(dut, 0xA, bit_time=8680)

    # Wait for primes to be generated
    for _ in range(50_000):
        await ClockCycles(dut.clk, 1)
        if dut.uart_tx.value == 0:
            break
    else:
        assert False, "Timeout waiting for the first odd prime on UART"

    expected_primes = (3, 5, 7, 11, 13, 17, 19, 23, 29, 31)
    expected_output = "".join(f"{prime}\n" for prime in expected_primes).encode("ascii")
    for index, byte in enumerate(expected_output):
        if index:
            # The transmitter leaves an idle quantum between UART characters.
            for _ in range(10_000):
                await ClockCycles(dut.clk, 1)
                if dut.uart_tx.value == 0:
                    break
            else:
                assert False, f"Timeout waiting for UART byte {index}"
        #print(f"Expecting UART byte {index}: {byte:#04x}")
        await expect_byte(dut, byte, bit_time=8680)


@cocotb.test()
async def test_uart_rx_program(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())

    dut.uart_rx.value = 0
    await reset(dut)

    # Load UART RX program into core 0
    await load_program(dut, 0x8000, "../bioasm/uart_rx.hex")

    # Set quantum for core 0 to 115200 baud assuming 50MHz clock
    await apb_write(dut, 0x50, ((50_000_000 * 256) // (115200 * 5)) << 8)

    # Start core 0
    await apb_write(dut, 0x0, 0x1)

    # Wait for core to init
    await ClockCycles(dut.clk, 50)

    # Send byte 0x5A to UART RX
    await send_byte(dut, 0x5A)

    # Read byte from FIFO
    assert await apb_read(dut, 0x24) == 0x5A  # Read from UART RX FIFO

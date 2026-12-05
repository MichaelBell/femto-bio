import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge

from femto_test import apb_read, apb_write, load_program, read_fifo_when_ready, reset, wait_for_value


@cocotb.test()
async def test_four_core_fifo_fan_in(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)
    await load_program(dut, 0x8000, "../bioasm/fifo_producer.hex")
    await load_program(dut, 0xA000, "../bioasm/fifo_producer.hex")
    await load_program(dut, 0xC000, "../bioasm/fifo_relay.hex")
    await load_program(dut, 0xE000, "../bioasm/fifo_transform.hex")
    await apb_write(dut, 0x00, 0xF)

    # Release both producers from the same event to align their first pushes.
    core0 = dut.dut.cores[0].i_femto_bio_core
    core1 = dut.dut.cores[1].i_femto_bio_core
    for core in (core0, core1):
        await wait_for_value(dut.clk, core.femto_reg_rbusy, 1, cycles=128)
        assert core.femto_rs1_id.value == 30
    await apb_write(dut, 0x38, 1)

    for _ in range(64):
        await FallingEdge(dut.clk)
        if core0.fifo_wr_req.value or core1.fifo_wr_req.value:
            break
    else:
        assert False, "Neither producer tried to write FIFO 0"
    assert core0.fifo_wr_req.value == core1.fifo_wr_req.value == 0b0001
    assert core0.fifo_wr_grant.value == 0b0001
    assert core1.fifo_wr_grant.value == 0
    await FallingEdge(dut.clk)
    assert core1.fifo_wr_grant.value == 0b0001

    words = {0x1350: [], 0x1351: []}
    for index in range(64):
        actual = await read_fifo_when_ready(dut, 2, f"pipeline word {index}")
        payload = actual ^ 0xA5A55A5A
        if index < 2:
            assert payload == 0x13500000 + (index << 16), f"First collision result {index}: {payload:#010x}"
        producer_tag = payload >> 16
        assert producer_tag in words, f"Pipeline word {index} has an unknown producer tag: {payload:#010x}"
        words[producer_tag].append(payload & 0xFFFF)

    for producer_tag, sequence in words.items():
        assert sequence == list(range(32)), f"Producer {producer_tag:#06x}: {sequence}"
    await ClockCycles(dut.clk, 16)
    assert await apb_read(dut, 0x0C) == 0
    assert await apb_read(dut, 0x40) == 0x55000001


@cocotb.test()
@cocotb.parametrize(low_core_sets=[False, True])
async def test_four_core_event_collision(dut, low_core_sets):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)

    # Bit 0 is contested, bit 1 is cleared, bit 2 is set, and bit 3 wakes both waiters.
    actions = (0x00D00E13, 0x00300E93)  # addi x28, x0, 0xD / addi x29, x0, 0x3
    if not low_core_sets:
        actions = actions[::-1]
    for address, action in zip((0x8000, 0xA000), actions):
        await apb_write(dut, address, action, 2)
        await apb_write(dut, address + 4, 0x0000006F, 2)  # j .
    for address, report in ((0xC000, 0x000F0913), (0xE000, 0x000F0993)):
        await apb_write(dut, address, 0x00800D93, 2)  # addi x27, x0, 8
        await apb_write(dut, address + 4, report, 2)  # mv x18 or x19, x30
        await apb_write(dut, address + 8, 0x0000006F, 2)  # j .

    await apb_write(dut, 0x38, 0x2)
    await apb_write(dut, 0x00, 0xC)
    waiters = [dut.dut.cores[i].i_femto_bio_core for i in (2, 3)]
    for core in waiters:
        await wait_for_value(dut.clk, core.femto_reg_rbusy, 1, cycles=64)
        assert core.femto_rs1_id.value == 30
    assert await apb_read(dut, 0x0C) == 0

    setter = dut.dut.cores[0 if low_core_sets else 1].i_femto_bio_core
    clearer = dut.dut.cores[1 if low_core_sets else 0].i_femto_bio_core
    await apb_write(dut, 0x00, 0xF)
    for _ in range(64):
        await FallingEdge(dut.clk)
        if setter.event_flags_set.value or clearer.event_flags_clr.value:
            break
    else:
        assert False, "Neither writer issued an event update"
    assert setter.event_flags_set.value == 0xD
    assert clearer.event_flags_clr.value == 0x3
    await FallingEdge(dut.clk)
    assert all(core.femto_read_operands.value == 1 for core in waiters)

    expected_events = 0x5500000C | int(low_core_sets)
    for fifo in (2, 3):
        assert await read_fifo_when_ready(dut, fifo, "event snapshot") == expected_events
    assert await apb_read(dut, 0x0C) == 0
    assert await apb_read(dut, 0x40) == expected_events

# SPDX-FileCopyrightText: © 2026 Rishan Chakraborty
# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

GAUSS_LUT = [1, 2, 4, 7, 10, 13, 15, 15, 15, 15, 13, 10, 7, 4, 2, 1]


def pack_ui(sck=0, mosi=0, cs_n=1, qubit=0):
    return (qubit << 3) | (cs_n << 2) | (mosi << 1) | sck


async def spi_send_word(dut, word, qubit=0):
    dut.ui_in.value = pack_ui(sck=0, mosi=0, cs_n=0, qubit=qubit)
    await ClockCycles(dut.clk, 4)
    for i in range(15, -1, -1):
        bit = (word >> i) & 1
        dut.ui_in.value = pack_ui(sck=0, mosi=bit, cs_n=0, qubit=qubit)
        await ClockCycles(dut.clk, 4)
        dut.ui_in.value = pack_ui(sck=1, mosi=bit, cs_n=0, qubit=qubit)
        await ClockCycles(dut.clk, 4)
    dut.ui_in.value = pack_ui(sck=0, mosi=0, cs_n=0, qubit=qubit)
    await ClockCycles(dut.clk, 4)
    dut.ui_in.value = pack_ui(sck=0, mosi=0, cs_n=1, qubit=qubit)
    await ClockCycles(dut.clk, 4)


async def capture_pulses(dut, max_cycles=350):
    pulses = []
    current = []
    for _ in range(max_cycles):
        await ClockCycles(dut.clk, 1)
        val = int(dut.uo_out.value)
        dac = val & 0xF
        active = (val >> 4) & 1
        if active:
            current.append(dac)
        elif current:
            pulses.append(current)
            current = []
    if current:
        pulses.append(current)
    return pulses


async def reset_dut(dut):
    clock = Clock(dut.clk, 20, unit="ns")  # 50 MHz
    cocotb.start_soon(clock.start())
    dut.ena.value = 1
    dut.ui_in.value = pack_ui(cs_n=1)
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 5)


@cocotb.test()
async def test_ramsey_and_active_reset(dut):
    dut._log.info("Testing reset, Ramsey sequence, and conditional active reset")
    await reset_dut(dut)
    assert int(dut.uo_out.value) == 0, "Outputs not cleanly reset to 0"

    # Program: PLAY, WAIT 10, PLAY, WAIT 5, COND_PLAY, HALT
    program = [0x4000, 0x000A, 0x4000, 0x0005, 0xC000, 0x0000]

    # Case A: qubit_state = 0 -> expect 2 pulses (no reset pulse)
    await spi_send_word(dut, 0xE000, qubit=0)
    for instr in program:
        await spi_send_word(dut, instr, qubit=0)
    cap_task = cocotb.start_soon(capture_pulses(dut, max_cycles=350))
    await spi_send_word(dut, 0xF000, qubit=0)
    pulses_q0 = await cap_task
    assert len(pulses_q0) == 2, f"Expected 2 pulses for q=0, got {len(pulses_q0)}"
    for p in pulses_q0:
        assert p == GAUSS_LUT, f"Gaussian envelope mismatch: {p}"

    # Case B: qubit_state = 1 -> expect 3 pulses (active reset triggered)
    await spi_send_word(dut, 0xE000, qubit=1)
    for instr in program:
        await spi_send_word(dut, instr, qubit=1)
    cap_task = cocotb.start_soon(capture_pulses(dut, max_cycles=350))
    await spi_send_word(dut, 0xF000, qubit=1)
    pulses_q1 = await cap_task
    assert len(pulses_q1) == 3, f"Expected 3 pulses for q=1, got {len(pulses_q1)}"
    for p in pulses_q1:
        assert p == GAUSS_LUT, f"Gaussian envelope mismatch: {p}"


@cocotb.test()
async def test_cpmg_loop(dut):
    dut._log.info("Testing 5-pulse CPMG autonomous loop")
    await reset_dut(dut)

    # Program: PLAY, WAIT 4, LOOP (4 repeats -> 5 total pulses, target=0), HALT
    program = [0x4000, 0x0004, 0x8040, 0x0000]
    await spi_send_word(dut, 0xE000)
    for instr in program:
        await spi_send_word(dut, instr)
    cap_task = cocotb.start_soon(capture_pulses(dut, max_cycles=400))
    await spi_send_word(dut, 0xF000)
    pulses = await cap_task

    assert len(pulses) == 5, f"Expected 5 CPMG pulses, got {len(pulses)}"
    for p in pulses:
        assert p == GAUSS_LUT, f"Gaussian envelope mismatch in loop: {p}"

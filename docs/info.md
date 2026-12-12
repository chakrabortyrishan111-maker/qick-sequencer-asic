## How it works

This design is a deterministic 16-bit quantum control pulse sequencer (mini-QICK architecture) hardened for 130 nm CMOS (IHP SG13CMOS5L) at a 50 MHz target clock 
 (20 ns timing resolution).

It consists of four synchronous blocks:
1. **Clock-Domain Crossing (CDC):** Multi-stage flip-flop synchronizers on `spi_sck` (3-FF rising-edge detector), `spi_mosi`, `spi_cs_n`, and `qubit_state` (2-FF each) to safely ingest asynchronous host commands and readout feedback.
2. **SPI Slave Instruction Loader:** Shifts 16-bit words into a 16×16-bit instruction memory (`imem`). Reserved control words `0xE000` (halt and reset write pointer) and `0xF000` (start sequence) control execution.
3. **4-Instruction ISA & Deterministic FSM:** Executes four 16-bit opcodes (`instr[15:14]`):
   - `00` (`OP_WAIT`): Wait `arg` clock cycles (`arg == 0` halts to `S_IDLE`).
   - `01` (`OP_PLAY`): Stream a 16-sample 4-bit Gaussian envelope (`320 ns` at 50 MHz).
   - `10` (`OP_LOOP`): Hardware loop counter (`arg[13:4]` iterations, jumping to PC `arg[3:0]`) for autonomous CPMG echo trains.
   - `11` (`OP_COND`): Conditional pulse playback gated by synchronized `qubit_state` for deterministic active-reset branching.
4. **Gaussian Envelope LUT:** Pure combinational 16-sample, 4-bit lookup table driving `uo[3:0]` (`dac_out`) alongside `uo[4]` (`pulse_active`), `uo[5]` (`run_en`), and `uo[7:6]` (`fsm_state`).

## How to test

1. Apply a 50 MHz clock on `clk`, assert `rst_n` low for at least 10 clock cycles, then release `rst_n` high. All outputs (`uo[7:0]`) initialize to `0`.
2. Over SPI Mode 0 (`ui[0]` = SCK, `ui[1]` = MOSI, `ui[2]` = CS_n):
   - Send `0xE000` to clear `wr_ptr` and halt execution.
   - Stream up to 16 instructions—for example, a Ramsey + conditional active-reset sequence: `0x4000` (PLAY), `0x000A` (WAIT 10), `0x4000` (PLAY), `0x0005` (WAIT 5), `0xC000` (COND_PLAY), `0x0000` (HALT).
   - Drive `ui[3]` (`qubit_state`) to `0` or `1`, then send `0xF000` to trigger execution.
3. Observe `uo[4]` (`pulse_active`) and `uo[3:0]` (`dac_out`):
   - With `qubit_state = 0`, 2 Gaussian pulses are emitted (`[1,2,4,7,10,13,15,15,15,15,13,10,7,4,2,1]`).
   - With `qubit_state = 1`, 3 pulses are emitted (the conditional reset pulse fires).
4. Automated RTL and post-layout gate-level verification is implemented in `test/test.py` via Cocotb.

## External hardware

Optional SPI host microcontroller (e.g., RP2040) to load instruction sequences and a 4-bit R-2R resistor ladder on `uo[3:0]` to reconstruct the analog Gaussian baseband envelope.

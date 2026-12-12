# 16-Bit Quantum Control Pulse Sequencer — 130 nm CMOS ASIC Macro

Tapeout-ready RTL-to-GDSII hardening of the [`shrike-qick-sequencer`](https://github.com/chakrabortyrishan111-maker/shrike-qick-sequencer) 16-bit deterministic quantum pulse sequencer on the **IHP 130 nm SG13CMOS5L** open-source PDK via Tiny Tapeout / LibreLane.

> **Status:** Tapeout-ready GDSII macro (DRC/precheck clean, post-layout gate-level verified). *Not yet physically fabricated on silicon.*

![GDSII Layout Render](docs/gds_render.png)

🔗 **[Interactive 3D GDS Viewer](https://chakrabortyrishan111-maker.github.io/qick-sequencer-asic/)**

---

## Architecture Overview

A synchronous 50 MHz (20 ns resolution) mini-QICK pulse sequencer designed for deterministic qubit control, autonomous CPMG echo trains, and conditional active-reset branching:

* **Clock-Domain Crossing (CDC):** 3-FF rising-edge synchronizer on `spi_sck` and 2-FF synchronizers on `spi_mosi`, `spi_cs_n`, and `qubit_state`.
* **SPI Instruction Loader:** Mode 0 SPI slave loading a 16×16-bit instruction memory (`imem`) with reserved control words `0xE000` (halt/reset pointer) and `0xF000` (trigger execution).
* **4-Instruction ISA:**
  * `OP_WAIT` (`00`): Deterministic cycle delay (`arg == 0` halts to `S_IDLE`).
  * `OP_PLAY` (`01`): Streams a 16-sample 4-bit Gaussian envelope (`320 ns` at 50 MHz).
  * `OP_LOOP` (`10`): Hardware loop counter (`arg[13:4]` repeats, jumping to `arg[3:0]`) for autonomous CPMG sequences.
  * `OP_COND` (`11`): Conditional pulse playback gated by synchronized `qubit_state` for active reset.
* **Outputs:** Full 4-bit Gaussian DAC envelope (`uo[3:0]`), `pulse_active` (`uo[4]`), `run_en` (`uo[5]`), and 2-bit FSM state (`uo[7:6]`).

---

## Physical Implementation & Signoff Metrics

All metrics are generated automatically by the CI RTL-to-GDSII pipeline (LibreLane + KLayout + Cocotb):

| Metric | Value |
| :--- | :--- |
| **PDK / Technology** | IHP SG13CMOS5L (130 nm CMOS) |
| **Footprint** | Tiny Tapeout `1x2` tile |
| **Target Clock** | 50 MHz (20 ns period) |
| **Core Utilization** | 62.49% |
| **Standard Cells (excl. fill/tap)** | 2,420 (338 flip-flops, 628 NAND, 415 buffers, 369 combo, 102 MUX) |
| **Fill / Decap Cells** | 2,571 |
| **Total Routed Wirelength** | 91,814 µm (91.81 mm) |
| **Verilator Lint** | 0 warnings / 0 errors |
| **Tiny Tapeout Precheck & DRC** | 10/10 passed (KLayout SG13CMOS5L DRC clean) |
| **RTL Verification (Cocotb)** | 2/2 passed (Ramsey + active-reset branching, 5-pulse CPMG loop, exact 16-sample Gaussian LUT check) |
| **Post-Layout Gate-Level Sim (`GATES=yes`)** | 2/2 passed against IHP SG13CMOS5L standard-cell netlist |

---

## Pinout

| Pin | Direction | Signal | Description |
| :--- | :--- | :--- | :--- |
| `ui[0]` | Input | `spi_sck` | SPI clock (synchronized via 3-FF edge detector) |
| `ui[1]` | Input | `spi_mosi` | SPI serial data |
| `ui[2]` | Input | `spi_cs_n` | Active-low SPI chip select |
| `ui[3]` | Input | `qubit_state` | Emulated readout state for `OP_COND` active reset |
| `uo[3:0]` | Output | `dac_out[3:0]` | 4-bit Gaussian envelope amplitude |
| `uo[4]` | Output | `pulse_active` | High during active Gaussian pulse playback |
| `uo[5]` | Output | `run_en` | Sequencer armed/running status |
| `uo[7:6]` | Output | `fsm_state[1:0]` | Internal FSM state (`IDLE`/`FETCH`/`WAIT`/`PLAY`) |

---

## Reproducing Verification

```bash
cd test
make clean
make

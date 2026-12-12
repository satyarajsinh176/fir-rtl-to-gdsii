# fir-rtl-to-gdsii
31-tap symmetric FIR filter in Verilog: Nexys A7 FPGA prototype with Python golden-model verification, plus an OpenROAD RTL-to-GDSII flow on SKY130.
# FIR Filter: RTL to GDSII (FPGA Prototype + SKY130 ASIC Flow)

A 31-tap low-pass FIR filter designed in Verilog with a **folded symmetric architecture**, prototyped on a **Nexys A7** FPGA with a PC-in-the-loop UART test setup, and taken through an open-source **RTL-to-GDSII flow (OpenROAD, SkyWater SKY130 HD)**.

## Highlights

| Item | Result |
|---|---|
| Filter | 31-tap low-pass, Q1.15 coefficients, 16-bit signed data |
| Architecture | Folded symmetric: 15 pre-adders + 16 multipliers (instead of 31) |
| Accumulator | 34-bit, round-to-nearest and saturate to 16 bits |
| Pipeline | 7 stages after the delay line, one sample per `in_valid` |
| Functional check | **0 mismatches** vs. bit-exact Python golden model over 2,000 samples |
| SNR (noisy vibration test signal) | **3.4 dB in, 18.4 dB out** |
| ASIC technology | SkyWater SKY130 (`sky130_fd_sc_hd`) |
| Layout size | ~554 x 554 um (~0.31 mm2) |
| Logic cells / flip-flops | ~10.5k cells, 1,638 flip-flops |
| Peak IR drop | ~90.7 uV |

## Architecture

The filter coefficients are symmetric (`h[k] = h[30-k]`), so symmetric tap pairs are added first and then multiplied once:

```
y[n] = sum_{k=0..14} h[k] * (x[n-k] + x[n-30+k]) + h[15] * x[n-15]
```

This needs 15 pre-adders and 16 multipliers instead of 31 multipliers.

```mermaid
flowchart LR
    A[x_in 16b Q1.15] --> B[31-sample delay line]
    B --> C[15 pre-adders + centre tap]
    C --> D[16 multipliers 17b x 16b]
    D --> E[Pipelined adder tree 16 to 8 to 4 to 2 to 1]
    E --> F[Round and saturate]
    F --> G[y_out 16b Q1.15]
```

Design notes:

- **Q1.15 data and coefficients.** The 34-bit accumulator covers the worst-case sum (below 2^31) with margin.
- **Pipelining.** Registers after the pre-adders, the multipliers, each adder-tree level, and the rounding stage keep the critical path short. The multipliers are written so they can map to DSP48 blocks on the FPGA.
- **Rounding.** Add half an LSB and shift right by 15, then saturate to the signed 16-bit range.

Filter spec used for the demo: sampling rate 4 kHz, passband edge 400 Hz, stopband edge 800 Hz.

## Repository layout

```
fpga/
  rtl/            fir_symmetric.v, fir_top.v, uart_rx.v, uart_tx.v, seg7_msg.v
  sim/            tb_fir.v (core test), tb_top.v (UART bridge test)
  constraints/    nexys_a7.xdc
  python/         fir_fpga.py (host script + golden model), sample data files
asic/
  images/         layout, congestion, clock tree, IR-drop screenshots
  results/        6_final.gds
docs/             plots used in this README
```

## FPGA prototype (Nexys A7)

`fir_top.v` connects the filter to the PC over UART:

- 115200 baud, 8N1. Each sample is 2 bytes, big-endian, signed Q1.15. One filtered sample is returned per sample received.
- A 16-entry output FIFO sits between the filter and the UART transmitter, with a sticky overflow LED.
- The 7-segment display shows status: idle, running, processing (delay line full), and PASS/FAIL.
- Two 16-bit frames are reserved as commands: `0x8000` (verification PASS) and `0x8001` (verification FAIL). They are not treated as samples.

### Verification

- `tb_fir.v` checks the impulse response against the coefficients, then random data and positive/negative steps (saturation) against a direct-form 31-tap behavioural model.
- `tb_top.v` tests the UART bridge end to end with a fast baud rate.
- `fir_fpga.py` generates a 50/150/300 Hz signal plus a 1 kHz tone and random noise, quantizes it to Q1.15, streams it over UART, and compares the returned samples with a bit-exact software model. It also reports SNR before and after filtering.

![Time domain](docs/fir_time_domain.png)
![Frequency domain](docs/fir_frequency_domain.png)

## How to run

**Core testbench** (any Verilog simulator, for example Vivado xsim or Icarus Verilog):

```bash
iverilog -o tb_fir fpga/rtl/fir_symmetric.v fpga/sim/tb_fir.v && vvp tb_fir
```

**Golden model only (no board):**

```bash
pip install numpy matplotlib pyserial
python fpga/python/fir_fpga.py --simulate
```

**On the board:** build the bitstream in Vivado with the files in `fpga/rtl` and `fpga/constraints`, program the Nexys A7, then run:

```bash
python fpga/python/fir_fpga.py --port COM5      # Linux: /dev/ttyUSB1
```

## ASIC flow (OpenROAD, SKY130)

Only the filter core (`fir_symmetric`) goes through the ASIC flow. The UART bridge and display logic are FPGA-only.

Stages: synthesis, floorplan, placement, clock-tree synthesis, routing, and final GDS export.

![Final layout](asic/images/final_all.png)
![IR drop](asic/images/final_ir_drop.png)
![Congestion](asic/images/final_congestion.png)

Observations:

- Multipliers are synthesized into half-adder/full-adder logic (1,772 half adders and 682 full adders), since an ASIC has no DSP blocks.
- The placed cells occupy only part of the die, with the upper-left region empty, so a tighter floorplan would reduce area.

## Future work

- Explore higher clock frequency by profiling the critical path and adding pipeline registers.
- Replace the generic multipliers with shift-add (CSD) logic, since the coefficients are constants.
- Tune floorplan utilization and placement density to reduce die area.
- Add a more thorough randomized verification environment.

## License

MIT

# Resource-shared FPGA MEKF for spacecraft attitude estimation

This repository contains the standalone VHDL core accompanying **Hardware-Aware Resource-Shared FPGA Architecture for Spacecraft Attitude Estimation Using MEKF**, a manuscript by Emre Sayin and Ismail Bayezit in preparation for *Aerospace*. The core propagates a quaternion, estimates three gyroscope-bias components and maintains the full 6 × 6 local error covariance. Each completed update can supply the state for the next.

A single-issue controller schedules 1,524 instructions on one shared arithmetic datapath. Four DSP48E1 primitives implement its multiplier. The same datapath executes covariance prediction, the structured LDLᵀ innovation solve, the Joseph update, squared norms and component scaling. A separate sequential integer unit computes reciprocal square roots. Block RAM holds the program and working data between operations. The target is the **XC7Z020CLG400-1** on the Arty Z7-20. The standalone synthesis and timing results use **Vivado 2023.1**.

## Repository contents

| Location | Contents |
|---|---|
| `rtl/` | `mekf_full_core.vhd` (top and controller), `mekf_arithmetic.vhd`, `mekf_rsqrt_exact.vhd` and `mekf_fixed_pkg.vhd` |
| `microcode/` | Synthesizable `mekf_program_pkg.vhd`, portable schedule compiler and its topology and fixed-point configuration |
| `constraints/` | Standalone module clock, interface timing budget and assumed upstream clock site |
| `scripts/` | Vivado project and batch build Tcl, shell launcher for the XSim testbench |
| `tb/` | Original self-checking VHDL testbench and a short deterministic set of input, expected output, probe and control vectors |
| `docs/` | Core interface, ROM format, verification results and SHA-256 inventory |

## Build

Use a Linux shell with Vivado 2023.1 and its XSim executables on PATH. Install 7 Series device support and configure the normal Vivado runtime and license. The optional ROM check uses Python 3.8 or later with the standard library. All commands below start at the repository root. The provided ROM is ready for synthesis.

```sh
# Optional: regenerate the ROM in memory and compare it with the bundled VHDL.
python3 microcode/build_schedule.py

# Generate a persistent source project for inspection in Vivado.
mkdir -p build/gui
(cd build/gui && vivado -mode batch -source ../../scripts/vivado.tcl -tclargs project)
# Open build/gui/project/mekf_full_core.xpr in Vivado.

# Reproduce the manuscript's standalone out-of-context batch flow.
mkdir -p build/route
(cd build/route && vivado -mode batch -source ../../scripts/vivado.tcl -tclargs route)
```

Use a fresh build directory for each invocation. Use `synth` in place of `route` to stop after synthesis. The batch flow writes utilization and timing reports and checkpoints in the build directory. Its top-level entity is **`mekf_full_core`**. The 10 ns clock, 0.100 ns uncertainty, 2 ns I/O budgets and assumed upstream BUFG site describe the standalone timing model. A board design requires its own clocking, integration and constraints.

## Run the self-checking RTL test

```sh
bash scripts/test.sh
```

The launcher compiles VHDL-2008, elaborates the complete core and runs the test in a fresh directory under `build/`. The bench checks reset, handshakes, fault flags, cycle counts, intermediate words and all 43 output words per update. Success ends with a coverage summary and `PASS`. A short sequence of 22 updates includes one external initialization and 21 feedback updates. Expected integers come from the corrected fixed-point reference. [Interface and vector formats](docs/architecture.md)

## Hardware results and verification scope

| Manuscript result, standalone core | LUT | FF | DSP48E1 | RAMB36E1 |
|---|---:|---:|---:|---:|
| Synthesis | 2,685 | 1,276 | 4 | 6 |
| Routed | 2,661 | 1,278 | 4 | 6 |

The nominal recurrent update takes 27,378 clocks, or 273.8 µs at 100 MHz. The computation fits within the tested 10 ms estimator interval. Host communication and loading/readback have separate timing. The earlier 51.2% LUT reduction refers to a storage comparison between two earlier implementations of the original arithmetic, which traded LUTs for BRAM.

The paper reports a physical FPGA-in-the-loop (FIL) run of 10,001 updates, with 430,043 matching state words and 1,450,145 checked protocol responses. The public test exercises standalone RTL. The full MATLAB/Simulink models, physical FIL records and transport wrapper are excluded. The full FIL system has unresolved reset and FIFO clock-domain crossings. Flight qualification and statistical calibration of the estimator's uncertainty remain open. Results reproduced specifically from this package are listed in the [verification report](docs/verification.md).

## Citation

This repository accompanies the following manuscript:

**Sayin, E.; Bayezit, I.**
*Hardware-Aware Resource-Shared FPGA Architecture for Spacecraft Attitude Estimation Using MEKF.*
Manuscript in preparation.

If you use this FPGA implementation in your research, please cite the
software using the information provided in [CITATION.cff](CITATION.cff).

The manuscript's publication details and DOI will be added once available.

## License

This project is licensed under the **BSD 3-Clause License**.

See the [LICENSE](LICENSE) file for the full license terms.

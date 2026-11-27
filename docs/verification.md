# Standalone release verification

The checks below were run on 27 November 2026 with a local copy of the release isolated from the development tree. Synthesis, route and XSim used Vivado 2023.1 (Linux build 3865809) and part `xc7z020clg400-1`. On the validation host the Vivado-supplied `libtinfo.so.5` compatibility library was added to the tool's library search path. Users need a working local Vivado installation.

## Source identity and ROM

* The five synthesizable VHDL files matched the archived standalone synthesis source hashes, the sources staged for the continuous RTL regression and the DUT files used by the physical FIL build. The original routed run's input checkpoint matched the original standalone synthesis checkpoint by SHA-256. The testbench and clock/interface constraints were also checked against their original run inputs.
* The initial memory implementation and its BRAM-optimized successor share the same original ROM and arithmetic. The released core uses the BRAM organization with a subsequent normalization correction. Eight instruction words change format metadata relative to the earlier program. Two select magnetic F24 results and six change the fraction length of the factors consumed by component multiplication. The arithmetic unit and fixed-point package are identical across this correction. Earlier variants are excluded.
* The portable compiler regenerated the complete VHDL ROM package byte for byte, including the address map and unused-row default. All 1,524 decoded instructions also matched the original instruction sequence, field by field. The ROM package SHA-256 is `11255925d0e5c1cf61105388fac748e328f7bfe126f51ae06d6a3b18aad15449`. The compiler needs only the included topology and formats. The synthesizer needs only the supplied VHDL and XDC files.

## Executed RTL test

XSim compiled all five design files and the original testbench, elaborated `tb_full_mekf` and completed with `ALL_FULL_MEKF_TESTS_PASS`.

| Testbench observation | Result |
|---|---:|
| Complete updates | 22 |
| Recurrent updates following external initialization | 21 |
| Verified output words | 946 |
| Verified intermediate words | 34,210 |
| External-start compute cycles | 27,292 |
| Recurrent compute cycles | 27,378 |
| Output or intermediate mismatches | 0 |

The test uses the first 22 samples of the original 100 Hz trajectory (0.00–0.21 s, inclusive). Magnetic corrections are enabled at sample indices 0, 10 and 20. All 946 expected outputs matched the stored-integer quaternion, bias and covariance exports and the corresponding decoded physical comparison rows, by update index, word address and integer value. The board records are historical. The release test itself ran in XSim. Its additional protocol checks cover reset during execution, incomplete packets, feedback before initialization, read response validity and acknowledgment of completed updates.

## Executed Vivado builds

The batch `route` flow completed synthesis, placement, physical optimization and routing. The source project was also created, reopened and run through `route_design`. Both flows used the standalone constraints. The following figures come from the batch utilization reports and the design timing summary.

| Measurement | Manuscript record | Package rebuild |
|---|---:|---:|
| Synthesized LUT / FF | 2,685 / 1,276 | 2,685 / 1,276 |
| Synthesized DSP48E1 / RAMB36E1 | 4 / 6 | 4 / 6 |
| Routed LUT / FF | 2,661 / 1,278 | 2,661 / 1,278 |
| Routed DSP48E1 / RAMB36E1 | 4 / 6 | 4 / 6 |
| Routed worst setup slack | +0.413 ns | +0.413 ns |
| Routed worst hold slack | +0.037 ns | +0.037 ns |

The batch router reported 3,728 fully routed nets and zero nets with routing errors. The routed timing report counted zero unconstrained internal endpoints. The standalone DRC reported ten warnings: three DPIP-1, four DPOP-1, two DPOP-2 and one ZPS7-1. These concern DSP pipelining and the standalone Zynq module's absent PS7 block. The router also warned about missing partition-pin locations. The reported margins describe the constrained module, with representative I/O delays. Board pin placement, transport timing and end-to-end service require integration-specific evidence.

## Scope and intentionally excluded materials

The verification archive for the paper records 10,001 consecutive physical updates, 430,043 exact output-word comparisons and 1,450,145 checked command responses. The complete FIL integration still reports 69 unsafe and 493 unknown CDC endpoints, including reset and FIFO-related paths. This release covers the single-clock estimator. The physical experiment and synthesized-functional tests were not repeated for packaging.

The distribution omits the MATLAB/Simulink models and scripts, complete reference trajectories, full FIL logs, communication wrapper and vendor IP, generated netlists, waveforms, bitstreams, project state, run directories, checkpoints, manuscript drafts and development history. Vivado, XSim and their libraries must be obtained separately. No third-party HDL or vendor-generated IP was selected for inclusion. License and public redistribution approval remain author decisions.

For a byte-level inventory of the distributed files other than the checksum list itself, run `sha256sum -c docs/SHA256SUMS` from the repository root.

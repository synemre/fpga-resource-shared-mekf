# Core interface and microprogram

The VHDL-2008 compilation order is fixed-point package, program package, shared arithmetic unit, reciprocal-square-root unit, then top. The top implements the controller, registered ROM and working RAM, packet bookkeeping and feedback copy. The RTL uses the IEEE libraries and has no separate memory IP or initialization-file dependency.

## Transaction

Drive the synchronous active-high reset before the first packet. In loading state, a rising edge with both `input_valid` and `input_ready` asserted accepts one addressed 32-bit word. For external initialization, write all addresses 0–98. For recurrent operation, write the 56 nonstate words and assert `start_feedback`. With input loading complete, issue `start_valid` when `start_ready` is high. The core copies the 43 previous outputs into their state input positions on a feedback start.

| Input address | Content | Fraction bits |
|---|---|---:|
| 0–2 | Measured angular rate | 24 |
| 3–5 | Previous gyro bias | 26 |
| 6–9 | Previous quaternion, scalar first | 28 |
| 10–45 | Previous 6 × 6 covariance | 21 |
| 46 | Sample interval | 24 |
| 47–82 | 6 × 6 discrete process weight | 21 |
| 83–85 | Measured magnetic vector, mT | 24 |
| 86–88 | Reference magnetic vector, mT | 24 |
| 89–97 | 3 × 3 measurement weight | 21 |
| 98 | Magnetic update enable, 0 or 1 | 0 |

All numeric packet fields except the enable are signed two's-complement. Matrices are column-major. After `done`, keep `done_ready` low during readback. With `read_debug=0`, request an output address when `read_ready` is high and sample on `read_data_valid`. Addresses 0–3 return quaternion components (F28), 4–6 return gyro bias (F26), and 7–42 return covariance (F21). With `read_debug=1`, the same port reads an assigned working-memory address. Assert `done_ready` to release the packet. Reset invalidates feedback state. Fault bit 0 indicates a zero squared norm, and bit 1 indicates a nonpositive scalar reciprocal input.

## ROM and arithmetic

The program package holds 1,524 populated 128-bit words and a 43-entry output map. Unused rows of the 2,048-deep ROM are zero. The working store has 846 assigned word addresses. Four RAMB36E1 primitives hold the synthesized instruction store and two hold working memory in the reported core. The controller issues instructions sequentially. Registers capture operands from memory and the selected unit returns its result through a common write port.

| Instruction bits (inclusive) | Contents |
|---|---|
| 31:0 | Immediate value |
| 42:32, 53:43, 64:54, 75:65 | Operand A, operand B, accumulator and destination addresses |
| 80:76, 85:81, 90:86 | A, B and result fractional lengths |
| 91, 92, 93 | A, B and result signedness |
| 94, 95 | Subtraction and floor-rounding selections |
| 97:96, 99:98 | Operation within instruction class, instruction class |
| 127:100 | Zero in the released program |

Class 0 selects arithmetic, class 1 scalar reciprocal square root, class 2 pivot reciprocal preparation or rescaling, and class 3 literal or conditional selection. Scalar pivot reciprocals use Newton steps on the shared arithmetic unit. For normalization the arithmetic unit forms the squared norm and scales individual components. The separate sequential unit accepts an unsigned 32-bit squared norm with 24 fractional bits. Its magnetic result uses 24 fractional bits and its quaternion result uses 28. The archived ROM selects F24 at addresses 246 and 630, and F28 at 207 and 1473 (zero-based). The fixed-point package implements scaling, truncation toward zero or floor, and result saturation.

The portable compiler retains the original instruction-selection, address-allocation and packing logic. Its JSON input contains the numerical topology and ordered signal formats. Signal order matters for address allocation. Sample trajectories and golden words are separate from program generation. To export both the rebuilt VHDL package and the decoded instruction list to a new directory, run:

```sh
python3 microcode/build_schedule.py --output-dir build/regenerated
```

## Test vectors

Each row of `inputs.txt` is a complete 99-word input snapshot in hexadecimal. On a feedback update, the bench skips the 43 external state fields. Each row of `outputs.txt` contains 43 reference words. Each row of `checks.txt` contains decimal address / hexadecimal value pairs for intermediate comparisons. Aliases may refer to the same physical address. The first row of `controls.txt` declares total updates, expected probes and feedback updates. Subsequent rows specify feedback mode, expected compute cycles, probe count and expected fault bits. The clock period in the bench is 10 ns.

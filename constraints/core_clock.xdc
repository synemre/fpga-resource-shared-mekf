create_clock -name core_clock -period 10.000 [get_ports clk]
set_clock_uncertainty 0.100 [get_clocks core_clock]
# Representative synchronous core-interface budget, not board-pin constraints.
set_input_delay 2.000 -clock core_clock [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 2.000 -clock core_clock [all_outputs]

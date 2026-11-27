#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$root/build"
work=$(mktemp -d "$root/build/xsim.XXXXXXXX")
cd "$work"
ln -s "$root/tb/vectors" vectors
xvhdl --2008 "$root/rtl/mekf_fixed_pkg.vhd" "$root/microcode/mekf_program_pkg.vhd" \
    "$root/rtl/mekf_arithmetic.vhd" "$root/rtl/mekf_rsqrt_exact.vhd" \
    "$root/rtl/mekf_full_core.vhd" "$root/tb/tb_full_mekf.vhd"
xelab work.tb_full_mekf -s mekf_snapshot --debug off --O3
xsim mekf_snapshot --runall --onerror quit --onfinish quit
grep -qx PASS simulation_pass.txt
cat simulation_pass.txt

# Run in a fresh build directory. The repository may be anywhere on disk.
if {$argc != 1 || [lindex $argv 0] ni {project synth route}} {
    error "Expected one argument: project, synth or route"
}
set mode [lindex $argv 0]
set root [file dirname [file dirname [file normalize [info script]]]]
set top mekf_full_core
set part xc7z020clg400-1
set sources {}
foreach f {rtl/mekf_fixed_pkg.vhd microcode/mekf_program_pkg.vhd rtl/mekf_arithmetic.vhd rtl/mekf_rsqrt_exact.vhd rtl/mekf_full_core.vhd} {
    lappend sources [file join $root $f]
}
set timing [file join $root constraints core_clock.xdc]
set clock_site [file join $root constraints core_clock_site.xdc]

if {$mode eq "project"} {
    create_project $top project -part $part
    add_files -norecurse $sources
    set_property file_type {VHDL 2008} [get_files *.vhd]
    set_property top $top [current_fileset]
    add_files -fileset constrs_1 -norecurse [list $timing $clock_site]
    set_property USED_IN_SYNTHESIS false [get_files $clock_site]
    set_property -dict [list {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} {-mode out_of_context}] [get_runs synth_1]
    foreach stage {PLACE_DESIGN PHYS_OPT_DESIGN ROUTE_DESIGN} {
        set_property STEPS.${stage}.ARGS.DIRECTIVE Explore [get_runs impl_1]
    }
    set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
    update_compile_order -fileset sources_1
    close_project
    return
}

# Match the paper's batch OOC flow, including the synthesis/implementation boundary.
set_param general.maxThreads 2
create_project -in_memory -part $part
foreach f $sources {read_vhdl -vhdl2008 $f}
read_xdc $timing
synth_design -top $top -part $part -mode out_of_context
report_utilization -file utilization_synth.rpt
report_utilization -hierarchical -file hierarchy_synth.rpt
report_timing_summary -delay_type min_max -file timing_synth.rpt
write_checkpoint core_synth.dcp
close_project
if {$mode eq "route"} {
    set_param general.maxThreads 6
    open_checkpoint core_synth.dcp
    read_xdc $clock_site
    opt_design
    place_design -directive Explore
    phys_opt_design -directive Explore
    route_design -directive Explore
    write_checkpoint core_routed.dcp
    report_route_status -file route_status.rpt
    report_utilization -file utilization_routed.rpt
    report_timing_summary -delay_type min_max -report_unconstrained -file timing_routed.rpt
    report_drc -file drc_routed.rpt
    close_design
}

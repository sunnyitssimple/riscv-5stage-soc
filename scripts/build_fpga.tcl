# =============================================================================
# Non-Project Vivado Build Script for riscv-soc (Digilent Basys 3)
# Usage: vivado -mode batch -nolog -nojournal -source scripts/build_fpga.tcl
# =============================================================================

set part     "xc7a35tcpg236-1"
set top_mod  "fpga_top"

set repo_dir [file normalize "."]
set out_dir  [file join $repo_dir "build" "fpga"]
set rpt_dir  [file join $repo_dir "reports" "fpga"]
set inc_dir  [file join $repo_dir "rtl" "core"]

set imem_hex [file join $repo_dir "build" "sw" "fpga_demo" "fpga_demo_imem.hex"]
set dmem_hex [file join $repo_dir "build" "sw" "fpga_demo" "fpga_demo_dmem.hex"]

if {![file exists $imem_hex] || ![file exists $dmem_hex]} {
    puts "ERROR: Firmware hex files not found!"
    puts "  Expected: $imem_hex"
    puts "  Expected: $dmem_hex"
    puts "  Run in WSL first: ./scripts/build_sw.sh build/sw/fpga_demo fpga_demo sw/kernel/fpga_demo.S"
    exit 1
}

file mkdir $out_dir
file mkdir $rpt_dir

puts "=== \[1/6\] Reading SystemVerilog RTL and Basys 3 Constraints ==="
set rtl_files [list \
    [file join $repo_dir "rtl" "core"   "imm_gen.sv"] \
    [file join $repo_dir "rtl" "core"   "decoder.sv"] \
    [file join $repo_dir "rtl" "core"   "regfile.sv"] \
    [file join $repo_dir "rtl" "core"   "alu.sv"] \
    [file join $repo_dir "rtl" "core"   "branch_unit.sv"] \
    [file join $repo_dir "rtl" "core"   "forwarding_unit.sv"] \
    [file join $repo_dir "rtl" "core"   "hazard_unit.sv"] \
    [file join $repo_dir "rtl" "core"   "lsu.sv"] \
    [file join $repo_dir "rtl" "core"   "csr_file.sv"] \
    [file join $repo_dir "rtl" "core"   "trap_controller.sv"] \
    [file join $repo_dir "rtl" "core"   "riscv_core.sv"] \
    [file join $repo_dir "rtl" "periph" "clint.sv"] \
    [file join $repo_dir "rtl" "periph" "uart.sv"] \
    [file join $repo_dir "rtl" "periph" "gpio.sv"] \
    [file join $repo_dir "rtl" "soc"    "imem.sv"] \
    [file join $repo_dir "rtl" "soc"    "dmem.sv"] \
    [file join $repo_dir "rtl" "soc"    "bus_interconnect.sv"] \
    [file join $repo_dir "rtl" "soc"    "soc_top.sv"] \
    [file join $repo_dir "rtl" "soc"    "fpga_top.sv"] \
]

foreach f $rtl_files {
    read_verilog -sv $f
}
read_xdc [file join $repo_dir "constraints" "basys3.xdc"]

puts "=== \[2/6\] Running Synthesis (Part: $part, Top: $top_mod) ==="
synth_design \
    -top $top_mod \
    -part $part \
    -include_dirs [list $inc_dir] \
    -generic "IMEM_INIT=\"$imem_hex\"" \
    -generic "DMEM_INIT=\"$dmem_hex\""

write_checkpoint -force [file join $out_dir "post_synth.dcp"]
report_utilization -file [file join $rpt_dir "post_synth_util.rpt"]

puts "=== \[3/6\] Running Optimization and Placement ==="
opt_design
place_design
phys_opt_design
write_checkpoint -force [file join $out_dir "post_place.dcp"]

puts "=== \[4/6\] Running Routing and Post-Route Optimization ==="
route_design
phys_opt_design -directive Explore
write_checkpoint -force [file join $out_dir "post_route.dcp"]

puts "=== \[5/6\] Generating Utilization, Timing, Power, and DRC Reports ==="
report_utilization               -file [file join $rpt_dir "utilization.rpt"]
report_utilization -hierarchical -file [file join $rpt_dir "utilization_hier.rpt"]
report_timing_summary -delay_type min_max -report_unconstrained -check_timing_verbose \
                      -max_paths 10 -input_pins \
                      -file [file join $rpt_dir "timing_summary.rpt"]
report_timing -max_paths 5 -sort_by slack -input_pins \
              -file [file join $rpt_dir "critical_paths.rpt"]
report_clock_utilization         -file [file join $rpt_dir "clock_util.rpt"]
report_power                     -file [file join $rpt_dir "power.rpt"]
report_drc                       -file [file join $rpt_dir "drc.rpt"]

puts "=== \[6/6\] Writing Bitstream ==="
write_bitstream -force [file join $out_dir "riscv_soc_basys3.bit"]

# Print quick terminal summary
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "============================================================"
puts "VIVADO BUILD COMPLETE"
puts "  Bitstream : [file join $out_dir riscv_soc_basys3.bit]"
puts "  Reports   : $rpt_dir"
puts "  Setup WNS : $wns ns"
puts "  Hold  WHS : $whs ns"
puts "============================================================"

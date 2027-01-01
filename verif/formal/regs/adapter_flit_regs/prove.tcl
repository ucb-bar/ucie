# Error may occur at any time, so the logic that detects it is cut
foreach error {
  error retry_crcError retry_lostPlace retry_badNumber retry_events_timedOut
  retry_events_badAck retry_events_bufferError injection_busy parity_errors
} { stopat dut.d2dMainband.io_state_flit_$error }
stopat dut.retry.io_ackTimeout dut.linkManager.parity.io_nakReceived

# Parity runs on one side alone only after a complete negotiation with the
# remote. The content of the parity bits is proven in adapter_flit_gates.
stopat dut.linkManager.parity.io_mainband_tx
stopat dut.linkManager.parity.io_mainband_rx

# Otherwise some engines would start extra jobs
set_proofgrid_per_engine_max_jobs 1
# Source flops of the parity log and the correctable errors. Their names change
# with the build, so they are found by what drives them. Each equals the
# checker's value from the first edge on, also during every reset. None of these
# asserts has a clock, as nothing bounds how long one of the three stays idle,
# and a proof in steps would otherwise start where they don't hold.
set file [open $elab_dir/rtl/ClockSinkDomain.sv]
set regs [read $file]
close $file
foreach {name sets value} {
  log_low {linkParity_laneErrors\[31:0\]} {== u_fv.log_owed[31:0]}
  log_high {linkParity_laneErrors\[63:32\]} {== u_fv.log_owed[63:32]}
  correctable {adapterMerged_corrErrSet_4} {[u_fv.PARITY_ERROR] ==
    u_fv.parity_owed}
} {
  regexp "\n *(reg_\\d+) <=\[^;\]*$sets" $regs all flop
  assert -name inv_afg_$name \
    "u_reset.started |-> regTop.$flop $value"
}
# Link width at the time of the errors, which determines the Lane of each
assert -name inv_afg_reset {u_reset.started && u_reset.clocked |->
  u_fv.controller_rst}
assert -name inv_afg_lanes {u_reset.started &&
  (!dut.reset || u_reset.clocked) |-> dut.lanes_r == u_fv.last_lanes}
source $verif_root/formal/flow/in_steps.tcl
in_steps [get_property_list -include {name *inv_afg_* type assert}] 4
prove -with_proven -property *inv_afg_* -engine_mode {Hp N Bm} -time_limit 20m
prove -with_proven -property [get_property_list -include {type assert}] \
  -engine_mode {Hp N Bm AM} -time_limit 80m
# Result of the exchange is reachable only after all of its messages
source $verif_root/formal/flow/reach.tcl
set init dut.linkManager.initSM
reach exchange *assert_flit_regs_negotiated_format_logged* \
  {{bus_a_bits_opcode == 3'd4} {dom_rst || !u_fv.flit_error}} 10m \
  [list "rdi_plStateSts == 4'd1" "$init.stateReg == 3'd1" \
    "$init.stateReg == 3'd2" \
    "$init.stateReg == 3'd2 && $init.advCapSentFlag" \
    "$init.stateReg == 3'd2 && $init.advCapSentFlag && $init.advCapRcvdFlag" \
    "$init.resolvedReg" "$init.stateReg >= 3'd3" {u_fv.exchange_done}]
prove -property [get_property_list -include {type cover}] \
  -engine_mode {Hp Ht B N} -time_limit 40m

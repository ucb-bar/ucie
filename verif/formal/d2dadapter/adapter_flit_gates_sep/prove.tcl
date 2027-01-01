# Mainband outputs that the gate control uses. The mainband has its own target.
stopat dut.d2dMainband.io_state_txGateCmd
stopat dut.d2dMainband.io_state_txGateSettled
stopat dut.d2dMainband.io_state_txSinkCmd
stopat dut.d2dMainband.io_state_txSinkSettled
stopat dut.d2dMainband.io_state_txAnswered
stopat dut.d2dMainband.io_state_txAskShut
stopat dut.d2dMainband.io_state_rxShut
stopat dut.d2dMainband.io_state_flit_ready
stopat dut.d2dMainband.io_state_flit_error
stopat dut.d2dMainband.io_state_flit_retry_quiet
stopat dut.d2dMainband.io_state_flit_retry_waitsForAck
stopat dut.d2dMainband.io_state_flit_retry_events_timedOut
stopat dut.d2dMainband.io_state_flit_retry_events_outOfTries
stopat dut.d2dMainband.io_state_flit_retry_events_handshakeFailed
stopat dut.d2dMainband.io_state_flit_retry_events_badAck
stopat dut.d2dMainband.io_state_flit_retry_events_bufferError
stopat dut.d2dMainband.io_state_flit_retry_events_answered
stopat dut.d2dMainband.io_state_flit_retry_crcError
stopat dut.d2dMainband.io_state_flit_retry_lostPlace
stopat dut.d2dMainband.io_state_flit_retry_lostWord
stopat dut.d2dMainband.io_state_flit_retry_badNumber
stopat dut.d2dMainband.io_state_flit_parity_control_follows
stopat dut.d2dMainband.io_state_flit_parity_errors
# Some engines would otherwise start more jobs
set_proofgrid_per_engine_max_jobs 1
# Rules depend on the relation between the states and the gates
source $verif_root/formal/flow/in_steps.tcl
# Model of the stall synchronizer keeps the same copies as the proof helpers
if {"dut.rdiStallReq_REG" in $freed} {
  set m dut.u_skew_rdiStallReq_REG
  assert -name tie_stall \
    "$m.d1 == u_inv.stall_new && $m.d2 == u_inv.stall_old && !$m.g1"
} else {
  assert -name tie_stall {dut.rdiStallReq_REG == u_inv.stall_new}
}
in_steps [get_property_list -include {type assert}] 3
# These need the other rules first, and then only this engine proves them
prove -property [get_property_list \
  -include {name {*.assert_flit_gates_rx_gate_opens_in_time
      *.assert_flit_gates_parity_errors_logged_by_lane}}] \
  -with_proven -engine_mode {N} -time_limit 20m
prove -property {.*u_fv.*} -regexp -with_proven -engine_mode {Hp Ht Bm} \
  -time_limit 80m
# This rule has its own proof, and no other one converges
source $verif_root/formal/d2dadapter/adapter_flit_gates/ack_goes.tcl
set late *assert_rdi_stall_ack_released_eventually
prove -property [get_property_list -include {type assert} \
  -exclude [list name $late]] \
  -with_proven -engine_mode {Hp Ht Bm} -time_limit 80m

# Two covers are too deep for a search from reset and are reached in steps
prove -property [get_property_list -include {type cover} -exclude {name
  {*assert_fdi_state_linkerror_held_while_requested*
    *assert_flit_gates_inv_no_parity_message_in_linkerror_after_reset:precondition*}}] \
  -with_proven -engine_mode {Hp Ht Bm} -time_limit 40m
source $target_dir/leaves_linkerror.tcl
set open {}
foreach p [get_property_list -include {type cover}] {
  if {[get_status $p] in {undetermined unprocessed} && \
      ![info exists result_task($p)]} { lappend open $p }
}
if {[llength $open]} {
  prove -property $open -engine_mode {Ht B} -time_limit 80m
}

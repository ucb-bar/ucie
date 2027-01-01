# Mainband outputs that the gate control uses. The mainband has its own target.
foreach pin {
  txGateCmd txGateSettled txSinkCmd txSinkSettled txAnswered txAskShut rxShut
  flit_ready flit_error flit_retry_quiet flit_retry_waitsForAck
  flit_retry_events_timedOut flit_retry_events_outOfTries
  flit_retry_events_handshakeFailed flit_retry_events_badAck
  flit_retry_events_bufferError flit_retry_events_answered
  flit_retry_crcError flit_retry_lostPlace flit_retry_lostWord
  flit_retry_badNumber
  flit_parity_control_follows flit_parity_errors
} { stopat dut.d2dMainband.io_state_$pin }
# Some engines would otherwise start more jobs
set_proofgrid_per_engine_max_jobs 1
source $verif_root/formal/flow/in_steps.tcl
in_steps [get_property_list -include {type assert}] 3
# These need the other rules first, and then only this engine proves them
prove -property [get_property_list \
  -include {name {*.assert_flit_gates_rx_gate_opens_in_time
      *.assert_flit_gates_parity_errors_logged_by_lane}}] \
  -with_proven -engine_mode {N} -time_limit 20m
# This rule has its own proof, and no other one converges
source $verif_root/formal/d2dadapter/adapter_flit_gates/ack_goes.tcl
set late *assert_rdi_stall_ack_released_eventually
prove -property [get_property_list -include {type assert} \
  -exclude [list name $late]] \
  -with_proven -engine_mode {Hp Ht Bm} -time_limit 80m
prove -property [get_property_list -include {type cover}] \
  -with_proven -engine_mode {Hp Ht Bm} -time_limit 40m
source $verif_root/formal/d2dadapter/adapter_flit_gates/leaves_linkerror.tcl
prove -property [get_property_list -include {type cover status undetermined}] \
  -engine_mode {Ht B} -time_limit 80m

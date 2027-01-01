# Assumes of the neighbors that the unbounded waits need are disabled first,
# as the other rules hold without them. Only the assume that no training starts
# in a down state stays enabled, for the outputs of RDI as it leaves one.
set wait_assumes [concat \
  [get_property_list -include {type assume name *u_waits.*}] \
  [get_property_list -include {type assume name *assume_rdi_stall_ack_released_eventually}]]
foreach p $wait_assumes {
  if {![string match *assume_rdi_waits_down_holds $p]} { assume -disable $p }
}

# Every timer compares its count with a free 24 bit setting, which no engine can
# reach by counting. So the checker's own counts are first tied to the design's,
# and the rules follow from those ties at any setting.
set ck {@(posedge clk) disable iff (rst)}
set stall dut.stallRequester
set clkreq dut.clockRequester
set req dut.rdiStateMachine.requester
assert -name h_stall "$ck $stall.currentState inside {2'd1, 2'd3} |->
  $stall.io_ctrl_timedOut_cycles == u_fv.stall_open_cycles"
assert -name h_clk "$ck $clkreq.waitingOnPeer |->
  $clkreq.timedOut_cycles == u_fv.clk_open_cycles"
assert -name h_le "$ck
  dut.rdiStateMachine.linkErrorResidencyDone_cycles == u_fv.linkerror_cycles"
assert -name h_req "$ck $req.requestExpired_cycles != 0 |->
  u_fv.req_sent && $req.requestExpired_cycles <= u_fv.cycles_since_req"
# Down request that is still pending, before the cycle in which RDI's move
# ends it
set waiting "u_fv.resp_awaited && u_fv.resp_wait_cycles != 0 && rdi_plStateSts != 4'ha &&
  !u_fv.link_down && !u_fv.linkerror_pending"
assert -name h_hs "$ck $waiting |->
  $req.requestExpired_cycles >= u_fv.resp_wait_cycles - 1"
# Pending LinkError in Active ends only in LinkError, and until then the down
# request is the outstanding one
assert -name h_le_end "$ck u_fv.state_entered && u_fv.linkerror_pending |->
  rdi_plStateSts == 4'ha"
assert -name h_le_held "$ck dut.rdiStateMachine.linkErrorHeld |->
  u_fv.linkerror_pending"
assert -name h_hs_out "$ck $waiting |-> !u_fv.own_req_late && u_fv.own_req_pending &&
  u_fv.own_subcode == u_fv.awaited_subcode"
assert -name h_hs_age "$ck $waiting |-> u_fv.own_req_cycles >= {1'b0, u_fv.resp_wait_cycles}"
# Pending local request is the one that the requester holds, at the same age
# and never sent twice
set exch $req.sbMsgExchanger
set open "u_fv.own_req_pending && !u_fv.own_req_late && !u_fv.sideband_reset"
assert -name h_open "$ck $open |->
  $req.substateReg != 0 && $exch.msgSent && !$exch.msgReceived"
assert -name h_kind "$ck $open |-> $req.pendingKindReg ==
  (u_fv.own_subcode == 8'h01 ? 3'd1 : u_fv.own_subcode == 8'h04 ? 3'd2 :
   u_fv.own_subcode == 8'h08 ? 3'd3 : u_fv.own_subcode == 8'h09 ? 3'd4 :
   u_fv.own_subcode == 8'h0a ? 3'd5 : u_fv.own_subcode == 8'h0b ? 3'd6 : 3'd7)"
assert -name h_local_age "$ck $open && u_fv.own_subcode != 8'h0a |->
  {1'b0, $req.requestExpired_cycles} ==
  (u_fv.own_req_cycles > 25'h1000000 ? 25'hffffff : u_fv.own_req_cycles - 25'd1)"
assert -name h_next "$ck $req.linkErrorNext && !u_fv.sideband_reset |->
  $req.substateReg == 2'd2 && (u_fv.own_req_pending || $exch.msgReceived)"
assert -name h_next_late "$ck $req.linkErrorNext && !u_fv.sideband_reset |->
  !u_fv.own_req_late"
set rsp dut.rdiStateMachine.responder
# Responder only sends, so its receiving half stays idle
assert -name assert_rdi_ctrl_inv_responder_takes_none "$ck
  !$rsp.sbMsgExchanger.msgReceived && !$rsp.sbMsgExchanger.io_sbLaneIo_rx_ready"
assert -name h_remote "$ck $rsp.substateReg != 0 && !u_fv.sideband_reset |->
  u_fv.remote_req_busy || u_fv.remote_second_req_seen || u_fv.remote_linkerror_pending"
assert -name h_drain_age "$ck dut.draining |->
  dut.drainExpired_cycles == u_fv.drain_wait_cycles"
# Gate is idle as a drain begins, so it opens immediately
assert -name h_drain "$ck u_fv.linkerror_stall_unacked && !\$past(u_fv.linkerror_stall_unacked) |->
  ##\[0:3\] (trdyEnable || rdi_lpStallAck || rdi_plStateSts != 4'ha ||
           u_fv.timeout_enabled && handshakeTimeout < 24'd8)"
# The two waits of a PM request, 1 us for the response and 2 us before a retry
assert -name h_pm_open "$ck u_fv.remote_pm_pending |-> $rsp.substateReg != 0 &&
  $rsp.pendingKindReg inside {3'd2, 3'd3}"
set floor verif_cfg_pkg::PM_NAK_FLOOR
assert -name h_pm_age "$ck u_fv.remote_pm_pending |->
  $rsp.pmResponseCount == $floor - 1 ? u_fv.pm_pending_cycles >= $floor :
    u_fv.pm_pending_cycles == $rsp.pmResponseCount + 1"
assert -name h_pm_nak "$ck u_fv.pmnak_seen |-> u_fv.cycles_since_pmnak == 24'd1 ||
  ($req.pmRetryBlocked ? u_fv.cycles_since_pmnak >= $req.pmRetryCount + 2 :
     u_fv.cycles_since_pmnak >= verif_cfg_pkg::PM_RETRY_FLOOR)"
# Cause of LinkError is held until RDI has reached LinkError, and closes
# pl_trdy's gate in Active meanwhile
set act "rdi_plStateSts inside {4'h1, 4'h3}"
assert -name h_le_kept "$ck u_fv.linkerror_pending && rdi_plStateSts != 4'ha ##1
  rdi_plStateSts != 4'ha |-> dut.rdiStateMachine.linkErrorHeld"
assert -name h_le_shuts "$ck (u_fv.linkerror_pending && $act && trdyEnable &&
  trdyOpen) \[*3\] |-> 0"
assert -name h_le_stays_shut "$ck u_fv.linkerror_pending && $act && !trdyEnable |=>
  !trdyEnable || rdi_plStateSts == 4'ha"
# LinkError is signaled to the chip from the first clock of its cause
assert -name h_le_due "$ck u_fv.linkerror_cause |->
  dut.rdiStateMachine.io_linkErrorDue"
assert -name h_le_drop "$ck dut.rdiStateMachine.linkErrorHeld ||
  rdi_plStateSts == 4'ha |-> rxDrop"
# Down state counts as done only once the training has ended
assert -name h_down_done "$ck dut.rdiStateMachine.linkDownDone |->
  ltsmState inside {4'd0, 4'd7}"
prove -property [lsearch -all -inline -regexp \
  [get_property_list -include {type assert}] {^(<embedded>::)?h_}] \
  -time_limit 10m
# These helpers prove the LinkError rule in about a second, and without them it
# can stay unproven
prove -property [get_property_list \
  -include {type assert name *u_fv.assert_rdi_ctrl_linkerror_eventually}] \
  -with_proven -time_limit 10m
# Waits are proven next, in separate tasks, so no later step proves them
# again
source $target_dir/prove_waits.tcl
set last_exit [get_property_list \
  -include {type assert name *u_fv.assert_rdi_ctrl_down_state_exit_prompt}]
prove -property [get_property_list -include {type assert} \
  -exclude {name *u_fv.assert_rdi_ctrl_down_state_exit_prompt}] -with_proven -time_limit 30m

# Exit from LinkReset and Disabled waits for whatever the requester still
# has pending. So each of its states is tied to the local request on the pins,
# and its count to the checker's, and the rule closes only with these ties.
set down "rdi_plStateSts inside {4'h9, 4'hc}"
set due "(u_fv.linkerror_pending || u_fv.linkerror_cause || rdi_plStateSts == 4'ha)"
set kind $req.pendingKindReg
set unanswered "$req.substateReg != 0 && $kind != 3'd5 && $exch.msgSent &&
  !$exch.msgReceived"
assert -name d_idle "$ck ($req.substateReg == 0) == ($kind == 0)"
assert -name d_states "$ck $req.substateReg != 2'd3"
assert -name d_answer "$ck $req.substateReg == 2'd2 |->
  $exch.msgSent && $kind != 3'd5"
assert -name d_answered "$ck $req.substateReg == 2'd2 && $exch.msgReceived |=>
  $req.substateReg != 2'd2"
assert -name d_error "$ck $req.linkErrorNext ||
  $req.substateReg != 0 && $kind == 3'd5 |-> $due"
assert -name d_out "$ck $unanswered |-> u_fv.own_req_pending && u_fv.own_subcode ==
  ($kind == 3'd1 ? 8'h01 : $kind == 3'd2 ? 8'h04 : $kind == 3'd3 ? 8'h08 :
   $kind == 3'd4 ? 8'h09 : $kind == 3'd6 ? 8'h0b : 8'h0c)"
assert -name d_age "$ck $unanswered |-> {1'b0, $req.requestExpired_cycles} ==
  (u_fv.req_wait_cycles > 25'h1000000 ? 25'hffffff : u_fv.req_wait_cycles - 25'd1)"
assert -name d_over "$ck $unanswered && $req.substateReg == 2'd1 &&
  u_fv.req_wait_expired && !$req.completeLocally |=> $due || $req.substateReg == 0"
assert -name d_complete "$ck $down && $req.substateReg == 2'd1 &&
  $exch.msgReceived |-> $due || $req.io_completing"
assert -name d_disabled "$ck rdi_plStateSts == 4'hc &&
  $req.substateReg == 2'd1 |-> $kind == 3'd5"
assert -name d_linkreset "$ck rdi_plStateSts == 4'h9 &&
  $req.substateReg == 2'd1 |-> $kind inside {3'd5, 3'd7}"
assert -name d_reset "$ck $down && u_fv.down_reset_seen |->
  dut.rdiStateMachine.linkDownDone || dut.rdiStateMachine.io_internalReset"
prove -property [lsearch -all -inline -regexp \
  [get_property_list -include {type assert}] {^(<embedded>::)?d_}] \
  -with_proven -time_limit 20m
prove -property $last_exit -with_proven -time_limit 20m

# Response in Reset is as deep as the real wait. It is reached through
# waypoints, each one searched from the end of the previous trace, so every
# trace starts at reset. The first waypoint is the start of the wait, and the
# others divide it. The checker omits the other PM covers with the real waits,
# and with short waits a plain search reaches all of them.
set covers [get_property_list -include {type cover}]
proc walk {goals start waits count wait parts} {
  global ck covers
  set points [list $start]
  for {set i 1} {$i <= $parts} {incr i} {
    lappend points "$waits && u_fv.$count == $wait * $i / $parts - 20"
  }
  set last {}
  foreach point $points {
    set way way_[incr n]_[lindex $goals 0]
    cover -name $way "$ck $point"
    if {$last eq {}} {
      prove -property $way -time_limit 10m
    } else {
      prove -property $way -from $last -time_limit 10m
    }
    if {[get_status $way] ne "covered"} return
    set last $way
  }
  foreach goal $goals {
    set found [lsearch -all -inline -regexp $covers "\\.$goal\$"]
    prove -property $found -from $last -time_limit 10m
  }
}
if {[lsearch -regexp $covers {cover_rdi_ctrl_pm_answer_due$}] < 0} {
  walk {cover_rdi_ctrl_pm_answer_reset
      assert_rdi_ctrl_pm_answer_is_pmnak_after_floor:precondition1} \
    "u_fv.remote_pm_pending && u_fv.pm_pending_cycles == 9 && rdi_plStateSts == 4'h0" \
    "u_fv.remote_pm_pending && rdi_plStateSts == 4'h0" pm_pending_cycles $floor 8
}

prove -property $covers -with_proven -time_limit 30m

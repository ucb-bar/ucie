# Proofs of the waits with no fixed time, in separate tasks. They need an
# enabled handshake timeout and neighbors that make progress. prove.tcl disables
# those assumes outside these tasks.
proc wait_props {type} {
  return [get_property_list -include [list type $type name *u_waits.*]]
}
proc short {p} { return [regsub {.*(::|\.)} $p {}] }
proc in_task {p t} { return [regsub {^[^:]*::} $p "${t}::"] }
set wait_asserts [wait_props assert]
set wait_covers [concat [wait_props cover] [get_property_list \
  -include {type cover name *assume_rdi_stall_ack_released_eventually:precondition1}]]

# ----------------------------------------------------------------------------
# Timer proofs
# ----------------------------------------------------------------------------
# A 24 bit timer is too deep for any engine, and a wait needs only that it runs
# out. So each is shown to count every cycle of its wait, which makes it reach
# its top, and to stay 0 where a wait checks it before the wait has begun. The
# waits then use a timer that guarantees no more than that.
set ck {@(posedge clk) disable iff (rst || u_fv.rst_q)}
set req dut.rdiStateMachine.requester
set stalled "(sbLaneIo_rx_valid && sbLaneIo_rx_ready &&
  sbLaneIo_rx_bits_data\[4:0\] == 5'b10010 &&
  sbLaneIo_rx_bits_data\[21:14\] == 8'h02 &&
  sbLaneIo_rx_bits_data\[55:40\] == 16'hffff)"
# LinkError's own request has no answer to wait for
set out "($req.substateReg != 2'd0 && $req.sbMsgExchanger.msgSent &&
  !($req.substateReg == 2'd1 && $req.pendingKindReg == 3'd5))"
# Name, the count, when it runs, when it may be other than 0, what to cut
set timers [list \
  stall dut.stallRequester.io_ctrl_timedOut_cycles \
    "(rdi_plStallReq != rdi_lpStallAck)" 1 {rdi_plStallReq rdi_lpStallAck} \
  clock dut.clockRequester.timedOut_cycles \
    "(rdi_plClkReq != rdi_lpClkAck)" 1 {rdi_plClkReq rdi_lpClkAck} \
  linkerror dut.rdiStateMachine.linkErrorResidencyDone_cycles \
    "(rdi_plStateSts == 4'ha)" "(rdi_plStateSts == 4'ha)" rdi_plStateSts \
  request $req.requestExpired_cycles \
    "($out && !$req.requestOnTheWay && !$req.sbMsgExchanger.msgReceived &&
      !\$past($stalled))" $out \
    [list $req.substateReg $req.pendingKindReg $req.sbMsgExchanger.msgSent \
      $req.requestOnTheWay $req.sbMsgExchanger.msgReceived \
      sbLaneIo_rx_valid sbLaneIo_rx_ready] \
  drain dut.drainExpired_cycles dut.draining dut.draining dut.draining]
set width 24
# The two waits of a PM request, 1 us for the response and 2 us before a retry.
# Each ends at its own count, so the count is shifted to make that value all
# ones. A name, the count, its width, the shifted count, when it runs, what to
# cut.
set rsp dut.rdiStateMachine.responder
set answering "($rsp.substateReg != 0 &&
  $rsp.pendingKindReg inside {3'd2, 3'd3})"
set pm_waits {}
foreach {n count top run cuts} [list \
  retry $req.pmRetryCount verif_cfg_pkg::PM_RETRY_FLOOR \
    $req.pmRetryBlocked $req.pmRetryBlocked \
  answer $rsp.pmResponseCount verif_cfg_pkg::PM_NAK_FLOOR \
    $answering [list $rsp.substateReg $rsp.pendingKindReg]] {
  set bits [get_signal_info $count -width]
  lappend pm_waits $n $count $bits \
    "$bits'($count + [expr {2 ** $bits}] - $top)" $run $cuts
}

proc counts {run count} {
  return "$run && \$past($run) |-> $count ==
    (\$past($count) == '1 ? \$past($count) : \$past($count) + 1'b1)"
}
proc rests {out count} { return "!\$past($out) |-> $count == '0" }
# Low bits are all ones, whatever the others are
proc filled {count bits width} {
  return "(($count | $width'd[expr {2 ** $width - 2 ** $bits}]) == '1)"
}
proc fills {run count bits width} {
  return "$run |-> s_eventually (!$run || [filled $count $bits $width])"
}
# Requires every assert of a task to be proven, except the given ones
proc must_hold {t given} {
  foreach p [get_property_list -task $t -include {type assert}] {
    if {$p in $given} continue
    if {[get_status $p] ne "proven"} { error "$p isn't proven" }
  }
}
proc prove_all {steps} {
  prove -property $steps -time_limit 10m
  foreach p $steps {
    if {[get_status $p] ne "proven"} { error "$p isn't proven" }
  }
}
# With every cycle counted the low bits fill up, then one bit more, and so on.
# Nothing else is assumed there, and the wait may begin and end at any time.
proc fill_up {n count shown run cuts width} {
  global ck
  stopat -task timers [concat $count $cuts]
  assume -name timers::counts_$n "$ck [counts $run $shown]"
  for {set k 1} {$k <= $width} {incr k} {
    assert -name timers::fills_${n}_$k "$ck [fills $run $shown $k $width]"
    prove -property timers::fills_${n}_$k -time_limit 5m
    if {[get_status timers::fills_${n}_$k] ne "proven"} {
      error "$n doesn't fill bit $k"
    }
    assume -name timers::filled_${n}_$k "$ck [fills $run $shown $k $width]"
    if {$k > 1} { assume -disable timers::filled_${n}_[expr {$k - 1}] }
  }
  assume -disable timers::counts_$n
  assume -disable timers::filled_${n}_$width
}
proc prove_timers {} {
  global timers pm_waits width ck
  set steps {}
  foreach {n count run out cuts} $timers {
    assert -name w_counts_$n "$ck [counts $run $count]"
    assert -name w_rests_$n "$ck [rests $out $count]"
    lappend steps <embedded>::w_counts_$n <embedded>::w_rests_$n
  }
  foreach {n count bits shown run cuts} $pm_waits {
    assert -name w_counts_$n "$ck [counts $run $shown]"
    lappend steps <embedded>::w_counts_$n
  }
  # PM request isn't held back in the clock after the last count
  foreach {n count bits shown run cuts} [lrange $pm_waits 0 5] {
    assert -name w_over_$n "$ck \$past($run && $shown == '1) |-> !$run"
    lappend steps <embedded>::w_over_$n
  }
  prove_all $steps
  task -create timers -source_task <embedded>
  foreach {n count run out cuts} $timers {
    fill_up $n $count $count $run $cuts $width
  }
  foreach {n count bits shown run cuts} $pm_waits {
    fill_up $n $count $shown $run $cuts $bits
  }
}

# ----------------------------------------------------------------------------
# Wait proofs
# ----------------------------------------------------------------------------
# Creates a task with all wait assumes except those in off, named without their
# prefix
proc wait_task {t off props} {
  global wait_assumes timers pm_waits width ck
  task -create $t -source_task <embedded> -copy_assumes \
    -copy [concat $wait_assumes $props]
  foreach p $wait_assumes {
    if {[regsub {.*assume_rdi_waits_} $p {}] ni $off} {
      assume -enable [in_task $p $t]
    }
  }
  foreach {n count run out cuts} $timers {
    stopat -task $t $count
    assume -name ${t}::filled_$n "$ck [fills $run $count $width $width]"
    assume -name ${t}::rested_$n "$ck [rests $out $count]"
  }
  # Full PM count remains full until its wait is over, which for retry is the
  # next clock
  foreach {n count bits shown run cuts} $pm_waits {
    stopat -task $t $count
    assume -name ${t}::filled_$n "$ck [fills $run $shown $bits $bits]"
    assume -name ${t}::kept_$n "$ck
      $run && \$past($run && $shown == '1) |-> $shown == '1"
  }
  assume -name ${t}::over_retry "$ck
    \$past([lindex $pm_waits 4] && [lindex $pm_waits 3] == '1) |->
      ![lindex $pm_waits 4]"
}
# Assumes that only the LTSM waits and the end of outside disturbances need. The
# RESET duration matters to only one rule, which has its own task.
set go_on {state_ends retrains_end retrains_over active_left error_comes
  trainerror_ends down_resets down_holds reset_asked no_pm errors_end
  errors_over}

# These are used only by the rule on how long pl_inband_pres is low
set rests_only {reset_rests error_in_reset error_stops error_min}

# Proves props in the task and keeps their results there. The covers of their
# triggers are included, so no assert passes vacuously. Given properties have
# been proven in another task and are assumed in this one, as are the facts,
# each a name and a rule.
proc triggers_of {props} {
  global wait_covers
  set found {}
  foreach p $wait_covers {
    if {[regsub {:precondition1$} $p {}] in $props} { lappend found $p }
  }
  return $found
}
proc prove_waits {t off props {more {}} {given {}} {cuts {}} {facts {}}} {
  global result_task ck
  set all [concat $props $more [triggers_of $props]]
  wait_task $t $off [concat $all $given]
  foreach p $given { assume -from_assert [in_task $p $t] }
  if {[llength $cuts]} { stopat -task $t $cuts }
  foreach {n rule} $facts { assume -name ${t}::$n "$ck $rule" }
  prove -task $t -time_limit 3h
  foreach p $all { set result_task($p) $t }
}
# Proves intermediate steps towards a rule, each given as a name, a condition
# and a consequence. Each step may use the earlier ones.
proc prove_steps {t steps} {
  global ck
  foreach {n when then} $steps {
    assert -name ${t}::w_$n "$ck $when |-> $then"
    prove -property ${t}::w_$n -with_proven -time_limit 10m
  }
}
proc named {l args} {
  set found {}
  foreach p $l { if {[short $p] in $args} { lappend found $p } }
  return $found
}

prove_timers
# Minimum duration of LinkError, which cannot be derived with the cut timers
set stay [get_property_list \
  -include {type assert name *u_fv.u_phy.*assert_rdi_phy_min_linkerror_cycles}]
prove -property $stay -time_limit 10m
if {[get_status $stay] ne "proven"} { error "$stay isn't proven" }
# Rules on RDI's own progress, which no LTSM timeout may substitute for
set alone [named $wait_asserts assert_rdi_waits_trdy_eventually \
  assert_rdi_waits_reset_remote_linkreset_served assert_rdi_waits_reset_remote_disable_served \
  assert_rdi_waits_reset_remote_linkerror_served assert_rdi_waits_down_move_ends \
  assert_rdi_waits_active_after_both_resps \
  assert_rdi_phy_trainerror_leads_to_linkerror assert_rdi_phy_offer_drained_during_stall]
prove_waits alone [concat $go_on $rests_only] $alone
# The rest, with the triggers of the assumes
set early [named $wait_covers cover_rdi_waits_early_retrain_moves \
  cover_rdi_waits_early_retrain_goes_on]
set served [named $wait_asserts assert_rdi_phy_disabled_req_served_eventually \
  assert_rdi_phy_linkreset_req_served_eventually]
set stays [named $wait_asserts assert_rdi_phy_state_lasts_long_enough]
set ends [named $wait_asserts assert_rdi_phy_stall_released_eventually]
set rest_asserts [lmap p $wait_asserts {
  if {$p in $alone || $p in $served || $p in $stays || $p in $ends} continue
  set p
}]
# Assumes of the task for the low time of pl_inband_pres
set lasts [named $wait_assumes assume_rdi_waits_reset_rests \
  assume_rdi_waits_error_in_reset assume_rdi_waits_error_stops assume_rdi_waits_error_min]
set last_covers [triggers_of $lasts]
set rest_covers [lmap p $wait_covers {
  if {$p in $early || $p in $last_covers ||
      [regexp {assert_.*:precondition1$} $p]} continue
  set p
}]
prove_waits waits $rests_only $rest_asserts $rest_covers
# Response to a PM request is sent regardless of the neighbors, so none of
# their assumes is enabled here
set none [lmap p $wait_assumes {regsub {.*assume_rdi_waits_} $p {}}]
set pm_ends [get_property_list \
  -include {type assert name *u_fv.assert_rdi_ctrl_pm_open_ends_eventually}]
set pm_trigger [get_property_list \
  -include {type cover name *u_fv.assert_rdi_ctrl_pm_open_ends_eventually:precondition1}]
prove_waits pm_open $none $pm_ends $pm_trigger

# RDI changes state only a few times before it settles, or before the remote's
# response to a local request moves it. A PMNAK is the only transition that
# needs neither. Another PMNAK needs another local request after the retry wait,
# unless the remote has requested PM since, and that request waits for the local
# response first. This needs the real PM counts, so it is proven here without
# cuts.
set S rdi_plStateSts
set in_nak "($S == 4'h3 && \$past($S) != 4'h3)"
set naks "not ($in_nak ##\[1:8\] $in_nak ##\[1:8\] $in_nak)"
assert -name w_naks "$ck $naks"
prove -property <embedded>::w_naks -with_proven -time_limit 10m
if {[get_status w_naks] ne "proven"} { error "w_naks isn't proven" }
wait_task stays {} [concat $stays [triggers_of $stays] $stay]
assume -from_assert [in_task $stay stays]
assume -name stays::naks "$ck $naks"
set some "$S inside {4'h1, 4'h3}"
set heard "(u_waits.u_phy.state_lasts || u_waits.u_phy.adapter_requests_active)"
prove_steps stays "
  retrain {1'b1} {not ($some ##1 $S == 4'hb \[*1:4\] ##1 $some)}
  active {1'b1} {not ($S == 4'hb ##1 $S == 4'h1 \[*1:4\] ##1 $S == 4'hb)}
  error {\$past($S) == 4'ha && $S != 4'ha}
    {\$past(u_waits.u_phy.state_lasts)}
  linkreset {\$past($S) == 4'h9 && $S != 4'h9}
    {$S inside {4'hc, 4'ha} || \$past(u_waits.u_phy.adapter_requests_active)}
  disabled {\$past($S) == 4'hc && $S != 4'hc}
    {$S == 4'ha || \$past(u_waits.u_phy.adapter_requests_active)}
  reset {$S == 4'h0 && \$past($S) != 4'h0} {\$past($heard)}
  within {1'b1} {##\[0:64\] $heard}"
prove -task stays -with_proven -time_limit 1h
foreach p [concat $stays [triggers_of $stays]] { set result_task($p) stays }

# In each state an acknowledged stall either ends or continues as RDI changes
# state, and RDI cannot cycle during one stall. RDI leaves Active only once per
# stall, and LinkError only if the acknowledge came just before.
set held "(rdi_plStallReq && rdi_lpStallAck)"
set act "(rdi_plStateSts inside {4'h1, 4'h3})"
set err "(rdi_plStateSts == 4'ha)"
wait_task ends {reset_rests error_in_reset error_stops} \
  [concat $ends [triggers_of $ends] $stay]
assume -from_assert [in_task $stay ends]
prove_steps ends "
  no_return {($held && $act) ##1 ($held && !$act) \[+\] ##1 $held} {!$act}
  in_error {($held && !$err) ##1 ($held && $err) \[+\] ##1 $held} {$err}
  other {$held && !$act && !$err}
    {s_eventually ($act || $err || !rdi_plStallReq)}
  error {$held && $err} {s_eventually (!$err || !rdi_plStallReq)}
  active {$held && $act} {s_eventually (!$act || !rdi_plStallReq)}"
prove -task ends -with_proven -time_limit 1h
foreach p [concat $ends [triggers_of $ends]] { set result_task($p) ends }
# Proof for a continuously requested down state. RDI is cut out, and is
# constrained only by the steps proven above, its legal transitions, and that it
# turns Active only on a request for Active.
set steps [concat [named $wait_asserts assert_rdi_waits_leaves_reset \
  assert_rdi_waits_leaves_active assert_rdi_waits_leaves_retrain \
  assert_rdi_waits_leaves_linkreset assert_rdi_waits_reset_from_down] \
  [named $wait_asserts assert_rdi_waits_stall_kept_for_move]]
set moves {}
foreach n {u_sts.*assert_rdi_state_no_power_state u_sts.*assert_rdi_state_code_defined
  u_sts.*assert_rdi_state_allowed_transitions u_phy.*assert_rdi_phy_no_power_state
  u_phy.*assert_rdi_phy_active_only_when_requested} {
  lappend moves {*}[get_property_list -include [list type assert name *u_fv.$n]]
}
prove -property $moves -time_limit 10m
foreach p [concat $moves $steps] {
  set q $p
  if {[info exists result_task($p)]} { set q [in_task $p $result_task($p)] }
  if {[get_status $q] ne "proven"} { error "$q isn't proven" }
}
# RDI reports PMNAK a second time only for a request that has been raised since,
# otherwise it could cycle between PMNAK and Active forever
set nopm "!(rdi_lpStateReq inside {4'h4, 4'h8})"
set nak_asked "not (rdi_plStateSts == 4'h3 && $nopm ##1
  rdi_plStateSts == 4'h1 && $nopm \[+\] ##1 rdi_plStateSts == 4'h3)"
assert -name w_nak_asked "$ck $nak_asked"
prove_all <embedded>::w_nak_asked
prove_waits served $rests_only $served {} [concat $steps $moves] \
  {rdi_plStateSts rdi_plStallReq} [list nak_asked $nak_asked]
# Remote that requests Retrain too early, against the spec
prove_waits early [concat $rests_only retrain_in_active] {} $early

# pl_inband_pres falls within four cycles of the LTSM's RESET and rises only
# after the three states that follow. So it is low for as long as RESET lasts. A
# LinkError in between holds the LTSM in its state until the LTSM restarts the
# sequence through TRAINERROR. The LinkError lasts longer than the LTSM takes to
# stop, as software sets no shorter one.
set rests [get_property_list \
  -include {type {assert cover} name {*u_fv.u_phy.*assert_rdi_phy_min_inband_pres_low_time*
    *u_fv.u_phy.*assert_rdi_phy_inband_pres_low_after_down_state*
    *u_fv.u_phy.*assert_rdi_phy_min_link_low_time*}}]
task -create rests -source_task <embedded> -copy_assumes \
  -copy [concat $lasts $last_covers $rests $stay]
foreach p $lasts { assume -enable [in_task $p rests] }
assume -from_assert [in_task $stay rests]
set low u_fv.u_phy.inband_pres_low_cycles
set pres rdi_plInbandPres
set both u_fv.u_phy.link_low_cycles
set seen u_waits.linkerror_seen_q
set calm "!$err && $seen == 3'd0"
set up "(rdi_plStateSts inside {4'h1, 4'h3, 4'hb})"
prove_steps rests "
  rise {\$rose($pres)} {\$past(ltsmState) inside {4'd4, 4'd5}}
  drops {\$past(ltsmState) inside {4'd0, 4'd7}} {!$pres}
  not_up {ltsmState != 4'd7 && !$pres} {!$up}
  frozen {$seen != 3'd0 && !$err} {$seen == 3'd7}
  no_new {$seen == 3'd7 && !$err} {ltsmState != 4'd4 && ltsmState != 4'd5}
  low {ltsmState == 4'd0 && !$err} {$low + 12'd2 >= u_waits.ltsm_reset_cycles}
  sbinit {ltsmState == 4'd1 && $calm} {$low + 12'd2 >= 12'd1024}
  mbinit {ltsmState == 4'd2 && $calm} {$low + 12'd2 >= 12'd1024}
  mbtrain {ltsmState == 4'd3 && !$pres && $calm} {$low + 12'd2 >= 12'd1024}
  up {ltsmState inside {4'd4, 4'd5, 4'd6} && !$pres && $calm}
    {$low + 12'd1 >= 12'd1024}
  both {ltsmState == 4'd0} {$both == 6'd40 ||
    12'($both) + 12'd8 >= u_waits.ltsm_reset_cycles}"
prove -task rests -with_proven -time_limit 1h
must_hold rests [in_task $stay rests]
foreach p [concat $rests $last_covers] { set result_task($p) rests }

# Their results come from those tasks, so they are not proven again here
foreach p [array names result_task] {
  if {[get_property_info $p -list type] eq "assert"} { assert -disable $p } \
  else { cover -disable $p }
}

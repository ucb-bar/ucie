# Covers hundreds of cycles from reset, each reached in steps that start at the
# end of the previous one. A separate task holds unrelated inputs idle. That
# only removes traces, so every reached cover is reachable.

proc far_task {name goals facts} {
  task -create $name -set -source_task <embedded> -copy_assumes \
    -copy_stopats -copy $goals
  set n 0
  foreach fact $facts {
    assume -name ${name}::held_input_[incr n] \
      "@(posedge clk) disable iff (dom_rst) $fact"
  }
}

# Appends the steps to a task's trail and returns it, empty if a step is not
# found. A trace can end where the next step is unreachable, so the search backs
# up one step and then restarts.
proc far_steps {name steps {begin {{}}}} {
  global far_number
  for {set attempt 1} {$attempt <= 3} {incr attempt} {
    set trail $begin
    set is_found 1
    foreach step $steps {
      set here ${name}::waypoint_[incr far_number]
      cover -name $here "@(posedge clk) disable iff (dom_rst) $step"
      foreach back {0 1} {
        if {$back && [llength $trail] < 2} { break }
        if {$back} { set trail [lrange $trail 0 end-1] }
        prove -property $here {*}[lindex $trail end] \
          -engine_mode {Ht Hp B AM} -time_limit 10m
        if {[get_status $here] eq "covered"} { break }
      }
      # Step that isn't found is not a result, as the goals themselves are
      # judged
      if {[get_status $here] ne "covered"} {
        cover -remove $here
        set is_found 0
        break
      }
      lappend trail [list -from $here]
    }
    if {$is_found} { return $trail }
  }
  return {}
}

proc far_goal {name trail goals} {
  global result_task
  if {![llength $trail]} { return }
  foreach goal $goals {
    set there [regsub {^[^:]*::} $goal ${name}::]
    prove -property $there {*}[lindex $trail end] \
      -engine_mode {Ht Hp B AM} -time_limit 10m
    if {[get_status $there] eq "covered"} { set result_task($goal) $name }
  }
}

proc far_cover {name count} {
  set found {}
  foreach p [get_property_list -task <embedded> -include {type cover}] {
    if {[regexp "\\.$name\$" $p]} { lappend found $p }
  }
  if {[llength $found] != $count} { error "$name is missing" }
  return $found
}

set lsm dut.linkManager
set side $sb.sidebandChannel
set rx $side.rdiIntfNode.deserializer
set exchanged "rdi_plStateSts == 4'h1 && dut.io_regs_paramExchSuccess"
set no_timeout "!u_errors.uncorrectable_status\[0\] && u_errors.uncorrectable_known\[0\]"

# ==============================================================================
# The remote's answer to Active, after 8 ms and before a Retrain
# ==============================================================================
set late [far_cover cover_error_register_from_active_late 1]
set retrain [far_cover cover_error_register_from_retrain 1]
set calm {
  {!fdi_lpLinkError && !ctrl_linkReset && !controller_rst_next}
  {!(rdi_plError || rdi_plCError || rdi_plNfError || rdi_plTrainError)}
  {fdi_lpStateReq inside {4'h0, 4'h1}}
  {rdi_plStateSts inside {4'h0, 4'h1, 4'hB}}
  {rdi_plStateSts == 4'hB |-> dut.io_regs_linkState inside {4'h1, 4'hB}}
  {$past(rdi_plStateSts) == 4'h1 |-> rdi_plStateSts != 4'h0}
}
set header "$rx.dataReg_0\[4:0\] == 5'h12 && $rx.dataReg_0\[21:14\] == 8'h4"
set body "$rx.dataReg_1\[7:0\] == 8'h1 && $rx.dataReg_1\[23:8\] == '0"
set waits "rdi_plStateSts == 4'h1 && $lsm.requester.leftReqActive"
append waits " && $no_timeout"
set bring_up [list "$exchanged && $no_timeout" \
  "$exchanged && $no_timeout && $lsm.initSM.stateReg == 3'd3" \
  "$exchanged && $no_timeout && $lsm.initSM.stateReg == 3'd3 &&
    $lsm.activeReqEdgeReg"]
proc answer_comes {waits} {
  global rx header body lsm
  return [list $waits "$waits && !$rx.inProgress" \
    "$waits && $rx.inProgress && $rx.beatCounter == 1 && $header" \
    "$waits && $rx.inProgress && $rx.beatCounter == 0 && $header && $body" \
    "$waits && $lsm.requester.rcvdRspActive"]
}

far_task late $late $calm
set alone "$waits && !$lsm.peerActiveCame"
set steps [concat $bring_up [answer_comes $alone]]
foreach n {16 26 36 46 56 66 76 86 96 106 116 124} {
  lappend steps "$alone && $lsm.requester.rcvdRspActive &&
    $lsm.peerActiveTimer >= 24'd$n"
}
far_goal late [far_steps late $steps] $late

far_task retrain $retrain $calm
set leaves "rdi_plStateSts == 4'hB && dut.io_regs_linkState == 4'h1 &&
  !u_errors.correctable_status\[1\] && u_errors.correctable_known\[1\] && fdi_plStallReq"
set steps [concat $bring_up [answer_comes $waits] [list \
  "$waits && $lsm.requester.rcvdRspActive && $lsm.responder.rspActiveLeft" \
  "rdi_plStateSts == 4'h1 && dut.io_regs_linkState == 4'h1" \
  "$leaves && !fdi_lpStallAck" "$leaves && fdi_lpStallAck" \
  "$leaves && fdi_lpStallAck && !fdi_plRxActiveReq && !fdi_lpRxActiveSts"]]
far_goal retrain [far_steps retrain $steps] $retrain

# ==============================================================================
# A full queue needs the same register request repeatedly
# ==============================================================================
proc level {queue n} {
  return "5'($queue.enq_ptr_value - $queue.deq_ptr_value) >= 5'd$n"
}
proc is_full {queue} {
  return "$queue.maybe_full && $queue.enq_ptr_value == $queue.deq_ptr_value"
}
# All inputs are held at 0 except clocks, resets and the named ones
proc all_quiet_but {used} {
  set facts {}
  foreach pin [get_design_info -list input] {
    if {$pin in $used} { continue }
    if {[regexp {^(clk|tx_clk|rx_clk|rst|chip_rst|rdi_txLclk|rdi_rxLclk)$} \
        $pin]} { continue }
    lappend facts "$pin == '0"
  }
  return $facts
}
# Software reads the status throughout, so that the checker tracks the bit
set reading {bus_a_valid bus_a_bits_opcode bus_a_bits_param bus_a_bits_size
  bus_a_bits_source bus_a_bits_address bus_a_bits_mask bus_a_bits_data
  bus_a_bits_corrupt}
proc reads_from {begins} {
  global reading
  set facts [list {ctrl_pwrGood && bus_d_ready} "$begins |-> bus_a_valid"]
  foreach pin $reading { lappend facts "$begins |-> \$stable($pin)" }
  return $facts
}
set status_read "!u_errors.uncorrectable_status\[1\] && u_errors.uncorrectable_known\[1\] &&
  u_errors.reads\[0\]"

# Requester accepts no responses. The send queue fills first, then the open
# request slots, then the input queue.
proc queue_scene {name pins facts holds before between} {
  global side reading status_read
  set goal [far_cover cover_error_register_from_${name}_queue 1]
  far_task ${name}_queue $goal [concat $facts \
    [all_quiet_but [concat $reading $pins {ctrl_pwrGood bus_d_ready}]]]
  set answers $side.${name}IntfNode.txQueues_1
  set queue $side.${name}IntfNode.priorityQueue.queues_2
  set base "$status_read && $holds"
  set steps {}
  foreach first $before { lappend steps $first }
  for {set n 1} {$n < 32} {incr n 2} {
    lappend steps "$base && [level $answers $n]"
  }
  set base "$base && [is_full $answers]"
  lappend steps $base
  foreach open $between {
    set base "$base && $open"
    lappend steps $base
  }
  for {set n 1} {$n < 32} {incr n} {
    lappend steps "$base && [level $queue $n]"
  }
  lappend steps "$base && [is_full $queue]"
  far_goal ${name}_queue [far_steps ${name}_queue $steps] $goal
}
queue_scene fdi {fdi_lpCfg fdi_lpCfgVld} [concat [reads_from 1'b1] {
  {$past(fdi_lpCfgVld) |-> fdi_lpCfgVld}
  {$past(fdi_lpCfgVld, 2) |-> fdi_lpCfg == $past(fdi_lpCfg, 2)}
}] !fdi_lpClkAck [list \
  "$status_read && !fdi_lpClkAck && $side.fdiRequestOpen"] {}
# Remote completes the parameter exchange first, or its timeout would set a
# second error. That needs Raw Format allowed by software and a running FDI
# clock.
set init "$no_timeout && $lsm.initSM.stateReg"
set asks "$status_read && $exchanged && $no_timeout && !rdi_plWakeAck"
queue_scene rdi {rdi_plCfg rdi_plCfgVld rdi_plStateSts rdi_plInbandPres
  rdi_plWakeAck fdi_lpClkAck phy_status_ltState phy_status_currentState} \
  [concat [reads_from {$past(dut.io_regs_paramExchSuccess)}] {
  {rdi_plStateSts inside {4'h0, 4'h1}}
  {$past(rdi_plStateSts) == 4'h1 |-> rdi_plStateSts == 4'h1}
  {$past(rdi_plCfgVld && !rdi_plWakeAck && dut.io_regs_paramExchSuccess) |->
    rdi_plCfgVld}
  {$past(rdi_plCfgVld && !rdi_plWakeAck && dut.io_regs_paramExchSuccess, 2) |->
    rdi_plCfg == $past(rdi_plCfg, 2)}
}] "!rdi_plWakeAck && $no_timeout" [list \
  "$no_timeout && dut.io_regs_rawFormatEnable" "$init == 3'd1" \
  "$init == 3'd2" "$init == 3'd2 && $lsm.initSM.advCapQueued" \
  "$init == 3'd2 && $lsm.initSM.resolvedReg" "$exchanged && $no_timeout" \
  "$asks && !$rx.inProgress" "$asks && $mailbox.ctxValid_0"] \
  [list $mailbox.ctxValid_1 $mailbox.ctxValid_2 $mailbox.ctxValid_3]

# ==============================================================================
# The remote reads Header Log 1 after an access that it refused itself
# ==============================================================================
set mails "$exchanged && u_mailbox.busy"
set out "$mails && $mailbox.requesterState == 3'd3 &&
  (($mailbox.tagsOut >> $mailbox.requestTag) & 32'd1) != '0"
# Any refusing completion with the tag and the bytes of the request
set half "$rx.dataReg_0\[5:0\] inside {6'h10, 6'h11, 6'h19} &&
  $rx.dataReg_0\[21:14\] == $mailbox.requestBe &&
  $rx.dataReg_0\[26:22\] == $mailbox.requestTag &&
  $rx.dataReg_0\[31:29\] == 3'd1"
set refusal "$rx.headerIn && !$rx.io_headerError_0 && $half &&
  $rx.dataReg_1\[2:0\] == 3'd1"
set logged "u_errors.log_1_known && u_errors.log_1\[31:0\] != '0 &&
  u_errors.log_1\[63:32\] != '0"
set goals {}
foreach w {5 6} {
  lappend goals [far_cover "g_remote\\\[$w\\\]\\.cover_error_register_remote_read" 1]
}
far_task log_read [concat {*}$goals] $calm
set trail [far_steps log_read [list $exchanged $mails \
  "$mails && $mailbox.requesterState inside {3'd2, 3'd3}" \
  "$mails && $mailbox.requesterState == 3'd3" $out "$out && !$rx.inProgress" \
  "$out && $rx.inProgress && $rx.beatCounter == 1 && $half" \
  "$out && $refusal" "u_errors.mailbox_ends && u_errors.mailbox_header_valid" \
  $logged "$logged && !$rx.inProgress"]]
foreach w {5 6} goal $goals {
  if {![llength $trail]} { break }
  far_goal log_read [far_steps log_read [list "$logged &&
    u_errors.remote_valid && !u_errors.remote_write && u_errors.remote_all_mapped &&
    u_errors.remote_low_hit\[$w\] && u_errors.remote_be\[0\]"] $trail] $goal
}
# Flow lists the results of the task that is open at the end
task -set <embedded>

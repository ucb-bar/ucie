# RDI goes through Retrain during the parameter exchange. Neither side restarts
# the exchange then, so the messages sent so far must stay valid through the
# Retrain, and only the timeout may end a wait. prove.tcl sources this file
# after the steps of the exchange.
set param_fsm dut.linkManager.initSM
set link_manager dut.linkManager
set link_is_up "rdi_plInbandPres && rdi_plStateSts inside {4'h1, 4'hB}"
proc link_up_for {clocks} {
  global link_is_up
  set terms [list "($link_is_up)"]
  for {set i 1} {$i <= $clocks} {incr i} {
    lappend terms "\$past($link_is_up, $i)"
  }
  return [join $terms { && }]
}
proc retrain_rule {name text} {
  global all_rules on_clk
  assert -name exchange_through_retrain_$name "$on_clk $text"
  lappend all_rules <embedded>::exchange_through_retrain_$name
}

# Messages that were sent or received stay valid
retrain_rule remote_capabilities_kept "$param_fsm.advCapRcvdFlag &&
  [link_up_for 6] |=> $param_fsm.advCapRcvdFlag"
retrain_rule local_capabilities_stay_sent "$param_fsm.advCapSentFlag &&
  !$param_fsm.io_restart |=> $param_fsm.advCapSentFlag"
retrain_rule no_restart_with_fdi_in_reset "[link_up_for 1] &&
  fdi_plStateSts == 4'h0 && \$past(fdi_plStateSts == 4'h0) |->
  !$param_fsm.io_restart"

# Message that counts as queued is in the queue, so the exchange never waits
# for a lost message. The rules after it track a lost message to the end of its
# Link.
retrain_rule local_capabilities_queued_until_sent "$param_fsm.advCapQueued &&
  !$param_fsm.advCapSentFlag && [link_up_for 4] |-> $param_fsm.waiting"
set message_lost "$param_fsm.advCapQueued &&
  !$param_fsm.advCapSentFlag && !$param_fsm.waiting"
retrain_rule lost_only_without_link "$message_lost &&
  \$past($param_fsm.advCapQueued && $param_fsm.waiting) |->
  \$past(!rdi_plInbandPres) || !$param_fsm.io_rdiUp"
retrain_rule loss_begins_without_link "$message_lost &&
  !\$past($message_lost) |->
  \$past(!rdi_plInbandPres) || \$past(!$param_fsm.io_rdiUp)"
retrain_rule link_that_ends_not_up "$link_manager.linkEnding &&
  \$past($link_manager.linkEnding) |-> !($link_is_up)"
retrain_rule link_up_not_ending "[link_up_for 1] |-> !$link_manager.linkEnding"
retrain_rule link_down_behind_low_presence \
  "\$fell(rdi_plInbandPres) ##1 1 |-> !($link_is_up)"
retrain_rule lost_until_link_ends "$message_lost |-> $link_manager.linkEnding ||
  $link_manager.rdiDown || !rdi_plInbandPres || \$past(!rdi_plInbandPres) ||
  $link_manager.lsmDown"
retrain_rule down_state_clears_queued "$link_manager.lsmDown &&
  \$past($link_manager.lsmDown) |-> !$param_fsm.advCapQueued"
retrain_rule lost_with_link_up_only_as_state_goes_down "$message_lost &&
  [link_up_for 1] |-> $link_manager.lsmDown && !\$past($link_manager.lsmDown)"

# With both messages available the next clock of Active gives the result. This
# rule is only for Raw Format, as the other formats also wait for the format.
retrain_rule result_in_next_clock "$param_fsm.advCapSentFlag &&
  $param_fsm.advCapRcvdFlag && $param_fsm.io_rdiActive &&
  !$param_fsm.io_restart |=>
  $param_fsm.resolvedReg || $param_fsm.invalidReg"

# Timer stops during the Retrain and continues after it
retrain_rule time_stands_outside_active "!$param_fsm.io_rdiActive &&
  !$param_fsm.paramTimerRestarts |=>
  $param_fsm.paramTimer == \$past($param_fsm.paramTimer)"
retrain_rule time_runs_in_active "$param_fsm.paramWaiting &&
  !(&$param_fsm.paramTimer) |=>
  $param_fsm.paramTimer == \$past($param_fsm.paramTimer) + 1"
retrain_rule time_ends_wait "$param_fsm.paramWaiting &&
  $param_fsm.io_timeoutCycles != 0 &&
  $param_fsm.paramTimer >= $param_fsm.io_timeoutCycles |->
  $param_fsm.io_paramExchTimeout"
retrain_rule time_restarts_with_cause "$param_fsm.paramTimerRestarts &&
  ($link_is_up) |-> $param_fsm.resolvedReg || $param_fsm.invalidReg ||
  $param_fsm.advCapSentFlag && $param_fsm.advCapRcvdFlag ||
  $param_fsm.capStall || $param_fsm.io_restart ||
  $param_fsm.io_goesDown"

# Each rule is proven alone first, and then with the rules that are proven by
# then. Rules that need a strict form aren't used as facts for the others.
set through_retrain \
  [list {::exchange_through_retrain_(?!link_(that_ends|up_not))}]
set engines_before $engines
set engines {-engine_mode {Hp N Mp Tri AM I}}
prove_rounds through_retrain 5m [list {::exchange_through_retrain_}] \
  $through_retrain
set engines $engines_before

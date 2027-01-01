# Word from FDI has two paths, the gate to RDI and the drain. Each is set on
# clk and opens on tx_clk. A new level passes five flops on the way there and
# five more on the way back before the block sets the next one. When RDI enters
# LinkError the drain opens while the gate shuts. These facts follow both levels
# flop by flop through the stay of RDI in LinkError, counted in the rounds of
# the two clocks that d2d_adapter_clocks_props requires. prove.tcl uses this
# file only with separate clocks.
set side dut.d2dMainband
set state $fsm.stateReg
set waits $fsm.linkErrorWaits
set ending dut.linkManager.linkEnding
set rdi_seen u_fv.u_state.rdi_sts_q
set stall_state dut.fdiStallRequester.currentState
set stalling "($stall_state inside {2'd1, 2'd2})"
set in_error u_clocks.in_error_q
set round_now u_clocks.error_rounds
set tx_turn u_clocks.tx_turn
set tx_edges u_clocks.tx_edges
set clk_edges u_clocks.clk_edges

# Each flop with the number of edges until it has the new level
set way_there {u_skew_out_REG.d1 1 u_skew_out_REG.q 2 u_skew_out_REG.d2 2
  out_REG_1 3 out 4}
set way_back {u_skew_settled_REG.d1 1 u_skew_settled_REG.q 2
  u_skew_settled_REG.d2 2 settled_REG_1 3 settled_REG_2 4}

set overlap_facts {}
proc overlap_fact {name text {at {}}} {
  global overlap_facts
  inside_fact overlap_$name $text $at
  lappend overlap_facts "::assert_inv_overlap_$name\$"
}
# Proves the facts added since the last call, and makes them available to the
# next one
proc overlap_step {name time} {
  global overlap_facts overlap_known
  prove_rounds overlap_$name $time $overlap_facts $overlap_known
  lappend overlap_known {*}$overlap_facts
  set overlap_facts {}
}
set overlap_known [concat $crossing $shut [list $halted $leaves \
  {u_inv_ends\.} \
  {u_inv_speed\.} {u_inv_stall\.} {u_fdi_stall\.g_adapter\.} \
  {u_fdi_state\.}]]
set engines_before $engines
set engines {-engine_mode {Hp Mp AM N}}
# These facts relate the flops of both clocks
set clk_alone 0

# Level moves from flop to flop, so a flop that has it follows one that also
# has it. The block reports a path as shut only once all of its flops are low.
foreach {name gate shut} {gate txGate gateShut drain txSink sinkShut} {
  set command $side.$gate.cmd
  set flops [list $command]
  foreach {flop edges} $way_there { lappend flops $side.$gate.$flop }
  set level($name) "(|{[join $flops {, }]})"
  foreach {flop edges} $way_back { lappend flops $side.$gate.$flop }
  set any($name) "(|{[join $flops {, }]})"
  set order {}
  foreach flop [lrange $flops 1 end] before [lrange $flops 0 end-1] {
    lappend order "($flop != $command || $before == $command)"
  }
  overlap_fact ${name}_order [join $order { && }]
  overlap_fact ${name}_shut "!dut.$shut || !$level($name)"
}
overlap_fact gate_wanted "!$side.txGate.io_desired ||
  fdi_plStateSts inside {4'h1, 4'h3, 4'hB}"
overlap_fact one_wanted "!($side.txGate.io_desired && $side.txSink.io_desired)"

# RDI and FDI states as the checker and the block track them
overlap_fact status "$in_error == ($rdi_seen == 4'hA)"
overlap_fact status_undefined \
  "!($rdi_seen inside {4'h2, \[4'h4:4'h8\], \[4'hD:4'hF\]}) &&
   !($state inside {4'h2, \[4'h4:4'h8\], \[4'hD:4'hF\]})"
overlap_fact status_shown "$state == u_fv.u_state.fdi_sts"
overlap_fact up_from "$state != 4'h1 ||
  u_fv.u_state.fdi_sts_q inside {4'h0, 4'h1, 4'h3, 4'hB}"
overlap_fact up_with_rdi "$state != 4'h1 ||
  u_fv.u_state.fdi_sts_q inside {4'h1, 4'h3} || $rdi_seen == 4'h1"
overlap_fact error_left "$state == 4'hA || u_fv.u_state.fdi_sts_q != 4'hA ||
  $rdi_seen != 4'hA"
overlap_fact error_of_rdi "$state != 4'hA || u_fv.u_state.error_is_old_q ||
  $rdi_seen == 4'hA"
overlap_fact error_follows "$state != 4'hA ||
  u_fv.u_state.fdi_sts_q == 4'hA || $rdi_seen == 4'hA"
overlap_fact error_in_time "$round_now <= 1 || $state == 4'hA"
overlap_fact down_known "!($state inside {4'h1, 4'h3}) ||
  !($rdi_seen inside {4'h9, 4'hA, 4'hC}) || $ending"
overlap_fact waits_in_error "!$waits || $in_error"
overlap_fact waits_from_up "!$waits || $state inside {4'h1, 4'h3, 4'hB}"
overlap_fact waits_or_over "!$in_error || $round_now == 0 && $tx_turn ||
  $state == 4'hA || $waits"
overlap_fact turn_tx "!$tx_turn || $clk_edges == 0"
overlap_fact turn_clk "$tx_edges == 0 || $tx_turn"
overlap_fact turn_none \
  "$in_error || !$tx_turn && $clk_edges == 0 && $round_now == 0"

# Reset of the transmit side ends within the first round
set chain clkRst_resets.io_out_txDivRst_catcher.io_sync_reset_chain.output_chain
overlap_fact reset_is "$chain.sync_0 == !u_fv.tx_rst"
foreach {flop edges} {u_skew_sync_2.d1 1 u_skew_sync_2.q 2 u_skew_sync_2.d2 2
    sync_1 3 sync_0 4} {
  set name reset_[string map {. _} $flop]
  overlap_fact ${name}_order "!$chain.sync_0 || $chain.$flop"
  overlap_fact ${name}_edges "$tx_edges < $edges || $chain.$flop"
  overlap_fact ${name}_turn \
    "!$in_error || $round_now == 0 && $tx_turn || $chain.$flop"
}

# Value of each flop of a path while <when> holds and the level is <value>.
# The level is set at most <first> edges into the turn of tx_clk in round
# <round>. That turn brings it to the end of the path, and the turn of clk after
# it brings it back.
proc overlap_way {gate when value first round} {
  global side way_there way_back round_now tx_turn tx_edges clk_edges
  set texts {}
  foreach {flop edges} $way_there {
    set there "$side.$gate.$flop == $value"
    lappend texts "!($when) || $tx_edges < [expr {$first + $edges}] || $there" \
      "!($when) || $round_now == $round && $tx_turn || $there"
  }
  foreach {flop edges} $way_back {
    lappend texts "!($when) || $round_now == $round &&
      ($tx_turn || $clk_edges < $edges) || $side.$gate.$flop == $value"
  }
  return $texts
}
# Gate shuts in the first round and is off by the end of the second
set gate_on "$in_error && $side.txGate.cmd"
set gate_off "$in_error && !$side.txGate.cmd && $round_now != 0"
set texts [concat [overlap_way txGate $gate_on 1'b1 4 0] \
  [overlap_way txGate $gate_off 1'b0 0 1] \
  [list "!($gate_on) || $round_now == 0 && ($tx_turn || $clk_edges < 5)"]]
for {set i 0} {$i < [llength $texts]} {incr i} {
  overlap_fact gate_way_$i [lindex $texts $i]
}
overlap_step levels 5m

overlap_fact drain_acked "$stall_state != 2'd3 || !$any(drain)"
overlap_step acked 3m

# Drain can be open in LinkError without a stall of FDI only from an older
# stall, and it shuts in the first round. The parts depend on each other, so
# they are one fact.
set drain_on "$in_error && $side.txSink.cmd && !$stalling"
set drain_off "$in_error && !$side.txSink.cmd && !$stalling && $round_now != 0"
set texts [concat [overlap_way txSink $drain_on 1'b1 4 0] \
  [overlap_way txSink $drain_off 1'b0 0 1] [list \
  "dut.fdiStallRequester.reqReg == $stalling" \
  "!$any(drain) || !($state inside {4'h1, 4'h3}) ||
     $fsm.stallReqReg && $ending" \
  "!$any(drain) || $state inside {4'h1, 4'h3} ||
     $state == 4'hA && ($fsm.stallReqReg || $in_error)" \
  "!($stalling && !$fsm.stallReqReg) || !$any(drain)" \
  "!($state == 4'hA && $fsm.stallReqReg && !$stalling && $any(drain)) ||
     $in_error" \
  "!($side.txSink.cmd && $side.txGate.cmd)" \
  "!($in_error && $side.txSink.cmd) || $state == 4'hA || $waits" \
  "!($drain_on) || !$waits ||
     $round_now == 0 && ($tx_turn || $clk_edges < 5)" \
  "!($drain_on) || !$fsm.stallReqReg ||
     $round_now == 0 && ($tx_turn || $clk_edges < 6)" \
  "!($drain_on) || $round_now == 0 && ($tx_turn || $clk_edges < 7)"]]
overlap_fact drain_way "([join $texts {) && (}])"
set engines {-engine_mode {AM Hp Mp N B}}
overlap_step drain 5m

# Both paths together, against the flag for a Link that has ended
set link_mark u_fv.u_mainband.link_over_q
set link_mark_new u_fv.u_mainband.fdi_in_reset_q
set old_link "$ending || !($state inside {4'h0, 4'h1, 4'h3, 4'hB})"
set both "($any(drain) || $level(gate))"
set gate_flops {}
set drain_flops {}
foreach {flop edges} $way_there {
  if {$flop eq "u_skew_out_REG.q"} { continue }
  lappend gate_flops $side.txGate.$flop
  lappend drain_flops $side.txSink.$flop
}
set wave {}
foreach flop $drain_flops last {0 1 1 2} {
  lappend wave "(!$flop || !(|{[join [lrange $gate_flops 0 $last] {, }]}))"
}
overlap_fact both_wave [join $wave { && }]
overlap_fact both_wanted "!$any(drain) || !$side.io_state_txGate"
overlap_fact both_commands "!$any(drain) || !$side.txGate.cmd"
overlap_fact both_when "!$any(drain) || !$level(gate) ||
  $in_error && ($round_now == 0 || $round_now == 1 && $tx_turn)"
overlap_fact gate_error "!($in_error && ($round_now == 1 && !$tx_turn ||
  $round_now == 2)) || !$level(gate)"
overlap_fact gate_away "$rdi_seen inside {4'h1, 4'h3, 4'hA} || !$level(gate)"
overlap_fact gate_ending "!$ending || $in_error || !$level(gate)"
overlap_fact gate_over \
  "!($link_mark && !$link_mark_new) || $rdi_seen == 4'hA || !$level(gate)"
overlap_fact stall_up "!(u_fv.u_rdi_stall.stall_acked_seen ||
  u_fv.u_rdi_stall.stall_seen) || $rdi_seen inside {4'h1, 4'h3}"
overlap_fact drain_over "!$any(drain) || $old_link"
overlap_fact drain_marked "!$any(drain) ||
  $link_mark && !$link_mark_new && u_fv.u_mainband.link_over"
overlap_fact drain_command "!$side.txSink.cmd || $link_mark && ($old_link)"
overlap_fact mark_ending "!$link_mark || $link_mark_new || $ending ||
  !($state inside {4'h1, 4'h3, 4'hB})"
overlap_fact let_go "$stall_state != 2'd3 || !$both"
overlap_fact let_go_acked "!(fdi_lpStallAck && !fdi_plStallReq) || !$both"
overlap_fact ack_rests "!(\$past(fdi_lpStallAck) && $stall_state == 2'd0) ||
  !$both" $on_clk
overlap_step both 5m

# Rules that these facts are for
set engines {-engine_mode {AM Hp Mp N}}
set overlap_rules [list \
  {u_inv_drain\..*assert_adapter_inside_inv_(overlap_\w+|drain_down)$} \
  {u_inv_drain\.assert_adapter_inside_inv_gate_up$} \
  {u_mainband\.assert_adapter_mainband_(waits_on_fdi|sent_\w+|trdy_\w+)$} \
  {u_mainband\.assert_adapter_mainband_taken_(flushed|offered)$} \
  {u_mainband\.assert_adapter_mainband_quiet_until_active$} \
  {u_mainband\.assert_adapter_inv_sunk_is_stale$} \
  {u_transmit\.assert_word_order_(no_unrequested|bypassed)_word\w*$}]
prove_step overlap_rules 5m $overlap_rules $overlap_known
# These two take much longer together with the others, so each is proven alone
set engines {-engine_mode {AM Hp Mp N B}}
set link_over {u_inv_drain\.assert_adapter_inside_inv_link_over$}
prove_step overlap_link_over 5m [list $link_over] $overlap_known
prove_step overlap_data_held 5m \
  [list {u_mainband\.assert_adapter_mainband_data_held$}] \
  [concat $overlap_known [list $link_over]]
set engines $engines_before
set clk_alone 1

# Most covers are a few clocks after a flit in progress or after parity is in
# use, and these states are deep themselves. The first walks reach them step by
# step.
source $verif_root/formal/flow/reach.tcl
source $verif_root/formal/flow/walk.tcl
set link "@(posedge clk) disable iff (dom_rst)"
set tx "@(posedge tx_clk) disable iff (tx_rst)"
set rx "@(posedge rx_clk) disable iff (rx_rst)"
set gate dut.u_gate_inv
set begun "$link $gate.place != 0"
# Flit of one beat is never cut, and its end takes no extra time
set several_beats \
  [get_property_list -include \
      {name *assert_adapter_mainband_inv_rdi_down_at_stages_in_time type assert}]
set flits "!u_fv.raw && !u_fv.is_68b"
if {[llength $several_beats]} {
  walk sends [list "$link u_fv.tx_gate && $flits" "$tx u_fv.tx_place == 1" \
    "$link u_fv.tx_place != 0 && u_fv.tx_gate"] \
        {*assume_adapter_mainband_fdi_offer_stable_until_accepted*
    *assume_adapter_mainband_fdi_offers_flit_without_gap* \
        *assert_adapter_mainband_inv_one_kind_in_started_flit* \
            *assert_adapter_mainband_inv_payload_flit_has_fdi_offer:*
    *assert_adapter_mainband_inv_offer_sent_without_sink* \
        *assert_adapter_mainband_inv_flit_ends_after_gate_shut* \
            *cover_adapter_mainband_tx_shut_in_flit
    *assert_adapter_mainband_inv_sink_held_until_flit_end* \
        *assume_adapter_mainband_sink_held_until_tx_shut*
    *assert_adapter_mainband_inv_gate_opens_only_after_sink_ended*} 10m
  walk receives [list "$link u_fv.rx_wanted && $flits" \
    "$rx u_fv.rx_place == 1"] \
        {*cover_adapter_mainband_rx_flit *assert_adapter_mainband_flit_accepted_only_at_its_end*
    *cover_adapter_mainband_flit_cut_by_retrain} 10m
  # RDI leaves Active in a flit whose rest is missing
  set cut "$begun && !u_fv.rx_lost"
  walk gives_up [list $cut "$cut && !rx_wanted" "$cut && $gate.off" \
    "$cut && u_fv.rx_goes_on" "$cut && u_fv.rdi_gone" \
    "$cut && $gate.gone_new" "$cut && $gate.gone_3"] \
    {*assert_adapter_mainband_flit_filled_only_after_active*
      *assert_flit_rx_no_fill_with_gate_open*} 10m
}
walk retries [list "$link u_fv.tx_gate && u_fv.retry_on && $flits" \
  "$tx u_fv.engine_on"] \
      {*assert_adapter_mainband_inv_epoch_settled_when_gate_moves* \
        *assert_adapter_mainband_inv_frozen_settings_at_all_stages* \
        *assert_adapter_mainband_inv_settings_settled_when_gate_moves*
  *assert_adapter_mainband_flit_done_implies_injection_allowed* \
      *cover_adapter_mainband_injected_flit_sent} 10m
set used "$link (u_parity.parity_tx && u_parity.parity_follows && u_fv.tx_gate)"
walk parity [list "$link u_fv.ready && !u_fv.raw" $used "$tx u_parity.tx_due"] {
  *assert_mainband_parity_parity_beat_offered_without_gap* \
    *assert_mainband_parity_no_tx_parity_without_ack* \
    *assert_mainband_parity_parity_beat_only_when_enabled* \
    *assert_mainband_parity_tx_parity_held_until_accepted* \
    *assert_mainband_parity_tx_uses_agreed_setting* \
      *assume_mainband_parity_parity_starts_only_after_rdi_beat* \
          *assume_mainband_parity_parity_beat_held_until_accepted*
  *assert_adapter_mainband_inv_tx_parity_only_while_open* *u_echo.*} 10m
walk parity_waits [list $used "$tx u_parity.tx_due" \
  "$tx u_parity.tx_due && !u_fv.tx_gate"] {*cover_mainband_parity_parity_beat_while_gate_closes} 10m
walk parity_ends [list $used "$used ##\[1:$\] u_fv.tx_shut" \
  "$used ##\[1:$\] !u_parity.parity_tx && u_parity.parity_follows"] \
  {*cover_mainband_parity_second_setting_applied} 10m
source $verif_root/formal/d2dadapter/adapter_mainband/reach_errors.tcl
# Stream needs a matching checksum, which is found quickly with little data
reach streams {*assert_adapter_mainband_rx_stream_same_cycle*
  *cover_adapter_mainband_68b_stream_cut_by_retrain
  *assert_adapter_mainband_inv_stream_ends_after_gate_shut*} {{rst || !tx_gate_in}
  {rst || rdi_rx_data[$left(rdi_rx_data):32] == 0}} 10m \
  [list "$link u_fv.rx_wanted && u_fv.is_68b" "$rx u_fv.stream_word"]
if {[llength $several_beats]} {
  # Receive clock stops in a flit whose gate shuts, for the time that the
  # watch waits. With Retry this causes a Retrain, without Retry an error, and
  # in LinkError the flit is cut.
  foreach {way held goals} {
    word {u_fv.retry_used && rdi_active && !may_cut} {*lost_word* *_loss_*}
    error {!u_fv.retry_used && rdi_active && !may_cut} {*loss_error* *_loss_*}
    cut {may_cut} {*assert_adapter_mainband_cut_only_with_idle_rx_clock*}
  } {
    set rests "$begun && !rx_wanted && !u_clocks.rx_run && \
      !u_clocks.rx_run_in && $held"
    set steps [list $begun "$begun && $held && !rx_wanted"]
    for {set i 1} {$i <= 12} {incr i} {
      lappend steps "$rests && $gate.open_quiet == 10'($gate.QUIET * $i / 12)"
    }
    walk rests_$way $steps $goals 15m
  }
  # Dropped flit whose verdict waits for the next edge
  set waits "$link u_fv.g_rests.drop_waits && !rx_wanted && !rx_shut"
  set rests "$waits && !u_clocks.rx_run && !u_clocks.rx_run_in"
  set steps [list "$rx u_fv.rx_place == 1" $waits $rests]
  for {set i 1} {$i <= 26} {incr i} {
    lappend steps "$rests && $gate.quiet == 10'($gate.QUIET * $i / 26)"
  }
  walk nop $steps {*cover_adapter_mainband_clock_stops_behind_nop} 10m
  # Gate shuts in a flit, and the rest of the flit holds it open for one
  # more round. The flit can have ended before the last step of the first walk,
  # so a shorter walk follows.
  set shuts "!$gate.active && !$gate.cleared"
  set rounds [list $begun "$begun && $shuts" \
    "$begun && $shuts && $gate.rounds == 1" \
    "@(posedge clk) disable iff (dom_rst) $shuts && $gate.rounds == 2" \
    "@(posedge clk) disable iff (dom_rst) $shuts && $gate.rounds == 3"]
  walk ends_slowly $rounds {*assert_adapter_mainband_inv_third_round_after_four_edges*} 5m
  walk ends_sooner [lrange $rounds 0 3] \
      {*assert_adapter_mainband_inv_third_round_after_four_edges*} 15m
  # RDI stalls a flit while its gate shuts
  set format dut.u_format_inv
  set held "@(posedge clk) disable iff (dom_rst) $format.committed && !rdi_trdy"
  walk held_up [list $held "$held && !$format.gate_cmd" \
    "$held && !$format.gate_cmd && $format.gate_edges == 2" \
    "$held && !$format.gate_cmd && $format.gate_edges == 3"] \
    {*assert_adapter_mainband_inv_flit_ends_after_gate_shut*} 15m
}
# Remaining covers need a few flits in one direction and none in the other,
# with clocks at the same rate
set runs {{tx_clk == clk} {rst || fdi_data == 0} {rst || rdi_rx_data == 0}
  {rst || settings_in_flitTime == 8'd4 && settings_in_ignoreTime == 12'd8}}
reach sends {*.txGate.* *.flitTx.* *.flit68Tx.* *.retryTx.* *.u_stream_inv.*
  *.u_format_inv.* *_adapter_mainband_tx_* *cover_adapter_mainband_adapter_flit
  *fdi_beat_equals_rdi_payload_beat:* *adapter_beats_only_between_flits:*
  *no_rdi_output_while_tx_shut:* *no_trdy_while_tx_shut:*
  *adapter_flits_have_all_beats:*} \
  [concat $runs {{!rx_clk} {rst || !rdi_rx_valid}}] 10m
reach gets {*} [concat $runs {{rst || !fdi_irdy && !fdi_valid}
  {rst || !tx_gate_in}}] 10m
# Receive clock stops for the time that the watch waits. These two covers
# are deeper than the others and ran out of time together with them.
reach parks {*assert_adapter_mainband_inv_parked_shut_flag_consistent*} \
  [concat $runs {{rst || !fdi_irdy && !fdi_valid} {rst || !tx_gate_in}}] 20m
set open {}
foreach p [get_property_list -include {type cover}] {
  if {[get_status $p] in {undetermined unprocessed} && \
      ![info exists result_task($p)]} { lappend open $p }
}
if {[llength $open]} {
  prove -property $open -with_proven -engine_mode {Hp Ht B} -time_limit 20m
}

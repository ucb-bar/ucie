# Covers that are too deep for a free search. Each group gets a task of its own
# where the inputs are held to what leads there. That only narrows the inputs,
# so a state covered there is reachable without the restriction too.
#   quiet     RAW mode lasts and nothing arrives
#   late      our Adapter still sends while RAW mode lasts
#   apart     only messages for the training logic come from the link
#   answer    only the training logic sends, and waits for its response
#   lasting   RAW mode lasts, and then a request is sent and is answered
#   blocked   the Adapter's clocks stop while messages come from the link
#   line      messages for the training logic wait behind those
#   credits   the Adapter keeps the credits of the remote's requests
# The covers are named by a list of patterns.
proc lead {name which inputs} {
  global covers
  set led [named $covers [join $which |]]
  task -create $name -source_task <embedded> -copy_assumes -copy_stopats \
    -copy $led
  task -set $name
  assume -name assume_$name $inputs
  assume -name assume_${name}_reset {@(posedge clk) ##1 !rst}
  return $led
}
set opcode {u_fv.deserializer_bits[4:0]}
set good {!u_fv.deserializer_invalid &&
  !u_fv.deserializer_control_parity_error}
set from_link {!u_fv.link_spacing_enforced &&
  u_fv.remote_exceeds_request_limit && !layer_in_valid}
set awake {!rdi_txHold && !link_ctrl_freezeAcceptingPackets && !linkReset}
set for_layer "$opcode == 5'b10010 &&
  u_fv.deserializer_bits\[58:56\] == 3'b110"
set covers [lsearch -all -inline -not -regexp \
  [get_property_list -task <embedded> -include {type cover}] $own_stage]
foreach {name which inputs} [list \
  quiet {
      channel_no_old_request_after_drain_time:precondition
      channel_old_requests_drained_in_reset:precondition
    } \
    "u_fv.pl_traffic_bounded && u_fv.requests_stop_with_rdi &&
     !link_ctrl_txMode &&
     !rdi_in_valid && !u_fv.deserializer_valid && !layer_in_valid &&
     !rdi_txHold && !linkReset && $good" \
  late {channel_no_adapter_request_late_in_reset:precondition} \
    "$good && !u_fv.deserializer_valid && !layer_in_valid &&
     !link_ctrl_txMode && !rdi_txHold" \
  apart {cover_sideband_channel_two_spaced_ltsm_messages$} \
    "u_fv.link_spacing_enforced && $good && $awake && !rdi_in_valid &&
     !layer_in_valid && !urRegAccess && layer_out_ready && $for_layer" \
  answer {channel_response_window_lasts_long_enough:precondition} \
    "u_fv.next_ltsm_message_is_response && $good && !linkReset &&
     !rdi_in_valid &&
     !u_fv.deserializer_valid && !rdi_txHold"] {
  foreach p [lead $name $which $inputs] {
    prove_back 4 -property [in_task $name $p] -time_limit 10m
    set result_task($p) $name
  }
  task -set <embedded>
}
wait_back

# Reaches one point after another, each from the end of the previous trace, and
# returns the last one. A point without a condition is a cover of the checker.
# After a point that isn't reached, the later ones stay open.
proc walk {task ways from} {
  global covers result_task
  set reached $from
  set last $from
  foreach {way point} $ways {
    if {$point eq {}} {
      set p [lsearch -inline -regexp $covers "$way\$"]
      if {$p eq {}} { error "there is no cover $way" }
      set result_task($p) $task
      set next [in_task $task $p]
    } else {
      set next ${task}::$way
      cover -name $way "@(posedge clk) disable iff (rst) $point"
    }
    if {$last ne {} && [get_status $last] ne "covered"} { continue }
    # Trace can end where the assumptions allow no further step. Then the
    # search restarts from earlier points.
    foreach start [expr {$reached eq {} ? {{}} : [lrange $reached 0 2]}] {
      set begin [expr {$start eq {} ? {} : [list -from $start]}]
      prove -property $next {*}$begin -time_limit 10m -engine_mode {Ht AM}
      if {[get_status $next] eq "covered"} { break }
    }
    set reached [linsert $reached 0 $next]
    set last $next
  }
  return $last
}

# RAW mode lasts for more than 1000 cycles before the first Link
proc to_first_link {name} {
  set ways {}
  for {set n 100} {$n <= 1000} {incr n 100} {
    lappend ways ${name}_first_$n "u_fv.cycles_in_raw_mode == 11'd$n"
  }
  # Nothing arrives right there, or the next packet is 80 cycles away
  lappend ways ${name}_up {link_ctrl_txMode && !urRegAccess &&
    u_fv.tx_packet_mode_q && u_fv.cycles_since_link_arrival > 7'd75}
  return $ways
}

# Covers at the end of a walk, each from its last point
proc walk_covers {task led from} {
  foreach p $led { walk $task [list [regsub {.*u_fv\.} $p {}] {}] $from }
}

# With 32 credits the next ones are too deep or too slow without intermediate
# points. The Link stays up, as a Link that ends needs a RESET before the next
# packet.
set stays {!linkReset && !u_fv.raw_mode_lasts && !u_fv.pl_messages_unknown &&
  (!u_fv.tx_packet_mode_q || link_ctrl_txMode && link_ctrl_rxMode)}
# Inputs that never change are fixed to values that keep the search short
set led [lead lasting \
  {
    channel_completion_in_bounded_traffic
    channel_inv_bounded_(one_)?completion
    channel_min_raw_mode_time:precondition
    channel_request_eventually_(sent|delivered):precondition
    channel_inv_progress_(completion|req)_within_pause:precondition
    assert_traffic_pause_packet_sent_in_time:precondition
  } \
  "u_fv.link_traffic_bounded && u_fv.remote_sends_one_request &&
   !u_fv.remote_exceeds_request_limit &&
   u_fv.adapter_keeps_credits && u_fv.traffic_pauses_enabled &&
   !u_fv.next_ltsm_message_is_response &&
   !u_fv.request_abandoned && !u_fv.stall_ends_response && !layer_in_valid &&
   !linkReset &&
   !rdi_txHold && $good && (link_ctrl_txMode ?
     !link_ctrl_freezeAcceptingPackets :
     !rdi_in_valid && !u_fv.deserializer_valid)"]
# Cover on the message pause needs a waiting answer
set waits [named $led {u_message_pause}]
set up [walk lasting [to_first_link l] {}]
walk_covers lasting [lsearch -all -inline -not -regexp $led \
  {u_message_pause}] $up
walk_covers lasting $waits [walk lasting \
  {l_asks u_fv.remote_request_received l_asked u_fv.pl_request_first_phase} $up]
task -set <embedded>

# All messages are identical, and none leaves from the first one on. They fill
# the two queues toward the Adapter.
set led [lead blocked {
    channel_link_blocked_by_full_queue$
    channel_link_blocked_only_when_queues_full:precondition
    deserializer_output_offer_held_until_ready:precondition
  } \
  "$from_link && $good && $stays && u_fv.tx_hold_unbounded && !rdi_in_valid &&
   $opcode == 5'b10010 && (u_fv.pl_messages_pending == '0 || rdi_txHold)"]
assume -name assume_blocked_same {@(posedge clk)
  ##1 $stable(u_fv.deserializer_bits)}
proc fill {name parts} {
  set ways {}
  for {set part 1} {$part <= $parts} {incr part} {
    lappend ways ${name}_$part "rdi_txHold &&
      u_fv.pl_messages_pending == (verif_cfg_pkg::CREDITS * $part + 7) / 8"
  }
  return $ways
}
walk_covers blocked $led [walk blocked [fill f 16] {}]
task -set <embedded>

# Message for the training logic waits behind another only when messages for
# the Adapter block the queue that they share. A hold that ends doesn't return,
# so the clocks are held stopped up to the last point, and the hold is free only
# from there on.
set led [lead line {u_ltsm_rx_path.*behind} \
  "$from_link && $good && $stays && u_fv.tx_hold_unbounded && !rdi_in_valid &&
   $opcode == 5'b10010"]
assume -name assume_line_same {@(posedge clk) ##1 $stable(
  {u_fv.deserializer_bits[127:63], u_fv.deserializer_bits[61:59],
   u_fv.deserializer_bits[55:0]})}
set ways [fill n 8]
lappend ways n_two {rdi_txHold && u_fv.ltsm_rx_messages_pending == 2 &&
  !u_fv.u_ltsm_rx_path.followed}
walk_covers line $led [walk line $ways {}]
task -set <embedded>

# Requests differ only in their tags, as each open one has its own. A credit
# is returned only once none is left.
set led [lead credits \
  {
    u_pl_cfg_bus.cover_sideband_bus_no_credit_available
    u_pl_cfg_bus.cover_sideband_bus_completion_without_credit
    u_pl_cfg_bus.cover_sideband_bus_credit_returned_with_none_available
  } \
  "$from_link && $good && $stays && $awake && !u_fv.remote_requests_limited &&
   !u_fv.remote_sends_one_request && u_fv.adapter_keeps_credits &&
   (!rdi_txCreditReturn || u_fv.u_pl_cfg_bus.credits == '0) &&
   ($opcode == 5'b00000 || $opcode == 5'b10000)"]
assume -name assume_credits_same {@(posedge clk) ##1 $stable(
  {u_fv.deserializer_bits[127:63], u_fv.deserializer_bits[61:27],
   u_fv.deserializer_bits[21:0]})}
set ways {}
for {set part 15} {$part >= 0} {incr part -1} {
  lappend ways c_$part \
    "u_fv.u_pl_cfg_bus.credits == verif_cfg_pkg::CREDITS * $part / 16"
}
walk_covers credits $led [walk credits $ways {}]
task -set <embedded>

# These aren't deep, but with 32 places in each queue a free search doesn't
# reach them. The inputs that never change all have their least restrictive
# values.
#   pattern   the pattern is sent before PACKET mode begins
#   mode      a word of RAW mode is still pending as PACKET mode begins
#   dropped   a message waits as the remote becomes unreachable
#   spent     the Adapter spends all its credits while it owes an answer
#   gone      an answer waits for the Adapter as the Link goes down
#   after     the training logic takes a message after the answer it waited for
set loose {!u_fv.link_spacing_enforced && u_fv.remote_exceeds_request_limit &&
  u_fv.tx_hold_unbounded &&
  !u_fv.remote_requests_limited && !u_fv.requests_stop_with_rdi &&
  !u_fv.raw_mode_lasts &&
  !u_fv.stall_ends_response && !u_fv.traffic_pauses_enabled &&
  !u_fv.remote_sends_one_request &&
  !u_fv.request_abandoned && u_fv.adapter_keeps_credits}
set raw_only "$loose && $good && !u_fv.next_ltsm_message_is_response &&
  !u_fv.deserializer_valid && !rdi_in_valid && !linkReset"
set resting {u_fv.all_packets_sent_q && link_ctrl_freezeAcceptingPackets}
set spending {w_owes {u_fv.remote_requests_at_adapter != '0 &&
  link_ctrl_txMode}}
for {set part 15} {$part >= 0} {incr part -1} {
  lappend spending w_$part "u_fv.remote_requests_at_adapter != '0 &&
    link_ctrl_txMode &&
    u_fv.u_lp_cfg_bus.credits == verif_cfg_pkg::CREDITS * $part / 16"
}
foreach {name which inputs ways} [list \
  pattern {cover_sideband_channel_packet_mode_after_pattern_words$} $raw_only {
    p_in {u_fv.pattern_words_pending != '0}} \
  mode {
      channel_serializer_mode_change_delayed_by_word:precondition1
      channel_packet_mode_starts_later_than_asked$
      channel_word_left_at_packet_mode_start$
    } $raw_only {
    m_waits {!link_ctrl_txMode && u_fv.last_sent_is_ltsm_word &&
      u_fv.serializer_sending && u_fv.serializer_valid &&
      u_fv.pattern_words_pending == '0}} \
  dropped {cover_sideband_channel_message_dropped_when_unreachable$} \
    "$loose && $good && !u_fv.next_ltsm_message_is_response &&
     !layer_in_valid &&
     !u_fv.deserializer_valid" [list \
    d_waits "$resting && !urRegAccess && u_fv.lp_messages_pending != '0 &&
      !u_fv.lp_message_drop_unknown" \
    d_gone {urRegAccess} d_back {$fell(urRegAccess) &&
      !u_fv.lp_message_drop_unknown}] \
  spent {
      u_lp_cfg_bus.cover_sideband_bus_no_credit_available$
      u_lp_cfg_bus.cover_sideband_bus_completion_without_credit$
      u_lp_cfg_bus.cover_sideband_bus_credit_returned_with_none_available$
    } \
    "$loose && $good && !u_fv.next_ltsm_message_is_response &&
     !layer_in_valid &&
     !linkReset && !link_ctrl_freezeAcceptingPackets &&
     !u_fv.lp_cfg_bad_parity &&
     (!u_fv.lp_cfg_first_phase ||
      u_fv.lp_cfg_opcode inside {5'b00000, 5'b10000, 5'b10010}) &&
     (u_fv.remote_requests_at_adapter == '0 ? !rdi_in_valid :
      !u_fv.deserializer_valid &&
      (!u_fv.serializer_ready || u_fv.u_lp_cfg_bus.credits == '0))" $spending \
  gone {channel_no_old_completion_in_next_link:precondition1} \
    "$loose && $good && !u_fv.next_ltsm_message_is_response &&
     !layer_in_valid &&
     (u_fv.local_request_state != u_fv.RESPONSE_QUEUED ||
      rdi_txHold && !rdi_in_valid && !u_fv.deserializer_valid)" [list \
    n_away {u_fv.local_request_state == u_fv.RESPONSE_AWAITED} \
    n_waits "$resting && !urRegAccess &&
      u_fv.local_request_state == u_fv.RESPONSE_QUEUED" \
    n_gone {urRegAccess && u_fv.local_response_unreachable}] \
  after {cover_sideband_channel_ltsm_response_delivered$} \
    "$loose && $good && u_fv.next_ltsm_message_is_response && !rdi_in_valid &&
     !linkReset &&
     (!u_fv.deserializer_valid || $for_layer)" {
    a_sent {u_fv.response_awaited && u_fv.request_word_left &&
      u_fv.cycles_since_request_left == 7'd32}
    a_over {$fell(u_fv.response_awaited)}}] {
  set led [lead $name $which $inputs]
  walk_covers $name $led [walk $name $ways {}]
  task -set <embedded>
}

# Request that arrives and is answered in RESET, and its tag is used again in
# the next Link. The end of that sequence is some 2000 cycles deep, as RAW mode
# lasts 1024 before the first Link too. The request begins with linkReset, as
# our Adapter starts none later. So the sequence is reached in pieces, each from
# the end of the previous trace, and the first one starts at reset.
task -create again -source_task <embedded> -copy_assumes -copy_stopats \
  -copy [named $covers \
    {channel_(request_answered_in_reset|tag_reused_after_reset)$}]
task -set again
assume -name assume_again_reset {@(posedge clk) ##1 !rst}
assume -name assume_again {@(posedge clk)
  u_fv.link_traffic_bounded && !u_fv.remote_exceeds_request_limit &&
  !layer_in_valid && !rdi_txHold &&
  !u_fv.deserializer_valid && !u_fv.deserializer_invalid &&
  !u_fv.deserializer_control_parity_error &&
  (link_ctrl_txMode || link_ctrl_freezeAcceptingPackets) &&
  (!linkReset || u_fv.tx_packet_mode_q) &&
  (!rdi_in_valid || linkReset || u_fv.link_end_seen &&
    (link_ctrl_txMode || u_fv.cycles_in_raw_mode < 11'd8))}
set ways {}
for {set n 100} {$n <= 1000} {incr n 100} {
  lappend ways h_first_$n "u_fv.cycles_in_raw_mode == 11'd$n"
}
lappend ways h_up {link_ctrl_txMode && !urRegAccess} \
  h_rests {link_ctrl_txMode && link_ctrl_freezeAcceptingPackets &&
    u_fv.all_packets_sent_q} \
  h_enters u_fv.local_request_open_in_reset \
  cover_sideband_channel_request_answered_in_reset {}
# After a Link the start of a piece takes long, so these limits are longer
foreach n {250 500 750 1000} {
  lappend ways h_next_$n "u_fv.answered_in_reset_seen &&
    u_fv.cycles_in_raw_mode == 11'd$n"
}
lappend ways h_up_again {u_fv.answered_in_reset_seen && link_ctrl_txMode &&
  !urRegAccess} cover_sideband_channel_tag_reused_after_reset {}
walk again $ways {}
task -set <embedded>

# Request of the remote from before a RESET. It is sent to the Adapter when
# RAW mode begins, or the Adapter answers it as late as the start of the next
# training. Our own Adapter starts no completion that late,
# assert_d2d_adapter_no_late_answer, so this scenario needs an Adapter that is
# freer than ours.
task -create old -source_task <embedded> -copy_assumes -copy_stopats \
  -copy [named $covers \
    [join {
      channel_request_delivered_in_raw_mode$
      channel_old_completion_ends_before_new_request:precondition1$
    } |]]
task -set old
assume -name assume_old_reset {@(posedge clk) ##1 !rst}
assume -name assume_old {@(posedge clk)
  u_fv.link_traffic_bounded && !u_fv.remote_exceeds_request_limit &&
  !u_fv.remote_sends_one_request &&
  u_fv.adapter_keeps_credits && !u_fv.traffic_pauses_enabled &&
  !u_fv.next_ltsm_message_is_response &&
  !u_fv.request_abandoned && !u_fv.stall_ends_response && !layer_in_valid &&
  (!rdi_txHold || u_fv.cycles_since_link_arrival < 7'd16) &&
  !u_fv.deserializer_invalid && !u_fv.deserializer_control_parity_error &&
  (link_ctrl_txMode || link_ctrl_freezeAcceptingPackets) &&
  (!linkReset || u_fv.tx_packet_mode_q) &&
  (!rdi_in_valid || u_fv.link_present && u_fv.reset_credits_returned) &&
  (!u_fv.link_present || u_fv.cycles_in_raw_mode > 11'd1000 ||
  link_ctrl_txMode) &&
  (u_fv.tx_packet_mode_q ||
    !u_fv.deserializer_valid && !u_fv.u_deserializer_pins.packet_arrives)}
set at_rest {link_ctrl_txMode && link_ctrl_freezeAcceptingPackets &&
  u_fv.all_packets_sent_q}
set up [walk old [to_first_link o] {}]
walk old {cover_sideband_channel_request_delivered_in_raw_mode {}} \
  [walk old [list o_rests $at_rest] $up]
# Adapter sends nothing until that late point, otherwise its answer would
# close the request. The credit is returned before.
set open {u_fv.u_answer_credit.completions_pending != '0}
set paid "$open && u_fv.u_answer_credit.credits_pending == '0"
set ways [list o_asks u_fv.received_request \
  o_asked u_fv.pl_request_first_phase \
  o_owes "$at_rest && $open" o_ends "linkReset && $open"]
foreach n {250 500 750 1000} {
  lappend ways o_next_$n "$paid && u_fv.cycles_in_raw_mode == 11'd$n"
}
walk old [concat $ways {
  assert_sideband_channel_old_completion_ends_before_new_request:precondition1
  {}}] $up
task -set <embedded>

# Credits and the Stalls come from traffic after the first RESET, which is
# just as deep. The Link stays up from then on. Inputs that are free from the
# first cycle on are fixed to values that keep the search short. With
# adapter_keeps_credits a credit need not be returned, but it may be. The
# Adapter sends nothing while the remote has a request open, as these covers
# don't need its answer.
task -create busy -source_task <embedded> -copy_assumes -copy_stopats \
  -copy [named $covers \
    {channel_(completion_after_stall_\w+|credit_returned_for_\w+)$}]
task -set busy
assume -name assume_busy_reset {@(posedge clk) ##1 !rst}
assume -name assume_busy_free {@(posedge clk)
  u_fv.adapter_keeps_credits && !u_fv.traffic_pauses_enabled &&
  !u_fv.next_ltsm_message_is_response &&
  !u_fv.request_abandoned && !u_fv.stall_ends_response &&
  !u_fv.tx_hold_unbounded}
assume -name assume_busy {@(posedge clk)
  u_fv.link_traffic_bounded && !u_fv.remote_exceeds_request_limit &&
  !layer_in_valid && !rdi_txHold &&
  !u_fv.deserializer_invalid && !u_fv.deserializer_control_parity_error &&
  (!rdi_in_valid || u_fv.remote_requests_pending == '0 &&
  !u_fv.received_request) &&
  !linkReset && (link_ctrl_txMode ?
    !u_fv.tx_packet_mode_q || !link_ctrl_freezeAcceptingPackets :
    !u_fv.tx_packet_mode_q && link_ctrl_freezeAcceptingPackets &&
    !rdi_in_valid &&
      !u_fv.deserializer_valid && !u_fv.u_deserializer_pins.packet_arrives)}
set up [walk busy [to_first_link b] {}]
# Link delivers one packet in 80 cycles, so the way to the next one is split
# into pieces too, and hold is the condition that has to last meanwhile
proc rest {name hold} {
  set ways {}
  foreach n {15 30 45 60 75} {
    lappend ways ${name}_$n "u_fv.cycles_since_link_arrival == 7'd$n && ($hold)"
  }
  return $ways
}
# Request of the remote is sent to the Adapter, and a message arrives while
# the Adapter still holds the credit of that request
set asked [walk busy {b_comes u_fv.received_request
  b_goes_up u_fv.pl_request_first_phase} $up]
walk busy {cover_sideband_channel_credit_returned_for_request {}} $asked
# Its answer hasn't started, as the credit is returned soon after the answer
# starts
set owed "u_fv.u_answer_credit.credits_pending != '0 &&
  u_fv.remote_requests_at_adapter != '0 &&
  link_ctrl_rxMode"
set both [walk busy [concat [rest b_rest $owed] [list \
  b_message "$owed && u_fv.received_adapter_message" \
  b_both "$owed && u_fv.u_message_credit.credits_pending != '0"]] $asked]
foreach name {message message_soon request_soon} {
  walk busy [list cover_sideband_channel_credit_returned_for_$name {}] $both
}
# Our request is sent, followed by its Stalls and the answer
set away "u_fv.local_request_state == u_fv.RESPONSE_AWAITED && link_ctrl_rxMode"
set quiet {u_fv.cycles_since_link_arrival > 7'd75}
set answered "u_fv.local_request_state == u_fv.RESPONSE_QUEUED"
set sent [walk busy [list \
  b_enters "u_fv.local_request_accepted && !u_fv.local_request_is_loopback &&
    $quiet" \
  b_away "$away && $quiet"] $up]
set stalled "$away && u_fv.local_stall_count == 2'd1"
set one [walk busy [concat [list b_one $stalled] [rest b_after_one $stalled]] \
  $sent]
foreach {name more} {once {u_fv.local_stall_count == 2'd1}
    twice {u_fv.local_stall_count == 2'd2} two_requests u_fv.other_stall_seen} {
  set ways {}
  if {$name ne "once"} {
    set ways [concat [list b_$name "$away && $more"] \
      [rest b_after_$name "$away && $more"]]
  }
  lappend ways b_answer_$name "$answered &&
    $more" cover_sideband_channel_completion_after_stall_$name {}
  walk busy $ways $one
}
task -set <embedded>

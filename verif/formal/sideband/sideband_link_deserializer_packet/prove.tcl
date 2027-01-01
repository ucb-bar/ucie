# Free clocks make the end to end checks deep, so each assert is proven by
# one step of induction, on two consecutive cycles in which the earlier ones
# hold. The asserts are a Jasper proof structure, a chain of groups in which
# each group is proven with every group before it assumed. Those of one group
# depend on each other. Jasper carries a result back to the property only when
# everything it depends on is proven. The order is:
#   - the counts of the clocks and the crossing
#   - the framing, how long the link has been silent, and its flops
#   - the crossing of the strobes that count the silence
#   - the capture itself, where index, length, mode and data all depend on each
#     other, and so does the containment, which checks if the bits so far are
#     the SBINIT pattern
#   - whether the data after a long silence is a remote that started over
#   - the queue into clk
#   - the packet in that queue, and the reports
#   - the rules at the ports
# A step with every helper of the target enabled is too hard for the engines, so
# this order is needed. sideband_link_deserializer_packet_slow sets slow and has
# its own steps for the queue, because two packets may be queued there.
set chain {
  {sideband_clocks_clk_count_no_wrap sideband_clocks_rx_count_no_wrap}
  {inv_activity_ahead_of_clk_bounded
   inv_crossing_edge_counts_bounded
   inv_crossing_at_most_two_rx_rises}
  {inv_crossing_sides_in_step
   inv_crossing_ready_chain_in_time
   inv_crossing_rx_rises_match_level
   inv_crossing_edges_alternate
   inv_crossing_min_clk_cycles
   inv_crossing_ready_chain_monotonic
   inv_crossing_few_edges_before_clk}
  {inv_crossing_every_bit_captured inv_capture_model_flags_consistent}
  {inv_crossing_index_in_cut_word inv_crossing_capture_index_bounded}
  {inv_crossing_never_flushed inv_crossing_pointers_gray_coded inv_crossing_clock_ratio_bounded}
  inv_inside_flag_changes_with_capture
  inv_inside_flag_history_stable
  inv_inside_flag_stages_in_order
  inv_framing_pulse_after_gap
  inv_silence_open_only_after_gap
  inv_loss_flag_changes_with_capture
  inv_loss_flag_history_stable
  inv_loss_flag_stages_in_order
  inv_loss_flag_zero_in_raw_mode
  inv_loss_report_after_gap_or_restart
  {inv_silence_gap_count_bounded
   inv_silence_history_consistent
   inv_silence_activity_stages_in_order}
  {inv_silence_idle_only_at_packet_start inv_silence_counts_equal}
  {inv_capture_packet_length_legal
   inv_silence_first_captures_counted
   inv_silence_covers_remote_gap
   inv_capture_gap_expired_before_word}
  {inv_silence_activity_steps_after_word
   inv_silence_gap_count_after_word
   inv_silence_all_falls_captured
   inv_silence_activity_steps_in_word
   inv_silence_activity_changes_in_word
   inv_silence_gap_count_after_change
   inv_silence_last_change_consistent}
  {inv_capture_stable_gap_count_bounded inv_silence_count_matches_gap}
  inv_silence_count_zero_unless_open
  inv_report_gap_length_consistent
  inv_silence_not_open_in_raw_mode
  inv_stable_framing_armed
  inv_capture_stable_time_short_in_word
  inv_silence_matches_remote_gap
  inv_stable_in_raw_mode
  inv_capture_index_zero_after_raw_gap
  inv_silence_busy_since_first_capture
  inv_capture_gap_counts_when_stable
  inv_silence_before_word_matches
  inv_capture_containment_reset_short
  inv_silence_ended_by_mid_word
  {inv_capture_no_gap_pulse_in_word
   inv_silence_open_raw_word_was_cut
   inv_silence_not_counted_in_raw_mode
   inv_silence_idle_stages_in_order
   inv_capture_complete_word_matches
   inv_capture_containment_matches_model
   inv_capture_packet_mode_matches_word
   inv_capture_length_matches_opcode
   inv_silence_busy_only_in_packet
   inv_silence_idle_time_covers_gap
   inv_silence_closed_before_first_word
   inv_capture_index_matches_word
   inv_silence_header_wait_not_ended
   inv_capture_framing_armed_after_cut
   inv_capture_inside_flag_matches_word
   inv_capture_index_in_gap
   inv_silence_busy_stages_in_order
   inv_silence_open_after_gap_expiry
   inv_capture_counter_matches_ui
   inv_capture_header_held_for_data
   inv_capture_data_matches_word
   inv_restart_pattern_flag_matches_word
   inv_report_idle_covers_crossing
   inv_report_stages_in_order
   inv_report_copies_match_synchronizer
   inv_report_age_matches_stages}
  inv_capture_data_only_after_header
  inv_restart_open_in_header_wait
  inv_restart_mark_after_half_reset
  inv_restart_mark_matches_silence
  inv_restart_mark_stable_in_data
  inv_restart_data_is_pattern
  inv_restart_late_data_is_not_pattern
  inv_restart_mark_stages_in_order
  inv_restart_detected_at_word_end
  inv_restart_toggle_matches_model
  inv_restart_toggle_stages_in_order
  inv_restart_toggle_changes_once
  inv_crossing_enqueue_only_at_word_end
  inv_crossing_queue_operational
}
if {[info exists slow]} {
  lappend chain {*}{
    {inv_capture_mode_seen_before_packet inv_capture_index_zero_after_cut}
    {inv_capture_containment_reset_over inv_capture_header_checks_match}
    {inv_capture_port_model_matches inv_capture_pulse_over_before_word}
    inv_crossing_operational_state_kept
    inv_crossing_min_ui_between_packets
    {inv_silence_idle_after_packet_end inv_crossing_packet_distance_matches}
    inv_loss_flag_held_in_cut_gap
    {inv_loss_pending_only_in_cut_gap
     inv_loss_pending_until_gap_expiry
     inv_restart_report_matches_event}
    {inv_loss_only_after_capture inv_loss_report_age_bounded}
    inv_slow_queue_packet_offered_at_end
    {inv_crossing_empty_before_first_word
     inv_slow_queue_counts_match
     inv_slow_queue_at_most_two
     inv_slow_queue_idle_covers_crossing
     inv_slow_queue_write_pointer_in_order
     inv_slow_queue_output_valid_when_due
     inv_slow_queue_read_pointer_in_order
     inv_slow_queue_ready_only_with_room
     inv_slow_queue_room_seen_in_time
     inv_slow_queue_accepts_with_room
     inv_slow_queue_ages_consistent}
    inv_slow_queue_word_toggle_crosses
    {inv_slow_queue_word_start_room_kept inv_slow_queue_room_or_stall_in_word}
    inv_slow_queue_waits_for_room
    inv_slow_queue_next_age_bounded
    {inv_crossing_sent_packet_valid inv_crossing_no_data_bits_zero}
    {inv_slow_queue_entries_match_sent inv_slow_queue_entries_valid}
    inv_slow_queue_messages_after_error
    {inv_slow_queue_output_matches_entry inv_slow_queue_stalled_packet_stable}
    bad_header_report_has_cause
    bad_header_reported_in_time
    inv_report_age_from_reserved_opcode
    inv_slow_queue_order_after_bad_header
    {inv_slow_queue_room_follows_arrival inv_slow_queue_min_arrival_cycles}
    loss_reported_in_time
  }
} else {
  lappend chain {*}{
    {inv_crossing_empty_before_first_word inv_crossing_steps_in_order}
    {inv_crossing_queue_has_room inv_crossing_read_pointer_returned}
    inv_crossing_tracked_word_offered
    {inv_capture_mode_seen_before_packet inv_capture_index_zero_after_cut}
    {inv_capture_containment_reset_over inv_capture_header_checks_match}
    {inv_capture_port_model_matches inv_capture_pulse_over_before_word}
    {inv_silence_idle_after_packet_end inv_crossing_packet_distance_matches}
    inv_loss_flag_held_in_cut_gap
    {inv_loss_pending_only_in_cut_gap
     inv_loss_pending_until_gap_expiry
     inv_restart_report_matches_event}
    {inv_loss_only_after_capture inv_loss_report_age_bounded}
    {inv_crossing_stall_bounded inv_crossing_operational_state_kept}
    inv_crossing_min_ui_between_packets
    inv_crossing_stall_matches_port
    inv_crossing_ready_before_word_end
    {inv_crossing_ages_consistent inv_crossing_pending_while_in_queue}
    inv_crossing_output_matches_entry
    inv_crossing_stalled_packet_stable
    inv_crossing_sent_packet_valid
    inv_crossing_no_data_bits_zero
    inv_crossing_entry_is_tracked_word
    inv_capture_only_messages_after_error
    bad_header_report_has_cause
    bad_header_reported_in_time
    inv_report_age_from_reserved_opcode
    inv_crossing_min_output_spacing
    loss_reported_in_time
  }
}

proc pick_asserts {name_pattern} {
  set asserts [get_property_list -include {type assert}]
  set picked [lsearch -all -inline -regexp $asserts $name_pattern]
  if {[llength $picked] == 0} { error "no assert is named $name_pattern" }
  return $picked
}
proc to_root_names {property_list} {
  set root_names {}
  foreach p $property_list { lappend root_names [regsub {^[^:]*::} $p ROOT::] }
  return $root_names
}

set groups {}
set chained_asserts {}
foreach group $chain {
  set properties [pick_asserts "assert_(link_deserializer_)?([join $group |])\$"]
  if {[llength $properties] != [llength $group]} {
    error "a helper of $group is missing"
  }
  lappend groups $properties
  lappend chained_asserts {*}$properties
}

# Every other assert is a rule, and the rules depend only on the helpers
foreach p [get_property_list -include {type assert}] {
  if {$p ni $chained_asserts} { lappend groups [list $p] }
}

proof_structure -init ROOT -copy_all
set roots {}
foreach group $groups { lappend roots [to_root_names $group] }
set nodes [dict get [proof_structure -create assume_guarantee -from ROOT \
  -property $roots -op_name LINK_DESERIALIZER] imp_nodes]

proc has_open_asserts {t} {
  foreach p [get_property_list -task $t -include {type assert}] {
    if {[get_status $p] ne "proven"} { return 1 }
  }
  return 0
}
foreach t $nodes {
  set properties [get_property_list -task $t -include {type assert}]
  # First cycles from reset, then the step, and then the step again, which
  # only combines the two
  prove -property $properties -time_limit 10s
  if {[has_open_asserts $t]} { prove -sst 2 -property $properties -time_limit 2m }
  if {[has_open_asserts $t]} { prove -sst 2 -property $properties -time_limit 2m }
  if {[has_open_asserts $t]} { prove -property $properties -time_limit 10m }
  puts "CHAIN $t [has_open_asserts $t] open: [regsub -all {\S*assert_} $properties {}]"
}
proof_structure -propagate

# formal.tcl reports each assert with the result that the proof structure
# carried back
foreach p [get_property_list -task <embedded> -include {type assert}] {
  set result_task($p) ROOT
}

# Most covers are too deep for a free search, as a packet takes about 300 clock
# edges and a silence thousands. They run in one task for each walk of
# sideband_link_walk_model, with both clocks in step and the inputs held to the
# walk. That only narrows the inputs, so what is reached there is reachable. The
# deepest cover of a walk goes first, because its trace covers the others. A
# search through a silence takes up to an hour, so it starts at the clock edge
# given with the walk, where that cover is reached.
set walks [list \
  3 2680 cover_link_deserializer_message_after_cut_word$ \
    {cover_link_deserializer_loss_reported_after_bad_header} \
  6 2680 cover_link_deserializer_packet_after_cut_data$ {} \
  7 2768 cover_link_deserializer_packet_after_remote_restart$ \
    [join {loss_reported_after_remote_restart restarted_remote_(silent|sends_pattern)
      loss_report_has_cause:} |] \
  11 2432 cover_link_deserializer_loss_reported_twice$ {} \
  5 2488 cover_link_deserializer_packet_after_cut_header$ \
    {link_deserializer_cut_word_not_delivered} \
  9 2488 cover_link_deserializer_packet_after_cut_raw_word$ {} \
  8 1696 cover_link_deserializer_late_data_accepted$ \
    {assume_link_deserializer_late_data_is_not_pattern} \
  0 1 cover_link_deserializer_packet_without_data_received$ \
    [join {cover_link_deserializer_packet_with packets_only_after_packet_mode:
      deserializer_output_(offer_held_until_ready|min_packet_spacing
      control_parity|opcode_supported)} |] \
  1 1 cover_link_deserializer_message_after_second_bad_header$ \
    [join {message_(after_bad_header|after_bad_header_in_time:)
      only_phy_messages_after_bad_header: bad_header_(report_seen|report_has_cause)
      deserializer_output_(only_phy_messages|control_parity)} |] \
  2 1 cover_link_deserializer_message_after_dropped_packet$ {} \
  4 1 cover_link_deserializer_packet_after_sbinit_pattern$ \
    {cover_link_deserializer_sbinit_pattern(_dropped)?$|sbinit_pattern_dropped_silently} \
  10 1 cover_link_deserializer_cut_sbinit_pattern_not_reported$ {} \
  12 1 cover_link_deserializer_message_after_reserved_opcode$ \
    [join {cover_link_deserializer_reserved_opcode_reported$
      reserved_opcode_(reported_in_time|not_delivered)} |]]
if {[info exists slow]} {
  # Covers for waiting packets and a lost one
  lappend walks 14 1 cover_link_deserializer_slow_consumer_packet_after_loss$ \
    [join {cover_link_deserializer_slow_consumer_packet_lost slow_consumer_[a-z_]+:
      deserializer_output_offer_held_until_ready} |] \
    15 1 cover_link_deserializer_slow_consumer_bad_header_behind_two$ \
      {cover_link_deserializer_slow_consumer_bad_header_behind}
}
source $verif_root/formal/sideband/few_at_once.tcl
set covers [get_property_list -task <embedded> -include {type cover}]
set searched {}
foreach {walk first last also_covered} $walks {
  set walk_covers [lsearch -all -inline -regexp $covers $last]
  if {[llength $walk_covers] != 1} { error "no cover for walk $walk" }
  if {$also_covered ne ""} {
    foreach p [lsearch -all -inline -regexp $covers $also_covered] {
      if {$p ni $walk_covers && ![info exists result_task($p)]} { lappend walk_covers $p }
    }
  }
  set t walk$walk
  task -create $t -source_task <embedded> -copy_assumes -copy_stopats \
    -copy $walk_covers
  task -set $t
  assume -name assume_${t}_clk {##1 $changed(clk)}
  assume -name assume_${t}_rx_clk {rx_clk == clk}
  assume -name assume_${t}_no_reset {##1 !rst}
  assume -name assume_${t}_which "u_fv.u_walk.walk == 4'd$walk"
  assume -name assume_${t}_bits {rst ||
    rx_en_in == u_fv.walk_strobe && rx_data_in == u_fv.walk_data}
  assume -name assume_${t}_rest {rst || u_fv.packet_mode_next == u_fv.walk_packet_mode &&
    u_fv.remote_stops_in_word == u_fv.walk_remote_stops &&
    u_fv.remote_restarts == u_fv.walk_remote_restarts}
  # Only in these walks does the consumer stall a packet
  if {$walk ni {0 14 15}} { assume -name assume_${t}_ready {rst || rx_ready} }
  set task_covers {}
  foreach p $walk_covers {
    lappend task_covers [regsub {^[^:]*::} $p ${t}::]
    set result_task($p) $t
  }
  lappend searched {*}$task_covers
  if {$first > 1} { puts "COVERS $t is searched from clock edge $first on" }
  prove_back 1 -property $task_covers -time_limit 20m -per_property_time_limit 0 \
    -engine_mode B -orchestration off -first_trace_attempt $first
  task -set <embedded>
}
wait_back
# Cover that is reached earlier than given is searched from the start
foreach p $searched {
  if {[get_status $p] ne "covered"} {
    puts "COVERS $p is searched from the start"
    prove_back 1 -property $p -time_limit 60m -per_property_time_limit 0 \
      -engine_mode B -orchestration off
  }
}
wait_back
set remaining_covers {}
foreach p $covers { if {![info exists result_task($p)]} { lappend remaining_covers $p } }
prove -property $remaining_covers -time_limit 10m

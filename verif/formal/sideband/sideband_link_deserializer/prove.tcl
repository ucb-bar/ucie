# Free clocks make the end to end check deep, so it is proven on a chain of
# helpers, each group with every group before it assumed.
#   - the stages of the synchronizer, the helpers that depend on no other, then
#     how long the capture count is stable compared with the gap count
#   - the gap, which a clock slip shortens for clk, and that it still re-arms
#     the framing
#   - the changes of the capture count within a word, so no gap is detected
#     there
#   - the capture index compared with the remote's position in its word,
#     together with the index in the gap, as each depends on the other
#   - the captured bits compared with the remote's, at every time step
#   - the queue into clk, one helper at a time. That the queue is empty by the
#     end of a word follows from how a word crosses it, and is far harder before
#     that is proven.
#   - the path of a word through that queue, then of the tracked word
#   - everything else
set checker_path {.*u_fv\.}
proc pick_asserts {name_pattern} {
  set asserts [get_property_list -include {type assert}]
  set picked [lsearch -all -inline -regexp $asserts $name_pattern]
  if {[llength $picked] == 0} { error "no assert is named $name_pattern" }
  return $picked
}
set activity_facts [join {inv_(activity_(steps_legal|stages_in_order|zero_before_first_bit)
  gap_(activity_stable|length_matches_remote_clock|count_bounded)
  activity_history_stable)} |]
set framing_facts [join {inv_(framing_armed_before_first_bit capture_not_contained
  packet_length_legal raw_mode_after_word_start)} |]
foreach name_pattern [concat [list $activity_facts $framing_facts] {
  inv_stable_time_(gap_count_consistent|bounded_at_expiry)
  inv_stable_gap_count_restarted
  inv_stable_framing_armed
  inv_stable_time_covers_remote_gap
  inv_stable_time_min_in_gap
  inv_gap_count_expired_before_word
  inv_capture_index_zero_after_min_gap
  inv_activity_stable_at_word_start
  inv_gap_count_idle_at_word_start
  inv_activity_steps_by_one
  inv_activity_change_visible_in_word
  inv_gap_count_low_after_change
  inv_gap_count_low_in_word
  inv_no_gap_expiry_in_word
  inv_raw_word_length
  inv_(gap_count_consistent|capture_index_matches_ui)
  inv_capture_(position_matches_ui|lane_matches_word)
  inv_capture_counter_matches_ui
  inv_capture_data_matches_word
  inv_queue_clock_ratio_bounded
  inv_queue_(source|sink)_out_of_reset
  inv_queue_(source|sink)_ready
  inv_queue_(captures|clk_cycles)_out_of_reset
  inv_queue_operational_before_word_end
  inv_crossing_(stall_bounded|clock_ratio_bounded|pointers_gray_coded|capture_index_bounded)
  inv_crossing_index_in_cut_word
  inv_crossing_enqueue_only_at_word_end
  inv_crossing_queue_operational
  inv_crossing_min_clk_cycles
  inv_crossing_steps_in_order
  inv_crossing_output_matches_entry
  inv_queue_read_pointer_stable_in_word
  inv_queue_empty_before_word_end
  inv_queue_accepts_tracked_word
  inv_crossing_(raw_mode_held|read_pointer_returned)
  inv_crossing_(word_ends_at_64_bits|queue_has_room)
  inv_queue_accepts_each_word
  inv_crossing_busy_until_word_leaves
  inv_crossing_(tracked_word_enqueued|enqueue_at_word_end)
  inv_crossing_tracked_word_offered
  inv_crossing_entry_is_tracked_word
  inv_crossing_ages_consistent}] {
  set properties [pick_asserts \
    "${checker_path}(g_activity_history.*\\.)?assert_link_deserializer_$name_pattern$"]
  if {$properties eq {}} { error "no helper matches $name_pattern" }
  prove -property $properties -with_proven -time_limit 2h
}
prove -all -with_proven -time_limit 4h

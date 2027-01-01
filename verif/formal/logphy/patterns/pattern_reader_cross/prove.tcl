# Each proof helper of the crossing is inductive only together with the ones
# before it, so each group is proven with all earlier groups assumed. The Sync3
# stages come first. The pace of the alive loop, the park flag, the select of
# the device, the arming and Lane map on a running clock, and the window with
# its close follow. The return path of `served`, the samples of the verdict, the
# edge count beside them and the wait come last.
#
# Helper can be in a generate loop, with one copy for each stage.
set checker_scope {.*u_fv\.(g_\w+\[\d+\]\.)?}
proc pick_assertions {re} {
  lsearch -all -inline -regexp [get_property_list -include {type assert}] $re
}
foreach {names time_limit} {
  {view_passes_reader_handshake view_passes_request} 10m
  {inv_arming_move_time inv_window_open_matches_host
   inv_park_no_edge_yet inv_park_cross_moved_time inv_park_restart_time
   inv_window_as_requester_sees inv_wait_matches_opening
   inv_arming_soon_time inv_arming_now_time} 10m
  {inv_arm_sync_copy inv_done_sync_copy inv_echo_sync_copy
   inv_alive_sync_copy inv_lanes_sync_copy} 10m
  {inv_arm_sync_stage1 inv_done_sync_stage1 inv_echo_sync_stage1
   inv_lanes_sync_stage1 inv_alive_stage1} 20m
  {inv_arm_sync_stage2 inv_done_sync_stage2 inv_echo_sync_stage2
   inv_lanes_sync_stage2 inv_alive_stage2} 20m
  {inv_arm_sync_stage3 inv_done_sync_stage3 inv_echo_sync_stage3
   inv_lanes_sync_stage3} 20m
  {inv_arm_sync_late} 20m
  {inv_echo_sync_fill1 inv_echo_sync_fill2 inv_echo_sync_fill3
   inv_echo_in_flight inv_alive_sync_fill inv_alive_sync_settled
   inv_alive_in_flight_age} 30m
  {inv_switch_echo_first} 20m
  {inv_switch_quiet_count inv_switch_runs_needs_run} 20m
  {inv_echo_age_bound} 20m
  {inv_pace_quiet_in_flight inv_pace_quiet_after_turn
   inv_pace_ticks_before_turn} 20m
  {inv_pace_quiet_bound inv_pace_restart_in_flight
   inv_pace_restart_before_turn} 20m
  {inv_pace_first_turn_bound} 20m
  {inv_no_raise_while_moving inv_switch_quiet_before_turn} 20m
  {inv_no_restart_while_waiting} 20m
  {inv_pace_second_turn} 20m
  {inv_pace_two_turns_by} 20m
  {inv_switch_running_known inv_two_turns_unparked
   inv_one_change_unparks} 30m
  {inv_running_not_parked} 30m
  {inv_alive_quiet_settled inv_alive_edges_since_echo
   inv_alive_quiet_before_turn inv_alive_quiet_in_flight
   inv_alive_pulse_age} 20m
  {alive_pulse_while_running alive_pulse_covers_three_edges} 20m
  {inv_lanes_age_after_echo inv_unpark_change_seen inv_unpark_arm_older} 30m
  {inv_unpark_stages_full} 30m
  {inv_quiet_since_parked} 20m
  {inv_near_request_not_parked inv_long_park_reads_parked} 30m
  {inv_raw_asked_parked inv_raw_chain_order inv_raw_sync_copy} 10m
  {inv_raw_sync_stage1} 20m
  {inv_raw_sync_stage2} 20m
  {inv_raw_sync_stage3} 20m
  {inv_raw_echo_settled inv_raw_parked_two_turns} 20m
  {inv_raw_echo_in_flight inv_raw_echo_landing} 30m
  {inv_raw_parked_at_rest} 30m
  {inv_raw_new_at_rest} 30m
  {inv_raw_new_after_switch inv_raw_unseen_at_rest} 30m
  {inv_restart_before_request} 20m
  {inv_raw_down_near_request} 30m
  {inv_raw_arming_soon_parked} 30m
  {inv_raw_arming_now_parked} 30m
  {inv_raw_lanes_match inv_raw_arm_matches} 30m
  {inv_raw_releasing_arm_full inv_raw_releasing_lanes_full} 30m
  {inv_raw_arm_sampled} 20m
  {inv_raw_release_stage1} 20m
  {inv_raw_release_stage2} 20m
  {inv_raw_release_stage3} 20m
  {inv_raw_release_done inv_raw_release_pace} 20m
  {inv_raw_down_by_echo_limit} 30m
  {inv_raw_stop_bound} 30m
  {raw_copies_move_only_parked raw_copies_match_host} 30m
  {stages_current_as_select_falls} 30m
  {inv_arm_pace} 30m
  {inv_arm_served_running} 30m
  {inv_arm_served_stopped} 30m
  {inv_served_sync_copy} 10m
  {inv_served_chain_order} 20m
  {inv_switch_served} 30m
  {inv_arm_at_raise} 30m
  {inv_arm_moved_running} 30m
  {inv_lanes_older_than_arm} 30m
  {inv_arm_pace_after_raise} 30m
  {inv_arm_pace_stopped inv_arm_kept_stopped} 30m
  {inv_ready_after_arming} 20m
  {ready_in_time} 30m
  {inv_raw_up_only_asked} 20m
  {raw_asked_only_while_waiting} 30m
  {inv_raw_asked_at_rest} 30m
  {raw_select_rises_on_stopped_clk} 30m
  {raw_select_not_sampled_moving} 30m
  {raw_arming_not_sampled_moving raw_lane_map_not_sampled_moving
   raw_request_not_sampled_moving} 30m
  {request_held_for_cause} 30m
  {inv_unsure_change inv_unsure_older_than_restart inv_unsure_turns} 20m
  {inv_unsure_quiet_still} 20m
  {inv_unsure_quiet_no_turn} 20m
  {inv_unsure_quiet_one_turn} 20m
  {inv_unsure_run_bound} 30m
  {inv_hold_bound_moving inv_unsure_stop_bound} 30m
  {inv_hold_bound_restart inv_hold_for_echo} 30m
  {request_hold_ends} 30m
  {inv_running_read_stages_full} 1h
  {inv_move_not_parked inv_move_quiet_since_restart inv_move_quiet_count
   inv_move_quiet_since_raise} 20m
  {lane_map_change_synchronized} 10m
  {inv_clean_late_flop_differs} 20m
  {inv_done_toggle_pair} 20m
  {inv_clean_window_late_differs inv_done_toggle_differs} 30m
  {inv_clean_device_lanes inv_clean_served inv_done_age_over_fresh} 30m
  {inv_word_window_bound} 30m
  {inv_word_window_unserved} 2h
  {inv_word_window_stays_open} 1h
  {inv_answer_reader_on_window} 1h
  {inv_raw_arming_count} 30m
  {reader_starts_once_per_arming} 30m
  {word_falls_in_window} 2h
  {dropped_request_leaves_nothing} 20m
  {inv_request_wait_states} 10m
  {inv_host_wait_count} 30m
  {inv_close_done_toggle inv_close_fresh_count inv_close_arming_held
   inv_close_host_count inv_close_done_not_taken} 20m
  {inv_close_window_bound} 20m
  {inv_close_served inv_close_unserved} 1h
  {inv_close_toggle_age} 20m
  {reader_window_closes} 30m
  {inv_window_is_armed} 20m
  {inv_current_after_raise} 30m
  {inv_no_done_before_ours} 1h
  {inv_reader_has_lane_map} 1h
  {inv_no_early_done inv_no_lane_map_move} 1h
  {reader_uses_window_lane_map} 30m
  {verdict_from_clean_run} 1h
  {inv_served_sync_parked} 20m
  {inv_served_stage1 inv_served_stage2 inv_served_stage3} 20m
  {inv_served_sync_near_raise} 20m
  {inv_served_prev_at_raise} 20m
  {inv_served_prev_before_cross} 20m
  {inv_served_stays inv_served_prev_awaits} 20m
  {inv_served_flipped} 20m
  {inv_started_after_four_edges} 30m
  {inv_stir_gray_code inv_stir_count_step inv_stir_flop} 20m
  {inv_stir_count_history} 20m
  {inv_count_stage0_mix} 20m
  {inv_count_stage1_mix} 20m
  {inv_count_stage2_mix} 20m
  {inv_still_count_is_mix} 30m
  {inv_no_stir_before_sample} 30m
  {inv_verdict_same_without_stir inv_reader_verdict_same} 20m
  {inv_history_same_without_stir} 20m
  {inv_verdict_stage0} 20m
  {inv_verdict_stage1} 20m
  {inv_verdict_stage2} 20m
  {inv_window_current_while_still inv_done_seen_while_still
   inv_still_count_after_raise} 30m
  {inv_served_stage_delay inv_served_history} 20m
  {inv_served_on_stage1} 20m
  {inv_served_on_stage2} 20m
  {inv_served_on_stage3} 20m
  {inv_no_start_means_elsewhere} 30m
  {inv_host_copy_matches_history} 30m
  {inv_final_copy} 30m
  {inv_verdict_at_rise} 30m
  {verdict_is_whole_sample} 20m
  {inv_live_edges_per_cycle inv_live_stirring_edges} 20m
  {inv_live_stirs_sum} 20m
  {inv_live_stirs_sampled} 20m
} {
  set re "${checker_scope}assert_pattern_reader_cross_([join $names |])\$"
  prove -property [pick_assertions $re] -with_proven -time_limit $time_limit
}
# Bound that the interface requires, which follows from the helpers for the
# wait
prove -property [pick_assertions \
  {assert_pattern_reader_host_ready_eventually$}] -with_proven \
  -time_limit 30m
# Creates a task in which every proven assertion is an assumption, for the open
# ones that prove in time only there. No proven assertion used an open one, so
# this is sound, and formal.tcl reads those results from the task. The stopats
# are copied too, or no synchronizer would sample its input late there.
proc open_properties_task {t open} {
  global result_task
  set all [get_property_list -include {type {assert cover}}]
  task -create $t -set -source_task <embedded> -copy_assumes -copy_stopats \
    -copy $all
  foreach p $all {
    if {[get_property_info $p -list type] eq "assert" &&
        [get_status $p] eq "proven"} {
      assume -from_assert [regsub {^[^:]*::} $p ${t}::]
    }
  }
  foreach p $open { set result_task($p) $t }
}
proc names_in_result_task {l} {
  global result_task
  set o {}
  foreach p $l { lappend o [regsub {^[^:]*::} $p $result_task($p)::] }
  return $o
}
# Time that a requester waits for its verdict, and that the reader has
# stopped by then, step by step as above. Each proven step becomes an assumption
# for the next.
set wait {}
set waited_on {inv_(live|ended|echo_sync)_\\w+ inv_echo_in_flight
  verdict_arrives verdict_waits_for_reader_stop}
foreach p [pick_assertions \
    "${checker_scope}assert_pattern_reader_cross_([join $waited_on |])\$"] {
  if {[get_status $p] ne "proven"} { lappend wait $p }
}
open_properties_task wait $wait
foreach names {
  {inv_live_wait_starts_open inv_live_stage_counts inv_live_stir_shows}
  {inv_live_counts_beside}
  {inv_live_stirs_in_wait}
  {inv_live_stirs_bounded}
  {inv_live_stir_restarts}
  {inv_live_no_old_start inv_live_start_stays_seen}
  {inv_live_one_start}
  {inv_live_no_raw_after_answer}
  {inv_live_raw_stays_down}
  {inv_live_select_changes}
  {inv_live_select_bounded}
  {inv_live_done_seen_soon inv_live_still_bounded}
  {inv_live_wait_bound}
  {inv_live_waited_bound}
  {verdict_arrives}
  {inv_ended_last_tick_place inv_ended_starts_on_tick
   inv_ended_window_tick_stirs}
  {inv_ended_still_only_after_done}
  {inv_ended_still_bounded_by_sent}
  {inv_ended_began_on_tick inv_ended_tick_moves_count
   inv_ended_tick_before_wake}
  {{g_ended_past\[1\]\.assert_pattern_reader_cross_inv_ended_reader_stays_current}}
  {inv_ended_reader_stays_current}
  {{g_ended_past\[1\]\.assert_pattern_reader_cross_inv_ended_reader_in_window}}
  {inv_ended_reader_in_window}
  {{g_few_edges\[1\]\.assert_pattern_reader_cross_inv_ended_few_edges_after_done}}
  {inv_ended_few_edges_after_done}
  {inv_ended_no_unseen_stir}
  {inv_ended_no_late_stir}
  {inv_ended_reader_takes_window inv_ended_still_within_done}
  {inv_ended_reader_on_window inv_ended_final_long_after_done}
  {verdict_waits_for_reader_stop}
} {
  set step {}
  foreach p [names_in_result_task [lsearch -all -inline -regexp $wait \
      "(assert_pattern_reader_cross_)?([join $names |])\$"]] {
    if {[get_status $p] ne "proven"} { lappend step $p }
  }
  if {![llength $step]} { continue }
  prove -property $step -with_proven -time_limit 20m
  foreach p $step {
    if {[get_status $p] eq "proven"} { assume -from_assert $p }
  }
}
prove -property [names_in_result_task $wait] -with_proven -time_limit 1h
task -set <embedded>
# Covers of whole windows are too deep for one search. Each group gets a task
# that assumes its scenario, and its trace is found from one waypoint to the
# next, with the whole trace still starting at reset. More assumptions only
# remove traces, so everything that is reached there is reachable here too.
#
# `held` are the assumptions, `points` the waypoints, and `re` selects the
# covers at the end.
proc reach_by_waypoints {name re held points {limit 10m}} {
  global result_task
  set goals {}
  foreach p [lsearch -all -inline -regexp \
      [get_property_list -include {type cover}] $re] {
    if {![info exists result_task($p)] && [get_status $p] ne "covered"} {
      lappend goals $p
    }
  }
  if {![llength $goals]} { return }
  # Trace can end in a state from which the next waypoint cannot be reached.
  # So a search that stops early or reaches nothing starts again, with its first
  # point later than before.
  foreach {task lead} [list $name {} ${name}_again {1 [*40] ##1} \
      ${name}_anew {1 [*80] ##1}] {
    task -create $task -set -source_task <embedded> -copy_assumes \
      -copy_stopats -copy $goals
    assume {!ltsm_in_reset}
    assume {remote_func_lanes_in == 3'b011}
    foreach e $held { assume $e }
    set from {}
    set n 0
    set whole 1
    foreach e $points {
      set way ${task}::cover_pattern_reader_cross_way_${task}_[incr n]
      cover -name $way "@(posedge clk) disable iff (rst) $lead ($e)"
      prove -property $way {*}$from -time_limit 5m
      if {[get_status $way] ne "covered"} { set whole 0; break }
      set from [list -from $way]
      set lead {}
    }
    if {$whole} {
      set there {}
      foreach p $goals { lappend there [regsub {^[^:]*::} $p ${task}::] }
      prove -property $there {*}$from -time_limit $limit
      set whole 0
      foreach p $goals q $there {
        if {[get_status $q] eq "covered"} { set result_task($p) $task; incr \
          whole }
      }
    }
    task -set <embedded>
    if {$whole} { return }
  }
}
# Window whose words arrive before done, and whose result is taken once it is
# final
set brisk {
  {!verdict_glitch} {!u_fv.clock_moves} {u_fv.cycles_since_tick <= 1}
  {resp_ready |-> verdict_final}
}
set done_late {{done == (u_fv.host_window_open && u_fv.cycles_since_raise >= \
  110)}}
# Waypoints of a window that passes under condition `e`
proc passing_waypoints {e} {
  set l {}
  foreach p {
    {u_fv.req_answered && u_fv.is_current_window && u_fv.reader_saw_word}
    {u_fv.req_answered && u_fv.is_current_window && u_fv.reader_saw_word && \
      u_fv.window_done}
    {u_fv.req_answered && u_fv.is_current_window && u_fv.reader_saw_word && \
      !u_fv.reader_window && u_fv.rx_lanes[3]}
  } { lappend l "$e && $p" }
  return $l
}
# Most covers are only a few cycles after a first request, but that request is
# late after reset. So all open covers are searched from there first.
reach_by_waypoints parked . [lrange $brisk 1 end] {{u_fv.req_raised && \
  !rx_run}} 5m
reach_by_waypoints running . [lrange $brisk 1 end] {{u_fv.req_raised && \
  rx_run}} 5m
# Same from a switch of the clock's source
reach_by_waypoints source . {{!verdict_glitch}} \
  {{u_fv.clock_moves && u_fv.cycles_since_reset == 7'h7f}} 5m
reach_by_waypoints second \
  "${checker_scope}cover_pattern_reader_cross_(second_window|armed_on_running_clk)\$" \
  [concat $brisk $done_late {
    {u_fv.awaiting_ready |-> req_valid} {u_fv.cycles_since_reset > 5 |-> rx_run}
  }] {
  {u_fv.req_raised} {u_fv.request_number == 1 && u_fv.req_answered}
  {u_fv.request_number == 1 && u_fv.req_answered && u_fv.window_done && \
    u_fv.is_current_window}
  {u_fv.request_number == 1 && resp_valid && verdict_final}
  {u_fv.request_number == 1 && !u_fv.host_window_open} {u_fv.request_number \
    == 1 && u_fv.req_raised}
  {u_fv.request_number == 2 && u_fv.req_answered}
  {u_fv.request_number == 2 && u_fv.req_answered && u_fv.window_done && \
    u_fv.is_current_window}
}
reach_by_waypoints before \
  "${checker_scope}cover_pattern_reader_cross_stop_before_request\$" \
  [concat $brisk $done_late {{u_fv.awaiting_ready |-> req_valid}}] {
  {u_fv.req_raised} {u_fv.request_number == 1 && u_fv.req_answered}
  {u_fv.request_number == 1 && u_fv.req_answered && u_fv.window_done && \
    u_fv.is_current_window}
  {u_fv.request_number == 1 && resp_valid && verdict_final}
  {u_fv.request_number == 1 && !u_fv.host_window_open && rx_run}
}
reach_by_waypoints free \
  "${checker_scope}cover_pattern_reader_cross_free_running_clk_passes\$" \
  [concat $brisk $done_late {
    {u_fv.awaiting_ready |-> req_valid} {u_fv.cycles_since_reset > 5 |-> rx_run}
  }] [concat {{u_fv.req_raised} {u_fv.req_answered}} [passing_waypoints \
    {!u_fv.parked_in_window}]]
# Clock stops while the arming crosses, and stays stopped until the host has
# read it as parked. It then restarts for the words.
set stops {
  {u_fv.awaiting_ready |-> req_valid} {u_fv.req_raised |-> \
    u_fv.cycles_since_raise == '1}
  {u_fv.cycles_since_raise == '1 |-> rx_run}
  {u_fv.cycles_since_raise >= 3 * u_fv.MAX_TICK_GAP_CYCLES + 3 &&
    u_fv.cycles_since_raise <= u_fv.LONG_PARK_CYCLES + 38 |-> !rx_run}
  {u_fv.cycles_since_raise >= u_fv.LONG_PARK_CYCLES + 42 &&
    u_fv.cycles_since_raise <= u_fv.LONG_PARK_CYCLES + 103 |-> rx_run}
  {done == (u_fv.host_window_open && u_fv.cycles_since_raise >= \
    u_fv.LONG_PARK_CYCLES + 93)}
}
foreach i {1 2 3 4} {
  set at "u_fv.stopped_at_arm_age == $i"
  set re "g_stop_at\\\[$i\\\]\\.cover_pattern_reader_cross_passes_after_early_stop\$"
  if {$i == 2} { append re \
    "|${checker_scope}cover_pattern_reader_cross_select_up_and_down_in_window\$" }
  reach_by_waypoints stop$i $re [concat $brisk $stops] [concat [list \
    {u_fv.req_raised} $at \
    "$at && u_fv.cycles_since_raise == u_fv.LONG_PARK_CYCLES / 2" \
    "$at && u_fv.cycles_since_raise == u_fv.LONG_PARK_CYCLES - 8" \
    "$at && u_fv.req_answered"] [passing_waypoints $at]]
}
# Window after one that ended unserved or was dropped
foreach {n e re} {
  left  {u_fv.window_left_raw}   \
    {cover_pattern_reader_cross_passes_after_left_raw$}
  drop0 {u_fv.dropped_cases[0]} \
    {g_drop_at\[0\]\.cover_pattern_reader_cross_passes_after_dropped_request$}
  drop1 {u_fv.dropped_cases[1]} \
    {g_drop_at\[1\]\.cover_pattern_reader_cross_passes_after_dropped_request$}
  drop2 {u_fv.dropped_cases[2]} \
    {g_drop_at\[2\]\.cover_pattern_reader_cross_passes_after_dropped_request$}
  drop3 {u_fv.dropped_cases[3]} \
    {g_drop_at\[3\]\.cover_pattern_reader_cross_passes_after_dropped_request$}
  drop4 {u_fv.dropped_cases[4]} \
    {g_drop_at\[4\]\.cover_pattern_reader_cross_passes_after_dropped_request$}
} {
  reach_by_waypoints $n $re [concat $brisk $done_late [list \
    "$e && u_fv.awaiting_ready |-> req_valid"]] \
    [concat [list $e "$e && u_fv.req_raised" "$e && u_fv.req_answered"] \
      [passing_waypoints $e]]
}
# Clock does not start for some time after a dropped request
reach_by_waypoints gone \
  "${checker_scope}cover_pattern_reader_cross_select_falls_after_drop\$" \
  $brisk {
  {u_fv.one_flop_left} {u_fv.dropped_with_flop_left}
  {u_fv.dropped_with_flop_left && u_fv.device_reads_raw && \
    u_fv.cycles_since_raise == u_fv.DROPPED_REQ_CYCLES / 2}
  {u_fv.dropped_with_flop_left && u_fv.device_reads_raw && \
    u_fv.cycles_since_raise == u_fv.DROPPED_REQ_CYCLES - 1}
  {u_fv.dropped_with_flop_left && u_fv.device_reads_raw && u_fv.rx_clk_running}
  {u_fv.dropped_with_flop_left && u_fv.device_reads_raw && \
    u_fv.rx_clk_running && u_fv.echo_changes == 1}
  {u_fv.dropped_with_flop_left && u_fv.device_reads_raw && \
    u_fv.rx_clk_running && !host.readRaw}
}
reach_by_waypoints burst \
  "${checker_scope}cover_pattern_reader_cross_park_inside_window_passes\$" \
  [concat $brisk $done_late] \
  [concat {{u_fv.req_answered && u_fv.is_current_window && \
    u_fv.parked_in_window && rx_run}} \
    [passing_waypoints {u_fv.parked_in_window && rx_run}]]
# Two bad samples in a row, with the rest of the window good
reach_by_waypoints bad \
  "${checker_scope}cover_pattern_reader_cross_two_bad_samples\$" [concat \
  [lrange $brisk 1 end] \
  $done_late {{verdict_glitch |-> !u_fv.two_bad_samples}}] \
  [concat {{u_fv.req_raised} {u_fv.req_answered}} [passing_waypoints 1] \
    {{u_fv.two_bad_samples && u_fv.is_current_window}}]
# Waits and parks, for which the clock and the result are free
reach_by_waypoints late \
  "${checker_scope}cover_pattern_reader_cross_ready_late\$" \
  {{!verdict_glitch}} {
  {u_fv.awaiting_ready && u_fv.cycles_since_raise == u_fv.MAX_TICK_GAP_CYCLES}
  {u_fv.awaiting_ready && u_fv.cycles_since_raise == u_fv.LONG_PARK_CYCLES / \
    2 - 4}
  {u_fv.awaiting_ready && u_fv.cycles_since_raise == u_fv.LONG_PARK_CYCLES - 17}
}
reach_by_waypoints served \
  "${checker_scope}cover_pattern_reader_cross_ready_once_served\$" \
  {{!verdict_glitch}} {
  {u_fv.awaiting_ready && rx_run} {u_fv.awaiting_ready && rx_run && \
    u_fv.is_current_window && !u_fv.device_reads_raw}
}
reach_by_waypoints quiet \
  "${checker_scope}cover_pattern_reader_cross_final_through_park_timeout\$" \
  $brisk {
  {u_fv.is_current_window && u_fv.reader_saw_word && u_fv.rx_lanes != '0}
  {u_fv.is_current_window && u_fv.reader_window && u_fv.reader_saw_word && \
    u_fv.rx_lanes != '0 &&
    u_fv.window_done && !rx_run}
}
reach_by_waypoints echo \
  "${checker_scope}cover_pattern_reader_cross_held_for_echo_running\$" \
  {{!verdict_glitch}} {
  {u_fv.is_current_window && u_fv.window_done} {u_fv.request_number != 0 && \
    !u_fv.host_window_open}
  {u_fv.new_req_waiting && !u_fv.req_raised && !u_fv.clock_moves && \
    !host.clockUnsure &&
    rx_run}
}
# Clock stops while a flip of the alive loop is in flight, serves nothing of
# the window and starts late. It stops again before the select has followed the
# change of the host. The last flip that reached the host has to be recent
# enough that the host still reads the clock as running when the next request
# may arrive.
set same {u_fv.device_alive == u_fv.host_echo && u_fv.echo_age == 0}
set held {u_fv.device_reads_raw && host.readRaw && u_fv.host_reads_parked && \
  !u_fv.host_window_open}
set goes {u_fv.device_reads_raw && !u_fv.host_reads_parked && \
  !u_fv.host_window_open}
reach_by_waypoints stopped \
  "${checker_scope}cover_pattern_reader_cross_held_for_echo_stopped\$" {
  {!verdict_glitch} {!u_fv.clock_moves}
  {rx_clk && (u_fv.request_number == 0 || u_fv.rx_restarted ||
    u_fv.cycles_since_restart < u_fv.SECOND_ECHO_CYCLES - 12) |-> \
      u_fv.cycles_since_tick == u_fv.MAX_TICK_GAP_CYCLES - 1}
  {u_fv.request_number != 0 && u_fv.cycles_since_restart < \
    u_fv.SECOND_ECHO_CYCLES - 12 |-> rx_run}
} [list \
  "u_fv.has_rx_edge && !rx_run && !u_fv.new_req_waiting && $same && \
    u_fv.cycles_since_reset < 100" \
  "!rx_run && u_fv.host_reads_parked && !host.rxParked_oneChange && \
    !u_fv.new_req_waiting &&
    $same && u_fv.cycles_since_reset == 7'h7f" \
  "u_fv.req_answered && host.readRaw && u_fv.device_reads_raw && \
    u_fv.host_reads_parked && $same" \
  "$held && !req_valid && u_fv.request_number == 1 && $same" \
  "$held && u_fv.rx_clk_running && u_fv.echo_changes == 0 &&
    u_fv.cycles_since_restart == u_fv.FIRST_ECHO_CYCLES - 3" \
  "$held && u_fv.rx_clk_running && u_fv.echo_changes == 1 &&
    host.rxParked_quiet >= u_fv.LOOP_OUT_CYCLES - 2" \
  "$goes && u_fv.rx_clk_running && u_fv.host_reads_parked_q" \
  "$goes && !rx_run && host.rxParked_quiet + u_fv.REMOTE_LEAD_CYCLES + 16 <
    u_fv.cycles_since_restart + u_fv.LONG_PARK_CYCLES" \
  "$goes && !rx_run && u_fv.cycles_since_restart == u_fv.REMOTE_LEAD_CYCLES - \
    1" \
  "$goes && !rx_run && u_fv.new_req_waiting && !u_fv.req_raised"]
# Window ends unserved. The clock then stays stopped until the source is
# switched, and the next request arrives when the switch ends.
reach_by_waypoints stale \
  "${checker_scope}cover_pattern_reader_cross_held_for_unserved_window\$" {
  {!verdict_glitch}
  {u_fv.request_number != 0 && !u_fv.host_window_open && host.lastUnserved && \
    !u_fv.switched_since_raise |->
    !rx_run}
} {
  {u_fv.host_window_open && !u_fv.host_window_open_next && !rx_run && \
    !u_fv.clock_moves &&
    host.lastUnserved}
  {!u_fv.host_window_open && u_fv.request_number != 0 && \
    !u_fv.switched_since_raise && host.lastUnserved &&
    !u_fv.clock_moves && u_fv.cycles_since_accept >= 2 * \
      u_fv.MIN_REQ_SPACING_CYCLES - 1}
  {!u_fv.host_window_open && u_fv.clock_moves && host.lastUnserved}
  {u_fv.new_req_waiting && host.lastUnserved && rx_run && !u_fv.clock_moves &&
    u_fv.cycles_since_move == 0}
  {u_fv.new_req_waiting && u_fv.rx_clk_running && u_fv.echo_changes == 1}
  {u_fv.new_req_waiting && u_fv.rx_clk_running && u_fv.echo_changes == 2 && \
    !host.lastUnserved}
}
reach_by_waypoints held \
  "${checker_scope}cover_pattern_reader_cross_arming_held_by_switch\$" \
  {{!verdict_glitch}} {
  {u_fv.is_current_window} {u_fv.is_current_window && \
    u_fv.cycles_since_accept >= u_fv.MIN_REQ_SPACING_CYCLES / 2}
  {u_fv.req_raised && u_fv.reader_window}
}
reach_by_waypoints waited \
  "${checker_scope}cover_pattern_reader_cross_verdict_long_wait\$" \
  {{!verdict_glitch}} {
  {u_fv.cycles_awaited == 5} {u_fv.cycles_awaited == 10} {u_fv.cycles_awaited \
    == 15}
}
reach_by_waypoints park \
  [string cat "${checker_scope}(cover_pattern_reader_cross_restart_after_long_park|" \
    "assert_pattern_reader_cross_inv_long_park_reads_parked:.*)\$"] \
  {{!verdict_glitch}} {
  {u_fv.has_rx_edge && u_fv.cycles_parked == u_fv.LONG_PARK_CYCLES / 2}
  {u_fv.has_rx_edge && u_fv.cycles_parked == u_fv.LONG_PARK_CYCLES - 1}
}
reach_by_waypoints parkword \
  "${checker_scope}cover_pattern_reader_cross_word_after_long_park\$" $brisk {
  {u_fv.req_raised && u_fv.device_reads_raw && !rx_run}
  {u_fv.req_answered && u_fv.device_reads_raw && !rx_run && \
    u_fv.cycles_parked >= u_fv.LONG_PARK_CYCLES}
}
reach_by_waypoints unstarted \
  "${checker_scope}cover_pattern_reader_cross_reader_never_started\$" $brisk {
  {u_fv.req_raised && !rx_run}
  {u_fv.req_answered && !u_fv.is_current_window && u_fv.window_done && !rx_run}
  {resp_valid && !u_fv.is_current_window && u_fv.req_answered && host.still \
    == 5}
}
# Preconditions of some proof helpers
reach_by_waypoints lanes \
  "${checker_scope}assert_pattern_reader_cross_inv_raw_releasing_lanes_full:.*\$" $brisk {
  {u_fv.req_raised && !rx_run}
  {u_fv.req_answered && host.readRaw && u_fv.device_reads_raw && !rx_run}
  {u_fv.req_answered && host.readRaw && u_fv.device_reads_raw && \
    u_fv.rx_clk_running}
  {u_fv.req_answered && u_fv.rx_clk_running && !u_fv.host_reads_parked}
}
reach_by_waypoints moved \
  "${checker_scope}assert_pattern_reader_cross_inv_raw_new_after_switch:.*\$" \
  {{!verdict_glitch}} {
  {u_fv.device_reads_raw && !u_fv.clock_moves} {u_fv.device_reads_raw && \
    u_fv.switched_since_raise}
}
reach_by_waypoints turned \
  "${checker_scope}assert_pattern_reader_cross_inv_raw_parked_two_turns:.*\$" \
  {{!verdict_glitch}} {
  {rx_run && u_fv.cycles_since_restart == u_fv.LOOP_OUT_CYCLES}
  {rx_run && u_fv.cycles_since_restart == u_fv.ECHO_CROSSED_CYCLES}
  {rx_run && u_fv.cycles_since_restart == u_fv.SECOND_ECHO_CYCLES + 8}
}
reach_by_waypoints unserved \
  "${checker_scope}assert_pattern_reader_cross_inv_close_unserved:.*\$" \
  {{!verdict_glitch}} {
  {u_fv.is_current_window} {u_fv.is_current_window && \
    u_fv.cycles_since_accept >= u_fv.MIN_REQ_SPACING_CYCLES / 2}
  {u_fv.req_raised && u_fv.reader_window}
}
# Longest time for which a request is held, which is too deep for one
# search. The remote's clock stops directly after a flip of the alive loop. At
# the switch the select is still high from a window that no edge has served, and
# the clock starts late. The device also samples the echo late, and the clock
# stops again just after the host has read it as running. This adds the whole
# wait for a parked clock.
#
# First part is searched from one waypoint to the next, and the hold itself
# in one search.
set long [lsearch -inline -regexp [get_property_list -include {type cover}] \
  "${checker_scope}cover_pattern_reader_cross_request_held_long\$"]
if {[get_status $long] ne "covered"} {
  task -create long -set -source_task <embedded> -copy_assumes -copy_stopats \
    -copy $long
  assume {!ltsm_in_reset && !verdict_glitch}
  assume {rx_clk |-> u_fv.cycles_since_tick == u_fv.MAX_TICK_GAP_CYCLES - 1}
  assume {6'(u_fv.rx_edge_count - u_fv.rx_edge_count_q) <= 1}
  assume {u_fv.cycles_held == 0 && u_fv.cycles_since_reset == 7'h7f |-> !rx_run}
  assume {u_fv.cycles_held != 0 |-> req_valid}
  set from {}
  set n 0
  foreach e [list \
    {u_fv.has_rx_edge && !rx_run && u_fv.echo_age == 0 && \
      !u_fv.new_req_waiting &&
      u_fv.device_alive == u_fv.host_echo && device.io_cross_alive_REG != \
        u_fv.host_echo &&
      u_fv.cycles_since_reset < 100} \
    {!rx_run && u_fv.host_reads_parked && !host.rxParked_oneChange && \
      !u_fv.new_req_waiting &&
      u_fv.device_alive == u_fv.host_echo && device.io_cross_alive_REG != \
        u_fv.host_echo &&
      u_fv.cycles_since_reset == 7'h7f} \
    {u_fv.req_answered && host.readRaw && u_fv.device_reads_raw && \
      u_fv.host_reads_parked} \
    {!u_fv.host_window_open && !req_valid && host.readRaw && \
      u_fv.device_reads_raw &&
      u_fv.cycles_since_accept == u_fv.MIN_REQ_SPACING_CYCLES - 1}] {
    set way cover_pattern_reader_cross_way_long_[incr n]
    cover -name $way "@(posedge clk) disable iff (rst) $e"
    prove -property long::$way {*}$from -time_limit 20m
    if {[get_status long::$way] ne "covered"} { break }
    set from [list -from long::$way]
  }
  prove -property [regsub {^[^:]*::} $long long::] {*}$from -time_limit 30m
  set result_task($long) long
  task -set <embedded>
}
# Remaining properties
set rest {}
foreach p [get_property_list -include {type {assert cover}}] {
  if {![info exists result_task($p)]} { lappend rest $p }
}
prove -property $rest -with_proven -time_limit 20m
# Rule can need more time than that step, so every open property goes to such
# a task too, with the long limit
set open {}
foreach p [get_property_list -include {type {assert cover}}] {
  if {[info exists result_task($p)]} { continue }
  if {[get_status $p] ni {proven covered}} { lappend open $p }
}
if {[llength $open]} {
  open_properties_task fin $open
  prove -property [names_in_result_task $open] -time_limit 3h
  task -set <embedded>
}

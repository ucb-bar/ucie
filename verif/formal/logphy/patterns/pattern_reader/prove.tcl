# Word belongs to a burst only while more bursts are expected, so the window,
# the words and the bursts are proven as one. The other word helpers use them as
# lemmas, the count helpers use the word helpers, and the verdicts use the count
# helpers.
set p {.*u_fv\.}
prove -property "${p}assert_pattern_reader_inv_pattern_ui\$" -regexp
# Single engine does not prove this one
prove -property "${p}assert_pattern_reader_inv_window\$" -regexp -with_proven
set first {
  control lane_map run_broken test_kinds before_first_word word_pipe words_left
  place bursts_left uncompared_signs id_start id_pipe word_mismatches
  late_word_groups aggregate_word_errors
}
prove -property "${p}(.*\\.)?assert_pattern_reader_inv_([join $first |])\$" \
  -regexp -with_proven
# Aggregate has at least the wrong UI of each Lane, shown group by group
prove -property "${p}.*assert_pattern_reader_inv_most_errors_group" -regexp
prove -property "${p}.*assert_pattern_reader_inv_most_errors_word" \
  -regexp -with_proven
set counts {
  untested_slot error_count clean_iterations iteration_error late_.*
  pass_held unused_slot valid_counted aggregate_.*
}
prove -property "${p}.*assert_pattern_reader_inv_([join $counts |])" -regexp \
  -with_proven -engine_mode {M N Hp}
# Names have to match as a whole. Words of 8 UI have 108 counts of the clock
# Lanes, which prove only after the positions at which they are stored.
set counted {clock_(next_start|longest_run) valtrain_.* aggregate_.*}
prove -property "${p}.*assert_pattern_reader_inv_([join $counted |])" \
  -regexp -with_proven
prove -property "${p}.*assert_pattern_reader_inv_clock_count" \
  -regexp -with_proven
# Hardest rules are proven ahead of the covers, or they would wait for them
set verdicts {
  results_held_without_word lane_pass_matches_model aggregate_matches_model
  aggregate_pass_needs_lanes
}
prove -property "${p}.*assert_pattern_reader_([join $verdicts |])" -regexp \
  -with_proven
# Clock repair needs 16 iterations without an error, which take 100 clocks at 8
# UI per word. In separate tasks the clock Lanes send the pattern from one start
# position, or nothing. Every trace found there is also one of the full
# environment.
proc clock_lane_start_expression {lane place} {
  set doubled_pattern {{u_fv.CLOCK_REPAIR_PATTERN, u_fv.CLOCK_REPAIR_PATTERN}}
  set start_expression "(u_fv.req_accepted ?"
  append start_expression " 6'($place * u_fv.CLOCK_START_STEP_UI) :"
  append start_expression " u_fv.clock_run_start_ui\[$lane\]\[$place\])"
  return "u_fv.clock_word |-> u_fv.clock_lanes\[$lane\] == '0 ||\
    u_fv.clock_lanes\[$lane\] ==\
    u_fv.WORD_UI'($doubled_pattern >> $start_expression)"
}
proc prove_clock_covers {t places props} {
  global result_task
  task -create $t -source_task <embedded> -copy_assumes \
    -copy_abstractions all -copy $props -copy_related_covers
  task -set $t
  assume {u_fv.req_accepted |-> u_fv.req_type == u_fv.TYPE_CLOCK_REPAIR}
  foreach l {0 1 2} p $places { assume [clock_lane_start_expression $l $p] }
  set covers [lsearch -all -inline -regexp \
    [get_property_list -task $t -include {type cover}] {_pattern_reader_clock_}]
  prove -property $covers -engine_mode {Bm Ht}
  foreach c $covers { set result_task([regsub {^[^:]*::} $c <embedded>::]) $t }
  task -set <embedded>
}
set clock_covers [lsearch -all -inline \
  [get_property_list -include {type cover}] *cover_pattern_reader_clock_*]
array unset covers_of_start
foreach c $clock_covers {
  if {[regexp {g_clock_start\[(\d+)\]} $c -> p]} {
    lappend covers_of_start($p) $c
  }
}
foreach p [lsort [array names covers_of_start]] {
  prove_clock_covers CLOCK_FROM_$p [list $p $p $p] $covers_of_start($p)
}
prove_clock_covers CLOCK_APART {0 1 2} \
  [lsearch -all -inline $clock_covers *clock_lanes_at_different_starts]
prove_clock_covers CLOCK_SILENT {0 0 0} [concat \
  [lsearch -all -inline $clock_covers *clock_lane_silent] \
  [lsearch -all -inline $clock_covers *clock_repair_passes] \
  [lsearch -all -inline [get_property_list -include {type assert}] \
    *assert_pattern_reader_clock_lane_with_run_passes]]
set remaining_properties {}
foreach p [get_property_list -include {type {assert cover}}] {
  if {![info exists result_task($p)]} { lappend remaining_properties $p }
}
prove -property $remaining_properties -with_proven

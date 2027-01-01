# Count of Valid iterations, each step based on the previous ones
foreach step {
  h_(ctrl|used|lates|id_left)
  h_val_(most|open)
  h_val_count
  valid_(passes|sound)
} {
  prove -property .*u_fv\\..*assert_mainband_rx_training_$step\$ -regexp \
    -with_proven \
    -time_limit 20m
}
# Search for the Lane IDs, proven first and each step based on the previous
# ones. The two rules follow from these facts.
foreach step {
  h_(ctrl|used|lates|id_whole|id_kept|id_prev)
  h_id_(words|steps|place|left)
  h_id_(seam|run|valid)
  h_id_(need|past|read)
  h_id_held
  h_id_judged
  h_(idle|id_quiet)
  h_id_quiet_runs
  h_id_(had|first)
  h_id_burst(|_low|_held)
  h_id_burst_runs
  h_id_burst_had
  h_id_burst_first
  id_(passes|sound|(all|only)(|_burst))
} {
  prove -property .*u_fv\\..*assert_mainband_rx_training_$step\$ -regexp \
    -with_proven \
    -time_limit 20m
}
# Error-counting tests, in this order:
# 1. Reader's outputs to the aligner
# 2. Positions where the aligner finds the bursts
# 3. Words that the aligner outputs
# 4. Reader's counters
# 5. Rules, which follow within a word
# The default engines take far longer than these to find the proofs.
proc prove_part {names each total} {
  set rules [rules_named $names]
  if {![llength $rules]} { return }
  prove -property $rules -with_proven -engine_mode {Hp N Ht Tri B} \
    -per_property_time_limit $each -time_limit $total
}
# Rules that do not exist at this ratio. With words of 8 UI the bursts have no
# helpers and assert_burst_errors_nothing is absent. One fact applies only to
# words of 16 UI.
regexp {SER_RATIO = (\d+);} [exec cat $elab_dir/verif_cfg_pkg.sv] all ratio
proc left_out {name} {
  global ratio
  set bursts [string map {{ } {} \n {}} {^((aligner_bursts_inv|reader_bursts_inv
      |first_start|test_start_inv|test_start|noise_start_inv
      |burst_noise_inv)_|burst_errors_(noise|nothing|noise_\w+)$)}]
  return [expr {$ratio == 8 && [regexp $bursts $name] ||
                $ratio != 16 && $name eq "aligner_bursts_inv_whole_frames"}]
}
# Rules that match the names, without their preconditions. A name that matches
# no rule is an error, unless it does not exist at this ratio.
proc rules_named {names} {
  set found {}
  foreach n $names {
    if {[left_out $n]} { continue }
    set before [llength $found]
    foreach p [get_property_list -task <embedded> \
        -include "name *assert_$n type assert"] {
      if {![string match *:precond* $p]} { lappend found $p }
    }
    if {[llength $found] == $before} { error "no rule is named $n" }
  }
  return $found
}
# With all known facts a step becomes slow. So from here on each step has its
# own task and uses only the listed facts, and only those proven in this run.
# result_task shows formal.tcl which task holds the result.
proc is_proven {p} {
  global result_task
  if {[info exists result_task($p)]} {
    set p [regsub {^[^:]*::} $p "$result_task($p)::"]
  }
  return [expr {[get_status $p] eq "proven"}]
}
# <name> <facts> <rules, or by default the one of that name> <nets to cut>
proc prove_step {name leans {wanted {}} {cuts {}}} {
  global result_task
  task -set <embedded>
  if {![llength $wanted]} { set wanted $name }
  set rules [rules_named $wanted]
  if {![llength $rules]} { return }
  set facts {}
  foreach p [rules_named $leans] {
    if {$p in $rules} { error "$name depends on itself" }
    if {[is_proven $p]} { lappend facts $p; continue }
    puts "$name runs without $p, which is not proven"
    # Net that no fact covers cannot be cut, or a rule fails spuriously
    set cuts {}
  }
  puts "$name uses $facts"
  set task step_$name
  task -create $task -source_task <embedded> -copy_assumes -copy_stopats \
    -copy [concat $rules $facts]
  foreach net $cuts { stopat -task $task $net }
  foreach p $facts { assume -from_assert [regsub {^[^:]*::} $p ${task}::] }
  set here {}
  foreach p $rules { lappend here [regsub {^[^:]*::} $p ${task}::] }
  prove -property $here -engine_mode {Hp N Ht Tri B} \
    -per_property_time_limit 45m -time_limit 3h
  foreach p $rules { set result_task($p) $task }
  task -set <embedded>
}
prove_part reader_bursts_inv_words 20m 20m
prove_part reader_bursts_inv_same_prev 10m 10m
set asked {aligner_bursts_opened aligner_bursts_not_active
  aligner_bursts_request_held aligner_bursts_burst_count_legal
  aligner_bursts_one_group aligner_bursts_idle_count_known
  aligner_bursts_running aligner_bursts_ending}
prove_part $asked 10m 20m
# Number of bursts that remain in the reader determines whether another
# burst follows. Together with the other facts the proof takes ten minutes, and
# some runs do not find it.
prove_step aligner_bursts_two_left [concat reader_bursts_inv_words $asked]
prove_step aligner_bursts_one_comes \
  [concat reader_bursts_inv_words aligner_bursts_two_left $asked]
prove_part rx_test_* 10m 20m
prove_part mainband_rx_training_framed 10m 10m
prove_part aligner_bursts_inv_whole_frames 10m 10m
# Aligner's part is the proof chain of its own target. It needs only the
# reader facts proven so far, so the outputs of the reader are free.
set reader {}
foreach net {hunt held continuous running ending firstWordUi oneGroup framed
  bursts idleUi oneComes twoLeft} {
  lappend reader dut.aligner.io_test_$net
}
set asks {aligner_bursts_opened aligner_bursts_not_active \
  aligner_bursts_request_held aligner_bursts_burst_count_legal \
  aligner_bursts_one_group
  aligner_bursts_idle_count_known aligner_bursts_running \
    aligner_bursts_ending aligner_bursts_one_comes aligner_bursts_two_left \
    mainband_rx_training_framed rx_test_*
  mainband_rx_training_h_idle reader_bursts_inv_same_prev \
    aligner_bursts_inv_whole_frames}
proc prove_aligner {name leans {wanted {}}} {
  global asks reader
  prove_step $name [concat $asks $leans] $wanted $reader
}
prove_aligner starts {} {aligner_bursts_inv_late aligner_bursts_inv_late_only \
  aligner_bursts_inv_seen aligner_bursts_inv_seen_only
  aligner_bursts_inv_seen_else aligner_bursts_inv_next \
    aligner_bursts_inv_next_only aligner_bursts_inv_next_else}
prove_aligner aligner_bursts_inv_step {aligner_bursts_inv_late \
  aligner_bursts_inv_late_only aligner_bursts_inv_seen \
  aligner_bursts_inv_seen_only
  aligner_bursts_inv_seen_else aligner_bursts_inv_next \
    aligner_bursts_inv_next_only aligner_bursts_inv_next_else}
prove_aligner aligner_bursts_inv_all_facts aligner_bursts_inv_step
prove_aligner aligner_bursts_inv_kept {}
prove_aligner aligner_bursts_inv_from aligner_bursts_inv_all_facts
prove_aligner word_from {aligner_bursts_inv_all_facts aligner_bursts_inv_from \
  aligner_bursts_inv_seen aligner_bursts_inv_seen_only
  aligner_bursts_inv_seen_else aligner_bursts_inv_late \
    aligner_bursts_inv_late_only} {aligner_bursts_inv_shift \
    aligner_bursts_inv_at_once aligner_bursts_inv_first}
prove_aligner aligner_bursts_inv_shifted aligner_bursts_inv_kept
prove_aligner word_out {aligner_bursts_inv_all_facts aligner_bursts_inv_kept \
  aligner_bursts_inv_from aligner_bursts_inv_shift aligner_bursts_inv_at_once
  aligner_bursts_inv_first aligner_bursts_inv_shifted} \
    {aligner_bursts_inv_word_now aligner_bursts_inv_word_late}
prove_aligner bursts {aligner_bursts_inv_all_facts aligner_bursts_inv_kept \
  aligner_bursts_inv_from aligner_bursts_inv_shift aligner_bursts_inv_at_once \
  aligner_bursts_inv_first
  aligner_bursts_inv_word_now aligner_bursts_inv_word_late} \
    {aligner_bursts_first_word_marked aligner_bursts_one_word_per_raw_word \
    aligner_bursts_valid_out aligner_bursts_data_out
  aligner_bursts_not_crowded}

# Both remote models are the same, and so are the lengths of a test
set same {reader_bursts_inv_same reader_bursts_inv_same_now \
  reader_bursts_inv_same_ui reader_bursts_inv_sized}
prove_step reader_bursts_inv_same mainband_rx_training_h_ctrl
prove_step reader_bursts_inv_sized reader_bursts_inv_same
prove_step reader_bursts_inv_same_now {reader_bursts_inv_same \
  reader_bursts_inv_sized}
prove_step reader_bursts_inv_same_ui {reader_bursts_inv_same \
  reader_bursts_inv_same_now reader_bursts_inv_sized}
# Test and the position of its remote
prove_step reader_bursts_inv_typed mainband_rx_training_h_ctrl
prove_step reader_bursts_inv_once {}
prove_step reader_bursts_inv_on {mainband_rx_training_h_ctrl \
  reader_bursts_inv_same}
foreach fact {reader_bursts_inv_at reader_bursts_inv_ran \
  reader_bursts_inv_pos reader_bursts_inv_lane} {
  prove_step $fact {aligner_bursts_inv_all_facts reader_bursts_inv_same \
    reader_bursts_inv_sized}
}
prove_step reader_bursts_inv_prev {aligner_bursts_inv_all_facts \
  reader_bursts_inv_same reader_bursts_inv_sized reader_bursts_inv_same_prev}
# Words that the reader accepts, with their wrong UI
prove_step reader_bursts_inv_as_aligned \
  {reader_bursts_inv_words aligner_bursts_inv_all_facts \
  aligner_bursts_first_word_marked aligner_bursts_one_word_per_raw_word \
  mainband_rx_training_h_ctrl reader_bursts_inv_same reader_bursts_inv_sized}
prove_step reader_bursts_inv_takes [concat $same reader_bursts_inv_as_aligned]
prove_step reader_bursts_inv_sent [concat $same {reader_bursts_inv_words \
  reader_bursts_inv_at reader_bursts_inv_pos reader_bursts_inv_ran \
  reader_bursts_inv_takes
  reader_bursts_inv_as_aligned aligner_bursts_burst_count_legal \
    aligner_bursts_first_word_marked mainband_rx_training_h_ctrl}]
prove_step reader_bursts_inv_wrong_vld [concat $same {reader_bursts_inv_at \
  reader_bursts_inv_prev aligner_bursts_burst_count_legal}]
prove_step reader_bursts_inv_right_id [concat $same {reader_bursts_inv_at \
  reader_bursts_inv_lane reader_bursts_inv_typed \
  aligner_bursts_burst_count_legal
  mainband_rx_training_h_ctrl}]
prove_step reader_bursts_inv_now_vld [concat $same {reader_bursts_inv_at \
  reader_bursts_inv_wrong_vld reader_bursts_inv_sent reader_bursts_inv_takes
  reader_bursts_inv_typed aligner_bursts_burst_count_legal \
    aligner_bursts_valid_out mainband_rx_training_h_ctrl}]
prove_step reader_bursts_inv_now_lane [concat $same {reader_bursts_inv_at \
  reader_bursts_inv_right_id reader_bursts_inv_sent reader_bursts_inv_takes
  reader_bursts_inv_typed aligner_bursts_burst_count_legal \
    aligner_bursts_data_out mainband_rx_training_h_ctrl \
    mainband_rx_training_h_used}]
# Reader's pipe and counters
prove_step reader_bursts_inv_in_pipe {reader_bursts_inv_on \
  reader_bursts_inv_takes reader_bursts_inv_same reader_bursts_inv_same_now \
  reader_bursts_inv_sized}
set piped {reader_bursts_inv_in_pipe reader_bursts_inv_typed \
  reader_bursts_inv_on reader_bursts_inv_takes mainband_rx_training_h_ctrl \
  mainband_rx_training_h_used}
prove_step reader_bursts_inv_piped_vld [concat $same $piped \
  reader_bursts_inv_now_vld]
prove_step reader_bursts_inv_piped_lane [concat $same $piped \
  reader_bursts_inv_now_lane]
prove_step reader_bursts_inv_number {reader_bursts_inv_in_pipe \
  reader_bursts_inv_piped_vld reader_bursts_inv_piped_lane \
  reader_bursts_inv_typed
  mainband_rx_training_h_ctrl}
prove_step reader_bursts_inv_count [concat $piped \
  {reader_bursts_inv_piped_vld reader_bursts_inv_piped_lane \
  reader_bursts_inv_number
  reader_bursts_inv_same reader_bursts_inv_sized}]
prove_step reader_bursts_inv_held [concat $piped \
  {reader_bursts_inv_piped_lane reader_bursts_inv_number reader_bursts_inv_count
  reader_bursts_inv_same reader_bursts_inv_sized mainband_rx_training_h_lates}]
# Completed bursts
prove_step burst_errors_one_word [concat $same \
  aligner_bursts_one_word_per_raw_word]
prove_step reader_bursts_inv_one_last [concat $same \
  {aligner_bursts_one_word_per_raw_word burst_errors_one_word}]
foreach fact {reader_bursts_inv_last_ui reader_bursts_inv_none_last} {
  prove_step $fact {reader_bursts_inv_same reader_bursts_inv_same_now \
    reader_bursts_inv_sized reader_bursts_inv_at}
}
prove_step reader_bursts_inv_last reader_bursts_inv_last_ui
set test {reader_bursts_inv_same reader_bursts_inv_sized reader_bursts_inv_at \
  reader_bursts_inv_ran reader_bursts_inv_typed reader_bursts_inv_on}
prove_step reader_bursts_inv_ended [concat $test {reader_bursts_inv_same_now \
  reader_bursts_inv_one_last reader_bursts_inv_last
  reader_bursts_inv_none_last}]
prove_step reader_bursts_inv_came [concat $test {reader_bursts_inv_words \
  reader_bursts_inv_ended reader_bursts_inv_pos reader_bursts_inv_takes}]
# Events that fail a test immediately
set came [concat $test {reader_bursts_inv_came reader_bursts_inv_words \
  reader_bursts_inv_takes mainband_rx_training_h_ctrl}]
prove_step reader_bursts_inv_looked [concat $came {reader_bursts_inv_same_now \
  reader_bursts_inv_same_ui aligner_bursts_valid_out
  aligner_bursts_burst_count_legal}]
prove_step reader_bursts_inv_arrived [concat $came \
  {reader_bursts_inv_same_now reader_bursts_inv_same_ui}]
prove_step reader_bursts_inv_ahead [concat $came {reader_bursts_inv_same_now \
  reader_bursts_inv_looked reader_bursts_inv_arrived
  reader_bursts_inv_as_aligned aligner_bursts_not_crowded \
    aligner_bursts_first_word_marked}]
prove_step reader_bursts_inv_missing [concat $came \
  {reader_bursts_inv_same_now reader_bursts_inv_arrived reader_bursts_inv_pos
  reader_bursts_inv_as_aligned aligner_bursts_first_word_marked}]
prove_step reader_bursts_inv_some [concat $came {reader_bursts_inv_held \
  reader_bursts_inv_arrived reader_bursts_inv_pos}]
prove_step reader_bursts_inv_none [concat $came {reader_bursts_inv_ended \
  reader_bursts_inv_in_pipe reader_bursts_inv_same_now
  reader_bursts_inv_same_ui}]
# Rules of burst_errors_fv
foreach rule {exact lane exact_early lane_early short kept_fails kept_passes \
    kept_lane} {
  prove_step burst_errors_$rule {reader_bursts_inv_same \
    reader_bursts_inv_sized reader_bursts_inv_words reader_bursts_inv_typed \
    reader_bursts_inv_on reader_bursts_inv_once
    reader_bursts_inv_count reader_bursts_inv_held reader_bursts_inv_came \
      reader_bursts_inv_ahead reader_bursts_inv_missing \
      reader_bursts_inv_some reader_bursts_inv_looked
    reader_bursts_inv_arrived reader_bursts_inv_number \
      reader_bursts_inv_in_pipe reader_bursts_inv_piped_lane \
      mainband_rx_training_h_ctrl mainband_rx_training_h_used
    mainband_rx_training_h_lates}
}
prove_step burst_errors_nothing [concat $came {reader_bursts_inv_none \
  reader_bursts_inv_held reader_bursts_inv_once
  mainband_rx_training_h_lates}]
prove_step burst_errors_step [concat $same {reader_bursts_inv_as_aligned \
  reader_bursts_inv_on reader_bursts_inv_typed mainband_rx_training_h_ctrl}]

prove_step mainband_rx_training_h_owes mainband_rx_training_h_ctrl
prove_step mainband_rx_training_unknown_fails {mainband_rx_training_h_owes \
  mainband_rx_training_h_ctrl}

# Test judged by Valid alone, with any received data, in this order:
# 1. Aligner's words so far, and the reader's copy of the test
# 2. State of both together
# 3. Words that the reader accepts
prove_part {first_start_late first_start_groups first_start_ahead \
  test_start_inv_sure} 20m 1h
prove_step test_start_inv_typed mainband_rx_training_h_ctrl
prove_step test_start_inv_asks {mainband_rx_training_h_ctrl \
  mainband_rx_training_framed}
set state {first_start_late first_start_groups first_start_ahead \
  test_start_inv_typed test_start_inv_asks test_start_inv_sure}
prove_step test_start_inv_state $state
lappend state test_start_inv_state
prove_step first_start_state $state
prove_step test_start_inv_takes $state
prove_step test_start_inv_now $state
prove_step test_start_inv_kept [concat $state test_start_inv_takes]
lappend state test_start_inv_kept
prove_step test_start_inv_none $state
prove_step test_start_inv_pipe [concat $state test_start_inv_takes]
prove_step test_start_inv_piped [concat $state {test_start_inv_takes \
  test_start_inv_now test_start_inv_pipe}]
prove_step test_start_inv_number [concat $state {test_start_inv_pipe \
  test_start_inv_piped}]
prove_step test_start_inv_count [concat $state {test_start_inv_takes \
  test_start_inv_now test_start_inv_pipe test_start_inv_piped
  test_start_inv_number}]
prove_step test_start_inv_held [concat $state {test_start_inv_none \
  mainband_rx_training_h_ctrl mainband_rx_training_h_lates}]
set test [concat $state {test_start_inv_none test_start_inv_pipe \
  test_start_inv_piped test_start_inv_number test_start_inv_count
  test_start_inv_held mainband_rx_training_h_ctrl mainband_rx_training_h_used \
    mainband_rx_training_h_lates}]
prove_step test_start_told $test
prove_step test_start_right $test
prove_step test_start_whole $test
# Test that received only the end of an older pattern
foreach fact {test_start_inv_heard test_start_inv_small test_start_inv_quiet \
  test_start_inv_sent} {
  prove_step $fact $state
}
prove_step test_start_inv_silent [concat $state {test_start_inv_heard \
  test_start_inv_small test_start_inv_quiet}]
prove_step test_start_inv_within [concat $state {test_start_inv_heard \
  test_start_inv_small test_start_inv_quiet
  test_start_inv_silent}]
prove_step test_start_older [concat $test {test_start_inv_heard \
  test_start_inv_small test_start_inv_silent test_start_inv_within
  test_start_inv_sent test_start_told test_start_right test_start_whole}]

# Continuous pattern that noise affected, from the start that Valid marked on
prove_part noise_start_inv_words 10m 10m
lappend state reader_bursts_inv_sized reader_bursts_inv_once \
  noise_start_inv_words
prove_step noise_start_inv_told $state
lappend state noise_start_inv_told
prove_step noise_start_inv_doubt $state
lappend state noise_start_inv_doubt
prove_step noise_start_inv_range $state
lappend state noise_start_inv_range
prove_step noise_start_inv_early $state
lappend state noise_start_inv_early
foreach fact {noise_start_inv_none noise_start_inv_bad noise_start_inv_place} \
  { prove_step $fact $state }
lappend state noise_start_inv_none noise_start_inv_bad noise_start_inv_place
prove_step noise_start_inv_last $state
lappend state noise_start_inv_last
prove_step noise_start_inv_lacks $state
lappend state noise_start_inv_lacks
prove_step noise_start_inv_span $state
lappend state noise_start_inv_span
prove_step noise_start_inv_word $state
lappend state noise_start_inv_word
foreach fact {noise_start_inv_off noise_start_inv_grew noise_start_inv_still} \
  { prove_step $fact $state }
prove_step noise_start_inv_fewer noise_start_inv_off
prove_step noise_start_inv_count [concat $state {noise_start_inv_fewer \
  noise_start_inv_grew noise_start_inv_still test_start_inv_small
  test_start_inv_heard}]
prove_step burst_errors_noise_told {noise_start_inv_told \
  noise_start_inv_doubt noise_start_inv_count test_start_told test_start_right
  test_start_inv_typed mainband_rx_training_h_ctrl}
# Idle after the pattern compensates for the UI lost ahead of the start
prove_step noise_start_inv_moved $state
prove_step noise_start_inv_was [concat $state noise_start_inv_moved]
lappend state noise_start_inv_moved noise_start_inv_was
prove_step noise_start_inv_pos $state
lappend state noise_start_inv_pos
foreach fact {noise_start_inv_in noise_start_inv_all} {
  prove_step $fact $state
  lappend state $fact
}
prove_step noise_start_inv_idle $state
prove_step noise_start_inv_byte $state
prove_step noise_start_inv_half [concat $state noise_start_inv_byte]
prove_step noise_start_inv_both {noise_start_inv_off noise_start_inv_idle \
  noise_start_inv_half}
prove_step noise_start_inv_made [concat $state {noise_start_inv_both \
  test_start_inv_small}]
prove_step noise_start_inv_idle_in $state
prove_step noise_start_inv_group $state
lappend state noise_start_inv_group
prove_step noise_start_inv_adds $state
prove_step noise_start_inv_zero $state
lappend state noise_start_inv_zero
prove_step noise_start_inv_first $state
prove_step noise_start_inv_charged [concat $state {noise_start_inv_adds \
  noise_start_inv_first}]
prove_step noise_start_inv_late [concat $state noise_start_inv_charged]
prove_step noise_start_inv_tells [concat $state {noise_start_inv_charged \
  noise_start_inv_late}]
prove_step noise_start_inv_sum $state
prove_step noise_start_inv_grows $state
prove_step noise_start_inv_eight {}
prove_step noise_start_inv_chunk {}
prove_step noise_start_inv_share {noise_start_inv_eight test_start_inv_typed}
prove_step noise_start_inv_after $state
prove_step noise_start_inv_next {noise_start_inv_chunk noise_start_inv_share \
  test_start_inv_typed}
set leaves {test_start_inv_state test_start_inv_sure test_start_inv_typed \
  noise_start_inv_words noise_start_inv_told noise_start_inv_doubt \
  noise_start_inv_range
  noise_start_inv_place noise_start_inv_pos noise_start_inv_span}
prove_step noise_start_inv_left $leaves
prove_step noise_start_inv_begun $leaves
prove_step noise_start_inv_parts [concat $leaves {noise_start_inv_left \
  noise_start_inv_begun noise_start_inv_next}]
prove_step noise_start_inv_quiet $state
prove_step noise_start_inv_no_more [concat $leaves {noise_start_inv_parts \
  noise_start_inv_next noise_start_inv_after noise_start_inv_quiet}]
prove_step noise_start_inv_fits $state
prove_step noise_start_inv_bound {noise_start_inv_no_more \
  noise_start_inv_parts noise_start_inv_made noise_start_inv_fits \
  test_start_inv_small
  test_start_inv_typed noise_start_inv_pos noise_start_inv_all \
    noise_start_inv_told noise_start_inv_doubt}
prove_step noise_start_inv_charge {noise_start_inv_sum noise_start_inv_grows \
  noise_start_inv_tells noise_start_inv_bound noise_start_inv_pos \
  noise_start_inv_all
  noise_start_inv_told noise_start_inv_doubt noise_start_inv_range \
    test_start_inv_typed}
prove_step noise_start_inv_came $state
prove_step noise_start_inv_in_time [concat $state noise_start_inv_came]
prove_step noise_start_inv_looked [concat $state noise_start_inv_came]
prove_step noise_start_inv_looks $test
prove_step noise_start_inv_arrived $state
prove_step noise_start_inv_gone $state
prove_step noise_start_inv_ahead [concat $state {noise_start_inv_arrived \
  noise_start_inv_gone}]
prove_step noise_start_inv_lost [concat $state noise_start_inv_ahead]
prove_step noise_start_inv_near [concat $state noise_start_inv_came]
prove_step noise_start_inv_short [concat $state {noise_start_inv_arrived \
  noise_start_inv_lost noise_start_inv_near}]
prove_step burst_errors_noise {noise_start_inv_told noise_start_inv_doubt \
  noise_start_inv_all noise_start_inv_count noise_start_inv_made
  noise_start_inv_idle_in noise_start_inv_charge noise_start_inv_no_more \
    noise_start_inv_in_time noise_start_inv_looked noise_start_inv_looks \
    test_start_told
  test_start_right test_start_whole test_start_inv_typed \
    reader_bursts_inv_sized reader_bursts_inv_once mainband_rx_training_h_ctrl}
prove_step noise_start_inv_began $state
prove_step burst_errors_noise_nothing {noise_start_inv_told \
  noise_start_inv_doubt noise_start_inv_began test_start_told \
  test_start_inv_typed
  mainband_rx_training_h_ctrl}
prove_step burst_errors_noise_exempt {noise_start_inv_told \
  noise_start_inv_doubt noise_start_inv_short test_start_told test_start_whole
  test_start_inv_typed reader_bursts_inv_sized reader_bursts_inv_once \
    mainband_rx_training_h_ctrl}

# Noise in Burst mode with no errors allowed, in this order:
# 1. Position of the remote
# 2. Start of the aligner's next word
# 3. Reader accepts that word unchanged
# 4. Reader is level with the remote or behind it
set state {test_start_inv_typed test_start_inv_asks test_start_inv_sure \
  test_start_inv_state test_start_inv_kept test_start_inv_none \
  test_start_inv_pipe
  test_start_inv_piped test_start_inv_number test_start_inv_count \
    test_start_inv_held test_start_inv_takes test_start_inv_now \
    first_start_late first_start_groups
  first_start_ahead first_start_state noise_start_inv_words \
    noise_start_inv_told noise_start_inv_doubt noise_start_inv_range \
    noise_start_inv_early
  mainband_rx_training_h_ctrl mainband_rx_training_h_lates \
    rx_test_mode_follows_open rx_test_one_mode_at_a_time test_start_told}
foreach fact {burst_noise_inv_idle burst_noise_inv_nth burst_noise_inv_gap \
  burst_noise_inv_came burst_noise_inv_early burst_noise_inv_place \
  burst_noise_inv_bad
    burst_noise_inv_vld burst_noise_inv_old burst_noise_inv_none \
      burst_noise_inv_runs burst_noise_inv_places burst_noise_inv_from \
      burst_noise_inv_word burst_noise_inv_piped
    burst_noise_inv_number burst_noise_inv_first burst_noise_inv_clean \
      burst_noise_inv_after burst_noise_inv_behind burst_noise_inv_all \
      burst_noise_inv_passes} {
  set more [expr {$fact ne "burst_noise_inv_came" ? {} :
    {reader_bursts_inv_same reader_bursts_inv_same_now \
      reader_bursts_inv_sized reader_bursts_inv_one_last \
      reader_bursts_inv_last reader_bursts_inv_none_last}}]
  prove_step $fact [concat $state $more]
  lappend state $fact
}
prove_step burst_errors_noise_zero {burst_noise_inv_all burst_noise_inv_none \
  burst_noise_inv_passes test_start_inv_typed mainband_rx_training_h_ctrl}

# Covers of Lane IDs and of noise are deep, and these engines find them
set left {}
foreach p [get_property_list -task <embedded> -include {type cover}] {
  if {![info exists result_task($p)]} { lappend left $p }
}
prove -property $left -with_proven -engine_mode {Ht B Hts Hp} \
  -per_property_time_limit 1h -time_limit 3h
# Remaining assertions, without those whose result is in their own task
set left {}
foreach p [get_property_list -task <embedded> -include {type assert}] {
  if {![info exists result_task($p)]} { lappend left $p }
}
prove -property $left -with_proven -per_property_time_limit 10m -time_limit 1h

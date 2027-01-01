# Proofs of all asserts, group by group and then the eventualities.
prove_groups $names
# Status may follow a wrong parity by a few cycles, and then it shows one
# cycle later
longer_steps $member(early) 5 10m

# Eventual progress rules. With the design cut out, only the chance counts are
# known, and those are proven above. First it is proven that each time window
# ends and that the long counts advance, then the rules, where the windows are
# cut out too. A rule only gets the counts it needs, which are named here.
array set count_of {
  all_eventually_sent_when_frozen sent
  ltsm_word_eventually_accepted layer
  ltsm_word_eventually_sent layer_sent
  ltsm_word_eventually_reported left
  message_eventually_sent message
  completion_eventually_sent completion
  request_eventually_sent request
  message_eventually_delivered up_message
  completion_eventually_delivered up_completion
  request_eventually_delivered up_request
  ltsm_message_eventually_offered layer_out
  unsupported_eventually_delivered unsupported
  lp_cfg_credits_eventually_returned {credits credits_raw}
  node_packet_eventually_accepted node_taken
  node_packet_eventually_dropped none
  loopback_request_eventually_answered {local up_completion unsupported}
}
set counts [named $member(progress) {u_inv_live_}]
set modes [named $member(store) \
  {inv_raw_mode_word_(only_in_raw_mode|arrival_known)$}]
# Task takes all assumptions, or those that a pattern names. Of the facts it
# may depend on it only takes those that are proven so far, so that no proof can
# rest on an open one.
proc cut_task {task properties known signals {which {}}} {
  global facts_of
  set facts_of($task) {}
  foreach p $known {
    if {[is_proven $p]} {
      lappend facts_of($task) $p
    } else {
      puts "OPEN $p, so $task runs without it"
    }
  }
  set known $facts_of($task)
  set copied [concat $properties $known]
  set how -copy_assumes
  if {$which ne ""} {
    set how {}
    lappend copied {*}[named [get_property_list -include {type assume}] $which]
  }
  task -create $task -source_task <embedded> {*}$how -copy_stopats \
    -copy $copied
  foreach p $known { assume -from_assert [in_task $task $p] }
  if {[llength $signals]} { stopat -task $task {*}$signals }
}
# Properties that the steps leave open. Each one runs alone in a task where
# everything proven so far is an assumption, which closes in a minute or two
# what gets no result alongside the others. A proven one helps the next, so the
# helpers run before the rules at the ports.
set left_open [still_open [lsort -unique [concat $dropped $member(early)]]]
set helpers_left [lsearch -all -inline $left_open *inv_*]
set known [proven_of $asserts]
set turn 0
foreach p [concat $helpers_left \
    [lsearch -all -inline -not $left_open *inv_*]] {
  set task alone_[incr turn]
  cut_task $task $p $known {}
  prove -property [in_task $task $p] -time_limit 20m
  if {[get_status [in_task $task $p]] eq "proven"} {
    set result_task($p) $task
    lappend known $p
    puts "PROVEN $p in $task"
  } else {
    puts "HELPERS open $p"
  }
}
# Proves the contents of the tasks one after another. These engines closed
# nearly all of them in every run, and here none has to share its thread. What
# they leave open gets all engines and more time before anything else runs.
proc prove_cuts {tasks} {
  foreach {task p} $tasks {
    prove_back 3 -property [in_task $task $p] -time_limit 5m \
      -per_property_time_limit 0 -engine_mode {N AM Tri}
  }
  wait_back
  foreach {task p} $tasks {
    if {[get_status [in_task $task $p]] eq "proven"} continue
    puts "OPEN $p is retried with all engines"
    prove -property [in_task $task $p] -time_limit 30m
  }
}
set cut dut
set windows {}
foreach s [get_design_info -instance u_fv -list instance] {
  if {[string match *u_*_pause $s]} { lappend cut $s.pause_complete }
  if {[string match *u_inv_live_* $s]} { lappend cut $s.left }
  if {[regexp {u_inv_live_up_(request|completion)$} $s]} {
    lappend cut $s.cycles_to_next_packet
    lappend windows $s.window_ends
  }
}
cut_task ends $endings $counts $cut
set started {}
foreach p $endings {
  set result_task($p) ends
  lappend started ends $p
}
prove_cuts $started
# Each bit depends on the one below it
set started {}
set lower {}
set this_bit {}
set last_bit -1
foreach step [lsort -integer -index 0 $ladder] {
  lassign $step bit p
  if {$bit != $last_bit} {
    prove_cuts $started
    set started {}
    set lower $this_bit
    set this_bit {}
    set last_bit $bit
  }
  set instance [regsub {\.g_bits.*} $p {}]
  set name [regsub {^.*?u_fv\.u_inv_live_} $instance {}]
  set task bit_${bit}_[string map {. _} $name]
  set known [concat $modes [lsearch -all -inline $counts $instance.*] \
    [lsearch -all -inline $lower $instance.*]]
  set loose $cut
  # Window count advances because each window ends, which is proven by now
  if {[regexp {^(.*)\.u_inv_live_windows$} $instance -> window]} {
    lappend known {*}[lsearch -all -inline $endings $window.*]
    lappend loose {*}$windows
  }
  cut_task $task $p $known $loose
  set result_task($p) $task
  lappend started $task $p
  lappend this_bit $p
  set top_bit($instance) $p
}
prove_cuts $started
set top_bits {}
foreach {instance p} [array get top_bit] { lappend top_bits $p }
# What a rule depends on besides its counts
proc known_for {rule} {
  global modes counts endings top_bits count_of member asserts
  if {$rule eq "request_eventually_sent"} {
    # Request is sent before our own side has paused for long
    set known [concat \
      [lsearch -all -inline $member(progress) *u_request_pause.*sent_in_time] \
      [lsearch -all -inline $member(progress) \
        *_inv_progress_waiting_req_stable]]
    if {[llength $known] != 2} { error "a helper of $rule is missing" }
    return $known
  }
  set known $modes
  # none is not a count. It represents a packet that never waits.
  set without $count_of($rule)
  if {$without eq "none"} { set without {} }
  foreach q [concat $counts $endings $top_bits] {
    foreach count $count_of($rule) {
      if {[string match *u_inv_live_$count.* $q]} {
        lappend known $q
        set without [lsearch -all -inline -not -exact $without $count]
      }
    }
  }
  if {[llength $without] != 0} { error "$rule has no count $without" }
  if {$rule eq "loopback_request_eventually_answered"} {
    # First it enters the queue, then it is sent to the Adapter. It never goes
    # to the link, which is a separate rule.
    set located [lsearch -all -inline $member(progress) \
      *_inv_progress_loopback_req_located]
    set unchanged [lsearch -all -inline $asserts \
      *_channel_local_request_sent_unchanged]
    if {[llength $located] == 0 || [llength $unchanged] == 0} {
      error "a helper of $rule is missing"
    }
    lappend known {*}$located {*}$unchanged
  }
  if {$rule eq "node_packet_eventually_dropped"} {
    # It never waits, so there is nothing to count
    set dropped_at_once [lsearch -all -inline $member(progress) \
      *_inv_progress_unreachable_packet_dropped]
    if {[llength $dropped_at_once] == 0} { error "a helper of $rule is missing" }
    lappend known {*}$dropped_at_once
  }
  return $known
}
# First round has only the assumptions on the tracked requests, on the mode
# and on eventualities. The others concern the packets inside, which the counts
# summarize, and they slow a rule down from seconds to more than the limit. A
# rule that needs one of them gets all of them in the second round.
set few [join {
  {channel_(tracking_choices_stable|(local|remote)_tag_unique)$}
  {channel_(remote|adapter)_completes_only_(sent|open)_requests$}
  {assume_sideband_channel_remote_unreachable_in_raw_mode$}
  {assume_sideband_channel_rx_mode_follows_tx_mode$}
  {assume_sideband_channel_tx_hold_\w+$}
  {assume_link_serializer_input_ready_eventually$}
  {_pause\.assume_traffic_pause_comes$}
} |]
set left $rules
# The log reports which round proved each rule
foreach {round which limit} [list few $few 2m all {} 10m] {
  foreach p $left {
    regexp {assert_sideband_channel_(\w+)$} $p -> rule
    set task ${rule}_$round
    set pattern $which
    if {$rule eq "request_eventually_sent"} {
      set pattern [join {
        {u_request_pause\.assume_traffic_pause_comes$}
        {assume_sideband_channel_tracking_choices_stable$}
      } |]
    }
    cut_task $task $p [known_for $rule] [concat $cut $windows] $pattern
    prove_back 4 -property [in_task $task $p] -time_limit $limit
  }
  wait_back
  set still {}
  foreach p $left {
    regexp {assert_sideband_channel_(\w+)$} $p -> rule
    if {[get_status [in_task ${rule}_$round $p]] eq "proven"} {
      set result_task($p) ${rule}_$round
      puts "LIVE $rule with $round assumptions"
    } else {
      lappend still $p
    }
  }
  set left $still
}
# Rule that the counts don't prove is tried on the whole design
puts "LIVE left $left"

# Everything that a check depends on, through every cut
proc facts_below {p} {
  global result_task facts_of
  if {![info exists result_task($p)]} { return {} }
  set all {}
  foreach q $facts_of($result_task($p)) {
    lappend all $q {*}[facts_below $q]
  }
  return [lsort -unique $all]
}
# List for the report, with what is proven on the design itself and what is
# proven behind a cut
proc show_facts {rules} {
  global result_task
  foreach p $rules {
    set facts [facts_below $p]
    set open {}
    foreach q $facts { if {![is_proven $q]} { lappend open $q } }
    puts "LEANS $p, [expr {[is_proven $p] ? "proven" : "open"}],\
      [llength $facts] facts, [llength $open] open"
    foreach q $facts {
      set where [expr {[info exists result_task($q)] ? "behind the cut" :
        "on the design"}]
      set how [expr {[is_proven $q] ? "proven" : "open"}]
      puts "LEANS   $how $where $q"
    }
  }
}

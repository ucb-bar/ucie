# How long a word of the training logic may wait for its turn on the link. It
# uses the channel's checker for the assumptions and for the helpers on the
# buffer contents. All other rules are proven in the channel's own targets.
reset -none
assume -bound 1 -name assume_sideband_channel_starts_in_reset {rst}

source $verif_root/formal/sideband/logphy_sideband_channel/helpers.tcl
set mine [concat [get_property_list -include {name *u_turns.* type assert}] \
  [get_property_list -include {name *u_answer.* type assert}]]
set member(early) [lsearch -all -inline -not -glob $mine *_inv_*]
set asserts [concat $member(early) $member(store)]
set covers [concat [get_property_list -include {name *u_turns.* type cover}] \
  [get_property_list -include {name *u_answer.* type cover}]]
# Report names the target that proves the others
foreach p [get_property_list -include {type {assert cover}}] {
  if {$p in $asserts || $p in $covers} continue
  set checked_by_target($p) logphy_sideband_channel_full_credits
  if {[get_property_info $p -list type] eq "assert"} { assert -disable $p } \
  else { cover -disable $p }
}
# Rules follow from the buffer contents, so they are proven after that
prove_groups {store}
prove -property $member(early) -with_proven -time_limit 20m
puts "RULES [llength [still_open $member(early)]] of\
  [llength $member(early)] open"

# Some covers are over a thousand cycles deep, too far for one search. So the
# search goes there in steps, each in a task whose inputs are fixed to values
# that keep the search short. A state reached this way is also reachable without
# the restriction. The scenario is one packet of the Adapter, one word of ours,
# and a quiet remote.
proc packet_from_rdi {header} {
  set phase u_fv.u_lp_cfg_bus.phase
  return "!rdi_in_valid || ($phase == 2'd0 ? rdi_in_bits == $header :
    $phase == 2'd1 ? rdi_in_bits\[29:0\] == 30'h05000000 && !rdi_in_bits\[31\] :
    rdi_in_bits == '0)"
}
set with_data [packet_from_rdi 32'h2000001b]
set short [packet_from_rdi 32'h20000012]
set ours {(!layer_in_valid || layer_in_bits == 128'h06000000_40000012) &&
  !rdi_txHold}
set quiet {!u_fv.deserializer_valid && !u_fv.deserializer_invalid}
set stays {!linkReset && (rst || link_ctrl_txMode &&
  !link_ctrl_freezeAcceptingPackets)}
# Point has a name, a condition that holds there, and the covers that are
# searched from there. `back` continues from an earlier point.
proc walk {task held points} {
  global covers result_task
  set there {}
  foreach {name what found} $points {
    foreach f $found {
      set p [lsearch -inline -glob $covers *.$f]
      if {$p eq ""} { error "there is no cover $f" }
      lappend there $p
    }
  }
  task -create $task -source_task <embedded> -copy_assumes -copy_stopats \
    -copy $there
  task -set $task
  # Reset during the walk would lose what the earlier points recorded
  assume {@(posedge clk) !rst |=> !rst}
  foreach what $held { assume "@(posedge clk) $what" }
  set from {}
  foreach {name what found} $points {
    if {$name eq "back"} {
      set from [list -from ${task}::${task}_$what]
      continue
    }
    set q ${task}::${task}_$name
    cover -name ${task}_$name "@(posedge clk) disable iff (rst) $what"
    prove -property $q {*}$from -time_limit 15m -engine_mode {Ht B N}
    puts "COVERS $task $name [get_status $q]"
    if {[get_status $q] ne "covered"} break
    set from [list -from $q]
    foreach f $found {
      set p [lsearch -inline -glob $covers *.$f]
      regsub {^[^:]*::} $p "${task}::" q
      if {[get_status $q] ne "covered"} {
        prove -property $q {*}$from -time_limit 15m -engine_mode {Ht B N}
        puts "COVERS $q [get_status $q]"
      }
      if {[get_status $q] eq "covered"} { set result_task($p) $task }
    }
  }
  task -set <embedded>
}

# Last bit of PMNAK as late as possible. A packet of the Adapter with data
# is taken, followed by four words of ours. At each point the longest remaining
# time adds up to the bound. The request may not arrive before its own point,
# not even in the cycle of the previous one.
set behind {u_answer.response_state == 2'd0 && !u_answer.request_accepted &&
  u_turns.skid_buffer_full &&
  !u_turns.skid_buffer_has_ltsm_word &&
  u_turns.serializer_bits[4:0] == 5'b11011}
set next "$behind && u_turns.ltsm_tx_buffer_full && layer_in_valid &&
  u_answer.data_words_pending == '0"
set points [list first "u_turns.wait_ui == 8'd95 && $behind" {}]
foreach ui {80 55 33} {
  lappend points next_$ui "u_turns.wait_ui == 8'd$ui && $next" {}
}
lappend points taken {u_answer.request_accepted &&
  u_answer.older_words_pending == 4'd4 &&
  u_turns.wait_ui == 8'd221} {}
# Cycle in which RDI offers PMNAK, which the rules refer to, lies on this
# walk
set asked(700) {assert_pmnak_time_queue_free_for_response:precondition1
  assert_pmnak_time_older_word_gone:precondition1}
set asked(800) assert_pmnak_time_inv_response_queued_after_minimum:precondition1
set asked(1300) {cover_pmnak_time_max_response_time
  cover_pmnak_time_four_words_before_response
  assert_pmnak_time_inv_leaves_within_maximum:precondition1}
for {set n 100} {$n <= 1300} {incr n 100} {
  lappend points at_$n "u_answer.response_state == 2'd1 &&
    u_answer.cycles_since_request_q == 12'd$n &&
    u_answer.cycles_since_request_q + u_answer.cycles_until_response +
    12'd63 >= u_answer.MAX_RESPONSE_CYCLES" \
    [expr {[info exists asked($n)] ? $asked($n) : {}}]
}
walk latest [list $quiet $stays $ours $with_data !u_turns.start_tracking] \
  $points

# From here on every packet is short. The serializer takes the next one once it
# has 32 cycles left, so the last mark of each is one cycle ahead of that.
proc marks {name what {found {}}} {
  foreach ui {95 70 45} {
    lappend points ${name}_$ui "$what && u_turns.wait_ui == 8'd$ui" {}
  }
  lappend points ${name}_33 "$what && u_turns.wait_ui == 8'd33" $found
}
# No free place for a word of ours while two packets start
proc no_place {name also found} {
  set shut "!layer_in_ready && $also"
  return [concat \
    [list ${name}_shut "$shut && u_turns.starts_while_blocked == 0 &&
      u_turns.skid_buffer_has_ltsm_word && u_turns.wait_ui == 8'd33" {}] \
    [marks ${name}_second "$shut && u_turns.starts_while_blocked == 1 &&
      u_turns.skid_buffer_full && !u_turns.skid_buffer_has_ltsm_word"] \
    [list ${name}_most "u_turns.max_block_reached && layer_in_valid &&
      $also" $found]]
}
# One word behind a packet of the Adapter, with none of ours ahead of it. What
# holds when the word is next can differ from what holds before.
proc one_word {name also next ahead found} {
  set word "u_turns.word_state == 2'd2 &&
    u_turns.words_ahead_at_acceptance == 0 && $also"
  return [concat \
    [list ${name}_ahead "$word && u_turns.starts_since_acceptance == 0 &&
      u_turns.skid_buffer_full && !u_turns.skid_buffer_has_ltsm_word &&
      u_turns.wait_ui == 8'd33" \
      $ahead] \
    [marks ${name}_behind "$word && $next &&
      u_turns.starts_since_acceptance == 1" \
      $found]]
}
# Offered word with a given number of our words ahead of it, and all that may
# start before it. A word that isn't accepted yet has to be offered at each
# point. Our words and the Adapter's packets alternate up to the word, so each
# point also states whose turn is next. Without that a point may be reached on a
# path that can't continue.
proc words_ahead {ahead first most found} {
  set word "(u_turns.word_state == 2'd2 || u_turns.word_state == 2'd1 &&
    layer_in_valid) &&
    u_turns.words_ahead_at_offer == $ahead"
  set points [list started_0 "$word && u_turns.starts_since_offer == 0 &&
    u_turns.wait_ui == 8'd33 && $first" {}]
  for {set n 1} {$n <= $most} {incr n} {
    set next [expr {($most - $n) % 2 ? {!u_turns.skid_buffer_has_ltsm_word} \
      : {u_turns.skid_buffer_has_ltsm_word}}]
    lappend points {*}[marks started_$n \
      "$word && u_turns.starts_since_offer == $n &&\
      u_turns.skid_buffer_full && $next" \
      [expr {$n == $most ? $found : {}}]]
  }
  return $points
}
set held [list $quiet $ours $short !u_answer.start_tracking]
set yes 1'b1

# One, two or none of our words ahead of the tracked one
walk ahead_2 [linsert $held 0 $stays] [words_ahead 2 \
  {u_turns.skid_buffer_has_ltsm_word && !layer_in_ready} 4 \
  {{g_first\[2\].cover_ltsm_word_turns_max_wait_from_offer}
    cover_ltsm_word_turns_max_wait_behind_one_word}]
walk ahead_1 [linsert $held 0 $stays] [words_ahead 1 \
  {u_turns.skid_buffer_full && !u_turns.skid_buffer_has_ltsm_word} 3 \
  {{g_first\[1\].cover_ltsm_word_turns_max_wait_from_offer}}]
walk data [list $quiet $ours $with_data !u_answer.start_tracking $stays] \
  [one_word one $yes $yes {} \
    cover_ltsm_word_turns_max_wait_after_data_packet]

# Each limit, then a reset of the link side, and the limit again. The training
# logic resets the link side once everything is sent, so the packets inside have
# to leave first. With raw_mode_lasts off, RAW mode lasts only as long as the
# remote has to be unreachable.
set frozen link_ctrl_freezeAcceptingPackets
set up_again "link_ctrl_txMode && u_fv.tx_packet_mode_q && !urRegAccess &&
  !$frozen"
proc after_reset {limit} {
  global frozen up_again
  set was u_turns.${limit}_before
  set none "u_turns.ltsm_words_pending == 0"
  set n 0
  foreach what [list "u_turns.ltsm_words_pending <= 1" \
      "$none || u_turns.ltsm_words_pending == 1 &&
       u_turns.skid_buffer_has_ltsm_word" $none \
      "$none && !u_turns.skid_buffer_full && $frozen"] {
    incr n
    foreach ui {95 70 45 33} {
      lappend points leaves_${n}_$ui \
        "$was && ($what) && u_turns.wait_ui <= 8'd$ui" {}
    }
  }
  return [concat $points [list rests "$was && $frozen &&
    u_fv.all_packets_sent_q" {} \
    resets "$was && linkReset" {} raw "$was &&
      u_fv.cycles_in_raw_mode == 11'd80" {} \
    again "u_turns.${limit}_reset && $up_again && !layer_in_valid &&
      !rdi_in_valid" {}]]
}
# It stays in PACKET mode until the limit was reached. After that nothing new
# arrives before the link side is up again, only the rest of a packet in flight.
# So everything inside leaves, wherever a trace ends.
foreach {limit points} [list \
  max_block [concat \
    [no_place p $yes {
      cover_ltsm_word_turns_max_block_with_word_offered
      assert_ltsm_word_turns_place_free_after_max_starts:precondition1}] \
    [after_reset max_block] \
    [no_place q u_turns.max_block_reset \
      cover_ltsm_word_turns_max_block_after_link_reset]] \
  max_wait [concat \
    [one_word w $yes $yes {
      assert_ltsm_word_turns_starts_after_acceptance_bounded:precondition1
      assert_ltsm_word_turns_starts_after_offer_bounded:precondition1
      assert_ltsm_word_turns_starts_while_blocked_bounded:precondition1
      assert_ltsm_word_turns_inv_word_moves_to_skid_buffer:precondition1} \
      {cover_ltsm_word_turns_max_wait_after_short_packet
        {g_first\[0\].cover_ltsm_word_turns_max_wait_from_offer}}] \
    {most u_turns.max_wait_reached {}} [after_reset max_wait] \
    [one_word x u_turns.max_wait_reset $yes {} \
      cover_ltsm_word_turns_max_wait_after_link_reset]]] {
  set before u_turns.${limit}_before
  set reset u_turns.${limit}_reset
  walk reset_$limit [linsert $held 0 \
    "rst || link_ctrl_txMode || linkReset && $before || $reset" \
    "rst || !$before || $reset && $up_again || !layer_in_valid &&
      (!rdi_in_valid || u_fv.u_lp_cfg_bus.phase != 2'd0)"] $points
}

# Both limits with no credit left for the Adapter, and then with none left
# toward the Adapter
set points {}
for {set n 30} {$n >= 0} {incr n -3} {
  lappend points left_$n "!rst && u_fv.lp_cfg_credits_available == $n" {}
}
set none {u_fv.lp_cfg_credits_available == '0}
# Packet that leaves returns a credit, which the Adapter uses again before our
# word is next. The waiting words of ours have to leave first, as none may be
# ahead of the tracked one.
set few {u_fv.lp_cfg_credits_available <= 2}
walk no_down_credit [linsert $held 0 $stays] [concat $points \
  [no_place p $none \
    cover_ltsm_word_turns_max_block_without_lp_cfg_credit] \
  {back left_0 {}} \
  [marks clear "$few && u_turns.ltsm_words_pending == 0 &&
    u_turns.skid_buffer_full && !u_turns.skid_buffer_has_ltsm_word"] \
  [one_word w $few $none {} \
    cover_ltsm_word_turns_max_wait_without_lp_cfg_credit]]
set points {}
for {set n 30} {$n >= 0} {incr n -2} {
  lappend points left_$n "!rst && u_fv.pl_cfg_credits_available == $n" {}
}
set none {u_fv.pl_cfg_credits_available == '0}
# Credit of a message is returned in time, but that of a request only
# arrives with the answer. So a remote that sends more requests than it may uses
# them all.
walk no_up_credit [list $stays $ours $short !u_answer.start_tracking \
  u_fv.link_present \
  !rdi_txCreditReturn {u_fv.adapter_keeps_credits &&
    u_fv.remote_exceeds_request_limit &&
    !u_fv.remote_requests_limited && !u_fv.remote_sends_one_request &&
    u_fv.tracked_remote_tag == 5'd1} \
  {!u_fv.deserializer_invalid && !u_fv.deserializer_control_parity_error &&
    (!u_fv.deserializer_valid ||
     u_fv.deserializer_bits == 128'h05000000_2003c004)} \
  {u_fv.pl_cfg_credits_available == '0 ? !u_fv.deserializer_valid :
    !rdi_in_valid && !layer_in_valid}] [concat $points \
  [no_place p $none \
    cover_ltsm_word_turns_max_block_without_pl_cfg_credit] \
  {back left_0 {}} \
  [one_word w $none $none {} \
    cover_ltsm_word_turns_max_wait_without_pl_cfg_credit]]

# Covers that no walk has reached
set left {}
foreach p $covers { if {![info exists result_task($p)]} { lappend left $p } }
prove -property [concat [still_open $asserts] $left] -with_proven \
  -time_limit 10m

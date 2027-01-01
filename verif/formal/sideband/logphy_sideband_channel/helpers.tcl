# Groups the helpers of the channel's checker and proves them group by group.
# Every target with that checker loads this script.
source $verif_root/formal/sideband/helper_steps.tcl

# Packets wait in queues that no engine searches to the end. So the helpers on
# the storage are proven first, by induction, in groups that each depend on some
# of the earlier ones. Within a group each helper is proven to hold one cycle
# after all of them held, and then a join turns those steps into full proofs.
#   early     every rule but the liveness ones, for those that need no helper
#   store     what the queues and buffers hold
#   order     where a packet of one kind is in its line
#   position  where a tracked packet is
#   near      how many are ahead of it, slow steps in long queues. They
#             get the three groups before as proven, and so come by themselves.
#   tag       where a tracked request is
#   parity    the parity of what the queues hold
#   behind    the same for the two queues that take from those. With 32 places
#             their steps take minutes, and longer while the others are open.
#   out       that a tracked packet leaves on the RDI as it came, which depends
#             on its parity as the bits are sent with a new one
#   bounded   how fast a message moves up when the link keeps its distance, who
#             goes next, how long an old request may stay in RAW mode and how
#             many are open. A message needs a credit, and there is one as the
#             requests have run out in RAW mode. So they all depend on each
#             other.
#   sums      that a long sum falls, a step for all engines and not only for
#             the two that the others take
#   steps     rules at the ports that follow from the helpers in one step
#   progress  how many chances a packet still needs
# A target may keep rules for a stage of its own after all of this
if {![info exists own_stage]} { set own_stage {^$} }
set asserts [lsearch -all -inline -not -regexp \
  [get_property_list -include {type assert}] $own_stage]
set names {early store order position near tag parity behind out bounded sums
  steps progress}
foreach name $names { set member($name) {} }
# Groups that each group depends on. The parity of 128 bits in each position
# makes every step slow, and so do the lines, so only the groups that need them
# depend on them.
array set leans {
  store {} order {store} position {store order} near {store order position}
  tag {store order} parity {store} behind {store parity}
  out {store position near parity behind}
  bounded {store order position near tag out}
}
# Rules of the groups bounded and steps, by name. A name that no rule has
# ends the run. Only the target with all credits has the rule on moves in RESET.
foreach p $asserts { set is_rule([lindex [split $p .] end]) 1 }
foreach {part start ends} {
  tag inv_tag_ {
    reqs_count_known reqs_bounded reqs_old_bounded resps_in_node_counted
    remote_resp_has_room remote_resp_located remote_open_count_consistent
  }
  raw_mode inv_raw_mode_ {
    resps_bounded cycles drain_count_bounded last_req_in_time
    reqs_drain_in_time reqs_gone
  }
  sent {} {
    all_sent_only_when_frozen all_sent_without_ltsm_word_offered
    all_sent_means_serializer_empty all_sent_means_no_ltsm_word_pending
    serializer_idle_while_frozen no_pattern_word_in_packet_mode
    ltsm_words_at_mode_change_bounded link_messages_always_accepted
  }
  unchanged {} {
    rx_queues_never_reported_full local_request_sent_unchanged
    remote_completion_sent_unchanged
  }
  clocked {} {
    phases_only_with_rdi_clock pl_cfg_changes_only_with_rdi_clock
    link_blocked_only_when_queues_full
  }
  raw_word {} {
    no_old_request_after_drain_time old_requests_drained_in_reset
    no_packet_received_in_raw_mode raw_word_delivered_in_time
    bounded_raw_word_stall
  }
  reset {} {
    no_request_delivered_at_reset_end reset_returns_credits
    reset_allows_moves
  }
  routed {} {
    unroutable_packets_flagged_in_time
    route_flag_only_for_unroutable_packet only_adapter_messages_to_adapter
    only_ltsm_messages_to_ltsm
  }
  apart {} {
    min_ltsm_message_spacing rx_queues_never_block_link flush_inputs_tied_low
    no_ltsm_message_before_response_time response_window_lasts_long_enough
  }
  answers {} {
    one_credit_left_for_messages stalls_delivered_before_completion
    old_completion_ends_before_new_request
  }
  node {} {
    node_opcode_supported node_packets_target_remote_die
    link_blocked_before_unreachable
  }
} {
  foreach end $ends {
    if {![info exists is_rule(assert_sideband_channel_$start$end)] &&
        $end ne "reset_allows_moves"} {
      error "no rule is named assert_sideband_channel_$start$end"
    }
  }
  set about($part) "_channel_${start}([join $ends |])\$"
}
foreach name {packet_turn_other_grants_bounded packet_path_packets_in_order} {
  if {![info exists is_rule(assert_$name)]} { error "no rule assert_$name" }
}
set about(turn) {_(message|stall)_path\.assert_packet_path_packets_in_order$}
append about(turn) {|assert_packet_turn_other_grants_bounded$}
# Returns whether a rule has the name. A requested name that no rule has ends
# the run after this loop.
proc is_named {p pattern} {
  global times_seen
  set fits [regexp $pattern $p]
  incr times_seen($pattern) $fits
  return $fits
}
set endings {}
set ladder {}
set rules {}
foreach p $asserts {
  if {[is_named $p {inv_progress_window_ends_in_time$}]} {
    lappend endings $p
  } elseif {[regexp {g_bit\[(\d+)\]\.\w+_progress_remaining_decreases$} \
      $p -> bit]} {
    lappend ladder [list $bit $p]
  } elseif {[is_named $p {_eventually_}]} {
    lappend rules $p
  } elseif {[is_named $p {assert_traffic_pause_packet_sent_in_time$}]} {
    lappend member(progress) $p
  } elseif {[is_named $p {inv_position_(pl_message|stall)_on_pl_cfg$}]} {
    lappend member(out) $p
  } elseif {[is_named $p {inv_route_flags_match_packets$}]} {
    # Counts the packets with an undefined id by their line
    lappend member(order) $p
  } elseif {[is_named $p {inv_order_neighbor_counts_consistent$}] ||
      [is_named $p {inv_position_(pl_message|stall|ltsm\w*)_(unique$|ahead_)}] ||
      [is_named $p {_(up|stall|layer)_(link|rdi|buffer)_follow\.g_slice}]} {
    lappend member(near) $p
  } elseif {[is_named $p {inv_order_stall_and_resp_distinct$}]} {
    # This one concerns the position of the tracked packet
    lappend member(position) $p
  } elseif {[is_named $p {inv_raw_mode_credit_sum_decreases$}]} {
    lappend member(sums) $p
  } elseif {[is_named $p {inv_raw_mode_credits_returned_in_time$}]} {
    # It needs the facts of the bounded group in both cycles of its step
    lappend member(steps) $p
  } elseif {[is_named $p {inv_(bounded|turns)_}] ||
      [is_named $p $about(tag)] ||
      [is_named $p {inv_tag_stall_before_resp$}] ||
      [is_named $p $about(raw_mode)] ||
      [is_named $p {inv_raw_mode_(credit_wait|credits|owed|moves|local)_}] ||
      [is_named $p {inv_rdi_down_in_raw_mode$}]} {
    lappend member(bounded) $p
  } elseif {[regexp {inv_(order|tag|position|progress)_} $p -> kind]} {
    lappend member($kind) $p
  } elseif {[is_named $p {u_inv_to_rdi_.*inv_queue_(correct|zero|legal)_\w+$}]} {
    lappend member(behind) $p
  } elseif {[is_named $p {inv_queue_(correct_parity|zero_padding|legal_out)$}]} {
    lappend member(parity) $p
  } elseif {[string match *inv_* $p]} {
    lappend member(store) $p
  } elseif {[is_named $p $about(sent)] || [is_named $p $about(unchanged)] ||
      [is_named $p $about(turn)] || [is_named $p $about(clocked)] ||
      [is_named $p $about(raw_word)] || [is_named $p $about(reset)] ||
      [is_named $p $about(routed)] || [is_named $p $about(apart)] ||
      [is_named $p $about(answers)] || [is_named $p $about(node)]} {
    lappend member(steps) $p
  }
}
foreach pattern [array names times_seen] {
  if {$times_seen($pattern) == 0} { error "no rule is named $pattern" }
}
foreach p $asserts {
  if {![string match *inv_* $p] && $p ni $rules && $p ni $member(progress)} {
    lappend member(early) $p
  }
}
foreach name $names {
  if {[llength $member($name)] == 0} { error "the group $name is empty" }
}
if {[llength $endings] == 0 || [llength $ladder] == 0} {
  error "the rules on the windows are missing"
}
# The earlier groups that a group depends on. Groups after bounded depend on all
# of them.
proc light_of {name} {
  global names member leans
  set before {}
  foreach n $names {
    if {$n eq $name} break
    if {$n eq "early"} continue
    if {![info exists leans($name)] || $n in $leans($name)} {
      lappend before {*}$member($n)
    }
  }
  return $before
}

# Rules that need only what is proven so far. They depend on each other too, so
# they are proven the same way as the helpers.
proc try_rules {when properties} {
  global proven_helpers
  set open [still_open $properties]
  join_steps rules [steps_of rules $open $proven_helpers {5 20}]
  foreach p $open { if {[get_status $p] eq "proven"} { puts "PROVEN $p" } }
  puts "RULES [llength [still_open $properties]] of [llength $properties] open\
    after $when"
}

# Rule that allows the design a few cycles needs a step of the same length.
# Each one is proven alone here, with all engines, and depends only on what is
# proven.
proc longer_steps {properties cycles limit} {
  global proven_helpers
  foreach p [still_open $properties] {
    only_helpers [concat $proven_helpers [list $p]]
    prove -sst $cycles -property $p -with_helpers -with_proven \
      -time_limit $limit
    if {[get_status $p] eq "proven"} { puts "PROVEN $p" }
  }
  puts "STEPS of $cycles, [llength [still_open $properties]] of\
    [llength $properties] open"
}

# Helpers that are proven by now, and the ones that were dropped
set proven_helpers {}
set dropped {}
# Proves the groups, and after each one the remaining rules
proc prove_groups {names} {
  global member proven_helpers dropped turns
  foreach name $names {
    set group $member($name)
    if {![llength $group]} continue
    if {$name eq "early"} {
      only_helpers {}
      prove -property $group -time_limit 5m
      foreach p [proven_of $group] { puts "PROVEN $p" }
      puts "RULES [llength [still_open $group]] of [llength $group] open\
        at first"
      continue
    }
    # Short run from reset, as a wrong helper usually fails there
    only_helpers {}
    prove -property $group -time_limit 30s
    if {$name eq "sums"} {
      longer_steps $group 2 10m
    } else {
      set kept [steps_of $name $group [proven_of [light_of $name]] $turns]
      join_steps $name $kept
    }
    foreach p $group {
      if {[get_status $p] eq "proven"} { puts "PROVEN $p" }
    }
    puts "HELPERS $name [llength [still_open $group]] of [llength $group] open"
    lappend dropped {*}[still_open $group]
    lappend proven_helpers {*}[proven_of $group]
    if {$name ni {sums steps progress}} { try_rules $name $member(early) }
  }
  # Dropped helpers get another try with all that is proven
  if {[llength $dropped]} {
    set kept [steps_of late $dropped $proven_helpers $turns]
    join_steps late $kept
    puts "HELPERS late [llength [still_open $dropped]] of [llength $dropped]\
      open"
    lappend proven_helpers {*}[proven_of $dropped]
  }
}

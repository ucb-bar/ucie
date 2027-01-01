# Asserts are proven as a Jasper proof structure, a chain of groups in which
# each group is proven with every group before it assumed. Jasper passes a
# result back to the property only when everything it depends on is proven, so
# the order below is the order in which the proofs depend on each other.
#   - the helpers that relate the model to the queues and counters of the node
#   - the counting helpers, one at a time, each based on the ones before it
#   - the rank facts of each liveness assert, which are that the rank never
#     rises and that each step lowers it
#   - every other assert, the slow ones separately
#   - the lead, which is that a queued completion makes pl_cfg progress
#   - the step lemma of each liveness assert, which is that the end or a step
#     occurs
# The step lemmas of the receive side are proven with the node and the ranks cut
# away, so they cover every behavior of the node and use only the facts proven
# before them. The liveness asserts follow after the structure, with the same
# cut, each with only the three facts of its own rank. With all the facts proven
# by then assumed they do not converge. Covers need none of this and are proven
# on the node.
set checker_path {.*u_fv\.}
set ranks {tx_message tx_completion tx_request rx_message rx_other_packet rx_request credit_return}
set ends {tx_message_delivered tx_completion_delivered tx_request_delivered
          rx_message_delivered rx_packet_delivered rx_request_delivered credit_returned}
set slow {rx_data_parity_error_reported parity_error_reported_once
          tx_credit_available_when_used rx_queues_never_overflow
          ur_only_when_permitted tx_completion_has_origin ur_count_within_permitted}
set count_groups {tx_credit_count rx_credit_count credit_counts_equal only_bad_packets
                  accepted_completion_leaves completion_count tx_completion_count
                  unpermitted_requests_held tracked_tag_count tracked_tag_is_unique
                  tracked_rx_location tracked_rx_queued_next_cycle message_offered_while_queued
                  {tracked_tx_location tx_queued_message_count} rx_message_count
                  local_request_count tx_message_count tx_request_count rx_messages_ahead
                  tx_messages_ahead loose idle_.+ {credit_returns_counted rx_idle_cycles}}
# These step lemmas are too hard with the node, and easy without it
set loose {rx_other_packet rx_request credit_return}

proc pick_asserts {pattern} {
  set asserts [get_property_list -include {type assert}]
  set picked [lsearch -all -inline -regexp $asserts $pattern]
  if {[llength $picked] == 0} { error "no assert is named $pattern" }
  return $picked
}
proc in_root_task {value} {
  set renamed {}
  foreach property_name $value {
    lappend renamed [regsub {^[^:]*::} $property_name ROOT::]
  }
  return $renamed
}

set inv "${checker_path}(g_(rx_)?(txQ|q)ueues_.*\\.)?assert_interface_node_inv_"
set named "(([join [concat {*}$count_groups] |])|rank_not_rising_\\w+|rank_falls_\\w+)\$"
set first {}
foreach property_name [pick_asserts $inv] {
  if {![regexp "${checker_path}assert_interface_node_inv_$named" $property_name]} {
    lappend first $property_name
  }
}
set groups [list $first]
set limits [list 15]
foreach group_name $count_groups {
  lappend groups [pick_asserts "${checker_path}assert_interface_node_inv_([join $group_name |])\$"]
  lappend limits 10
}
lappend groups [pick_asserts \
  "${checker_path}assert_interface_node_inv_(rank_not_rising|rank_falls)_([join $ranks |])\$"]
lappend limits 10
set special "${checker_path}(g_(rx_)?(txQ|q)ueues_.*\\.)?"
set special "${special}assert_interface_node_(inv_\\w+|(rank_step|lead)_\\w+|"
set special "${special}[join $ends |]|[join $slow |])\$"
set rest {}
foreach property_name [get_property_list -include {type assert}] {
  if {![regexp $special $property_name]} { lappend rest $property_name }
}
lappend groups $rest
lappend limits 10
foreach group_name $slow {
  lappend groups [pick_asserts "${checker_path}assert_interface_node_${group_name}\$"]
  lappend limits 10
}
lappend groups [pick_asserts "${checker_path}assert_interface_node_lead_\\w+\$"]
lappend limits 20
set first_step_group [llength $groups]
foreach rank_name $ranks {
  lappend groups [pick_asserts "${checker_path}assert_interface_node_rank_step_${rank_name}\$"]
  lappend limits 20
}

set covers [get_property_list -include {type cover}]
prove -property $covers -time_limit 10m
# Last places of a receive queue are more than 60 cycles deep, which takes a
# few minutes with nothing else to search for
set unreached {}
foreach property_name $covers {
  if {[get_status $property_name] ne "covered"} { lappend unreached $property_name }
}
if {[llength $unreached]} {
  prove -property $unreached -time_limit 20m -engine_mode {Ht B N AM Tri Hp}
}

proof_structure -init ROOT -copy_all
set root_groups {}
foreach group_properties $groups { lappend root_groups [in_root_task $group_properties] }
set nodes [dict get [proof_structure -create assume_guarantee -from ROOT \
  -property $root_groups -op_name INTERFACE_NODE] imp_nodes]
set cut_signals {dut}
foreach rank_name $ranks { lappend cut_signals u_fv.rank_${rank_name}_value }
foreach index [lmap rank_name $loose {expr {$first_step_group + [lsearch $ranks $rank_name]}}] {
  lset nodes $index [lindex [dict get [proof_structure -create stopat \
    -from [lindex $nodes $index] -add $cut_signals -op_name CUT_$index] imp_nodes] 0]
}

# Node of the structure that is still open at its limit gets a second attempt
# with twice the limit, and then a long third one. The rules behind it depend on
# it.
proc has_open_asserts {step_task} {
  foreach property_name [get_property_list -task $step_task -include {type assert}] {
    if {[get_status $property_name] ne "proven"} { return 1 }
  }
  return 0
}
# By default the tool restarts its engines repeatedly, each time with a longer
# time limit for the property. The step lemmas need one long attempt instead.
set one_attempt {-engine_mode {I N AM AD K Mp Hp Tri} -per_property_time_limit 0s}
set index 0
foreach step_task $nodes value $limits {
  set first [expr {$index >= $first_step_group ? $one_attempt : ""}]
  incr index
  # Small groups are proven by one induction step once the first cycles
  # after reset are done, which takes seconds. The second attempt only combines
  # the two.
  set properties [get_property_list -task $step_task -include {type assert}]
  if {[llength $properties] <= 2} {
    prove -task $step_task -time_limit 10s
    if {[has_open_asserts $step_task]} { prove -sst 2 -property $properties -time_limit 1m }
    if {[has_open_asserts $step_task]} { prove -sst 2 -property $properties -time_limit 1m }
  }
  if {[has_open_asserts $step_task]} {
    prove -task $step_task -time_limit ${value}m {*}$first
  }
  if {[has_open_asserts $step_task]} {
    prove -task $step_task -time_limit [expr {2 * $value}]m
  }
  if {[has_open_asserts $step_task]} {
    prove -task $step_task -time_limit [expr {6 * $value}]m {*}$first
  }
}
proof_structure -propagate

# formal.tcl reports each assert with the status from the proof structure
foreach property_name [get_property_list -task <embedded> -include {type assert}] {
  set result_task($property_name) ROOT
}

# End rule counts only if its three facts are proven. Otherwise it stays in
# the structure, which leaves it open.
foreach rank_name $ranks end_rule $ends {
  set goal [pick_asserts "${checker_path}assert_interface_node_${end_rule}\$"]
  set facts [pick_asserts \
    [string cat "${checker_path}assert_interface_node_(inv_(rank_not_rising|rank_falls)|" \
      "rank_step)_${rank_name}\$"]]
  if {[llength $goal] != 1 || [llength $facts] != 3} {
    error "$end_rule needs one assert and three facts"
  }
  set open 0
  foreach property_name [in_root_task $facts] {
    incr open [expr {[get_status $property_name] ne "proven"}]
  }
  if {$open} { puts "ENDS $end_rule has $open facts open"; continue }
  set step_task end_$rank_name
  task -create $step_task -source_task <embedded> -copy_assumes -copy_stopats \
    -copy [concat $goal $facts]
  task -set $step_task
  stopat $cut_signals
  foreach property_name $facts {
    assume -from_assert [regsub {^[^:]*::} $property_name ${step_task}::]
  }
  prove -property [regsub {^[^:]*::} $goal ${step_task}::] -time_limit 20m \
    -engine_mode {N Tri Hp Mp AM Oh}
  puts "ENDS $end_rule [get_status [regsub {^[^:]*::} $goal ${step_task}::]]"
  set result_task($goal) $step_task
  task -set <embedded>
}

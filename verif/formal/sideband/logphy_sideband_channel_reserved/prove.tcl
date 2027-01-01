# Packets of our Adapter with an id that is reserved on the RDI. This target has
# the rules on where they may not go, on their flag and on their credit. All
# other rules are proven in logphy_sideband_channel, where no packet has such an
# id.
reset -none
assume -bound 1 -name assume_sideband_channel_starts_in_reset {rst}

source $verif_root/formal/sideband/logphy_sideband_channel/helpers.tcl
set rules [named $member(early) \
  [join {
    channel_(link_packets_target_remote_die|only_ltsm_messages_to_ltsm)$
    channel_(reserved_packets_flagged_in_time|only_adapter_messages_to_adapter)$
    channel_(route_flag_only_for_reserved_packet|reserved_source_not_sent)$
    channel_credits_returned_for_reserved_packets$
  } |]]
set member(early) $rules
# Of the other lines only the helpers about these packets are used, as no rule
# here concerns the rest. These four helpers claim more than holds with such
# ids.
set more_than_holds [join {
  inv_message_history_(matches|spacing)$
  inv_message_queue_drains_in_time$ inv_messages_dropped_when_unreachable$
} |]
set member(store) [lsearch -all -inline -not -regexp $member(store) \
  $more_than_holds]
# Two of a line's helpers are in groups of the channel that aren't needed here,
# so they are added to the other helpers of these three lines.
set member(order) [named \
  [concat $member(order) $member(near) $member(position)] \
  {_reserved_|inv_order_loopback_completion_leaves$}]
# Helper on their count depends on how many answers may be present, which
# the other helpers here prove. Two of those are in another line.
set member(tag) {}
foreach name {min_reserved_within_inside completion_has_room_with_reserved
    remote_open_count_consistent reqs_old_bounded} {
  set p [lsearch -inline -regexp $asserts "_inv_tag_$name\$"]
  if {$p eq ""} { error "the helper $name is missing" }
  lappend member(tag) $p
}
set asserts [concat $rules $member(store) $member(order) $member(tag) \
  $member(parity) $member(behind)]
set reserved_covers {
  *_channel_reserved_* *_channel_credits_returned_for_reserved_packets:*
  *_channel_route_flag_only_for_reserved_packet:*
}
set covers [get_property_list -include \
  [list name $reserved_covers type cover]]
if {[llength $covers] == 0} { error "no cover is named $reserved_covers" }
foreach p $rules {
  lappend covers {*}[get_property_list -include [list name $p:* type cover]]
}
set covers [lsort -unique $covers]
# Report names the target that proves the others
foreach p [get_property_list -include {type {assert cover}}] {
  if {$p in $asserts || $p in $covers} continue
  set checked_by_target($p) logphy_sideband_channel
  if {[get_property_info $p -list type] eq "assert"} { assert -disable $p } \
  else { cover -disable $p }
}
prove_groups {early store order tag parity behind}
prove -property [concat [still_open $asserts] $covers] -with_proven \
  -time_limit 30m

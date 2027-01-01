# Most checks are proven directly. The checks that lp_linkerror is eventually
# asserted after a packet with a parity error follow from the checks with a time
# limit and are proven from those. A direct proof is hard, because it depends on
# the parity of the complete packet.
set checker_path ProtocolLayerView.u_fv
set eventual_checks {}; set bounded_checks {}; \
  set broken {}; set other_checks {}
foreach checked_property [get_property_list -include {type {assert cover}}] {
  set name [lindex [split $checked_property .] end]
  if {$name in {assert_protocol_layer_linkerror_after_header_error
                assert_protocol_layer_linkerror_after_data_error}} {
    lappend eventual_checks $checked_property
  } elseif {[string match *_protocol_layer_invalid_packet_* $name]} {
    lappend broken $checked_property
  } else {
    lappend other_checks $checked_property
    if {$name in {assert_protocol_layer_header_error_in_time
                  assert_protocol_layer_data_error_in_time}} {
      lappend bounded_checks $checked_property
    }
  }
}
if {[llength $eventual_checks] != 6 || [llength $bounded_checks] != 6} {
  error "a check of one of the groups is missing"
}
prove -property $other_checks

source [file dirname [info script]]/../prove_tasks.tcl

# lp_linkerror is free in this task and restricted only by the given checks
task -create eventual_checks -set \
  -copy [concat [with_triggers $eventual_checks] $bounded_checks] \
  -copy_assumes -copy_stopats
given eventual_checks $bounded_checks
stopat -task eventual_checks {fdi_lpLinkError}
close_task eventual_checks $eventual_checks

prove_broken $broken

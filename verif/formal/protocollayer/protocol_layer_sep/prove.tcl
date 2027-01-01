# Most checks are proven directly. The others are proven in this order:
# - error_checks, that pl_error is reported within a few cycles, with the
#   helpers of protocol_layer_error_crossing_inv.sv that this needs
# - stage_2_helper, a helper of that file that follows from the others
# - count_checks, that nothing else is reported, which needs all helpers
# - control_clock_checks, which depend on the control clock alone
# - eventual_checks, the liveness checks, which follow from those above
# - tx_ready_checks, that a word of the user is eventually accepted, from
#   assert_protocol_layer_tx_ready_after_round_trip and
#   assert_protocol_layer_user_and_fdi_transfer_together
# - broken, the rules on invalid packets, also on the control clock
set checker_path ProtocolLayerView.u_fv
foreach group {error_checks helpers stage_2_helper count_checks
               control_clock_checks eventual_checks tx_ready_checks broken
               other_checks} {
  set $group {}
}
foreach checked_property [get_property_list -include {type {assert cover}}] {
  set name [lindex [split $checked_property .] end]
  if {$name in {assert_error_crossing_inv_transit_within_pending
                assert_protocol_layer_correctable_report_has_event
                assert_protocol_layer_correctable_report_ends
                assert_protocol_layer_word_error_report_has_event
                assert_protocol_layer_word_error_report_ends}} {
    lappend count_checks $checked_property
  } elseif {$name eq
            "assert_error_crossing_inv_stage_2_keeps_old_value"} {
    lappend stage_2_helper $checked_property
  } elseif {[string match assert_error_crossing_inv_* $name]} {
    lappend error_checks $checked_property
    if {![string match *:precondition* $name]} {
      lappend helpers $checked_property
    }
  } elseif {$name in {assert_protocol_layer_word_error_reported_in_time
                      assert_protocol_layer_word_error_logged_in_time
                      assert_protocol_layer_word_error_in_both_reports}} {
    lappend error_checks $checked_property
  } elseif {$name in {assert_protocol_layer_linkerror_has_cause
                      assert_protocol_layer_header_error_in_time
                      assert_protocol_layer_data_error_in_time
                      assert_fdi_config_no_credit_from_protocol_layer}} {
    lappend control_clock_checks $checked_property
  } elseif {$name in {assert_protocol_layer_linkerror_after_header_error
                      assert_protocol_layer_linkerror_after_data_error
                      assert_protocol_layer_word_error_reported
                      assert_protocol_layer_word_error_logged}} {
    lappend eventual_checks $checked_property
  } elseif {$name eq "assert_protocol_layer_tx_ready_when_not_paused"} {
    lappend tx_ready_checks $checked_property
  } elseif {[string match *_protocol_layer_invalid_packet_* $name]} {
    lappend broken $checked_property
  } else {
    lappend other_checks $checked_property
  }
}
if {[llength $stage_2_helper] != 1 || [llength $count_checks] != 5 ||
    [llength $control_clock_checks] != 8 || [llength $eventual_checks] != 8 ||
    [llength $tx_ready_checks] != 1} {
  error "a check of one of the groups is missing"
}
prove -property $error_checks
prove -property $other_checks

source [file dirname [info script]]/../prove_tasks.tcl

task -create stage_2_helper -set -copy [concat $stage_2_helper $helpers] \
  -copy_assumes -copy_stopats
given stage_2_helper $helpers
close_task stage_2_helper $stage_2_helper

lappend helpers "stage_2_helper::[regsub {^[^:]*::} $stage_2_helper {}]"
task -create count_checks -set \
  -copy [concat [with_triggers $count_checks] $helpers] \
  -copy_assumes -copy_stopats
given count_checks $helpers
close_task count_checks $count_checks

task -create control_clock_checks -set \
  -copy [with_triggers $control_clock_checks] \
  -copy_assumes -copy_stopats
control_clock_only control_clock_checks
close_task control_clock_checks $control_clock_checks

# Outputs are free in this task and restricted only by the given checks
set bounded_checks {}
foreach packet_kind {0 1 2} {
  set packet_checks "control_clock_checks::$checker_path.g_packet\[$packet_kind\]."
  lappend bounded_checks \
    ${packet_checks}assert_protocol_layer_header_error_in_time \
    ${packet_checks}assert_protocol_layer_data_error_in_time
}
set word_error_prefix \
    "<embedded>::$checker_path.g_bad_word_crosses.assert_protocol_layer_word_error"
lappend bounded_checks ${word_error_prefix}_reported_in_time \
  ${word_error_prefix}_logged_in_time
task -create eventual_checks -set \
  -copy [concat [with_triggers $eventual_checks] $bounded_checks] \
  -copy_assumes -copy_stopats
given eventual_checks $bounded_checks
stopat -task eventual_checks \
  {status_errUncorrectable status_errCorrectable fdi_lpLinkError}
close_task eventual_checks $eventual_checks

set ready_helpers [list \
  "<embedded>::$checker_path.g_tx_opens.assert_protocol_layer_tx_ready_after_round_trip" \
  "<embedded>::$checker_path.assert_protocol_layer_user_and_fdi_transfer_together"]
task -create tx_ready_checks -set \
  -copy [concat [with_triggers $tx_ready_checks] $ready_helpers] \
  -copy_assumes -copy_stopats
given tx_ready_checks $ready_helpers
stopat -task tx_ready_checks {mainbandTx_ready fdi_lpIrdy fdi_lpValid}
close_task tx_ready_checks $tx_ready_checks

prove_broken $broken

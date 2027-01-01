# Procedures for checks that are proven in separate tasks, used by the prove.tcl
# of both targets in this folder

# Adds the covers of the triggers, so no check can pass on a trigger that never
# occurs
proc with_triggers {asserts} {
  set all $asserts
  foreach checked_property [get_property_list -include {type cover}] {
    if {[regsub {:precondition1$} $checked_property {}] in $asserts} {
      lappend all $checked_property
    }
  }
  return $all
}
proc close_task {t asserts} {
  set covers [get_property_list -task $t -include {type cover}]
  prove -task $t
  foreach checked_property $covers {
    if {[get_status $checked_property] ne "covered"} {
      error "$checked_property isn't covered"
    }
  }
  task -set <embedded>
  foreach checked_property $asserts {
    uplevel #0 [list set result_task($checked_property) $t]
  }
}
# Assumes copies of the named checks in this task. Each of them has to be
# proven.
proc given {t names} {
  foreach checked_property $names {
    if {[get_status $checked_property] ne "proven"} {
      error "$checked_property isn't proven"
    }
    assume -from_assert "${t}::[regsub {^[^:]*::} $checked_property {}]"
  }
}
# With separate clocks, restricts a task whose checks depend on the control
# clock alone. The control clock then has an edge in every step, which is no
# loss because no other clock is in the fan-in.
proc control_clock_only {t} {
  global CLOCKS
  if {[llength $CLOCKS] == 1} return
  foreach checked_property \
      [get_property_list -task $t -include {type assert}] {
    foreach other {tx_clk rx_clk} {
      if {$other in [get_fanin -transitive $checked_property]} {
        error "$checked_property depends on $other"
      }
    }
  }
  assume -name ${t}::control_clock_only {clk != $past(clk)}
}
# Rules on invalid packets determine the end of a packet with their own
# model, so the assumptions on complete packets are disabled for them. All of
# these rules are on the control clock.
proc whole_packets_off {t} {
  set disabled_count 0
  foreach checked_property \
      [get_property_list -task $t -include {type assume}] {
    if {[regexp {\.assume_fdi_config_completion_(opcode|phases_without_gap|upper_data_zero)$} \
           $checked_property]} {
      assume -disable $checked_property
      incr disabled_count
    }
  }
  if {$disabled_count != 3} {
    error "an assume of fdi_config_props is missing in $t"
  }
}
proc prove_broken {props} {
  # Liveness checks and their triggers are proven in the second task
  set eventual_pattern \
    {\.assert_protocol_layer_invalid_packet_header_reported(:|$)}
  set first [lsearch -all -inline -not -regexp $props $eventual_pattern]
  set eventual_checks [lsearch -all -inline -regexp $props $eventual_pattern]
  set bounded_checks [lsearch -all -inline -glob $props \
    {*.assert_protocol_layer_invalid_packet_header_in_time}]
  if {[llength $bounded_checks] != 32 || [llength $eventual_checks] != 64} {
    error "a check on broken opcodes is missing"
  }
  task -create broken -set -copy $first -copy_assumes -copy_stopats
  whole_packets_off broken
  control_clock_only broken
  # Engines don't find that the parity of the copy in the receiver equals
  # the parity of the packet. The two copies are therefore proven equal first.
  set clocking_event {@(posedge clk) disable iff (dom_rst || u_fv.rst_q)}
  set in dut.sidebandChannel.fdiIntfNode.deserializer
  set m u_fv.u_any_packet
  foreach {helper_name rule} "
    phase {$m.phase != '0 |-> $in.inProgress && $in.beatCounter == $m.phase}
    first {$m.phase != '0 |-> $in.dataReg_0 == $m.packet_q\[0\]}
    second {$m.phase > 2'd1 |-> $in.dataReg_1 == $m.packet_q\[1\]}
    third {$m.phase > 2'd2 |-> $in.dataReg_2 == $m.packet_q\[2\]}" {
    assert -name broken::assert_invalid_packet_inv_$helper_name \
      "$clocking_event $rule"
    prove -property broken::assert_invalid_packet_inv_$helper_name \
      -with_proven -time_limit 10m
  }
  prove -task broken -with_proven -time_limit 30m
  foreach checked_property $first {
    uplevel #0 [list set result_task($checked_property) broken]
  }

  # lp_linkerror is free in this task and restricted only by the given checks
  task -set <embedded>
  task -create broken_comes -set \
    -copy [concat $eventual_checks $bounded_checks] -copy_assumes -copy_stopats
  whole_packets_off broken_comes
  control_clock_only broken_comes
  given broken_comes [lmap checked_property $bounded_checks {
    regsub {^[^:]*::} $checked_property broken::
  }]
  stopat -task broken_comes fdi_lpLinkError
  prove -task broken_comes -with_proven -time_limit 30m
  foreach checked_property $eventual_checks {
    uplevel #0 [list set result_task($checked_property) broken_comes]
  }
  task -set <embedded>
}

# Proves each fact of never_reached_inv.sv in a separate task that assumes only
# what is listed here. The main run proves them as well, with all assumptions of
# the checker. Run this file by hand in place of formal.tcl.
set env(VERIF_GUI) 1
source $env(VERIF_ROOT)/formal/flow/formal.tcl
set_proofgrid_max_jobs $env(JG_JOBS)

# Assumptions on the Adapter that a fact needs, as instance in the checker
# and name
set needs [dict create \
  assert_never_clock_answer_late {u_clock_request/assume_req_ack_req_rises_after_ack_falls} \
  assert_never_stall_answer_next {u_stall/assume_fdi_stall_req_falls_with_ack_high} \
  assert_never_ready_in_reset {u_state/assume_rdi_state_allowed_transitions} \
  assert_never_other_state {u_state/assume_rdi_state_code_defined
                            u_state/assume_fdi_state_no_power_state} \
  assert_never_wanted_in_other_state {u_state/assume_rdi_state_code_defined
                                      u_state/assume_fdi_state_no_power_state} \
  assert_never_other_format {u_link_info/assume_fdi_link_info_sampled_protocol_is_streaming_raw
                             u_link_info/assume_fdi_link_info_outputs_low_in_reset}]

proc find_assume {entry} {
  global TOP
  lassign [split $entry /] part name
  set found {}
  foreach p [get_property_list -include {type assume}] {
    if {[regexp "^<embedded>::$TOP\\.u_fv\\.$part\\.(.*\\.)?$name\$" $p]} {
      lappend found $p
    }
  }
  if {[llength $found] != 1} { error "$entry found [llength $found] times" }
  return $found
}

proc prove_with {task assertion given} {
  set assumes {}
  foreach entry $given { lappend assumes [find_assume $entry] }
  task -create $task -copy [concat [list $assertion] $assumes]
  prove -task $task -time_limit 20m
  return [get_status [get_property_list -task $task -include {type assert}]]
}

set failed 0
set out [open never_reached.txt w]
foreach p [get_property_list -include {type assert}] {
  if {![regexp {\.u_never\.(?:.*\.)?assert_(\w+)$} $p -> name]} continue
  set given {}
  if {[dict exists $needs assert_$name]} {
    set given [dict get $needs assert_$name]
  }
  set status [prove_with $name $p $given]
  if {$status ne "proven"} { incr failed }
  set told [expr {[llength $given] ? [join $given ", "] : "nothing"}]
  puts $out "$status $name, given $told"
  # Every listed assumption has to be needed, so the proof fails without it
  for {set i 0} {$i < [llength $given]} {incr i} {
    set status [prove_with ${name}_$i $p [lreplace $given $i $i]]
    if {$status ne "cex"} { incr failed }
    puts $out "  $status without [lindex $given $i]"
  }
  flush $out
}
close $out
exit [expr {$failed > 0}]

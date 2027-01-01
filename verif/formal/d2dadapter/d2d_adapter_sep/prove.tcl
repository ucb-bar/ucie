source [file join [file dirname [info script]] .. d2d_adapter strict.tcl]
# No word arrives on FDI once its receiver is closed. This depends only on the
# gate, the watch on rx_clk and the request, so the signals that make the
# Adapter close it are left undriven here. That can only make the rule harder to
# prove.
task -create rx_shut -source_task <embedded> -copy_assumes \
  -copy {*u_fdi_receive*assert_fdi_receive_data_only_while_open}
stopat -task rx_shut dut.linkManager.rxActive.io_enable
stopat -task rx_shut dut.linkManager.rxActive.io_stateAllowsAssert
prove -task rx_shut -time_limit 30m
set shut_rule [get_property_list -task <embedded> -include \
  {name *u_fdi_receive*assert_fdi_receive_data_only_while_open type assert}]
if {[get_status [regsub {^[^:]*::} $shut_rule rx_shut::]] eq "proven"} {
  set result_task($shut_rule) rx_shut
}
task -set <embedded>

# Assumptions of promises_between_edges_props add nothing to the ones on
# clk. One that is broken in some step stays broken until the next edge of clk,
# and there the assumption on clk is broken too. This is proven in a task
# without these assumptions.
set promises [get_property_list -include \
  {type assume name *assume_promise_between_edges}]
if {![llength $promises]} { error "no promise between two edges" }
set others {}
foreach p [get_property_list -include {type assume}] {
  if {$p ni $promises} { lappend others $p }
}
task -create between -source_task <embedded> -copy_stopats -copy $others
task -set between
set phy u_fv.u_rdi_phy
set behind_reset "@(posedge clk) disable iff (dom_rst || $phy.rst_q)"
assert -name state_kept_on_clk "$behind_reset
  u_between.rdi_sts_q == \$past(rdi_plStateSts)"
assert -name linkerror_time_fixed "$behind_reset
  \$past($phy.link_error_min) == 24'($phy.LINK_ERROR_MIN)"
prove -property {between::state_kept_on_clk between::linkerror_time_fixed} \
  -time_limit 20m
foreach p {state_kept_on_clk linkerror_time_fixed} {
  if {[get_status between::$p] eq "proven"} { assume -from_assert between::$p }
}
set exact {}
for {set i 0} {$i < [llength $promises]} {incr i} {
  assert -name broken_on_clk_$i "@(posedge clk) !u_between.broken\[$i\]"
  assert -name stays_broken_$i "u_between.broken\[$i\] ##1 !\$rose(clk) |->
    u_between.broken\[$i\] || dom_rst"
  lappend exact between::broken_on_clk_$i between::stays_broken_$i
}
prove -property $exact -time_limit 20m
foreach p $exact {
  if {[get_status $p] ne "proven"} { error "$p is open" }
}
task -set <embedded>

# Checker is the same as in d2d_adapter, so the proof is the same
source [file join [file dirname [info script]] .. d2d_adapter prove.tcl]

# Eventual shut of the transmit gate converges slowly in the whole design.
# It follows from two rules with a bound, on the number of beats left and on the
# time until the sink accepts them. The logic that drives these signals is cut
# here.
set fair AdapterMainbandView.u_fv.g_tx_fair
set comes $fair.assert_adapter_mainband_tx_shut_in_time
set bounds [list \
  AdapterMainbandView.u_inv.assert_adapter_mainband_inv_tx_shut_within_bounded_turns \
  AdapterMainbandView.u_inv.assert_adapter_mainband_inv_turn_comes_while_sink_held]
prove -property [get_property_list -include {type assert} \
  -exclude [list name $comes]] -with_proven -engine_mode {N Hp Ht}
set open {}
foreach p $bounds { if {[get_status $p] ne "proven"} { lappend open $p } }
if {![llength $open]} {
  task -create shuts -source_task <embedded> -copy_stopats \
    -copy [concat $fair.assume_adapter_mainband_rdi_accepts_eventually $comes $bounds]
  task -set shuts
  assume -from_assert {*}$bounds
  stopat tx_shut u_fv.rdi_trdy u_inv.parity_goes u_inv.sink
  # Bounds and the fair sink could contradict each other, and then every
  # rule would be proven. The cover therefore needs a gate that shuts with a
  # beat left.
  cover -name shut_after_beats "@(posedge clk) disable iff (dom_rst)
    !tx_gate && !tx_shut && u_inv.beats_left != 0 && !u_inv.tx_turn ##1
    (!tx_gate && !tx_shut) \[*1:\$\] ##0 u_inv.tx_turn ##1 !tx_gate && tx_shut"
  prove -property shuts::shut_after_beats -engine_mode {Ht B} -time_limit 5m
  prove -property $comes -engine_mode {N Ht} -time_limit 10m
  if {[get_status $comes] eq "proven" &&
      [get_status shuts::shut_after_beats] eq "covered"} {
    set result_task(<embedded>::$comes) shuts
  }
  task -set <embedded>
}

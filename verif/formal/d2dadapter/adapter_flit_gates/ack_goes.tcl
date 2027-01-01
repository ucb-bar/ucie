# Eventual release of the stall acknowledge converges slowly in the whole
# design. It follows from the bound on the clocks until the release, and from
# the PHY, which starts no other stall before it. The logic that drives the
# acknowledge is cut here.
set ends <embedded>::D2DAdapterView.u_fv.assert_flit_gates_stall_ack_cleared_in_time
set goes D2DAdapterView.u_rdi_stall.g_env.assert_rdi_stall_ack_released_eventually
if {[get_status $ends] eq "proven"} {
  task -create lets_go -source_task <embedded> -copy_stopats \
    -copy [list <embedded>::$goes {*assume_rdi_stall_req_rises_with_ack_low}]
  task -set lets_go
  stopat dut.rdiStallResponder.currentState
  assume -name assume_ends {u_fv.lets_go_for < u_fv.ACK_CLOCKS}
  prove -property lets_go::$goes -engine_mode {Hp N} -time_limit 20m
  if {[get_status lets_go::$goes] eq "proven"} {
    set result_task(<embedded>::$goes) lets_go
  }
  task -set <embedded>
}

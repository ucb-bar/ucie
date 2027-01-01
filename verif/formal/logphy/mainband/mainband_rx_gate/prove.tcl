# Wait for shut is long, so its proof is split. Once the clock has been
# reported alive twice after a change of `active` (`signs` is 2), the copy in
# the RX domain has followed the change. Each report arrives within the park
# timeout, or the clock is detected as parked. The lemmas avoid multiplication,
# because the tool drops it.
set ck {@(posedge clk) disable iff (rst)}
if {![info exists quiet]} { set quiet host.rxParked_quiet }
set still "(active == u_fv.active_q)"
assert -name h_settled "$ck dut.signs == 2'd2 && $still && !dut.parked |->
  dut.echo == active"
assert -name h_quiet "$ck !reader_parked |->\
  32'($quiet) <= u_fv.PARK_TIMEOUT_CYCLES"
assert -name h_parking "$ck reader_parked && !dut.parked |->
  32'($quiet) == u_fv.PARK_TIMEOUT_CYCLES"
assert -name h_pace "$ck dut.signs != 2'd2 && $still && !dut.parked |->
  32'(u_fv.cycles_since_gate_move) <= (dut.signs ==\
  2'd0 ? 1 : u_fv.PARK_TIMEOUT_CYCLES + 3) +
    32'($quiet) + 32'(reader_parked)"
# Gate that is still opening starts to shut within two park timeouts
set turned "(2 * u_fv.PARK_TIMEOUT_CYCLES + 8)"
assert -name h_wait_open "$ck !want && active |->
  u_fv.cycles_not_wanted_not_shut <= u_fv.cycles_since_gate_move &&\
  u_fv.cycles_not_wanted_not_shut <= $turned"
assert -name h_wait "$ck !want && !shut && !active |->
  u_fv.cycles_not_wanted_not_shut <= $turned + 1 + u_fv.cycles_since_gate_move"
# Running clock settles the copy in four edges and returns it in four cycles,
# so opening and shutting are both short
assert -name h_edges "$ck u_fv.rx_edges_since_move == 3'd4 && $still |->
  rx_echo == active"
assert -name h_back "$ck u_fv.cycles_since_edges_settled == 3'd4 && $still |->
  dut.echo == active"
assert -name h_run_gap "$ck u_fv.rx_edges_since_move != 3'd4 |->
  u_fv.running_cycles_since_move <= u_fv.rx_edge_cycles +\
  u_fv.cycles_since_rx_edge + 12'd2"
assert -name h_run_back "$ck u_fv.rx_edges_since_move == 3'd4 &&\
  u_fv.cycles_since_edges_settled != 3'd4
  |-> u_fv.running_cycles_since_move <= u_fv.rx_edge_cycles +\
    u_fv.cycles_since_edges_settled + 12'd2"
set turn "(4 * u_fv.MAX_RX_EDGE_GAP + 8)"
assert -name h_run_open "$ck !want && active &&\
  u_fv.cycles_clock_running >= $turn |->
  u_fv.cycles_not_wanted_not_shut <= $turn"
assert -name h_run_shut "$ck !want && !active && !shut &&
  u_fv.cycles_clock_running >= $turn + u_fv.cycles_since_gate_move |->
  u_fv.cycles_not_wanted_not_shut <= $turn + 1 + u_fv.cycles_since_gate_move"
assert -name h_gap "$ck u_fv.cycles_since_rx_edge <= 4'(u_fv.MAX_RX_EDGE_GAP)"
assert -name h_run_moved "$ck u_fv.cycles_clock_running == 8'hff && !want &&\
  !active &&
  !shut |-> u_fv.cycles_since_gate_move <= 12'(4 * u_fv.MAX_RX_EDGE_GAP + 6)"
assert -name h_run_wait "$ck u_fv.cycles_clock_running == 8'hff && !want &&\
  !shut |->
  u_fv.cycles_not_wanted_not_shut <= 12'(8 * u_fv.MAX_RX_EDGE_GAP + 15)"
# Flag of the RX domain is low while the flag of the control side is high
# only if the copy has followed, and it is high alone only if the copy has
# followed
assert -name h_flag_off "$ck dut.parked && !active && !parked |->
  dut.signs == 2'd2 && $still"
assert -name h_flag_copy "$ck dut.signs == 2'd2 && $still && !active |->
  !rx_echo"
assert -name h_flag_on "$ck parked && !dut.parked |-> !rx_echo"
assert -name h_pace_on "$ck dut.signs != 2'd2 && $still && !u_fv.clock_paused
  |-> 32'(u_fv.cycles_since_gate_move) <= (dut.signs ==\
    2'd0 ? 1 : u_fv.PARK_TIMEOUT_CYCLES + 3) +
    32'($quiet)"
assert -name h_ran "$ck u_fv.ran_since_shut_q && !active |->
  dut.signs == 2'd2 && $still"
# Rule on the quick shutdown is included because it follows from the last
# lemma one cycle later
prove -property [concat \
  [get_property_list -include {name *h_* type assert}] \
  [get_property_list -include {name \
  *assert_mainband_rx_gate_shut_soon_on_running_clock type assert}]] \
  -time_limit 10m
prove -property [get_property_list -include {type {assert cover}}] \
  -with_proven -time_limit 30m

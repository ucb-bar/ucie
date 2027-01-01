# Bit needs three packets in the same place of the queue to rise and fall,
# which is far too deep for a free search. So this restricts the inputs to a
# walk that delivers all of them, with both clocks in step. It only narrows the
# inputs, so a state reached here is also reachable without it.
assume -name reach_clk {##1 $changed(clk)}
assume -name reach_rx_clk {rx_clk == clk}
assume -name reach_no_reset {##1 !rst}
assume -name reach_which {u_fv.u_walk.walk == 4'd13}
assume -name reach_bits {rst ||
  rx_en_in == u_fv.walk_strobe && rx_data_in == u_fv.walk_data}
assume -name reach_rest {rst || u_fv.packet_mode_next == u_fv.walk_packet_mode &&
  u_fv.remote_stops_in_word == u_fv.walk_remote_stops &&
  u_fv.remote_restarts == u_fv.walk_remote_restarts}
# Each packet waits for one cycle, so its valid and the ready both toggle
assume -name reach_ready {rst || rx_ready == (u_fv.stall_cycles != '0)}

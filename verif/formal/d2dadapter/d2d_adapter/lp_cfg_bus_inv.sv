// Proof helpers that relate the bus checker on `lp_cfg` to the packet decoder
// of the Adapter checkers, so facts about a packet inside the Adapter also hold
// for the bus. The only new fact is the padding, "for 32b of valid payload, the
// most-significant 32b (Phase 4) of the packet are assigned to 0b before
// transfer".
module lp_cfg_bus_inv
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [1:0] bus_phase,
  input opcode_t bus_opcode,
  input packet_t bus_packet,
  input logic [6:0] bus_credits,
  input logic [1:0] word,
  input logic [4:0] op_held,
  input packet_t held,
  input logic [5:0] port_credits,
  input logic out_busy,
  input packet_t out_packet
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  function automatic logic padded(packet_t p);
    return !has_data_32(opcode(p)) ||
      p[PACKET_BITS-1 -: SHORT_DATA_BITS] == '0;
  endfunction

  assert_lp_cfg_bus_inv_bus_phase: assert property (bus_phase == word);

  assert_lp_cfg_bus_inv_bus_opcode: assert property (
      word != '0 |-> bus_opcode == op_held
  );

  assert_lp_cfg_bus_inv_bus_held: assert property (bus_packet == held);

  assert_lp_cfg_bus_inv_bus_credits: assert property (bus_credits == 7'(port_credits));

  assert_lp_cfg_bus_inv_bus_padded_out: assert property (out_busy |-> padded(out_packet));

endmodule

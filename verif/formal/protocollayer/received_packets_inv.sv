// Checks which packets of pl_cfg the interface node of the block forwards. The
// register port is unconnected, so no output shows whether an invalid packet is
// forwarded. The bind therefore connects internal signals of the block.

module received_packets_inv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic valid,
  input logic [PACKET_BITS-1:0] received_packet
);

  assert_protocol_layer_invalid_packet_not_forwarded: assert property (
      @(posedge clk) disable iff (rst) valid
        |-> is_completion(received_packet[4:0])
  );

endmodule

bind ProtocolLayerView received_packets_inv u_received (
  .clk, .rst(dom_rst),
  .valid(dut.sidebandChannel.fdiIntfNode.io_rxOut_valid),
  .received_packet(dut.sidebandChannel.fdiIntfNode.io_rxOut_bits));

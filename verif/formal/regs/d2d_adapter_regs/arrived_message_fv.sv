// Adapter takes its messages before the queues and before the switch that
// drops undefined packets. Packets that the link can't carry, with an undefined
// sender or a different destination, must be dropped here too.

module arrived_message_fv (
  input logic clk,
  input logic rst,

  // Packets as they leave the receiver of RDI
  input logic packet_received,
  input logic [127:0] received_packet,

  // Delivered to the Adapter's state machines
  input logic packet_delivered,
  input logic [127:0] delivered_packet
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Opcodes of the two kinds of messages, and those that may send one
  localparam logic [4:0] OPCODE_MESSAGE = 5'b10010,
      OPCODE_MESSAGE_64 = 5'b11011;
  localparam logic [2:0] SOURCE_ADAPTER = 3'b001, SOURCE_PHY = 3'b010,
      SOURCE_MANAGEMENT = 3'b011;
  localparam logic [2:0] DESTINATION_REMOTE_ADAPTER = 3'b101;

  function automatic logic is_message(input logic [127:0] checked_packet);
    return checked_packet[4:0] inside {OPCODE_MESSAGE, OPCODE_MESSAGE_64};
  endfunction
  function automatic logic is_defined_message(
      input logic [127:0] checked_packet);
    return checked_packet[31:29] inside {SOURCE_ADAPTER, SOURCE_PHY,
        SOURCE_MANAGEMENT} &&
      checked_packet[58:56] == DESTINATION_REMOTE_ADAPTER;
  endfunction

  ////////////////
  // Assertions //
  ////////////////
  assert_arrived_message_delivered_is_defined: assert property (
      packet_delivered && is_message(delivered_packet) |->
          is_defined_message(delivered_packet)
  );

  // No defined message is lost
  assert_arrived_message_all_defined_delivered: assert property (
      packet_received && is_message(received_packet) &&
          is_defined_message(received_packet) |=>
        packet_delivered && delivered_packet == $past(received_packet)
  );

  ////////////
  // Covers //
  ////////////
  cover_arrived_message_delivered: cover property (
      packet_delivered && is_message(delivered_packet)
  );

  cover_arrived_message_undefined_sender: cover property (
      packet_received && is_message(received_packet) &&
          !is_defined_message(received_packet) &&
        received_packet[58:56] == DESTINATION_REMOTE_ADAPTER
  );

endmodule

bind D2DSidebandModule arrived_message_fv u_arrived_message (
  .clk(clock), .rst(reset),
  .packet_received(sidebandChannel.rdiIntfNode.io_rxArrived_valid),
  .received_packet(sidebandChannel.rdiIntfNode.io_rxArrived_bits),
  .packet_delivered(io_sb_rcvValid), .delivered_packet(io_sb_rcvBits));

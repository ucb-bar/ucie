// Helpers that track the picked packet of a PacketPath through a queue by its
// position. Facts about what that position holds then need no count of the
// packets before it, and the count needs none of its bits. They make the proofs
// at the ports converge and specify no behavior.

module followed_packet_inv
  import sideband_packet_pkg::*;
#(
  parameter int DEPTH = 4,
  localparam int POINTER_WIDTH = $clog2(DEPTH)
) (
  input logic clk,
  input logic rst,

  // Path is out of sync with the storage
  input logic clear,
  input logic enter,
  input logic [POINTER_WIDTH-1:0] enq_pointer,
  input logic deq,
  input logic [POINTER_WIDTH-1:0] deq_pointer,
  input packet_t memory [DEPTH],
  input logic [DEPTH-1:0] slot_has_path_packet,
  input packet_t expected,
  output logic is_waiting,
  output logic [POINTER_WIDTH-1:0] slot,
  output logic leaves_queue
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assign leaves_queue = is_waiting && deq && slot == deq_pointer;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      is_waiting <= 1'b0;
      slot <= '0;
    end else if (clear) begin
      is_waiting <= 1'b0;
    end else if (enter) begin
      is_waiting <= 1'b1;
      slot <= enq_pointer;
    end else if (leaves_queue) begin
      is_waiting <= 1'b0;
    end
  end

  assert_sideband_channel_inv_position_slot_valid: assert property (
      clear || !is_waiting || slot_has_path_packet[slot]
  );

  // Proving a few bits at a time is much quicker than the whole packet
  localparam int SLICE = 16;
  wire packet_t slot_packet = sent_part(memory[slot]);
  for (genvar slice = 0; slice < PACKET_BITS / SLICE; slice++) begin : g_slice
    assert_sideband_channel_inv_position_packet_stable: assert property (
        clear || !is_waiting ||
          slot_packet[SLICE * slice +: SLICE] == expected[SLICE * slice +: SLICE]
    );
  end

endmodule

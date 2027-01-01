// Helpers that track the one packet with a given tag through a queue. They make
// the proofs at the ports converge and specify no behavior.

module tagged_packet_inv
  import sideband_packet_pkg::*;
#(
  parameter int DEPTH = 4,

  // Packet with another id, or with an unknown sender, is dropped later on
  // and may have any tag
  parameter bit ONLY_FOR_ADAPTER = 1'b0,
  localparam int POINTER_WIDTH = $clog2(DEPTH)
) (
  input logic clk,
  input logic rst,
  input logic clear,
  input logic [4:0] followed,

  // Stall with that tag isn't the tracked packet
  input logic ignore_stalls,
  input logic enq_valid,
  input logic enq_ready,
  input packet_t enq_bits,
  input logic [POINTER_WIDTH-1:0] enq_pointer,
  input logic deq_valid,
  input logic deq_ready,
  input packet_t deq_bits,
  input logic [POINTER_WIDTH-1:0] deq_pointer,
  input packet_t memory [DEPTH],
  input logic [DEPTH-1:0] slot_filled,
  output logic is_waiting,
  output packet_t packet,
  output logic [POINTER_WIDTH-1:0] ahead
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  function automatic logic matches_tag(packet_t candidate);
    return tag(candidate) == followed &&
      !(ignore_stalls && status(candidate) == STATUS_STALL) &&
      (!ONLY_FOR_ADAPTER || dstid(candidate) == ID_REMOTE_ADAPTER &&
       srcid(candidate) inside {ID_ADAPTER, ID_PHY, ID_MANAGEMENT});
  endfunction

  logic [POINTER_WIDTH-1:0] slot;
  assign packet = memory[slot];
  assign ahead = slot - deq_pointer;
  wire tracked_packet_at_head = is_waiting && slot == deq_pointer;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      is_waiting <= 1'b0;
      slot <= '0;
    end else if (clear) begin
      is_waiting <= 1'b0;
    end else if (enq_valid && enq_ready && matches_tag(enq_bits)) begin
      is_waiting <= 1'b1;
      slot <= enq_pointer;
    end else if (deq_valid && deq_ready && tracked_packet_at_head) begin
      is_waiting <= 1'b0;
    end
  end

  logic [DEPTH-1:0] entry_matches_tag;
  for (genvar entry = 0; entry < DEPTH; entry++) begin : g_entry
    assign entry_matches_tag[entry] = slot_filled[entry] && matches_tag(memory[entry]);

    assert_sideband_channel_inv_tag_in_one_place: assert property (
        !entry_matches_tag[entry] || is_waiting && slot == POINTER_WIDTH'(entry)
    );
  end

  assert_sideband_channel_inv_tag_match_position: assert property (
      !is_waiting || entry_matches_tag[slot]
  );

  // What leaves with the tag is the packet that arrived with it
  assert_sideband_channel_inv_tag_first_match_found: assert property (
      !deq_valid || !matches_tag(deq_bits) || tracked_packet_at_head
  );

  assert_sideband_channel_inv_tag_first_match_stable: assert property (
      !deq_valid || !tracked_packet_at_head || deq_bits == packet
  );

endmodule

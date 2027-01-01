// Helpers about the packets of one kind in a queue that holds others too. Each
// gets a number on entry, which is how many of its kind entered before it.
// Neighbors differ by one or not at all, so the position of a packet in the
// queue follows from two numbers, and no positions have to be counted. They
// make the proofs at the ports converge and specify no behavior.

module queue_order_inv #(
  parameter int DEPTH = 4,
  parameter int NUMBER_WIDTH = 6,
  localparam int POINTER_WIDTH = $clog2(DEPTH)
) (
  input logic clk,
  input logic rst,
  input logic [POINTER_WIDTH-1:0] enq_pointer,
  input logic [POINTER_WIDTH-1:0] deq_pointer,
  input logic [POINTER_WIDTH:0] waiting,
  input logic clear,
  input logic enter,
  input logic entering_is_kind,
  input logic leave,
  input logic leaving_is_kind,
  input logic [DEPTH-1:0] kind,

  // Tracked packet waits in this position, if there is one
  input logic tracked_packet_present,
  input logic [POINTER_WIDTH-1:0] tracked_slot,
  output logic [NUMBER_WIDTH-1:0] older_count[DEPTH],
  output logic [NUMBER_WIDTH-1:0] total_count
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [NUMBER_WIDTH-1:0] packets_entered, packets_left;
  logic [NUMBER_WIDTH-1:0] arrival_number[DEPTH];
  always_ff @(posedge clk or posedge rst) begin
    if (rst || clear) begin
      packets_entered <= '0;
      packets_left <= '0;
    end else begin
      packets_entered <= packets_entered + NUMBER_WIDTH'(enter && entering_is_kind);
      packets_left <= packets_left + NUMBER_WIDTH'(leave && leaving_is_kind);
    end
  end
  always_ff @(posedge clk) if (enter) arrival_number[enq_pointer] <= packets_entered;

  assign total_count = packets_entered - packets_left;
  logic [DEPTH-1:0] neighbors_consistent;
  for (genvar entry = 0; entry < DEPTH; entry++) begin : g_entry
    wire [POINTER_WIDTH-1:0] slot = POINTER_WIDTH'(entry) - deq_pointer;
    localparam int NEXT_ENTRY = (entry + 1) % DEPTH;
    assign older_count[entry] = arrival_number[entry] - packets_left;
    assign neighbors_consistent[entry] = {1'b0, slot} >= waiting ||
      arrival_number[entry] + NUMBER_WIDTH'(kind[entry]) ==
        (enq_pointer == POINTER_WIDTH'(NEXT_ENTRY) ? packets_entered : arrival_number[NEXT_ENTRY]);
  end

  assert_sideband_channel_inv_order_counts_consistent: assert property (&neighbors_consistent);

  // Numbered from the end of the queue on, so that nothing changes when the
  // first one leaves
  for (genvar entry = 0; entry < DEPTH; entry++) begin : g_number
    wire [POINTER_WIDTH-1:0] slot = POINTER_WIDTH'(entry) - deq_pointer;
    wire slot_filled = {1'b0, slot} < waiting;
    wire [NUMBER_WIDTH-1:0] packets_behind = packets_entered - arrival_number[entry];
    wire [POINTER_WIDTH-1:0] slots_to_end =
      enq_pointer - POINTER_WIDTH'(entry) - 1'b1;

    assert_sideband_channel_inv_order_resp_behind_stalls: assert property (!slot_filled ||
      packets_behind <= NUMBER_WIDTH'(slots_to_end) + 1'b1 &&
        packets_behind >= NUMBER_WIDTH'(kind[entry]));

    // Packet of the kind ahead of the tracked one has a different number
    assert_sideband_channel_inv_order_stall_and_resp_distinct: assert property (
        !tracked_packet_present || !slot_filled || !kind[entry] ||
          slot >= POINTER_WIDTH'(tracked_slot - deq_pointer) ||
          arrival_number[entry] != arrival_number[tracked_slot]
    );

    // One property for each position, as the induction step is slow for an
    // arbitrary position
    assert_sideband_channel_inv_order_neighbor_counts_consistent: assert property (
        !tracked_packet_present || tracked_slot != POINTER_WIDTH'(entry) ||
          older_count[entry] <= NUMBER_WIDTH'(DEPTH)
    );
  end

  assert_sideband_channel_inv_order_total_matches_slots: assert property (
      total_count <= NUMBER_WIDTH'(waiting)
  );

  assert_sideband_channel_inv_order_tracked_packet_position: assert property (
      packets_left == (waiting == '0 ? packets_entered : arrival_number[deq_pointer])
  );

endmodule

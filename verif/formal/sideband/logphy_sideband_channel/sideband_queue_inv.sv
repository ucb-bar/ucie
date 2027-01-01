// Helpers on the content of one of the channel's packet queues. They make the
// proofs at the ports converge and specify no behavior.

module sideband_queue_inv
  import sideband_packet_pkg::*;
#(
  parameter int DEPTH = 4,

  // Kind of packet that waits here, one of three
  parameter bit HOLDS_MESSAGES = 1'b0,
  parameter bit HOLDS_COMPLETIONS = 1'b0,
  parameter bit HOLDS_REQUESTS = 1'b0,

  // Completions that the channel makes itself wait here too
  parameter bit HOLDS_LOCAL_COMPLETIONS = 1'b0,

  // Packets wait here whatever their dstid is, as the switch sends a request to
  // the Adapter with any, and drops a message with an undefined one
  parameter bit ALLOWS_ANY_DESTINATION = 1'b0,
  parameter bit FROM_ADAPTER = 1'b0,
  localparam int POINTER_WIDTH = $clog2(DEPTH)
) (
  input logic clk,
  input logic rst,
  input logic [POINTER_WIDTH-1:0] enq_pointer,
  input logic [POINTER_WIDTH-1:0] deq_pointer,
  input logic maybe_full,
  input packet_t memory [DEPTH],

  // Entries with a reserved id, where the packets may have one
  input logic [DEPTH-1:0] reserved = '0,
  output logic [POINTER_WIDTH:0] waiting,
  output logic [DEPTH-1:0] slot_filled
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire [POINTER_WIDTH-1:0] pointer_distance = enq_pointer - deq_pointer;
  assign waiting = {maybe_full && pointer_distance == '0, pointer_distance};

  logic [DEPTH-1:0] kind, parity_is_good, padding_is_zero, ids_are_legal, source_is_legal;
  for (genvar entry = 0; entry < DEPTH; entry++) begin : g_entry
    wire [POINTER_WIDTH-1:0] slot = POINTER_WIDTH'(entry) - deq_pointer;
    wire packet_t packet = memory[entry];
    wire opcode_t packet_opcode = opcode(packet);
    assign slot_filled[entry] = {1'b0, slot} < waiting;
    assign kind[entry] = HOLDS_MESSAGES && is_message(packet_opcode) ||
      HOLDS_COMPLETIONS && is_completion(packet_opcode) || HOLDS_REQUESTS &&
      (is_request(packet_opcode) || is_dms(packet_opcode));
    assign parity_is_good[entry] = parity_good(packet);
    assign padding_is_zero[entry] = !has_data_32(packet_opcode) ||
      packet[PACKET_BITS-1 -: SHORT_DATA_BITS] == '0;
    assign ids_are_legal[entry] = reserved[entry] ||
      (HOLDS_MESSAGES || HOLDS_COMPLETIONS) && dstid(packet) == ID_REMOTE_ADAPTER &&
        srcid(packet) inside {ID_ADAPTER, ID_PHY, ID_MANAGEMENT} ||
      HOLDS_REQUESTS && (dstid(packet) >= ID_REMOTE_REQUEST ||
                   dstid(packet) == ID_PHY);
    assign source_is_legal[entry] = dstid(packet) < ID_REMOTE_REQUEST ||
      srcid(packet) != ID_PHY;
  end

  assert_sideband_channel_inv_queue_opcode_legal: assert property (&(kind | ~slot_filled));
  if (FROM_ADAPTER) begin : g_adapter
    assert_sideband_channel_inv_queue_adapter_source_legal: assert property (
        &(source_is_legal | ~slot_filled)
    );
  end

  // Completion of our own gets its parity and its id when it is sent. The
  // others arrived with a good parity.
  if (!HOLDS_LOCAL_COMPLETIONS) begin : g_from_outside
    assert_sideband_channel_inv_queue_zero_padding: assert property (
        &(padding_is_zero | ~slot_filled)
    );
    if (!ALLOWS_ANY_DESTINATION) begin : g_remote
      assert_sideband_channel_inv_queue_ids_legal: assert property (
          &(ids_are_legal | ~slot_filled)
      );
    end

    assert_sideband_channel_inv_queue_correct_parity: assert property (
        &(parity_is_good | ~slot_filled)
    );
    wire head_parity_is_good = parity_good(memory[deq_pointer]);
    for (genvar entry = 0; entry < DEPTH; entry++) begin : g_out
      assert_sideband_channel_inv_queue_legal_out: assert property (
          deq_pointer != POINTER_WIDTH'(entry) || !parity_is_good[entry] || head_parity_is_good
      );
    end
  end

endmodule

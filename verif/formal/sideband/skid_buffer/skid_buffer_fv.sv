// Checks the skid buffer at its ports, at any latency and any depth that the
// count holds. The order check has an effect only on a buffer deeper than one
// message.

module skid_buffer_fv
  import verif_cfg_pkg::*;
#(
  // Bits in the count of stored messages. A buffer that stores more than it can
  // count fails the overflow check.
  parameter int COUNT_WIDTH = 4
) (
  input logic clk,
  input logic rst,
  input logic in_valid,
  input logic in_ready,
  input logic [DATA_W-1:0] in_bits,
  input logic out_valid,
  input logic out_ready,
  input logic [DATA_W-1:0] out_bits,
  input logic start_tracking,
  input logic diverge
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Length of the continuous stream that the cover shows
  localparam int STREAM_LENGTH_CYCLES = 4;

  wire in_accepted = in_valid && in_ready;
  wire out_accepted = out_valid && out_ready;

  //////////////////////////
  // Stored message count //
  //////////////////////////
  logic [COUNT_WIDTH-1:0] message_count;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) message_count <= '0;
    else message_count <= message_count + COUNT_WIDTH'(in_accepted) - COUNT_WIDTH'(out_accepted);
  end

  // Too many stored messages mean that some were lost, or that the count is too
  // narrow. The other checks need this one and the next, which keep the count
  // from wrapping.
  assert_skid_buffer_count_no_overflow: assert property (in_accepted |-> message_count != '1);

  // Message may pass through in the cycle in which it is accepted
  assert_skid_buffer_no_unrequested_message: assert property (
      out_valid |-> message_count != '0 || in_accepted
  );

  /////////////////////
  // Tracked message //
  /////////////////////
  // start_tracking is free, so what holds for the tracked message holds for all
  logic tracking;
  logic [COUNT_WIDTH-1:0] messages_ahead_q;
  logic [DATA_W-1:0] expected_bits_q;
  wire tracking_now = tracking || (start_tracking && in_accepted);
  wire [COUNT_WIDTH-1:0] messages_ahead = tracking ? messages_ahead_q : message_count;
  wire [DATA_W-1:0] expected_bits = tracking ? expected_bits_q : in_bits;
  wire tracked_is_next = tracking_now && messages_ahead == '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tracking <= 1'b0;
      messages_ahead_q <= '0;
      expected_bits_q <= '0;
    end else begin
      tracking <= tracking_now && !(tracked_is_next && out_accepted);
      messages_ahead_q <= messages_ahead - COUNT_WIDTH'(out_accepted);
      expected_bits_q <= expected_bits;
    end
  end

  // Message that is lost, repeated or out of order puts other bits in its
  // place. With no message behind it, the unrequested or the offered check
  // fails instead.
  assert_skid_buffer_messages_in_order: assert property (
      tracked_is_next && out_valid |-> out_bits == expected_bits
  );

  // One that was stored, not one that passed through
  cover_skid_buffer_stored_message_sent: cover property (
      tracking && tracked_is_next && out_accepted
  );

  //////////////////////////
  // Offer during a stall //
  //////////////////////////
  ready_valid_hold_props #(.SENDER_IS_DUT(1'b1), .WIDTH(DATA_W)) u_out_hold (
    .clk, .rst, .valid(out_valid), .ready(out_ready), .bits(out_bits));

  cover_skid_buffer_stored_message_stalled: cover property (
      tracking && tracked_is_next && out_valid && !out_ready
  );

  ///////////
  // Reset //
  ///////////
  // An offer from before the reset is dropped immediately. One made during
  // reset may pass through, so the sender must be quiet in reset.
  assert_skid_buffer_no_output_in_reset: assert property (disable iff (1'b0)
    rst && !in_valid |-> !out_valid);

  cover_skid_buffer_reset_with_message_stored: cover property (disable iff (1'b0)
    !rst && message_count != '0 ##1 rst && !in_valid ##1 !rst);

  ///////////////////////
  // Progress and rate //
  ///////////////////////
  // This holds even if the consumer is never ready
  assert_skid_buffer_stored_message_offered: assert property (
      message_count != '0 |-> s_eventually out_valid
  );

  // Empty buffer has no stall to pass on
  assert_skid_buffer_ready_when_empty: assert property (message_count == '0 |-> in_ready);

  // Sender has offered in every cycle since the message was accepted,
  // including this one
  logic offered_since_accepted_q;
  wire offered_since_accepted =
    in_valid && (!tracking || offered_since_accepted_q);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) offered_since_accepted_q <= 1'b0;
    else offered_since_accepted_q <= offered_since_accepted;
  end

  // If the sender never paused, no gap follows a message
  assert_skid_buffer_no_gap_after_message: assert property (
      tracked_is_next && out_accepted && offered_since_accepted ##1 in_valid |-> out_valid
  );

  cover_skid_buffer_no_gap_after_stored_message: cover property (
      tracking && tracked_is_next && out_accepted && offered_since_accepted ##1 in_valid
  );

  cover_skid_buffer_message_accepted_during_stall: cover property (
      out_valid && !out_ready && in_accepted
  );

  cover_skid_buffer_message_refused_then_accepted: cover property (
      in_valid && !in_ready ##[1:$] in_accepted
  );

  cover_skid_buffer_continuous_stream: cover property (
      (in_accepted && out_accepted)[*STREAM_LENGTH_CYCLES]
  );

  cover_skid_buffer_buffer_drained: cover property (message_count != '0 ##1 message_count == '0);

  ////////////////////////////////////////
  // Combinational paths from out_ready //
  ////////////////////////////////////////
  // The twin has the same history up to one free cycle, in which its out_ready
  // is inverted. A difference in that cycle is a combinational path.
  logic diverged, twin_in_ready, twin_out_valid;
  wire diverging = diverge && !diverged;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) diverged <= 1'b0;
    else diverged <= diverged || diverge;
  end
  SkidBufferView twin (
    .clk, .rst, .in_valid, .in_bits, .in_ready(twin_in_ready),
    .out_valid(twin_out_valid), .out_ready(out_ready ^ diverge), .out_bits());

  assert_skid_buffer_no_path_out_ready_to_in_ready: assert property (
      diverging |-> twin_in_ready == in_ready
  );

  assert_skid_buffer_no_path_out_ready_to_out_valid: assert property (
      diverging |-> twin_out_valid == out_valid
  );

  cover_skid_buffer_twin_diverges_with_space: cover property (
      diverging && out_valid && in_ready
  );

  cover_skid_buffer_twin_diverges_when_full: cover property (diverging && !in_ready);

endmodule

// Binds only to the top, because the twin is a SkidBufferView too
bind SkidBufferView : SkidBufferView skid_buffer_fv u_fv (
  .start_tracking(), .diverge(), .*);

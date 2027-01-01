// Every input word comes out once, in order and unchanged, at any latency and
// for any number of words. The state of the Link may end this guarantee for the
// words inside.

module word_order_props #(
  parameter int WIDTH = 8,

  // Width of the count of words inside. A block with room for more words than
  // the count can hold fails the overflow check.
  parameter int WORD_COUNT_WIDTH = 4
) (
  input logic clk,
  input logic rst,

  // Word may appear at the output while it is still waiting at the input
  input logic in_valid,
  input logic in_accepted,
  input logic [WIDTH-1:0] in_bits,
  input logic out_valid,
  input logic out_accepted,
  input logic [WIDTH-1:0] out_bits,

  // Words inside, or entering now, may be lost
  input logic may_drop,

  // Words that entered before this cycle never come out again
  input logic restart,

  // Output is closed for now
  input logic paused,

  // Free input, so what holds for the word it picks holds for all of them
  input logic pick
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Count of words inside, which does not decrease while some may have been
  // lost
  logic [WORD_COUNT_WIDTH-1:0] words_held_q;
  wire [WORD_COUNT_WIDTH-1:0] words_held = restart ? '0 : words_held_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) words_held_q <= '0;
    else if (in_accepted && !out_accepted && words_held != '1) begin
      words_held_q <= words_held + WORD_COUNT_WIDTH'(1);
    end else if (!in_accepted && out_accepted && words_held != '0) begin
      words_held_q <= words_held - WORD_COUNT_WIDTH'(1);
    end else begin
      words_held_q <= words_held;
    end
  end

  // More words inside than the maximum means that some were lost or the count
  // is too small. The other checks rely on this one and the next, which keep
  // the count exact.
  assert_word_order_word_count_no_overflow: assert property (
      in_accepted && !may_drop |->
      words_held != '1
  );

  // Word may pass straight through in the cycle it enters
  assert_word_order_no_unrequested_word: assert property (
      out_accepted |-> words_held != '0 || in_accepted
  );

  assert_word_order_bypassed_word_unchanged: assert property (
      out_valid && words_held == '0 |-> in_valid && out_bits == in_bits
  );

  // One word is tracked from the cycle it enters
  logic tracking;
  logic [WORD_COUNT_WIDTH-1:0] words_ahead_q;
  logic [WIDTH-1:0] expected_bits_q;
  wire tracking_now = !may_drop && !restart && tracking ||
    !may_drop && pick && in_accepted;
  wire [WORD_COUNT_WIDTH-1:0] words_ahead = tracking ?
      words_ahead_q : words_held;
  wire [WIDTH-1:0] expected_bits = tracking ? expected_bits_q : in_bits;
  wire tracked_word_is_next = tracking_now && words_ahead == '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tracking <= 1'b0;
      words_ahead_q <= '0;
      expected_bits_q <= '0;
    end else begin
      tracking <= tracking_now && !(tracked_word_is_next && out_accepted);
      words_ahead_q <= words_ahead - WORD_COUNT_WIDTH'(out_accepted);
      expected_bits_q <= expected_bits;
    end
  end

  // Lost, repeated or reordered word puts other bits in its place
  assert_word_order_words_in_order: assert property (
      tracked_word_is_next && out_valid |-> out_bits == expected_bits
  );

  assert_word_order_accepted_word_offered_eventually: assert property (
      (words_held != '0 || in_accepted) && !may_drop |->
        s_eventually (out_valid || may_drop || restart || paused)
  );

  cover_word_order_words_back_to_back: cover property (
      tracked_word_is_next && out_accepted ##1 out_accepted
  );

endmodule

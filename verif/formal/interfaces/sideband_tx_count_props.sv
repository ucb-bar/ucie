// Counts the Physical Layer's own words to the sideband as they enter its queue
// and as their last bit leaves the die. A sender derives from the two counts
// when its own word has left, whatever follows it.

module sideband_tx_count_props #(
  // Set for the block that counts, clear for one that only reads
  parameter bit COUNTER_IS_DUT = 1'b1,

  // One word in the queue and three in the channel
  parameter int MAX_WORDS_HELD = 4
) (
  input logic clk,
  input logic rst,

  // Word enters the queue. A reader sees only the words of its own block.
  input logic takes,

  // Last bit of a word has left. A reader has only the count of these
  // words.
  input logic leaves,
  input logic [2:0] taken,
  input logic [2:0] left
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire [2:0] words_pending = taken - left;
  logic first_cycle_after_reset;
  always_ff @(posedge clk) first_cycle_after_reset <= rst;

  property p_counts_zero_after_reset; first_cycle_after_reset |->
      taken == '0 && left == '0; endproperty
  property p_pending_within_limit; words_pending <=
      3'(MAX_WORDS_HELD); endproperty

  if (COUNTER_IS_DUT) begin : g_counter
    assert_sideband_tx_count_counts_zero_after_reset: assert property (
        p_counts_zero_after_reset
    );

    assert_sideband_tx_count_accepted_count_increments: assert property (
        !first_cycle_after_reset |-> taken == 3'($past(taken) + $past(takes))
    );

    assert_sideband_tx_count_sent_count_increments: assert property (
        !first_cycle_after_reset |-> left == 3'($past(left) + $past(leaves))
    );

    // Only a word that was pending leaves
    assert_sideband_tx_count_sent_only_if_pending: assert property (
        leaves |-> words_pending != '0
    );

    assert_sideband_tx_count_pending_within_limit: assert property (
        p_pending_within_limit
    );
  end else begin : g_reader
    assume_sideband_tx_count_counts_zero_after_reset: assume property (
        p_counts_zero_after_reset
    );

    assume_sideband_tx_count_accepted_count_increments: assume property (
        !first_cycle_after_reset |-> 3'(taken - $past(taken)) <= 3'd1 &&
                   ($past(takes) -> taken != $past(taken))
    );

    assume_sideband_tx_count_sent_count_increments: assume property (
        !first_cycle_after_reset |-> left == $past(left) ||
                   $past(words_pending) != '0 && left == 3'($past(left) + 3'd1)
    );

    assume_sideband_tx_count_pending_within_limit: assume property (
        p_pending_within_limit
    );
  end

endmodule

// Model of the path of one word, high from the cycle after `gives` until it has
// left. It counts down the words that have to leave, of which its own is the
// last.
module sideband_tx_way_model (
  input logic clk,
  input logic rst,
  input logic gives,
  input logic [2:0] taken,
  input logic [2:0] left,
  output logic word_pending
);

  logic given_q;
  logic [2:0] words_to_leave, words_to_leave_q, words_left_q;
  assign words_to_leave = given_q ? taken - left :
    words_to_leave_q != '0 &&
        left != words_left_q ? words_to_leave_q - 3'd1 : words_to_leave_q;
  assign word_pending = words_to_leave != '0;
  always_ff @(posedge clk) begin
    given_q <= !rst && gives;
    words_to_leave_q <= rst ? '0 : words_to_leave;
    words_left_q <= left;
  end

endmodule

// Pattern reader's requirements on the word offset of the aligner.
// pattern_reader asserts them and mainband_rx_aligner assumes them.

module rx_test_grid_props
  import verif_cfg_pkg::*;
#(
  parameter bit READER_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic opens,
  input logic hunt,
  input logic continuous,
  input logic [$clog2(SER_RATIO)-1:0] first_word_ui,
  input logic is_single_group,
  input logic framed,
  input logic bursts,
  input logic [2:0] idle_ui
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Each rises only after its test has opened, and never both
  property p_mode_follows_open;
    hunt && !$past(hunt && !rst) ||
    continuous && !$past(continuous && !rst) |->
      $past(opens && !rst);
  endproperty
  property p_one_mode_at_a_time;
    !(hunt && continuous);
  endproperty

  // Short first word holds whole groups of Valid, and changes only for a
  // test. Runs that are searched for have no bursts, so their first word is a
  // complete word.
  property p_first_word_is_whole_groups;
    first_word_ui[2:0] == 3'd0;
  endproperty
  property p_first_word_length_stable;
    !opens && !$past(rst) |-> $stable(first_word_ui);
  endproperty
  property p_unknown_position_has_full_first_word;
    hunt |-> first_word_ui == '0;
  endproperty

  // Burst of one group is a short first word where a word holds more than one
  // group
  property p_single_group_flag_stable;
    !opens && !$past(rst) |-> $stable(is_single_group);
  endproperty
  property p_single_group_first_word_length;
    is_single_group && !hunt |-> first_word_ui == (SER_RATIO > 8 ? 8 : 0);
  endproperty

  // Test states at its opening whether its pattern is known and that it has
  // bursts. Both stay as long as the test is open.
  property p_known_pattern_set_at_open;
    framed && !opens |-> continuous && $past(framed && !rst);
  endproperty

  // Pattern that is searched for is unknown, even as its test opens
  property p_known_pattern_not_searched;
    !(framed && hunt);
  endproperty
  property p_bursts_only_with_known_pattern;
    bursts |-> framed;
  endproperty
  property p_burst_flag_stable;
    framed && !opens |-> bursts == $past(bursts);
  endproperty

  // Idle count is stable from the clock after the opening on
  property p_idle_count_stable;
    !$past(opens) && !$past(rst) |-> $stable(idle_ui);
  endproperty

  if (READER_IS_DUT) begin : g_reader
    assert_rx_test_mode_follows_open: assert property (p_mode_follows_open);

    assert_rx_test_one_mode_at_a_time: assert property (p_one_mode_at_a_time);

    assert_rx_test_first_word_is_whole_groups: assert property (
        p_first_word_is_whole_groups
    );

    assert_rx_test_first_word_length_stable: assert property (
        p_first_word_length_stable
    );

    assert_rx_test_unknown_position_has_full_first_word: assert property (
        p_unknown_position_has_full_first_word
    );

    assert_rx_test_single_group_flag_stable: assert property (
        p_single_group_flag_stable
    );

    assert_rx_test_single_group_first_word_length: assert property (
        p_single_group_first_word_length
    );

    assert_rx_test_known_pattern_set_at_open: assert property (
        p_known_pattern_set_at_open
    );

    assert_rx_test_known_pattern_not_searched: assert property (
        p_known_pattern_not_searched
    );

    assert_rx_test_bursts_only_with_known_pattern: assert property (
        p_bursts_only_with_known_pattern
    );

    assert_rx_test_burst_flag_stable: assert property (p_burst_flag_stable);

    assert_rx_test_idle_count_stable: assert property (p_idle_count_stable);
  end else begin : g_aligner
    assume_rx_test_mode_follows_open: assume property (p_mode_follows_open);

    assume_rx_test_one_mode_at_a_time: assume property (p_one_mode_at_a_time);

    assume_rx_test_first_word_is_whole_groups: assume property (
        p_first_word_is_whole_groups
    );

    assume_rx_test_first_word_length_stable: assume property (
        p_first_word_length_stable
    );

    assume_rx_test_unknown_position_has_full_first_word: assume property (
        p_unknown_position_has_full_first_word
    );

    assume_rx_test_single_group_flag_stable: assume property (
        p_single_group_flag_stable
    );

    assume_rx_test_single_group_first_word_length: assume property (
        p_single_group_first_word_length
    );

    assume_rx_test_known_pattern_set_at_open: assume property (
        p_known_pattern_set_at_open
    );

    assume_rx_test_known_pattern_not_searched: assume property (
        p_known_pattern_not_searched
    );

    assume_rx_test_bursts_only_with_known_pattern: assume property (
        p_bursts_only_with_known_pattern
    );

    assume_rx_test_burst_flag_stable: assume property (p_burst_flag_stable);

    assume_rx_test_idle_count_stable: assume property (p_idle_count_stable);
  end

endmodule

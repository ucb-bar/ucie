// Behavior of an idle data Lane in Active, checked on the outgoing words.
// An idle Lane holds the last bit sent. Toward a terminated remote it may do
// that only for the length of the postamble before it has to go to Hi-Z, unless
// it keeps toggling at no more than the density of scrambled data. It then has
// to settle at a level for 1 to 8 UI before data, and as data may follow any
// word, each idle word ends that way.

module idle_data_props #(
  parameter int SER_RATIO = 32
) (
  input logic clk,
  input logic rst,

  // Word is sent in Active without data
  input logic sent,

  // Word is sent outside Active, where the Lane is low
  input logic held_low,
  input logic idle,

  // Remote's Receiver is terminated at this rate. Software may change that
  // at any time, and a Lane reacts within its first two words after the level
  // has crossed.
  input logic terminated,
  input logic quarter_rate,

  // Lane is in use and not held by a fault
  input logic lane_on,
  input logic [SER_RATIO-1:0] word
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int COUNT_WIDTH = 8;

  // Last UI sent, and the number of idle UI for which the Lane has not
  // toggled
  logic last_bit;
  logic [COUNT_WIDTH-1:0] ui_without_toggle;
  logic [COUNT_WIDTH-1:0] ui_without_toggle_at_end, max_ui_without_toggle,
      toggle_count, final_level_ui;
  always_comb begin
    logic previous_bit;
    previous_bit = last_bit;
    ui_without_toggle_at_end = ui_without_toggle;
    max_ui_without_toggle = ui_without_toggle;
    toggle_count = '0;
    final_level_ui = '0;
    for (int i = 0; i < SER_RATIO; i++) begin
      if (word[i] != previous_bit) begin
        toggle_count = toggle_count + 1'b1;
        ui_without_toggle_at_end = COUNT_WIDTH'(1);
        final_level_ui = COUNT_WIDTH'(1);
      end else begin
        if (ui_without_toggle_at_end != '1) begin
          ui_without_toggle_at_end = ui_without_toggle_at_end + 1'b1;
        end
        final_level_ui = final_level_ui + 1'b1;
      end
      if (ui_without_toggle_at_end > max_ui_without_toggle) begin
        max_ui_without_toggle = ui_without_toggle_at_end;
      end
      previous_bit = word[i];
    end
  end
  always_ff @(posedge clk) begin
    if (rst || held_low) begin
      last_bit <= 1'b0;
      ui_without_toggle <= '0;
    end else if (sent) begin
      last_bit <= word[SER_RATIO-1];
      ui_without_toggle <= idle ? ui_without_toggle_at_end : '0;
    end
  end

  logic terminated_q;
  logic [3:0] cycles_since_termination_change;
  logic [1:0] words_since_termination_change;
  always_ff @(posedge clk) begin
    if (rst) begin
      terminated_q <= 1'b0;
      {cycles_since_termination_change, words_since_termination_change} <= '0;
    end else begin
      terminated_q <= terminated;
      if (terminated != terminated_q) begin
        {cycles_since_termination_change, words_since_termination_change} <= '0;
      end else if (cycles_since_termination_change != 4'd8) begin
        cycles_since_termination_change <=
        cycles_since_termination_change + 1'b1;
      end else if (sent && words_since_termination_change != 2'd2) begin
        words_since_termination_change <= words_since_termination_change + 1'b1;
      end
    end
  end
  wire termination_settled = terminated == terminated_q &&
      words_since_termination_change == 2'd2;

  wire must_toggle = sent && idle && termination_settled && terminated &&
      lane_on;

  assert_idle_lane_holds_last_bit: assert property (
      sent && idle && (termination_settled && !terminated || !lane_on) |->
        word == {SER_RATIO{last_bit}}
  );

  // Every idle word, settled or not, passes the same level on to the next word
  assert_idle_lane_ends_at_last_bit_level: assert property (
      sent && idle |-> word[SER_RATIO-1] == last_bit
  );

  assert_idle_lane_toggles_within_limit: assert property (
      must_toggle |-> max_ui_without_toggle <= (quarter_rate ? 8'd32 : 8'd16)
  );

  assert_idle_lane_toggle_density_within_limit: assert property (
      must_toggle |-> 2 * int'(toggle_count) <= SER_RATIO
  );

  assert_idle_lane_settles_before_data: assert property (
      must_toggle |-> final_level_ui inside {[1:8]}
  );

  cover_idle_lane_toggling: cover property (must_toggle ##1 must_toggle);

  cover_idle_lane_holds_last_bit: cover property (
      sent && idle && termination_settled && !terminated && lane_on && last_bit
  );

  // Termination turns on and the Lane starts to toggle, then termination turns
  // off again
  logic toggling_seen, holding_seen;
  always_ff @(posedge clk) begin
    if (rst) begin
      {toggling_seen, holding_seen} <= '0;
    end else begin
      if (sent && idle && termination_settled && !terminated && lane_on) begin
        holding_seen <= 1'b1;
      end
      if (must_toggle && holding_seen) toggling_seen <= 1'b1;
    end
  end

  cover_idle_lane_termination_on_then_off: cover property (
      toggling_seen && sent && idle && termination_settled && !terminated &&
          lane_on
  );

endmodule

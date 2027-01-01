// The three PHY timers, the Adapter timer and the two idle clock settings of
// the PHY vendor block. Reset values are the times of the spec, and only a full
// reset clears a written value.

module phy_timer_regs_fv (
  input logic clk,
  input logic rst,
  input logic link_rst,
  input logic req_valid,
  input logic req_ready,
  input logic req_read,
  input logic [9:0] req_index,
  input logic [31:0] req_data,
  input logic [3:0] req_mask,
  input logic rsp_valid,
  input logic rsp_ready,
  input logic [31:0] rsp_data,
  input logic [23:0] handshake_timeout,
  input logic [23:0] reset_min,
  input logic [23:0] link_error_min,
  input logic [23:0] adapter_timeout,
  input logic [4:0] postamble_words,
  input logic park_low
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Cycles of the 800 MHz sideband clock in 8, 4, 16 and 8 ms
  localparam int SIDEBAND_KHZ = 800_000;
  localparam int TIMER_COUNT = 4;
  localparam logic [TIMER_COUNT-1:0][23:0] RESET_VALUES = {
    24'(8 * SIDEBAND_KHZ), 24'(16 * SIDEBAND_KHZ), 24'(4 * SIDEBAND_KHZ),
        24'(8 * SIDEBAND_KHZ)};

  // Byte offset 0x80 and up, by word
  localparam logic [9:0] FIRST_TIMER_WORD = 10'h80 >> 2;

  wire req_accepted = req_valid && req_ready;
  wire [TIMER_COUNT-1:0][23:0] timers = {
    adapter_timeout, link_error_min, reset_min, handshake_timeout};
  logic [TIMER_COUNT-1:0][23:0] expected_timers;

  for (genvar i = 0; i < TIMER_COUNT; i++) begin : g_reg
    wire timer_accessed = req_accepted &&
        req_index == FIRST_TIMER_WORD + 10'(i);
    always_ff @(posedge clk) begin
      if (rst) expected_timers[i] <= RESET_VALUES[i];
      else if (timer_accessed && !req_read && &req_mask[2:0]) begin
        expected_timers[i] <= req_data[23:0];
      end
    end

    // Register map merges partial writes into whole words
    // (timer_registers_fv), so the block ignores a write that is not whole
    assert_phy_timer_holds_last_write: assert property (
        timers[i] == expected_timers[i]
    );

    // Byte above the value reads 0
    assert_phy_timer_reads_value: assert property (
        timer_accessed && req_read && rsp_valid |->
            rsp_data == {8'h0, expected_timers[i]}
    );

    // Partial write that would change the value, and a value kept over a link
    // reset
    cover_phy_timer_partial_write_ignored: cover property (
        timer_accessed && !req_read && req_mask == 4'b0010 &&
        req_data[15:8] != timers[i][15:8] ##1 $stable(timers[i])
    );

    cover_phy_timer_kept_over_link_reset: cover property (
        timer_accessed && !req_read && req_mask == '1 &&
            req_data[23:0] == 24'h123456 ##1
          link_rst ##1 timers[i] == 24'h123456
    );

    cover_phy_timer_read_back: cover property (
        timer_accessed && req_read && rsp_valid && rsp_ready &&
            rsp_data == 32'h0012_3456
    );
  end

  // Both clock settings share the word at byte offset 0x38. They reset to 0,
  // which means the spec's postamble length and an alternating park.
  localparam logic [9:0] LINK_WORD = 10'h38 >> 2;
  wire link_word_accessed = req_accepted && req_index == LINK_WORD;
  logic [5:0] expected_link_settings;
  always_ff @(posedge clk) begin
    if (rst) expected_link_settings <= '0;
    else if (link_word_accessed && !req_read && req_mask[0]) begin
      expected_link_settings <= req_data[6:1];
    end
  end

  assert_phy_timer_clock_settings_hold_last_write: assert property (
      {park_low, postamble_words} == expected_link_settings
  );

  assert_phy_timer_clock_settings_read_value: assert property (
      link_word_accessed && req_read && rsp_valid |->
          rsp_data[6:1] == expected_link_settings
  );

  assert_phy_timer_clock_settings_reset_to_0: assert property (
      disable iff (1'b0)
      $past(rst) |-> !park_low && postamble_words == '0
  );

  cover_phy_timer_clock_settings_kept_over_link_reset: cover property (
      link_word_accessed && !req_read && req_mask == '1 && req_data[6:1] == 6'h2A
          ##1
        link_rst ##1 park_low && postamble_words == 5'h0A
  );

  // Every access is answered
  assert_phy_timer_request_answered: assert property (
      req_valid && rsp_ready |-> req_ready && rsp_valid
  );

  // Full reset restores the spec's times, regardless of what software wrote
  assert_phy_timer_reset_to_spec_values: assert property (disable iff (1'b0)
    $past(rst) |-> timers == RESET_VALUES);

  cover_phy_timer_reset_restores_values: cover property (disable iff (1'b0)
    timers != RESET_VALUES ##1 rst ##1 timers == RESET_VALUES);

endmodule

bind PhyTimerRegsView phy_timer_regs_fv u_fv (.*);

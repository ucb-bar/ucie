// Ties the millisecond counter of the design to that of the checker and states
// how it advances. None of these is a rule of the spec, and each is proven.
// This is the only file that reads names inside the design, all through its
// bind.

module sb_init_inv
  import verif_cfg_pkg::*;
#(
  parameter int MS_COUNT_WIDTH = 1
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic in_sbinit,
  input logic tx_idle,

  // Signals of the checker
  input logic detected,
  input logic on_period,
  input logic [1:0] consecutive_pattern_words,
  input logic [MS_COUNT_WIDTH-1:0] ms_cycle_count,
  input logic [MS_COUNT_WIDTH-1:0] low_cycle_count,

  // Signals of the design
  input logic design_on_period,
  input logic [1:0] design_pattern_run,
  input logic [MS_COUNT_WIDTH-1:0] design_ms_count
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [MS_COUNT_WIDTH-1:0] LAST_MS_CYCLE =
      MS_COUNT_WIDTH'(ONE_MS - 1);

  // Counter matters only until the pattern is detected
  wire is_searching = in_sbinit && !detected;

  // Low millisecond starts once the link is idle
  wire is_counting = start && !detected && (on_period || tx_idle);

  assert_sb_init_inv_pattern_run: assert property (
      in_sbinit |-> design_pattern_run == consecutive_pattern_words
  );

  assert_sb_init_inv_ms_count: assert property (
      is_searching |->
          design_on_period == on_period && design_ms_count == ms_cycle_count &&
          design_ms_count <= LAST_MS_CYCLE
  );

  assert_sb_init_inv_low_cycles: assert property (
      is_searching && !on_period |-> low_cycle_count >= ms_cycle_count
  );

  // Counter starts at 0, increments by one each cycle and ends with the
  // cycle that completes the millisecond
  assert_sb_init_inv_count_starts_at_zero: assert property (
      $fell(rst) |-> design_on_period && design_ms_count == '0
  );

  assert_sb_init_inv_count_by_one: assert property (
      is_counting && design_ms_count != LAST_MS_CYCLE |=>
          design_ms_count == $past(design_ms_count) + 1'b1 &&
        $stable(design_on_period)
  );

  assert_sb_init_inv_ends_period: assert property (
      is_counting && design_ms_count == LAST_MS_CYCLE |=>
          design_ms_count == '0 && design_on_period != $past(design_on_period)
  );

  assert_sb_init_inv_waits_for_idle: assert property (
      start && !detected && !is_counting |=>
          design_ms_count == '0 && !design_on_period
  );

endmodule

bind SBInitView sb_init_inv #(.MS_COUNT_WIDTH(u_fv.MS_COUNT_WIDTH)) u_inv (
  .clk, .rst, .start, .in_sbinit, .tx_idle,
  .detected(u_fv.detected), .on_period(u_fv.on_period),
  .consecutive_pattern_words(u_fv.consecutive_pattern_words),
      .ms_cycle_count(u_fv.ms_cycle_count),
  .low_cycle_count(u_fv.low_cycle_count),
  .design_on_period(dut.requester.isSendingPattern),
  .design_pattern_run(dut.requester.detectPatternCounter),
  .design_ms_count(dut.requester.sendPatternCounter));

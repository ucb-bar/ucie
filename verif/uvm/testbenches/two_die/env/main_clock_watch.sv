// Judges each change of the main clock or of its dividers. The dividers may
// count incorrectly while the clock is too fast for them, so both gates behind
// them have to be shut from the start of the change. The PHY's model specifies
// no time for a switch. A change therefore ends once each divided clock has
// completed one whole period at its new rate, which is as long as the divider's
// number of main periods. The model itself warns of too fast a clock only once
// per run.
`timescale 1ps/1fs
module main_clock_watch (
  input logic       main_clock,
  input logic       data_clock,
  input logic       quadrature_clock,
  input logic [1:0] source_select,
  input logic [1:0] data_divider,
  input logic [1:0] quadrature_divider,
  input logic       gate_is_open,
  input logic       tile_reset_b,
  input logic       phy_reset,
  input logic       divider_reset_b
);
  import uvm_pkg::*;
  import ucie_env_pkg::*;
  `include "uvm_macros.svh"

  // Doubled clock alternates between two periods that are 1.4 ps apart
  localparam real     TOLERANCE     = 0.05;

  // Model of the clock tile assumes that the dividers fail above 13 GHz
  localparam realtime LEAST_DIVIDED = 76.9ps;

  int          die;
  bit          is_reported;
  event        gate_seen_open;
  int unsigned changes;
  realtime     changed_at;
  realtime     longest;
  realtime     main_edge;
  realtime     main_period;

  // One bit for the data clock and one for the quadrature clock
  bit      [1:0] is_changing;
  realtime       divided_edge [2];

  wire [5:0] selects = {source_select, data_divider, quadrature_divider};

  // Each clock domain and each divider behind the gates uses one of these two
  // asynchronous resets
  wire       is_held = phy_reset === 1'b1 && divider_reset_b === 1'b0;

  initial begin
    die = uvm_is_match("*.dut_b.*", $sformatf("%m"));
    forever begin
      wait (main_clock_log::opens_gate[die]);
      force txClkGate.en_sync5 = 1'b1;
      wait (!main_clock_log::opens_gate[die]);
      release txClkGate.en_sync5;
    end
  end

  always @(selects) if ($realtime > 0 && !$isunknown(selects)) begin
    // Changes of several selects count as one if they overlap
    if (is_changing == 0) begin
      changes++;
      changed_at = $realtime;
      main_clock_log::note(die, main_period < LEAST_DIVIDED);
    end
    is_changing  = '1;
    is_reported  = 0;
    divided_edge = '{default: 0.0};
    judge();
  end

  always @(gate_is_open) if (is_changing != 0) judge();

  always @(posedge main_clock) begin
    main_period = $realtime - main_edge;
    main_edge   = $realtime;
  end

  always @(posedge data_clock)       end_period(0, data_divider);
  always @(posedge quadrature_clock) end_period(1, quadrature_divider);

  function automatic void end_period(int clock_index, logic [1:0] divider);
    realtime period = $realtime - divided_edge[clock_index];
    real     ratio  = period / (main_period * divided_by(divider));
    bit      whole  = divided_edge[clock_index] > 0.0 && ratio > 1.0 - TOLERANCE &&
                      ratio < 1.0 + TOLERANCE;
    divided_edge[clock_index] = $realtime;
    if (!is_changing[clock_index] || !whole) return;
    is_changing[clock_index] = 0;
    if (is_changing == 0 && $realtime - changed_at > longest)
      longest = $realtime - changed_at;
  endfunction

  function automatic int divided_by(logic [1:0] divider);
    case (divider)
      2'd0: return 2;
      2'd1: return 1;
      default: return 4;
    endcase
  endfunction

  function automatic void judge();
    if (gate_is_open === 1'b0 || is_reported) return;
    is_reported = 1;
    ->gate_seen_open;
  endfunction

  // Reset of the tile clears the selects immediately, but the last flop of
  // each gate has no reset and lets one more edge through. All logic behind the
  // gates therefore has to be in reset from then until both gates are shut.
  // Whether the tile is in reset is only known at the end of the time step.
  always @(gate_seen_open) begin
    #1fs;
    if (tile_reset_b === 1'b0) begin
      while (gate_is_open !== 1'b0 && is_held) @(gate_is_open or is_held);
      if (!is_held)
        `uvm_error("main_clock_runs_unreset", $sformatf(
          {"expected the PHY and the dividers of die_%s in reset until both clock gates are ",
           "shut, actual resets %b and %b"},
          die == 0 ? "a" : "b", phy_reset, !divider_reset_b))
      is_reported = 0;
    end else
      `uvm_error("main_clock_gate_open", $sformatf(
        "expected both clock gates of die_%s shut while its main clock changes, change %0d",
        die == 0 ? "a" : "b", changes))
  end

  initial forever begin
    wait (main_clock_log::keeps_reset_low[die]);
    @(negedge tile_reset_b);
    force Phy.io_clkRst_reset = 1'b0;
    main_clock_log::reset_kept_low[die] = 1;
    #1ns;
    release Phy.io_clkRst_reset;
    main_clock_log::keeps_reset_low[die] = 0;
  end

  final
    $display("[main_clock_changes] %s", $sformatf(
      {"die_%s changed its main clock %0d times, %0d of them from one that is too ",
       "fast for the dividers, for %0.2f ns at most%s"},
      die == 0 ? "a" : "b", changes, main_clock_log::slow_downs[die], longest / 1ns,
      is_changing != 0 ? ", one is still in progress" : ""));
endmodule

bind ClockingTile main_clock_watch u_main_clock_watch (
  .main_clock         (txClkGen.clk_main),
  .data_clock         (txClkGen.TxClk),
  .quadrature_clock   (txClkGen.TxClkQ),
  .source_select      (txClkGen.mainClkSel),
  .data_divider       (txClkGen.TxClkSel),
  .quadrature_divider (txClkGen.TxClkQSel),
  .gate_is_open       (txClkGate.en_sync5 !== 1'b0 || txClkGate.q_sync2 !== 1'b0),
  .tile_reset_b       (ClkTileRstb),
  .phy_reset          (Phy.io_clkRst_reset),
  .divider_reset_b    (Phy.io_clkRst_txDividerRstb)
);

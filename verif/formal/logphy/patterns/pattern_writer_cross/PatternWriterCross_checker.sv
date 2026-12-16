// Checks the pattern writer crossing. The writer is replaced by what
// pattern_writer proves about it, so only the crossing is checked here.

module PatternWriterCross_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rst,
  input logic req_valid,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic complete,
  input logic tx_start,
  input logic [1:0] tx_type,
  input logic tx_ready,
  input logic tx_complete,
  input logic tx_acceptable
);

  default disable iff (rst);

  // Synchronizer delay, in edges of the receiving clock, with a Sync3 a
  // cycle late
  localparam int LAT = 4;

  // ==========================================================================
  // Control side
  // ==========================================================================
  logic fire;
  assign fire = req_valid && req_ready;

  // Requests are numbered, so each start and complete on the writer side
  // can be matched to the host request it belongs to
  logic [3:0] hc;
  logic h_open;
  logic [1:0] h_type;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      hc <= '0;
      h_open <= 1'b0;
      h_type <= '0;
    end else if (fire) begin
      hc <= hc + 4'd1;
      h_open <= 1'b1;
      h_type <= req_type;
    end else if (complete) begin
      h_open <= 1'b0;
    end

  // ==========================================================================
  // The writer itself, modelled by what pattern_writer proves about it
  // ==========================================================================
  logic tx_fire;
  assign tx_fire = tx_start && tx_ready;
  PatternWriterEngine_props #(.ENGINE_IS_DUT(1'b0)) u_writer (
    .clk(tx_clk), .rst, .start(tx_start), .ready(tx_ready),
    .complete(tx_complete), .acceptable(tx_acceptable));

  // The last window the writer started and the last it finished
  logic [3:0] s_id, c_id;
  logic s_any, c_any;
  always_ff @(posedge tx_clk or posedge rst)
    if (rst) begin
      s_id <= '0;
      c_id <= '0;
      s_any <= 1'b0;
      c_any <= 1'b0;
    end else begin
      if (tx_fire) begin
        s_id <= hc;
        s_any <= 1'b1;
      end
      if (tx_complete) begin
        c_id <= s_id;
        c_any <= 1'b1;
      end
    end

  logic w_started, w_done;
  assign w_started = s_any && s_id == hc;
  assign w_done = c_any && c_id == hc;

  // Clock edges each side has spent waiting for the other
  logic [2:0] tx_wait, h_wait;
  always_ff @(posedge tx_clk or posedge rst)
    if (rst) tx_wait <= '0;
    else if (!h_open || w_started) tx_wait <= '0;
    else if (tx_wait != 3'h7) tx_wait <= tx_wait + 3'd1;
  always_ff @(posedge clk or posedge rst)
    if (rst) h_wait <= '0;
    else if (!w_done || !h_open) h_wait <= '0;
    else if (h_wait != 3'h7) h_wait <= h_wait + 3'd1;

  // ==========================================================================
  // Assert
  // ==========================================================================
  // Each request starts the writer once
  assert_px_start_once: assert property (@(posedge tx_clk)
    tx_fire |-> h_open && !w_started);
  // It starts with the pattern type the host accepted
  assert_px_start_type: assert property (@(posedge tx_clk)
    tx_start |-> tx_type == h_type);
  // It starts within LAT edges once tx_clk is running
  assert_px_start_soon: assert property (@(posedge tx_clk)
    h_open && !w_started && tx_wait >= LAT |-> tx_start);

  // The host's complete belongs to the current request and follows the
  // writer's own complete
  assert_px_complete_owned: assert property (@(posedge clk)
    complete |-> h_open && w_done);
  // It arrives within LAT clk edges of the writer's
  assert_px_complete_soon: assert property (@(posedge clk)
    h_open && w_done |-> h_wait <= LAT);

  // The host stays busy while the writer is, and completes only an open
  // request. Every requester assumes the same text.
  PatternWriterHost_props #(.HOST_IS_DUT(1'b1)) u_host (
    .clk, .rst, .req_valid, .req_ready, .complete);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A second request right after a complete
  cover_px_second: cover property (@(posedge clk) complete ##1 fire);
  // An LFSR pattern completes through the crossing
  cover_px_complete: cover property (@(posedge clk)
    complete && h_type == 2'd3);

endmodule

bind PatternWriterCrossView PatternWriterCross_checker u_checker (.*);

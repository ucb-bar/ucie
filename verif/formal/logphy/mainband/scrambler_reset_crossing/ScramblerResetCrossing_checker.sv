// Checks that each LINKINIT scrambler reset from the LTSM reaches the transmit
// domain once, soon, and never on its own

module ScramblerResetCrossing_checker (
  input logic clk,
  input logic tx_clk,
  input logic rst,
  input logic pulse,
  input logic tx_run,
  input logic tx_reset_lfsr
);

  default disable iff (rst);

  // Synchronizer delay plus the edge that raises the pulse, in tx_clk edges,
  // with a Sync3 landing a cycle late
  localparam int LAT = 5;

  // ==========================================================================
  // Environment
  // ==========================================================================
  // Counts clk edges since tx_clk last ticked, to bound how slow it runs
  localparam int GAP = 4;
  logic [2:0] tx_edges, tx_seen;
  logic [3:0] gap;
  always_ff @(posedge tx_clk or posedge rst)
    if (rst) tx_edges <= '0;
    else tx_edges <= tx_edges + 3'd1;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      tx_seen <= '0;
      gap <= '0;
    end else begin
      tx_seen <= tx_edges;
      gap <= tx_edges != tx_seen ? '0 : gap == 4'hF ? gap : gap + 4'd1;
    end

  // A parked tx_clk has no edges
  assume_sr_parked: assume property (@(posedge tx_clk) tx_run);
  // A running one edges at least every GAP clk edges
  assume_sr_rate: assume property (@(posedge clk) tx_run |-> gap < GAP);

  localparam int SPACE = 32;
  logic [5:0] since_pulse, run_age;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      since_pulse <= '1;
      run_age <= '0;
    end else begin
      if (pulse) since_pulse <= '0;
      else if (since_pulse != '1) since_pulse <= since_pulse + 6'd1;
      if (!tx_run) run_age <= '0;
      else if (run_age != '1) run_age <= run_age + 6'd1;
    end

  // LINKINIT entries are far apart, as link_training_sm proves
  LtsmToScramblerReset_props #(.LTSM_IS_DUT(1'b0), .SPACE(SPACE)) u_ltsm (
    .clk, .rst, .pulse);
  // txDivClk runs through MBTRAIN into LINKINIT, so it has run for a while
  // by the pulse
  assume_sr_tx_before: assume property (@(posedge clk)
    pulse |-> run_age >= SPACE);
  // It keeps running after the pulse
  assume_sr_tx_after: assume property (@(posedge clk)
    since_pulse < SPACE |-> tx_run);

  // ==========================================================================
  // Assert
  // ==========================================================================
  // Pulses sent and delivered. A correct crossing never lets these differ
  // by more than one.
  logic [3:0] sent, got;
  always_ff @(posedge clk or posedge rst)
    if (rst) sent <= '0;
    else if (pulse) sent <= sent + 4'd1;
  always_ff @(posedge tx_clk or posedge rst)
    if (rst) got <= '0;
    else if (tx_reset_lfsr) got <= got + 4'd1;

  // Each delivery belongs to a pulse
  assert_sr_owned: assert property (@(posedge tx_clk)
    tx_reset_lfsr |-> sent != got);
  // At most one pulse is in flight, so none is dropped or doubled
  assert_sr_once: assert property (@(posedge clk)
    sent == got || sent == got + 4'd1);
  // The reset is one tx_clk cycle wide
  assert_sr_width: assert property (@(posedge tx_clk)
    tx_reset_lfsr |=> !tx_reset_lfsr);

  // tx_clk edges since the oldest pulse not yet delivered
  logic [2:0] wait_edges;
  always_ff @(posedge tx_clk or posedge rst)
    if (rst) wait_edges <= '0;
    else if (sent == got || tx_reset_lfsr) wait_edges <= '0;
    else if (wait_edges != '1) wait_edges <= wait_edges + 3'd1;
  // A pulse reaches the transmit domain within LAT tx_clk edges
  assert_sr_soon: assert property (@(posedge tx_clk)
    sent != got |-> wait_edges < LAT);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A reset reaches the transmit domain
  cover_sr_delivered: cover property (@(posedge tx_clk) tx_reset_lfsr);
  // A second LINKINIT entry is delivered too
  cover_sr_second: cover property (@(posedge tx_clk)
    tx_reset_lfsr && got == 4'd1);
  // A pulse arrives with tx_clk much faster than clk
  cover_sr_fast_tx: cover property (@(posedge tx_clk)
    tx_reset_lfsr && since_pulse == '0);

endmodule

bind ScramblerResetCrossingView ScramblerResetCrossing_checker u_checker (.*);

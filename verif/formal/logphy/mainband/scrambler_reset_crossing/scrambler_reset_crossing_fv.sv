// Checks that each scrambler reset of LINKINIT reaches the transmit domain
// exactly once and in time

module scrambler_reset_crossing_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rst,
  input logic pulse,
  input logic tx_reset_lfsr
);

  default disable iff (rst);

  // Delay of the synchronizer plus the edge that raises the pulse, in tx_clk
  // edges, with one late capture in a Sync3
  localparam int MAX_LATENCY_EDGES = 5;

  /////////////////
  // Environment //
  /////////////////
  // `tx_clk_running` is high while tx_clk runs and low while it is parked.
  // Nothing drives `tx_clk_running_next`, so it is free, and the flop lets
  // `tx_clk_running` change only on clk.
  logic tx_clk_running_next, tx_clk_running;
  always_ff @(posedge clk) tx_clk_running <= tx_clk_running_next;

  // Minimum rate of tx_clk. At 4 GT/s, the slowest rate, a running txDivClk
  // has an edge every serRatio / 5 control clock cycles.
  localparam int MAX_EDGE_GAP_CYCLES = (SER_RATIO + 4) / 5;

  // tx_edge_count changes on every tx_clk edge and never becomes equal to
  // tx_edge_count_q, so any number of edges in one control clock cycle is
  // detected
  logic [1:0] tx_edge_count, tx_edge_count_q;
  logic [3:0] cycles_since_tx_edge;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) begin
      tx_edge_count <= '0;
    end else begin
      tx_edge_count <= tx_edge_count - tx_edge_count_q == 2'd3 ?
          tx_edge_count - 2'd1 :
                                                    tx_edge_count + 2'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tx_edge_count_q <= '0;
      cycles_since_tx_edge <= '0;
    end else begin
      tx_edge_count_q <= tx_edge_count;

      // Parked clock has no minimum rate. If the count ran while the clock is
      // parked, a restart after MAX_EDGE_GAP_CYCLES would violate the
      // assumption on the rate, and no trace could contain one.
      cycles_since_tx_edge <= tx_edge_count != tx_edge_count_q ||
          !tx_clk_running ? '0 :
             cycles_since_tx_edge == 4'hF ?
                 cycles_since_tx_edge : cycles_since_tx_edge + 4'd1;
    end
  end

  assume_scrambler_reset_parked_clock_has_no_edge: assume property (
      @(posedge tx_clk) tx_clk_running
  );

  // Running tx_clk has an edge at least every MAX_EDGE_GAP_CYCLES cycles of
  // clk
  assume_scrambler_reset_min_tx_clock_rate: assume property (
      @(posedge clk) tx_clk_running |->
          cycles_since_tx_edge < MAX_EDGE_GAP_CYCLES
  );

  // Pulse and its response take up to five tx_clk edges and four clk edges
  localparam int MIN_PULSE_SPACING = 48;
  logic [5:0] cycles_since_pulse, cycles_running, cycles_parked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_pulse <= '1;
      cycles_running <= '0;
      cycles_parked <= '0;
    end else begin
      if (pulse) cycles_since_pulse <= '0;
      else if (cycles_since_pulse != '1) begin
        cycles_since_pulse <= cycles_since_pulse + 6'd1;
      end
      cycles_parked <= tx_clk_running ? '0 : cycles_parked == '1 ?
          cycles_parked :
                    cycles_parked + 6'd1;
      if (!tx_clk_running) cycles_running <= '0;
      else if (cycles_running != '1) cycles_running <= cycles_running + 6'd1;
    end
  end

  // link_training_sm proves the minimum distance between LINKINIT entries
  ltsm_to_scrambler_reset_props #(.LTSM_IS_DUT(1'b0),
      .MIN_PULSE_SPACING(MIN_PULSE_SPACING)) u_ltsm (
    .clk, .rst, .pulse);

  // txDivClk runs through MBTRAIN into LINKINIT, so it runs for some time
  // before the pulse
  assume_scrambler_reset_tx_clock_runs_before_pulse: assume property (
      @(posedge clk)
      pulse |-> cycles_running >= MIN_PULSE_SPACING
  );

  // txDivClk continues to run after the pulse
  assume_scrambler_reset_tx_clock_runs_after_pulse: assume property (
      @(posedge clk)
      cycles_since_pulse < MIN_PULSE_SPACING |-> tx_clk_running
  );

  ////////////////
  // Assertions //
  ////////////////
  // Pulses sent and delivered. A correct crossing never lets these differ
  // by more than one.
  logic [3:0] pulses_sent, pulses_delivered;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) pulses_sent <= '0;
    else if (pulse) pulses_sent <= pulses_sent + 4'd1;
  end
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) pulses_delivered <= '0;
    else if (tx_reset_lfsr) pulses_delivered <= pulses_delivered + 4'd1;
  end

  assert_scrambler_reset_delivery_has_pulse: assert property (@(posedge tx_clk)
    tx_reset_lfsr |-> pulses_sent != pulses_delivered);

  // At most one pulse is in flight, so none is lost or repeated
  assert_scrambler_reset_delivered_once: assert property (@(posedge clk)
    pulses_sent == pulses_delivered || pulses_sent == pulses_delivered + 4'd1);

  assert_scrambler_reset_is_one_cycle: assert property (@(posedge tx_clk)
    tx_reset_lfsr |=> !tx_reset_lfsr);

  logic [2:0] edges_since_pulse;
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) edges_since_pulse <= '0;
    else if (pulses_sent == pulses_delivered || tx_reset_lfsr) begin
      edges_since_pulse <= '0;
    end else if (edges_since_pulse != '1) begin
      edges_since_pulse <= edges_since_pulse + 3'd1;
    end
  end

  assert_scrambler_reset_delivered_in_time: assert property (@(posedge tx_clk)
    pulses_sent != pulses_delivered |-> edges_since_pulse < MAX_LATENCY_EDGES);

  ////////////
  // Covers //
  ////////////
  // A reset reaches the transmit domain
  cover_scrambler_reset_delivered: cover property (
      @(posedge tx_clk) tx_reset_lfsr
  );

  // Second entry into LINKINIT
  cover_scrambler_reset_second_delivered: cover property (@(posedge tx_clk)
    tx_reset_lfsr && pulses_delivered == 4'd1);

  // tx_clk restarts after a long park, and a reset is still delivered
  cover_scrambler_reset_restart_after_long_park: cover property (@(posedge clk)
    tx_clk_running && cycles_parked >= MIN_PULSE_SPACING);

  cover_scrambler_reset_delivered_after_long_park: cover property (
      @(posedge clk)
      tx_clk_running && cycles_parked >= MIN_PULSE_SPACING
          ##[1:$] pulses_sent == 4'd1 && pulses_delivered == 4'd1
  );

  // tx_clk is much faster than clk
  cover_scrambler_reset_delivered_with_fast_tx_clock: cover property (
      @(posedge tx_clk)
      tx_reset_lfsr && cycles_since_pulse == '0
  );

endmodule

bind ScramblerResetCrossingView scrambler_reset_crossing_fv u_fv (.*);

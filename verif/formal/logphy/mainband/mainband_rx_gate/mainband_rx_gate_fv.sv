// Checks the receive gate across its two clocks. After it reports shut, the
// receive side has no output, regardless of the remote die's clock, so RDI can
// leave Active.

module mainband_rx_gate_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic want,
  input logic shut,
  input logic active,
  input logic parked,
  input logic reader_parked,
  input logic rx_open,
  input logic rx_echo,
  input logic rx_run
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  /////////////////
  // Environment //
  /////////////////
  // The remote die may start and park its clock at any time, also while the
  // gate opens or shuts. At 4 GT/s, the slowest rate, a running rxDivClk has an
  // edge every serRatio / 5 control clock cycles.
  localparam int MAX_RX_EDGE_GAP = (SER_RATIO + 4) / 5;

  // `rx_edge_count` never becomes equal to `rx_edge_count_seen`, so any number
  // of edges in one control clock cycle is detected
  logic [1:0] rx_edge_count, rx_edge_count_seen;
  logic [3:0] cycles_since_rx_edge;
  logic rx_run_q, rx_edge_seen;
  assign rx_edge_seen = rx_edge_count != rx_edge_count_seen;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      rx_edge_count <= '0;
    end else begin
      rx_edge_count <= rx_edge_count - rx_edge_count_seen == 2'd3 ?
          rx_edge_count - 2'd1 :
                                                    rx_edge_count + 2'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rx_edge_count_seen <= '0;
      cycles_since_rx_edge <= '0;
      rx_run_q <= 1'b0;
    end else begin
      rx_edge_count_seen <= rx_edge_count;
      cycles_since_rx_edge <= rx_edge_seen || !rx_run || !rx_run_q ? '0 :
                              cycles_since_rx_edge == 4'hF ?
                                  cycles_since_rx_edge :
                                  cycles_since_rx_edge + 4'd1;
      rx_run_q <= rx_run;
    end
  end

  assume_mainband_rx_gate_clock_edge_only_while_running: assume property (
      @(posedge rx_clk) rx_run
  );

  assume_mainband_rx_gate_rx_clock_rate: assume property (
      rx_run |-> cycles_since_rx_edge < MAX_RX_EDGE_GAP
  );

  // Control clock never stops
  assume_mainband_rx_gate_control_clock_high_again: assume property (
      @(clk) s_eventually clk
  );

  assume_mainband_rx_gate_control_clock_low_again: assume property (
      @(clk) s_eventually !clk
  );

  //////////////
  // Shutdown //
  //////////////
  // The gate was shut on a control clock edge and has not been wanted since
  logic shut_held_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) shut_held_q <= 1'b1;
    else shut_held_q <= !want && (shut || shut_held_q);
  end

  assert_mainband_rx_gate_shut_closes_output: assert property (
      shut |-> !rx_open
  );

  // Checked on the edges of the RX domain, where a word would be output
  assert_mainband_rx_gate_output_closed_on_rx_edges: assert property (
      @(posedge rx_clk)
      shut_held_q || shut |-> !rx_open
  );

  // Shut report holds, so RDI can use it one cycle after its request
  assert_mainband_rx_gate_shut_held_until_wanted: assert property (
      shut && !want |=> shut
  );

  // Same guarantee in edges of the remote clock, which mainband_rx_domain
  // counts in the same way. Either the copy in the RX domain has followed
  // `active` down through a three-edge synchronizer, or the clock is parked and
  // the copy has no effect.
  logic [2:0] edges_since_active;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) edges_since_active <= 3'd5;
    else if (active) edges_since_active <= '0;
    else if (edges_since_active != 3'd5) begin
      edges_since_active <= edges_since_active + 3'd1;
    end
  end

  assert_mainband_rx_gate_shut_after_copy_follows: assert property (
      @(posedge rx_clk)
      shut_held_q || shut |-> parked || edges_since_active >= 3'd3 && !rx_echo
  );

  cover_mainband_rx_gate_shut_after_few_edges: cover property (@(posedge rx_clk)
    shut && !parked && edges_since_active == 3'd3);

  // Gate shuts whether the clock runs, is parked or is stopped early. A
  // gate that has to shut while it opens finishes opening first, so both
  // transitions count. The slowest case is a clock with a few edges just before
  // each park timeout of 3 x serRatio.
  localparam int PARK_TIMEOUT_CYCLES = 3 * SER_RATIO;
  localparam int MAX_ONE_WAY_CYCLES = 3 * PARK_TIMEOUT_CYCLES + 12;
  logic [11:0] cycles_not_wanted_not_shut;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_not_wanted_not_shut <= '0;
    else if (want || shut) cycles_not_wanted_not_shut <= '0;
    else if (cycles_not_wanted_not_shut != '1) begin
      cycles_not_wanted_not_shut <= cycles_not_wanted_not_shut + 12'd1;
    end
  end

  assert_mainband_rx_gate_shut_within_bound: assert property (
      cycles_not_wanted_not_shut <= 12'(2 * MAX_ONE_WAY_CYCLES)
  );

  // Running clock needs four of its edges and one round trip
  logic [7:0] cycles_clock_running;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_clock_running <= '0;
    else if (!rx_run) cycles_clock_running <= '0;
    else if (cycles_clock_running != '1) begin
      cycles_clock_running <= cycles_clock_running + 8'd1;
    end
  end

  assert_mainband_rx_gate_shut_soon_on_running_clock: assert property (
      cycles_clock_running == '1 |->
          cycles_not_wanted_not_shut <= 12'(2 * (4 * MAX_RX_EDGE_GAP + 8))
  );

  // Cycles since `active` last changed, for the lemmas
  logic active_q;
  logic [11:0] cycles_since_gate_move_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      active_q <= 1'b0;
      cycles_since_gate_move_q <= '0;
    end else begin
      active_q <= active;
      cycles_since_gate_move_q <= active != active_q ? 12'd1 :
                                  cycles_since_gate_move_q == '1 ?
                                      cycles_since_gate_move_q :
                                      cycles_since_gate_move_q + 12'd1;
    end
  end
  wire [11:0] cycles_since_gate_move = active != active_q ?
      '0 : cycles_since_gate_move_q;

  // rx_clk edges since the change of `active`, up to the four that settle the
  // copy in the RX domain, and the cycles since the last of them, in which the
  // copy returns. An edge in the same cycle as the change sampled the old
  // level.
  logic [2:0] rx_edges_since_move, cycles_since_edges_settled;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rx_edges_since_move <= '0;
      cycles_since_edges_settled <= '0;
    end else if (active != active_q) begin
      rx_edges_since_move <= '0;
      cycles_since_edges_settled <= '0;
    end else begin
      if (rx_edge_seen && rx_edges_since_move != 3'd4) begin
        rx_edges_since_move <= rx_edges_since_move + 3'd1;
      end
      if (rx_edges_since_move == 3'd4 && cycles_since_edges_settled != 3'd4) begin
        cycles_since_edges_settled <= cycles_since_edges_settled + 3'd1;
      end
    end
  end

  // Lookup tables for the lemmas, because the tool drops a multiplication
  wire [11:0] rx_edge_cycles = rx_edges_since_move == 3'd0 ? 12'd0 :
    rx_edges_since_move == 3'd1 ?
        12'(MAX_RX_EDGE_GAP) : rx_edges_since_move == 3'd2 ?
        12'(2 * MAX_RX_EDGE_GAP) :
    rx_edges_since_move == 3'd3 ?
        12'(3 * MAX_RX_EDGE_GAP) : 12'(4 * MAX_RX_EDGE_GAP);
  wire [11:0] running_cycles_since_move =
      cycles_since_gate_move < 12'(cycles_clock_running) ?
      cycles_since_gate_move : 12'(cycles_clock_running);

  ///////////////
  // Park flag //
  ///////////////
  // The RX domain uses the flag without synchronization, and logic gates behind
  // it can glitch low when it changes, even if the function stays the same. The
  // flag is therefore stable throughout Active.
  assert_mainband_rx_gate_park_flag_low_in_active: assert property (
      active |-> !parked
  );

  // It never falls while shut, because the clock may then run again
  assert_mainband_rx_gate_park_flag_held_while_shut: assert property (
      !active && parked |=> parked || active
  );

  // It rises only as Active falls or while the clock is detected as parked
  assert_mainband_rx_gate_park_flag_rises_on_cause: assert property (
      $rose(parked) |-> $fell(active) || $past(reader_parked)
  );

  // If the clock doesn't pause before the copy has followed, which takes at
  // most two park timeouts, the flag stays low through every later pause
  logic clock_paused_q, ran_since_shut_q;
  wire clock_paused = reader_parked || active == active_q && clock_paused_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      clock_paused_q <= 1'b0;
      ran_since_shut_q <= 1'b0;
    end else begin
      clock_paused_q <= clock_paused;
      ran_since_shut_q <= !active && (ran_since_shut_q ||
          !clock_paused &&
          cycles_since_gate_move > 12'(2 * PARK_TIMEOUT_CYCLES + 8));
    end
  end

  assert_mainband_rx_gate_park_flag_low_in_pauses: assert property (
      ran_since_shut_q && !active && !parked |=> !parked
  );

  cover_mainband_rx_gate_park_flag_pause: cover property (
      ran_since_shut_q && !active && reader_parked
          ##[1:$] !reader_parked && rx_run
  );

  cover_mainband_rx_gate_park_flag_restart: cover property (
      !active && parked && !reader_parked && rx_run
  );

  /////////////
  // Opening //
  /////////////
  // A shut gate opens on the next edge without waiting for rx_clk, so no word
  // of the first burst is lost
  assert_mainband_rx_gate_opens_next_edge: assert property (
      shut && want |=> rx_open
  );

  assert_mainband_rx_gate_stays_open_while_wanted: assert property (
      active && want |=> rx_open
  );

  assert_mainband_rx_gate_open_on_rx_edges_in_active: assert property (
      @(posedge rx_clk)
      active |-> rx_open
  );

  ////////////
  // Covers //
  ////////////
  // Shutdown with a running clock, and with a parked clock
  cover_mainband_rx_gate_shut_on_running_clock: cover property (
      $rose(shut) && !parked && rx_run && cycles_clock_running > 8'd20
  );

  cover_mainband_rx_gate_shut_on_parked_clock: cover property (
      $rose(shut) && parked && !rx_run
  );

  // Remote die restarts its clock while the gate shuts, with the old level
  // still in the synchronizer
  cover_mainband_rx_gate_restart_while_shutting: cover property (
      shut && !want && rx_echo && rx_run && !rx_run_q ##[1:40] !parked && shut
  );

  cover_mainband_rx_gate_reopen: cover property (
      shut && !want ##1 want ##[1:$] !want ##[1:$] shut
  );

  cover_mainband_rx_gate_long_wait: cover property (
      cycles_not_wanted_not_shut == 12'd96
  );

endmodule

bind MainbandRxGateView mainband_rx_gate_fv u_fv (.*);

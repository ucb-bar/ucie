// The two 800 MHz sideband clocks, the forwarded clock of the remote and the
// local one. Each die generates its own, so they run at the same rate but drift
// in phase. In the checker rx_clk is the remote's clock before the remote gates
// it.

module sideband_clocks_props #(
  // Minimum clk cycles from one slip to the next
  parameter int MIN_SLIP_SPACING = 8
) (
  input logic clk,
  input logic rx_clk,
  input logic rst,

  // rx_clk rises in the last clk period
  output logic [2:0] rises,

  // Clear until the first clk edge out of reset
  output logic clk_has_ticked,

  // Set if the last clk period had other than one rise and one fall, and the
  // clk cycles since the previous such period, up to 15
  output logic slip,
  output logic [3:0] cycles_since_slip,

  // Rises of one clock since the other last rose
  output logic [1:0] clk_rises_since_rx,
  output logic [1:0] rx_rises_since_clk
);

  default disable iff (rst);

  // Neither clock rises three times without the other rising. Two rises in a
  // row have to be observed, so rises are counted and not only flagged.
  logic [2:0] clk_rise_count, rx_clk_rise_count, clk_rise_count_at_rx_clk,
      rx_clk_rise_count_at_clk;
  logic [1:0] clk_rises_without_rx_clk, rx_clk_rises_without_clk;
  always_ff @(posedge clk) clk_rise_count <= clk_rise_count + 3'd1;
  always_ff @(posedge rx_clk) rx_clk_rise_count <= rx_clk_rise_count + 3'd1;
  always_ff @(posedge clk) begin
    rx_clk_rise_count_at_clk <= rx_clk_rise_count;
    clk_rises_without_rx_clk <= rx_clk_rise_count != rx_clk_rise_count_at_clk ?
        2'd1 : clk_rises_without_rx_clk + (clk_rises_without_rx_clk != 2'd3);
  end
  always_ff @(posedge rx_clk) begin
    clk_rise_count_at_rx_clk <= clk_rise_count;
    rx_clk_rises_without_clk <= clk_rise_count != clk_rise_count_at_rx_clk ?
        2'd1 : rx_clk_rises_without_clk + (rx_clk_rises_without_clk != 2'd3);
  end
  assign clk_rises_since_rx = rx_clk_rise_count == rx_clk_rise_count_at_clk ?
      clk_rises_without_rx_clk : 2'd0;
  assign rx_rises_since_clk = clk_rise_count == clk_rise_count_at_rx_clk ?
      rx_clk_rises_without_clk : 2'd0;

  assume_sideband_clocks_clk_rate_matches_rx_clk: assume property (
      @(posedge clk)
      rx_clk_rise_count == rx_clk_rise_count_at_clk |->
          clk_rises_without_rx_clk < 2'd2
  );

  assume_sideband_clocks_rx_clk_rate_matches_clk: assume property (
      @(posedge rx_clk)
      clk_rise_count == clk_rise_count_at_rx_clk |->
          rx_clk_rises_without_clk < 2'd2
  );

  // At most two rises after the last one of the other clock and one together
  // with it, so the counts never wrap. Before that they are arbitrary.
  logic clk_rise_seen, rx_clk_rise_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) clk_rise_seen <= 1'b0;
    else clk_rise_seen <= 1'b1;
  end
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) rx_clk_rise_seen <= 1'b0;
    else rx_clk_rise_seen <= 1'b1;
  end

  assert_sideband_clocks_clk_count_no_wrap: assert property (@(posedge rx_clk)
    clk_rise_seen && rx_clk_rise_seen |->
        clk_rise_count - clk_rise_count_at_rx_clk <= 3'd3);

  assert_sideband_clocks_rx_count_no_wrap: assert property (@(posedge clk)
    clk_rise_seen && rx_clk_rise_seen |->
        rx_clk_rise_count - rx_clk_rise_count_at_clk <= 3'd3);

  // rx_clk rises after clk, then with it, then after it again, with no slip
  // nearby. This is plain jitter and has to be possible.
  cover_sideband_clocks_rx_clk_jitter: cover property (@(posedge rx_clk)
    rx_clk_rise_seen && clk_rise_count - clk_rise_count_at_rx_clk == 3'd1
        ##1 clk_rise_count == clk_rise_count_at_rx_clk ##1
    clk_rise_count - clk_rise_count_at_rx_clk == 3'd2 &&
        cycles_since_slip > 4'd2 && cycles_since_slip != 4'hf);

  // clk period with other than one rx_clk rise or fall is a slip. Clocks of
  // the same rate slip only as their phases drift past each other, which takes
  // far longer than this. An edge that only jitters past a clk edge is the late
  // case of the synchronizer.
  logic [2:0] rx_clk_rises, rx_clk_rises_q, rx_clk_falls, rx_clk_falls_q;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) rx_clk_rises <= '0;
    else rx_clk_rises <= rx_clk_rises + 3'd1;
  end
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) rx_clk_falls <= '0;
    else rx_clk_falls <= rx_clk_falls + 3'd1;
  end
  assign rises = rx_clk_rises - rx_clk_rises_q;
  wire [2:0] falls_in_cycle = rx_clk_falls - rx_clk_falls_q;
  wire [3:0] edges_in_cycle = 4'(rises) + 4'(falls_in_cycle);

  // Reset may end anywhere in the first period
  assign slip = clk_has_ticked && (rises != 3'd1 || falls_in_cycle != 3'd1);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {rx_clk_rises_q, rx_clk_falls_q} <= '0;
      clk_has_ticked <= 1'b0;
      cycles_since_slip <= '1;
    end else begin
      rx_clk_rises_q <= rx_clk_rises;
      rx_clk_falls_q <= rx_clk_falls;
      clk_has_ticked <= 1'b1;
      cycles_since_slip <= slip ?
          '0 : cycles_since_slip + (cycles_since_slip != 4'hf);
    end
  end

  assume_sideband_clocks_min_slip_spacing: assume property (@(posedge clk)
    slip |-> cycles_since_slip >= 4'(MIN_SLIP_SPACING));

  // Period lasts about one UI, which is two edges, and a slip moves one edge
  assume_sideband_clocks_rx_clk_edges_per_cycle: assume property (@(posedge clk)
    edges_in_cycle <= 4'd3 && (edges_in_cycle != '0 || !clk_has_ticked));

endmodule

// Checks that an error on the receive clock is reported on the control clock,
// even if the receive clock stops right after it

module error_crossing_fv (
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic error,
  input logic rearm,
  input logic report,
  input logic pick_error
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // PHY gives at most eight receive edges in one control clock. The gate
  // accepts no word while the crossing is rearmed.
  localparam int MAX_RX_EDGES = 8;
  logic [3:0] rx_edges, rx_seen;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) rx_edges <= '0;
    else rx_edges <= rx_edges + 4'd1;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rx_seen <= '0;
    else rx_seen <= rx_edges;
  end

  assume_error_crossing_rx_clock_rate_bounded: assume property (@(posedge rx_clk)
    4'(rx_edges - rx_seen) < 4'(MAX_RX_EDGES));

  assume_error_crossing_quiet_while_shut: assume property (@(posedge rx_clk)
    rearm |-> !error);

  // First error of a series is an event, and the first edge after a rearm
  // starts a new series. The solver picks any one event, so its rules hold for
  // all of them. The report has to start after the event.
  logic error_q, picked;
  wire new_error = error && !error_q;
  wire forget = rst || rearm;
  always_ff @(posedge rx_clk or posedge forget) begin
    if (forget) error_q <= 1'b0;
    else error_q <= error;
  end
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) picked <= 1'b0;
    else picked <= picked || new_error && pick_error;
  end

  // Three flops, and one clock more if the first one samples late. The age
  // counts control clocks from the event on.
  localparam int SOON = 4;
  logic [2:0] age;
  logic answered, report_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {age, answered, report_q} <= '0;
    end else begin
      report_q <= report;
      if (picked && age != '1) age <= age + 1'b1;
      if (age != '0) answered <= answered || report && !report_q;
    end
  end

  assert_error_crossing_error_reported_in_time: assert property (age > 3'(SOON) |-> answered);

  // No report without an error
  logic any_error;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) any_error <= 1'b0;
    else if (error) any_error <= 1'b1;
  end

  assert_error_crossing_no_report_without_error: assert property (report |-> any_error);

  assert_error_crossing_report_lasts_one_cycle: assert property (report |=> !report);

  cover_error_crossing_first_edge: cover property (@(posedge rx_clk)
    error ##1 error && !error_q && !rearm);

  cover_error_crossing_two_reports: cover property (report ##[1:$] report);

endmodule

bind ErrorCrossingView error_crossing_fv u_fv (.pick_error(), .*);

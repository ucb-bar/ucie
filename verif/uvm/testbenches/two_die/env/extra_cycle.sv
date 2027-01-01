// Adds one rising edge to the clock of one direction before it parks high, for
// as many high parks as a test requests. The postamble then has one cycle too
// many, and after the gap the clock is one cycle off relative to the data. The
// die drives its clock as usual, so only the wire has the two extra edges. A
// park is only detected when an edge is missing, so the extra edges are late by
// a fraction of a UI.
`timescale 1ps/100fs
module extra_cycle (
  link_if.channel link,
  input wire  clk_p,
  input wire  clk_n,
  output wire out_p,
  output wire     out_n
);
  localparam real LATE_UI = 1.25;

  bit   adds;
  logic level = 1'b0;

  assign out_p = adds ? level  : clk_p;
  assign out_n = adds ? ~level : clk_n;

  always @(posedge clk_p) if (link.extra_left > 0) begin
    #(LATE_UI * link.extra_ui);
    if (clk_p === 1'b1) begin
      level = 1'b0;
      adds  = 1'b1;
      #(link.extra_ui);
      adds  = 1'b0;
      link.extra_left--;
      link.extra_made++;
    end
  end
endmodule

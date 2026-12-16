// Checks that each mainband domain reset is the chip reset, asserted at once
// and released on that domain's own clock, and comes from nothing else

// One divided domain
module DivReset_props (
  input logic clk,
  input logic rst,
  input logic div_clk,
  input logic div_rst
);

  // Domain clock edges since the chip reset last dropped, up to 4
  logic [2:0] edges;
  always_ff @(posedge div_clk or posedge rst)
    if (rst) edges <= '0;
    else if (edges != 3'd4) edges <= edges + 3'd1;

  // The chip reset reaches the domain at once, whichever clock looks
  assert_dr_assert_ctrl: assert property (@(posedge clk) rst |-> div_rst);
  assert_dr_assert_div: assert property (@(posedge div_clk) rst |-> div_rst);
  // It is held for two domain edges after the chip reset drops, so no flop
  // releases on the edge the drop lands near, and is gone by the fifth, as
  // the release can reach the synchronizer an edge late. Nothing else
  // asserts it.
  assert_dr_hold: assert property (@(posedge div_clk) edges < 2 |-> div_rst);
  assert_dr_release: assert property (
    @(posedge div_clk) edges == 3'd4 |-> !div_rst);

  cover_dr_released: cover property (@(posedge div_clk) !rst && !div_rst);
  cover_dr_again: cover property (
    @(posedge div_clk) rst && edges == 3'd0 && $past(!div_rst));

endmodule

module MainbandResets_checker (
  input logic clk,
  input logic rst,
  input logic chip_rst,
  input logic tx_clk,
  input logic rx_clk,
  input logic tx_rst,
  input logic rx_rst
);

  logic any_rst;
  assign any_rst = rst || chip_rst;

  DivReset_props u_tx (.clk, .rst(any_rst), .div_clk(tx_clk),
                       .div_rst(tx_rst));
  DivReset_props u_rx (.clk, .rst(any_rst), .div_clk(rx_clk),
                       .div_rst(rx_rst));

endmodule

bind MainbandResetsView MainbandResets_checker u_checker (.*);

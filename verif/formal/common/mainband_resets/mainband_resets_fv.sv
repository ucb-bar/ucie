// Checks that each mainband domain reset is the chip reset, asserted at once
// and released on the clock of its domain.

// Reset of one divided domain
module div_reset_props (
  input logic clk,
  input logic rst,
  input logic div_clk,
  input logic div_rst
);

  // Domain clock edges since the chip reset last dropped, up to 4
  logic [2:0] edges_since_chip_reset;
  always_ff @(posedge div_clk or posedge rst) begin
    if (rst) edges_since_chip_reset <= '0;
    else if (edges_since_chip_reset != 3'd4) begin
      edges_since_chip_reset <= edges_since_chip_reset + 3'd1;
    end
  end

  // Chip reset reaches the domain at once, on either clock
  assert_div_reset_applied_on_control_clock: assert property (
      @(posedge clk) rst |-> div_rst
  );

  assert_div_reset_applied_on_divided_clock: assert property (
      @(posedge div_clk) rst |-> div_rst
  );

  // Reset is held for two domain edges after the chip reset drops, so no
  // flop is released on the edge close to the drop. It is released by the fifth
  // edge, as the drop can reach the synchronizer an edge late. Nothing else
  // asserts it.
  assert_div_reset_held_two_edges: assert property (
      @(posedge div_clk) edges_since_chip_reset < 2 |-> div_rst
  );

  assert_div_reset_released: assert property (
      @(posedge div_clk) edges_since_chip_reset == 3'd4 |-> !div_rst
  );

  cover_div_reset_released: cover property (
      @(posedge div_clk) !rst && !div_rst
  );

  cover_div_reset_again: cover property (
      @(posedge div_clk) rst && edges_since_chip_reset == 3'd0 &&
          $past(!div_rst)
  );

endmodule

module mainband_resets_fv (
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

  div_reset_props u_tx (.clk, .rst(any_rst), .div_clk(tx_clk),
                       .div_rst(tx_rst));
  div_reset_props u_rx (.clk, .rst(any_rst), .div_clk(rx_clk),
                       .div_rst(rx_rst));

endmodule

bind MainbandResetsView mainband_resets_fv u_fv (.*);

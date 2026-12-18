// Timed digital stand-in for the clock tree `ucie_clk_dist_network.sv` builds
// under `UCIE_CLK_SKEW`, for the PSIJ tracking bench. Only a test that asks
// compiles it (`PsijSupplyModel` in `PsijTrackingSpec.scala`).
//
// Every output is the input `propagation_delay_mu` later (in seconds, as the
// analog model takes it), with no lane-to-lane spread. On an RX tree (an
// instance named rx_*) the repeaters are on the die's RX supply
// (`psij_supply_pkg`): each edge leaves its nominal delay times
// (1 - TREE_SUPPLY_GAIN * rx_dev) after it arrives, with rx_dev read as it
// arrives. That moves every RX lane's sampling clock against its data, which
// is PSIJ. The TX trees keep the nominal delay: they move a TX lane's data and
// its forwarded clock alike.
//
// Pick a nominal delay that is a whole number of UI at the bench's rate, so
// the sampling point stays where the bench centred it without the tree.

`timescale 1ps/1fs

module clocking_distribution_model #(
    parameter real propagation_delay_mu = 125e-12,
    parameter real propagation_delay_sigma = 0.0
) (
    input clk_in,
    output [15:0] clk_out
);
  bit on_rx = 1'b0;
  int die = 0;

  initial begin : find_supply
    string path;
    int dot;
    // This block's path, less its own name: the instance's.
    path = $sformatf("%m");
    dot = path.len() - 1;
    while (dot >= 0 && path[dot] != ".") dot--;
    path = path.substr(0, dot - 1);
    dot = path.len() - 1;
    while (dot >= 0 && path[dot] != ".") dot--;
    on_rx = path.substr(dot + 1, dot + 3) == "rx_";
    for (int i = 0; i + 4 <= path.len(); i++)
      if (path.substr(i, i + 3) == "dieB") die = 1;
    if (propagation_delay_sigma != 0.0)
      $fatal(1, "%m: this model has no lane-to-lane spread; set the sigma to 0");
    if (on_rx)
      $display("psij supply model: %m: RX tree, %0.1f ps on die %0d's RX supply",
               propagation_delay_mu * 1.0e12, die);
  end

  // Transport delay: every edge kept, in order.
  real due_q[$];
  logic val_q[$];
  reg out = 1'b0;

  always @(clk_in) begin
    real d, t;
    d = propagation_delay_mu * 1.0e12;
    if (on_rx)
      d = d * (1.0 - psij_supply_pkg::TREE_SUPPLY_GAIN * psij_supply_pkg::rx_dev[die]);
    t = $realtime + d;
    if (due_q.size() != 0 && t < due_q[due_q.size() - 1]) t = due_q[due_q.size() - 1];
    due_q.push_back(t);
    val_q.push_back(clk_in);
  end

  always begin
    wait (due_q.size() != 0);
    if (due_q[0] > $realtime) #(due_q[0] - $realtime);
    out = val_q.pop_front();
    void'(due_q.pop_front());
  end

  assign clk_out = {16{out}};
endmodule

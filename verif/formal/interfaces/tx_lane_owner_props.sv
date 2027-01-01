// Lanes carry training patterns in MBINIT and MBTRAIN and flits in Active,
// never both. On the separate clock build Active and the pattern states cross
// separately and either may arrive late, so this checker observes them after
// the crossing. An Active that remained high there would keep the patterns of
// the next training off the Lanes.

module tx_lane_owner_props (
  input logic clk,
  input logic rst,
  input logic in_active,
  input logic training
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_tx_lane_owner_one_owner: assert property (!(in_active && training));

  cover_tx_lane_owner_training_then_active: cover property (
      training ##[1:$] in_active
  );

  cover_tx_lane_owner_active_then_training: cover property (
      in_active ##[1:$] training
  );

endmodule

bind MainbandTxDomain tx_lane_owner_props u_owner (
  .clk(clock), .rst(reset), .in_active(isActive), .training(inPatternState));

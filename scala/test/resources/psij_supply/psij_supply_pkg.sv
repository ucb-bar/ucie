// The supply a PSIJ tracking bench drives, for the timed models beside this
// file. Only a test that asks for them compiles them (`PsijSupplyModel` in
// `PsijTrackingSpec.scala`); every other run uses the functional models.
//
// The numbers are assumptions, round and generic, not from silicon.
package psij_supply_pkg;
  // Each die's RX clock tree supply, as a fraction off nominal: -0.03 is a 3%
  // droop. Index 0 is a single-die bench's die, or die A; 1 is die B. The
  // bench writes it; the tree reads it at every clock edge.
  real rx_dev[2] = '{0.0, 0.0};

  // How the tree's repeaters slow with the supply: an arm's delay is its
  // nominal times (1 - TREE_SUPPLY_GAIN * rx_dev). At 2, each 1% of droop adds
  // 2% to the delay.
  parameter real TREE_SUPPLY_GAIN = 2.0;
endpackage

// The faults the clock tree test model (`ucie_clk_dist_network.sv` beside this
// file) takes from a bench. Only a test that asks compiles them (`ClkTreeFaults`
// in `ClkTreeFaultSpec.scala`).
package clk_tree_faults_pkg;
  // Pulses each leaf of each die's tree is still to lose, by die (0 is a
  // single-die bench's die, or die A; 1 is die B) and leaf code (see the
  // model). The bench adds to a count; the leaf counts it down as it drops
  // pulses. 0 out of reset: no fault.
  int lose[2][64];
endpackage

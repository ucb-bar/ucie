// Settings for the answers of one die's PHY. A test may change them during the
// run.
class phy_port_cfg extends uvm_object;
  localparam int LONG_NS = 50000;

  // Long answer takes at most this fraction of a training state
  localparam int SHARE   = 8;

  virtual phy_port_if phy_port_vif;

  // Clear if the design's PHY answers. The agent is passive then
  bit                 answers;

  // Most answers arrive within the first time. The others take up to the second
  // one, which has to leave enough of a training state's time.
  int unsigned short_ns     = 200;
  int unsigned long_ns      = LONG_NS;
  int unsigned long_percent = 15;

  // PHY follows only the requests, and not a change of the rate pin without
  // a request
  bit                 by_request;

  // The PHY answers for every rate but always runs at the first one
  bit                 only_slowest;

  // Time that is long in every answer, numbered as in the item, or 0 for
  // the usual mix
  int unsigned        always_slow;

  // Each of these extends the next time of its kind, and the driver clears it
  // afterwards. One is for the switch to the local clock. The other holds the
  // answer to a new rate after the request has ended.
  int unsigned switch_over_ns;
  int unsigned stay_up_ns;

  // Receiver stays on the local clock while this is set
  bit                 keep_own_clk;

  `uvm_object_utils(phy_port_cfg)

  function new(string name = "");
    super.new(name);
  endfunction

  // If the die has a shorter time limit for a state, the PHY has to answer
  // faster
  function void fit_into(realtime state_time);
    int unsigned most = state_time / SHARE / 1ns;
    long_ns = most < LONG_NS ? most : LONG_NS;
  endfunction
endclass

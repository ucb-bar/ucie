// Response behavior of the PHY of one die. A test may change it at any time
class phy_port_cfg extends uvm_object;
  localparam int LONG_NS = 50000;

  // Long response uses at most this fraction of a training state's time limit
  localparam int SHARE   = 8;

  virtual phy_port_if phy_port_vif;

  // 0 if the PHY itself responds and the agent only monitors
  bit                 answers;

  // Most responses occur within the first time. The others take up to the
  // second one, which has to leave sufficient time for the training state
  int unsigned        short_ns     = 200;
  int unsigned        long_ns      = LONG_NS;
  int unsigned        long_percent = 15;

  // PHY only changes its rate on a request and ignores a new rate without
  // one
  bit                 by_request;

  // PHY responds to each rate but only locks at the lowest one
  bit                 only_slowest;

  // Index of the time in phy_answer_item that may be long in every response, or
  // 0 for the usual random mix
  int unsigned        always_slow;

  // Each value lengthens the next delay of its kind once, and the driver clears
  // it afterwards. switch_over_ns delays the switch to the local clock.
  // stay_up_ns keeps the response to a new rate asserted after the request has
  // ended
  int unsigned        switch_over_ns;
  int unsigned        stay_up_ns;

  // Receiver stays on the local clock while this bit is set
  bit                 keep_local_clk;

  `uvm_object_utils(phy_port_cfg)

  function new(string name = "");
    super.new(name);
  endfunction

  // Die with a shorter time limit for its states needs a faster PHY
  function void fit_into(realtime state_time);
    int unsigned most = state_time / SHARE / 1ns;
    long_ns = most < LONG_NS ? most : LONG_NS;
  endfunction
endclass

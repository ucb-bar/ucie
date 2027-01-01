// Trains with a clock that may park, then checks bursts with idle gaps, a
// single word from each die, and a retrain directly after a burst
class ucie_gated_test extends ucie_link_test;
  // Gated clock is swept twice, with several tests at each phase, and the
  // traffic here includes a whole retrain
  localparam realtime TRAIN_LIMIT   = 1500us;
  localparam realtime TRAFFIC_LIMIT = 800us;

  `uvm_component_utils(ucie_gated_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_gated_vseq::get_type());
    if (!$test$plusargs("TRAIN_LIMIT_US")) cfg.train_limit = TRAIN_LIMIT;
    if (!$test$plusargs("TRAFFIC_LIMIT_US")) cfg.traffic_limit = TRAFFIC_LIMIT;
    if (cfg.clk_mode != ClkModeGated)
      `uvm_fatal("clock_mode_seen", "this test needs --clock gated")
  endfunction
endclass

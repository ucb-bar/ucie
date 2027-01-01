// Requests LinkReset or Disabled just when the remote's pattern starts a
// training, and checks that no die gets stuck
class ucie_down_race_test extends ucie_link_test;
  localparam realtime TRAFFIC_LIMIT = 2ms;

  `uvm_component_utils(ucie_down_race_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_down_race_vseq::get_type());
    if (!$test$plusargs("TRAFFIC_LIMIT_US")) cfg.traffic_limit = TRAFFIC_LIMIT;
  endfunction
endclass

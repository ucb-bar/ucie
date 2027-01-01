// Requests LinkReset or Disabled on a die that isn't training, and checks that
// its remote's pattern doesn't start a training
class ucie_early_down_test extends ucie_link_test;
  localparam realtime TRAFFIC_LIMIT = 2ms;

  `uvm_component_utils(ucie_early_down_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_early_down_vseq::get_type());
    if (!$test$plusargs("TRAFFIC_LIMIT_US")) cfg.traffic_limit = TRAFFIC_LIMIT;
  endfunction
endclass

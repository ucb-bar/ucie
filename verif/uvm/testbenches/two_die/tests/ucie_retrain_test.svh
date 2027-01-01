// Alternates traffic and retrains of a working link, and checks that each
// request causes exactly one retrain
class ucie_retrain_test extends ucie_link_test;
  localparam realtime TRAFFIC_LIMIT = 1500us;

  `uvm_component_utils(ucie_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_retrain_vseq::get_type());
    if (!$test$plusargs("TRAFFIC_LIMIT_US")) cfg.traffic_limit = TRAFFIC_LIMIT;
  endfunction
endclass

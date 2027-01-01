// Recalibrates both receivers while the link is up, and checks that no word is
// lost or changed
class ucie_recal_test extends ucie_link_test;
  localparam realtime TRAFFIC_LIMIT = 800us;

  `uvm_component_utils(ucie_recal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_recal_vseq::get_type());
    if (!$test$plusargs("TRAFFIC_LIMIT_US")) cfg.traffic_limit = TRAFFIC_LIMIT;
    cfg.tx_adjust = $test$plusargs("TX_ADJUST");
  endfunction
endclass

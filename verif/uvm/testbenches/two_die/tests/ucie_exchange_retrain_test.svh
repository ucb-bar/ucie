// Retrains the link during the capability exchange, and checks that the timer
// of the exchange stops and then continues
class ucie_exchange_retrain_test extends ucie_link_test;
  `uvm_component_utils(ucie_exchange_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_exchange_retrain_vseq::get_type());
    cfg.adapter_timeout[0] = ucie_exchange_retrain_vseq::WAIT_CYCLES;
  endfunction
endclass

// Delays die B's capabilities far beyond die A's timeout, and checks that each
// Stall message restarts the full time
class ucie_exchange_stall_test extends ucie_link_test;
  `uvm_component_utils(ucie_exchange_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_exchange_stall_vseq::get_type());
    cfg.adapter_timeout[0] = ucie_exchange_stall_vseq::TIMEOUT_CYCLES;
  endfunction
endclass

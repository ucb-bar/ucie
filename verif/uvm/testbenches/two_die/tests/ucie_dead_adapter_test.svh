// Remote's Adapter only sends Stalls that no request caused, and the die
// has to time out
class ucie_dead_adapter_test extends ucie_link_test;
  `uvm_component_utils(ucie_dead_adapter_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_dead_adapter_vseq::get_type());
    cfg.adapter_timeout[0] = ucie_dead_adapter_vseq::WAIT_CYCLES;
  endfunction
endclass

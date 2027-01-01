// Software requests Disabled at each step of the entry to LinkReset, and checks
// that the remote follows every request that was sent
class ucie_disable_sweep_test extends ucie_link_test;
  `uvm_component_utils(ucie_disable_sweep_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_disable_sweep_vseq::get_type());
  endfunction
endclass

// Starts a training long before the minimum time in LinkError has ended, and
// checks that the die stays for the full time and then trains
class ucie_early_active_test extends ucie_link_test;
  `uvm_component_utils(ucie_early_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_early_active_vseq::get_type());
  endfunction
endclass

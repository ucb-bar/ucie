// Requests LinkError in LinkReset, Disabled and PMNAK, and checks that both
// dies reach it and train again
class ucie_late_error_test extends ucie_link_test;
  `uvm_component_utils(ucie_late_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_late_error_vseq::get_type());
  endfunction
endclass

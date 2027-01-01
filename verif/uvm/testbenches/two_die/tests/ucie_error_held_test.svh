// Remote ends the link again while FDI is held in LinkError, and FDI has to
// follow the new state
class ucie_error_held_test extends ucie_link_test;
  `uvm_component_utils(ucie_error_held_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_error_held_vseq::get_type());
  endfunction
endclass

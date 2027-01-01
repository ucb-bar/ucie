// The Protocol Layer requests LinkError again just when RDI and FDI leave it,
// and both have to enter it again
class ucie_error_twice_test extends ucie_link_test;
  `uvm_component_utils(ucie_error_twice_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_error_twice_vseq::get_type());
  endfunction
endclass

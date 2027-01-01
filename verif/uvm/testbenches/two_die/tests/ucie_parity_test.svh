// Injects one wrong bit into sideband packets, and checks that the die reports
// the error and goes to LinkError
class ucie_parity_test extends ucie_link_test;
  `uvm_component_utils(ucie_parity_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_parity_vseq::get_type());
  endfunction
endclass

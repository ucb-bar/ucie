// Sets reserved bits in the messages on the wires, and checks that they have no
// effect
class ucie_reserved_bits_test extends ucie_link_test;
  `uvm_component_utils(ucie_reserved_bits_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_reserved_bits_vseq::get_type());
  endfunction
endclass

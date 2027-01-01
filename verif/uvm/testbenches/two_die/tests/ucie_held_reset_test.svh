// Reads the registers of a die whose software holds its link in reset, and
// checks that the answers arrive in time
class ucie_held_reset_test extends ucie_link_test;
  `uvm_component_utils(ucie_held_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_held_reset_vseq::get_type());
  endfunction
endclass

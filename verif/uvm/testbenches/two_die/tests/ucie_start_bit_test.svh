// Starts trainings that fail or have to wait for the end of LinkError, and
// checks when the start bit clears
class ucie_start_bit_test extends ucie_link_test;
  `uvm_component_utils(ucie_start_bit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_start_bit_vseq::get_type());
  endfunction
endclass

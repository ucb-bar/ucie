// Finds the clock phase with a free-running clock, and checks that the phase
// also works for a gated clock
class ucie_two_pass_test extends ucie_gated_test;
  `uvm_component_utils(ucie_two_pass_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_two_pass_vseq::get_type());
  endfunction
endclass

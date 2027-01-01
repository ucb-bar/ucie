// Ends the link and trains it again at a lower rate, then checks that it
// returns to its first rate
class ucie_slower_again_test extends ucie_step_down_test;
  `uvm_component_utils(ucie_slower_again_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_slower_again_vseq::get_type());
  endfunction
endclass

// Resets one die or silences the sideband in each state of the training, and
// checks that the dies give up in time and train again
class ucie_broken_training_test extends ucie_link_test;
  `uvm_component_utils(ucie_broken_training_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_broken_training_vseq::get_type());
  endfunction
endclass

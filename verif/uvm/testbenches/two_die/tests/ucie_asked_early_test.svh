// The remote requests the link down in each state of a training, and the die
// has to answer, follow and train again
class ucie_asked_early_test extends ucie_link_test;
  `uvm_component_utils(ucie_asked_early_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_asked_early_vseq::get_type());
  endfunction
endclass

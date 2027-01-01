// Software pauses the training, and checks that the die waits without a timeout
// until the training is resumed
class ucie_pause_test extends ucie_link_test;
  `uvm_component_utils(ucie_pause_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_pause_vseq::get_type());
  endfunction
endclass

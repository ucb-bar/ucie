// One die requests 8 Lanes with its target width, and both dies have to come up
// with that width
class ucie_target_width_test extends ucie_link_test;
  `uvm_component_utils(ucie_target_width_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_target_width_vseq::get_type());
  endfunction
endclass

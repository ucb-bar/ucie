// Injects one wrong UI into a frame of Valid during traffic, and checks that
// the word is marked as bad and the link retrains
class ucie_frame_error_test extends ucie_link_test;
  `uvm_component_utils(ucie_frame_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_frame_error_vseq::get_type());
  endfunction
endclass

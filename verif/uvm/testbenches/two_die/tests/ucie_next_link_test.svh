// Ends the link in each possible way and trains a slower or narrower one, which
// may not show state of the old link
class ucie_next_link_test extends ucie_link_test;
  `uvm_component_utils(ucie_next_link_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_next_link_vseq::get_type());
  endfunction
endclass

// Sets the number of training tries of a die without an answering remote, and
// checks that it goes to LinkError only after the last one
class ucie_tries_test extends ucie_link_test;
  `uvm_component_utils(ucie_tries_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_tries_vseq::get_type());
  endfunction
endclass

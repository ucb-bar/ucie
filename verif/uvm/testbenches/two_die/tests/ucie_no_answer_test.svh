// Takes the link down while the remote doesn't answer, and checks that the die
// times out into the right state
class ucie_no_answer_test extends ucie_link_test;
  `uvm_component_utils(ucie_no_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_no_answer_vseq::get_type());
  endfunction
endclass

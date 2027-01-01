// Ends the link in each possible way while credits are in flight, and checks
// which words are lost and that the credits can be restored
class ucie_credit_end_test extends ucie_link_test;
  `uvm_component_utils(ucie_credit_end_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_credit_end_vseq::get_type());
  endfunction
endclass

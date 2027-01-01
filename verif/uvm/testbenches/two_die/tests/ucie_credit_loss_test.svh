// Ends the link while the last credits are in flight, and checks that traffic
// works on the new link after a credit restart
class ucie_credit_loss_test extends ucie_link_test;
  `uvm_component_utils(ucie_credit_loss_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_credit_loss_vseq::get_type());
  endfunction
endclass

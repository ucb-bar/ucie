// Retrains the link during bring-up with a remote that requests Active only
// once, and checks that both dies get to Active
class ucie_waiting_remote_test extends ucie_link_test;
  `uvm_component_utils(ucie_waiting_remote_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_waiting_remote_vseq::get_type());
  endfunction
endclass

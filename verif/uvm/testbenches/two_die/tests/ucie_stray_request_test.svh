// Delivers register requests while the link is down, and checks that they are
// dropped without an answer
class ucie_stray_request_test extends ucie_mailbox_test;
  `uvm_component_utils(ucie_stray_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_stray_request_vseq::get_type());
  endfunction
endclass

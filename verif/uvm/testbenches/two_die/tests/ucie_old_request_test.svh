// Takes the link down while a request for Active is pending, and checks that
// its timeout no longer has an effect
class ucie_old_request_test extends ucie_link_test;
  `uvm_component_utils(ucie_old_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_old_request_vseq::get_type());
  endfunction
endclass

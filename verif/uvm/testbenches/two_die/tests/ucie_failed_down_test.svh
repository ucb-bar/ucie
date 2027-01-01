// Requests the link down during a training that then fails, and checks that the
// next link stays up
class ucie_failed_down_test extends ucie_link_test;
  `uvm_component_utils(ucie_failed_down_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_failed_down_vseq::get_type());
  endfunction
endclass

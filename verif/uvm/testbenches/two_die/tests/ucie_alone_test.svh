// Trains one die without a remote and checks that it gives up after the timeout
// of the spec
class ucie_alone_test extends ucie_link_test;
  `uvm_component_utils(ucie_alone_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_alone_vseq::get_type());
  endfunction
endclass

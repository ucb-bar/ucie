// Injects intermittent errors in MBINIT, and checks that a Lane passes after 16
// consecutive patterns without an error
class ucie_init_errors_test extends ucie_link_test;
  `uvm_component_utils(ucie_init_errors_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_init_errors_vseq::get_type());
  endfunction
endclass

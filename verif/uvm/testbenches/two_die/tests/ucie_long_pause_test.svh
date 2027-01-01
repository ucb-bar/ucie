// Parks a gated clock many times for longer than the receiver's limit for a
// stopped clock, and checks the first word after each pause
class ucie_long_pause_test extends ucie_gated_test;
  `uvm_component_utils(ucie_long_pause_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_long_pause_vseq::get_type());
  endfunction
endclass

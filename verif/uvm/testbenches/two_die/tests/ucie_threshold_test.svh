// Injects errors on a Lane up to the threshold of software and one more, and
// checks that only the last case reduces the width
class ucie_threshold_test extends ucie_link_test;
  `uvm_component_utils(ucie_threshold_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_threshold_vseq::get_type());
  endfunction
endclass

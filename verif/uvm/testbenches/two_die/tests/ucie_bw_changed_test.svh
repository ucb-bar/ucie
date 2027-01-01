// Reduces the width or the rate by software and by a broken wire, and checks
// that the status reports the right source
class ucie_bw_changed_test extends ucie_link_test;
  `uvm_component_utils(ucie_bw_changed_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_bw_changed_vseq::get_type());
  endfunction
endclass

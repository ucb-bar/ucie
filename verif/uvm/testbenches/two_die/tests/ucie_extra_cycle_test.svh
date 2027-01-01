// Remote's clock has an extra cycle before it parks high, and no wrong word
// may arrive or be lost without an error
class ucie_extra_cycle_test extends ucie_link_test;
  `uvm_component_utils(ucie_extra_cycle_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_extra_cycle_vseq::get_type());
  endfunction
endclass

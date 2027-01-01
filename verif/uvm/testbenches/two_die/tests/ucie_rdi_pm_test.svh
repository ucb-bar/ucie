// Remote's Physical Layer requests power management, and the die has to
// refuse in time
class ucie_rdi_pm_test extends ucie_link_test;
  `uvm_component_utils(ucie_rdi_pm_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_rdi_pm_vseq::get_type());
  endfunction
endclass

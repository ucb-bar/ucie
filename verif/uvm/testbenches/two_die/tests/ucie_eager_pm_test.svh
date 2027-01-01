// Remote repeats its power management request directly after each refusal,
// which must not delay a Retrain any further
class ucie_eager_pm_test extends ucie_link_test;
  `uvm_component_utils(ucie_eager_pm_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_eager_pm_vseq::get_type());
  endfunction
endclass

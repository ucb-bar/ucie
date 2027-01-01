// Loses credits by repeated LinkErrors, and checks that traffic only continues
// if software restarts the credits
class ucie_credit_rescue_test extends ucie_link_test;
  `uvm_component_utils(ucie_credit_rescue_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_credit_rescue_vseq::get_type());
  endfunction
endclass

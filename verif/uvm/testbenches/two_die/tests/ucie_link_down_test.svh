// Takes the link down through LinkReset and Disabled in every state, and checks
// that it comes up again
class ucie_link_down_test extends ucie_link_test;
  `uvm_component_utils(ucie_link_down_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_link_down_vseq::get_type());
    void'($value$plusargs("DOWN_CASE=%s", cfg.down_case));
    void'($value$plusargs("DOWN_RETURN=%s", cfg.down_return));
  endfunction
endclass

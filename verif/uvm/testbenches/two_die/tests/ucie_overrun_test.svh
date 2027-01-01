// Remote sends more register requests than it has credits for, and checks
// that none is lost without a report
class ucie_overrun_test extends ucie_mailbox_test;
  `uvm_component_utils(ucie_overrun_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_overrun_vseq::get_type());
  endfunction
endclass

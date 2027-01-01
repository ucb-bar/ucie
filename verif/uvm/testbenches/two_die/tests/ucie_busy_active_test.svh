// Reads registers over the sideband until the link is active while words wait
// for it, and checks that no word is lost
class ucie_busy_active_test extends ucie_mailbox_test;
  `uvm_component_utils(ucie_busy_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_busy_active_vseq::get_type());
  endfunction
endclass

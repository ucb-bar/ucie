// Sends a pattern or a start before the die leaves LinkReset or Disabled, and
// checks that neither starts a training afterwards
class ucie_old_trigger_test extends ucie_link_test;
  `uvm_component_utils(ucie_old_trigger_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_old_trigger_vseq::get_type());
  endfunction
endclass

// Resets a controller during a retrain that has changed the link, and checks
// that software can read both events
class ucie_event_retrain_test extends ucie_link_test;
  `uvm_component_utils(ucie_event_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_event_retrain_vseq::get_type());
  endfunction
endclass

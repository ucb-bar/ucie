// Resets a controller during traffic, and checks the status and the interrupt
// of both dies for the lost link
class ucie_link_event_test extends ucie_link_test;
  `uvm_component_utils(ucie_link_event_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_link_event_vseq::get_type());
  endfunction
endclass

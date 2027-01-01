// Sends sideband messages for undefined destinations, and checks that each
// takes both dies to LinkError
class ucie_destination_test extends ucie_link_test;
  `uvm_component_utils(ucie_destination_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_destination_vseq::get_type());
  endfunction
endclass

// Software sets bursts that are too short for any Lane to pass the Lane test,
// and checks that this wrong setting gives no link
class ucie_no_lanes_test extends ucie_burst_test;
  `uvm_component_utils(ucie_no_lanes_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_no_lanes_vseq::get_type());
  endfunction
endclass

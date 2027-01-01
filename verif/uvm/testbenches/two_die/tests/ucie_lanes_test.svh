// Trains with open or crossed data wires and with narrow dies, and checks the
// width of the link
class ucie_lanes_test extends ucie_link_test;
  `uvm_component_utils(ucie_lanes_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_lanes_vseq::get_type());
  endfunction
endclass

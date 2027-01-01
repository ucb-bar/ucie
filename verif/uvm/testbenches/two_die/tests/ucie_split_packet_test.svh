// Sends the data of sideband packets long after the header, and checks that
// each packet arrives without an error
class ucie_split_packet_test extends ucie_link_test;
  `uvm_component_utils(ucie_split_packet_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_split_packet_vseq::get_type());
  endfunction
endclass

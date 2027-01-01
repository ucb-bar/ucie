// Takes the link down during traffic while a retrain starts, and checks that no
// word in flight is lost
class ucie_down_in_traffic_test extends ucie_link_test;
  `uvm_component_utils(ucie_down_in_traffic_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_down_in_traffic_vseq::get_type());
  endfunction
endclass

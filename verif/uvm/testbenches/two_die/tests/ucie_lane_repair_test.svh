// Software requests a Lane repair or a Lane fault on a link that is up, and
// checks the path and the width of the retrain
class ucie_lane_repair_test extends ucie_link_test;
  `uvm_component_utils(ucie_lane_repair_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_lane_repair_vseq::get_type());
  endfunction
endclass

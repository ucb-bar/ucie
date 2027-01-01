// Requests LinkError while a mailbox completion is in flight, and checks that a
// complete answer stays readable and a cut one ends as refused
class ucie_error_in_access_test extends ucie_link_test;
  // Two rounds of traffic, with accesses to the far registers in between
  localparam realtime TRAFFIC_LIMIT = 200us;

  `uvm_component_utils(ucie_error_in_access_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_error_in_access_vseq::get_type());
    if (!$test$plusargs("TRAFFIC_LIMIT_US")) cfg.traffic_limit = TRAFFIC_LIMIT;
  endfunction
endclass

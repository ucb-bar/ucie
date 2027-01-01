// Keeps the link in ACTIVE for a long time with traffic and idle times, and
// checks that no timer ends it
class ucie_long_active_test extends ucie_link_test;
  // Extra time for the traffic after the time in ACTIVE
  localparam realtime SPARE_TIME = 300us;

  `uvm_component_utils(ucie_long_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!$test$plusargs("TRAFFIC_LIMIT_US")) cfg.traffic_limit = cfg.active_time + SPARE_TIME;
    ucie_link_vseq::type_id::set_type_override(ucie_long_active_vseq::get_type());
  endfunction
endclass

// Delays the remote's answers to register accesses beyond the timeout, and
// checks that no late answer is used for a newer access
class ucie_mailbox_timeout_test extends ucie_mailbox_test;
  // Timeout at the reset value is 8 ms
  localparam realtime LONG_TRAFFIC_LIMIT = 20ms;

  `uvm_component_utils(ucie_mailbox_timeout_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_mailbox_timeout_vseq::get_type());
    if (!$test$plusargs("TRAFFIC_LIMIT_US"))
      cfg.traffic_limit = LONG_TRAFFIC_LIMIT;
  endfunction
endclass

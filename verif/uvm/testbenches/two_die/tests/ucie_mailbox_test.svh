// Reads and writes registers of the remote through the mailbox, and checks the
// data and the refusals
class ucie_mailbox_test extends ucie_link_test;
  localparam realtime TRAFFIC_LIMIT = 2ms;

  `uvm_component_utils(ucie_mailbox_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    int limit_us;
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(ucie_mailbox_vseq::get_type());
    if (!$test$plusargs("TRAFFIC_LIMIT_US")) cfg.traffic_limit = TRAFFIC_LIMIT;
    void'($value$plusargs("SHORT_TIMEOUT=%d", cfg.short_timeout));
    void'($value$plusargs("POLLING=%s", cfg.polling));
    if ($value$plusargs("ACCESS_LIMIT_US=%d", limit_us))
      cfg.access_limit = limit_us * 1us;
  endfunction
endclass

// Remote repeatedly stalls every access, each time before the timeout, and
// answers after more than a whole timeout. In some rounds nothing follows the
// last Stall, and the time then has to count from that Stall
class adapter_long_stall_test extends adapter_base_test;
  localparam int unsigned STALLS_LEAST = 2;
  localparam int unsigned STALLS_MOST = 4;
  localparam int unsigned SILENT_PERCENT = 40;

  // Percentage of the timeout from one Stall to the next
  localparam int unsigned GAP_LEAST_PERCENT = 55;
  localparam int unsigned GAP_MOST_PERCENT = 85;

  `uvm_component_utils(adapter_long_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return by_default;
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_remote_agent_cfg.silent_percent = 0;
    cfg.m_remote_agent_cfg.access_stalls.set_range(STALLS_LEAST, STALLS_MOST);
    cfg.m_remote_agent_cfg.stall_gap.set_range(timeout_cycles * GAP_LEAST_PERCENT / 100,
                                   timeout_cycles * GAP_MOST_PERCENT / 100);
    cfg.m_remote_agent_cfg.silent_after_stall_percent = SILENT_PERCENT;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_mailbox_sequence stimulus =
        adapter_mailbox_sequence::type_id::create("stimulus");
    if (!stimulus.randomize()) `uvm_fatal("randomize", "stimulus")
    stimulus.only_good_requests = 1;
    stimulus.only_reads = !cfg.plays_registers;
    return stimulus;
  endfunction
endclass

// Remote omits one message. Once the Adapter has reported the timeout,
// software writes a longer timeout, or 0 for none
class adapter_extended_timeout_sequence extends adapter_timeout_sequence;
  localparam int unsigned WRITE_DELAY_MOST = 3;

  // New timeout ends while the PHY is still in Active, early enough that
  // the tolerance of the timer has ended as well
  localparam int unsigned EXTENSION_PERCENT_MOST = 12;
  localparam int unsigned EXCHANGE_EXTENSION_MOST = 16;
  localparam int unsigned PHY_PERCENT_LEAST = 90;
  localparam int unsigned PHY_PERCENT_MOST = 120;
  localparam int unsigned EXCHANGE_PERCENT_LEAST = 20;
  localparam int unsigned EXCHANGE_PERCENT_MOST = 35;

  localparam int unsigned ENDLESS_PERCENT = 15;

  // Set by the test
  adapter_env_config cfg;
  adapter_register_driver settings;
  int unsigned timeout_cycles;

  // Set by a test that needs the second report, with a minimum time before it
  bit is_never_endless;
  int unsigned extension_least = 1;

  constraint a_plain_timeout_c {
    stalls == 0;
    missing != SidebandMsgLinkMgmtAdapter0RspPmnak;
  }

  `uvm_object_utils(adapter_extended_timeout_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("time_extended_after_timeout");
    situation_log::expect_one("timeout_reported_again");
    situation_log::expect_one("exchange_timeout_reported_again");
    super.body();
  endtask

  protected virtual task disturb_wait();
    random_delay usual_delay = cfg.m_rdi_agent_cfg.transition_delay;
    slow_phy_down();
    do @(settings.adapter_register_vif.monitor_cb);
    while (settings.adapter_register_vif.monitor_cb.reset !== 0 ||
           settings.adapter_register_vif.monitor_cb.reports.timeout_valid !== 1);
    repeat ($urandom_range(WRITE_DELAY_MOST)) @(settings.adapter_register_vif.monitor_cb);
    write_time(choose_longer_time());
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusLinkError);
    write_time(timeout_cycles);
    cfg.m_rdi_agent_cfg.transition_delay = usual_delay;
  endtask

  // End of an exchange is judged as RDI goes down, and has to be within the
  // tolerance of the timer
  local function void slow_phy_down();
    random_delay slow_delay = random_delay::type_id::create("slow_delay");
    if (missing == SidebandMsgAdvCapAdapter)
      slow_delay.set_range(timeout_cycles * EXCHANGE_PERCENT_LEAST / 100,
                           timeout_cycles * EXCHANGE_PERCENT_MOST / 100);
    else slow_delay.set_range(timeout_cycles * PHY_PERCENT_LEAST / 100,
                              timeout_cycles * PHY_PERCENT_MOST / 100);
    cfg.m_rdi_agent_cfg.transition_delay = slow_delay;
  endfunction

  local function int unsigned choose_longer_time();
    if (!is_never_endless && happens(ENDLESS_PERCENT)) return 0;
    if (missing == SidebandMsgAdvCapAdapter)
      return timeout_cycles + $urandom_range(EXCHANGE_EXTENSION_MOST, 1);
    return timeout_cycles + extension_least +
           $urandom_range(timeout_cycles * EXTENSION_PERCENT_MOST / 100);
  endfunction

  // Checkers may still judge a report of this clock with the old timeout
  local task write_time(int unsigned clocks);
    settings.set_timeout(clocks);
    #(clock_period / 2);
    cfg.set_timeouts(clocks);
  endtask
endclass

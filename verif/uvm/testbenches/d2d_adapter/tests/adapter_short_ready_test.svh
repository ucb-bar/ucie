// The PHY stalls RDI, stays in Active and raises pl_trdy for a single clock,
// which the Adapter must not miss. In half of the runs the data clock is
// slightly faster than the control clock, as at the highest speed, so all
// phases between the two occur
class adapter_short_ready_test extends adapter_base_test;
  `uvm_component_utils(adapter_short_ready_test)

  localparam int unsigned ALWAYS = 100;
  localparam int unsigned SHORT_GAP_MOST = 5;

  // In ps, compared with 500 for the other clock
  localparam int unsigned HALF_PERIOD_LEAST = 300;
  localparam int unsigned HALF_PERIOD_MOST = 490;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.ready_once_percent = ALWAYS;
    cfg.m_rdi_agent_cfg.early_ready_percent = early_percent();

    // It may be high at once, before the Adapter has synchronized the end of
    // the stall to its data clock
    if ($urandom_range(3) != 0)
      cfg.m_rdi_agent_cfg.early_release_gap.set_range(0, SHORT_GAP_MOST);
  endfunction

  protected virtual function void draw_data_clocks(data_clock_plan clocks);
    super.draw_data_clocks(clocks);
    if ($urandom_range(1)) return;
    clocks.transmit_period =
        2ps * $urandom_range(HALF_PERIOD_MOST, HALF_PERIOD_LEAST);
    clocks.receive_period = clocks.transmit_period;
  endfunction

  protected virtual function int unsigned early_percent();
    return 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_short_ready_sequence::type_id::create("stimulus");
  endfunction

  virtual function void check_phase(uvm_phase phase);
    layer_lower_driver #(virtual rdi_if) driver;
    int unsigned shown;
    int unsigned early;
    super.check_phase(phase);
    if (!$cast(driver, env.m_rdi_agent.driver)) `uvm_fatal("driver", "not a PHY")
    shown = driver.lone_ready_clocks;
    early = driver.early_ready_clocks;
    `uvm_info("short_ready", $sformatf(
        "shown %0d times, %0d of them over before lp_stallack fell", shown,
        early), UVM_LOW)
    if (shown == 0 || early == 0 && early_percent() != 0)
      `uvm_error("short_ready", "the case never occurred")
  endfunction
endclass

// The remote requests L1 or L2 on each of the 6 clocks before and after FDI
// returns from Retrain to Active. A request in Retrain has to be refused at
// once, and a request in Active after 1 us to 2 us. The refusal of a request in
// the last clock of Retrain is late by a known limit of the design, so the run
// fails if that refusal is in time
class adapter_refusal_moment_test extends adapter_refusal_test;
  local refusal_moment_watch watch;

  `uvm_component_utils(adapter_refusal_moment_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    fdi_protocol_driver::type_id::set_type_override(
        held_stall_protocol_driver::get_type());
    super.build_phase(phase);
    watch = refusal_moment_watch::type_id::create("watch", this);
    watch.cfg = cfg;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    watch.link = env.collector.link;
    env.collector.watchers.push_back(watch);
  endfunction

  // With the same delays in each round, FDI takes the same time to Active
  protected virtual function void configure();
    super.configure();
    fix_delays(cfg.m_fdi_agent_cfg);
    fix_delays(cfg.m_rdi_agent_cfg);
    cfg.m_remote_agent_cfg.response_delay.set_range(0, 0);
    cfg.m_remote_agent_cfg.ready_percent = 100;
  endfunction

  local function void fix_delays(layer_config layer);
    layer.acknowledge_delay.maximum = layer.acknowledge_delay.minimum;
    layer.transition_delay.maximum = layer.transition_delay.minimum;
    layer.request_delay.maximum = layer.request_delay.minimum;
    layer.training_delay.maximum = layer.training_delay.minimum;
    layer.gap_delay.maximum = layer.gap_delay.minimum;
    layer.holds_clock_request = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_refusal_moment_sequence stimulus =
        adapter_refusal_moment_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.watch = watch;
    if (!$cast(stimulus.driver, env.m_fdi_agent.driver))
      `uvm_fatal("driver", "not replaced")
    stimulus.pause_clocks = 2 * cfg.pm_answer_limit / cfg.clock_period;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (cfg.excuses_late_refusal &&
        situation_log::times("late_refusal_after_retrain") == 0)
      `uvm_error("limit_is_gone",
                 "expected a late refusal by the known limit, actual none")
  endfunction
endclass

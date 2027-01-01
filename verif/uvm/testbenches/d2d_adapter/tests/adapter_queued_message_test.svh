// Message can't leave the Adapter until its link fails or retrains. A failure
// drops the message, and after a Retrain it is still sent. Only the handshake
// for Active starts again
class adapter_queued_message_test extends adapter_base_test;
  `uvm_component_utils(adapter_queued_message_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Only the PHY ends a link here, not a timeout
  protected virtual function int unsigned slow_percent();
    return 100;
  endfunction

  // PHY withholds the refusal of a PM request without a limit, so its time
  // isn't checked here
  protected virtual function void configure();
    super.configure();
    cfg.pm_answer_limit = 1s;
  endfunction

  // Those would also need the credits and the wake
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  // More consecutive timeouts than the test creates would end the link
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_queued_message_sequence stimulus =
        adapter_queued_message_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.registers = env.m_adapter_register_agent.driver;
    stimulus.link_checker = env.link_checker;
    stimulus.refusal_clocks = cfg.pm_watch_time / cfg.clock_period;
    stimulus.only_message = pick_queued_message();
    return stimulus;
  endfunction

  // +queued_message=NAME limits a run to a single message
  local function sideband_msg_e pick_queued_message();
    sideband_msg_e message = SidebandMsgUndefined;
    string name;
    if ($value$plusargs("queued_message=%s", name) &&
        !enum_from_id #(sideband_msg_e)::find(name, message))
      `uvm_fatal("queued_message", {"unknown message ", name})
    return message;
  endfunction
endclass

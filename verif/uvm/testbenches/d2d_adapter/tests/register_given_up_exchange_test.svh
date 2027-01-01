// Link is abandoned before the parameter exchange is complete, and the
// registers have to show the success of the next link
class register_given_up_exchange_test extends register_base_test;
  // Remote's answer to the exit may arrive before its advertisement
  localparam int unsigned ANSWER_CLOCKS_MOST = 40;

  `uvm_component_utils(register_given_up_exchange_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_remote_agent_cfg.response_delay.set_range(0, ANSWER_CLOCKS_MOST);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_given_up_exchange_sequence stimulus =
        register_given_up_exchange_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.exchange = env.exchange_checker;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.exchange_checker.exchanges_given_up == 0)
      `uvm_error("situation_not_reached",
                 "no exchange was given up before it was complete")
  endfunction
endclass

// Answer to a request for Disabled waits for the bus as RDI goes down
class adapter_waiting_answer_test extends adapter_base_test;
  // RDI leaves on a clock of the PHY. A slower clock may skip the few clocks in
  // which the answer waits, in every round alike. The case is therefore only
  // certain up to this ratio, and for other clocks all seeds together have to
  // show it
  localparam int unsigned TRANSMIT_CLOCKS_MOST = 2;

  `uvm_component_utils(adapter_waiting_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // With its clock already running the PHY lowers pl_inband_pres right after
  // the state, and a message that waits for the bus is lost with it
  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.holds_clock_request = 0;
    cfg.m_rdi_agent_cfg.acknowledge_delay.set_range(0, 0);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_waiting_answer_sequence stimulus =
        adapter_waiting_answer_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.clock_period = cfg.clock_period;
    stimulus.shows_scenes = cfg.data_clocks.transmit_period <=
                            TRANSMIT_CLOCKS_MOST * cfg.clock_period;
    stimulus.registers = env.m_register_target_agent.driver;
    situation_log::expect_one("answer_waited_for_bus");
    return stimulus;
  endfunction
endclass

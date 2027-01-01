// The PHY reports an error in the first clocks of an open receiver. The error
// has to reach the Protocol Layer once the Adapter has sampled the open pins
class adapter_opening_error_test extends adapter_base_test;
  `uvm_component_utils(adapter_opening_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    layer_lower_driver #(virtual rdi_if)::type_id::set_type_override(
        opening_error_driver::get_type());
    super.build_phase(phase);
  endfunction

  // Driver counts the clocks. A new state must not delay the error, and the
  // Protocol Layer has to open its receiver at the expected time
  protected virtual function bit may_park_clock();
    return 0;
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.transition_delay.set_range(0, 0);
    cfg.m_fdi_agent_cfg.acknowledge_delay.set_range(opening_error_driver::ANSWER_CLOCKS,
                                        opening_error_driver::ANSWER_CLOCKS);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_opening_error_sequence stimulus =
        adapter_opening_error_sequence::type_id::create("stimulus");
    situation_log::expect_one("error_at_first_pending_edge");

    // With one clock even an error at the first edge has to arrive
    stimulus.shows_scenes = cfg.m_fdi_agent_cfg.has_separate_clocks;
    if (stimulus.shows_scenes)
      situation_log::expect_one("error_while_opening");
    if (!$cast(stimulus.driver, env.m_rdi_agent.driver))
      `uvm_fatal("no_driver", "the PHY of this test has another driver")
    return stimulus;
  endfunction
endclass

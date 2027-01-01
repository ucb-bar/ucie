// The PHY stalls RDI while our answer to the remote's exit is being sent
class adapter_stalled_answer_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_stalled_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Word in every data clock, so that none is missed between the two. The
  // Protocol Layer answers at once, so that the time for the stall is known to
  // the PHY model
  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.valid_percent = 100;
    cfg.m_rdi_agent_cfg.gap_delay.set_range(0, 0);
    cfg.m_fdi_agent_cfg.acknowledge_delay.set_range(0, 0);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_stalled_answer_sequence steps =
        adapter_stalled_answer_sequence::type_id::create("steps");
    steps.shows_scenes = 1;
    steps.keeps_step =
        cfg.data_clocks.keeps_step(cfg.data_clocks.transmit_period);
    return steps;
  endfunction
endclass

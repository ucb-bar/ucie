// RDI stalls after our answer to an exit while the remote still sends
class adapter_last_words_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_last_words_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Word in every data clock, so that none is missed between the two
  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.sends_in_stall = 1;
    cfg.m_rdi_agent_cfg.valid_percent = 100;
    cfg.m_rdi_agent_cfg.gap_delay.set_range(0, 0);
    cfg.m_fdi_agent_cfg.acknowledge_delay.set_range(0, 0);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_last_words_sequence steps =
        adapter_last_words_sequence::type_id::create("steps");
    steps.shows_scenes = 1;
    steps.scoreboard = env.data_scoreboard;
    return steps;
  endfunction
endclass

// Protocol Layer keeps a word or lp_irdy high in LinkError and for a few
// clocks of the Reset after it, and the PHY stalls in LinkError to drain the
// Adapter. Neither may affect the next link
class adapter_failed_link_test extends adapter_base_test;
  localparam int unsigned READY_PERCENT = 30;
  localparam int unsigned OFTEN = 80;

  `uvm_component_utils(adapter_failed_link_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // PHY that is slow to accept a word leaves more of them on offer, and so
  // does a Protocol Layer that never pauses
  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.ready_percent = READY_PERCENT;
    cfg.m_fdi_agent_cfg.valid_percent = 100;
    cfg.m_fdi_agent_cfg.holds_word_percent = OFTEN;
    cfg.m_rdi_agent_cfg.stall_in_linkerror_percent = OFTEN;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_failed_link_sequence stimulus =
        adapter_failed_link_sequence::type_id::create("stimulus");
    stimulus.held = env.failed_fdi;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.failed_fdi.words_held == 0 ||
        env.failed_fdi.held_into_reset == 0 ||
        env.failed_rdi.stalls_begun == 0)
      `uvm_error("situation_not_reached", $sformatf(
          "%0d words held, %0d into Reset, %0d stalls in LinkError",
          env.failed_fdi.words_held, env.failed_fdi.held_into_reset,
          env.failed_rdi.stalls_begun))
  endfunction
endclass

// Next link is in Active before FDI has left Active of the old one, and the
// Protocol Layer has a word ready whenever the stall of FDI ends
class adapter_old_word_test extends adapter_close_stalls_test;
  `uvm_component_utils(adapter_old_word_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_fdi_agent_cfg.valid_percent = 100;
    cfg.m_fdi_agent_cfg.gap_delay.set_range(0, 0);
  endfunction

  protected virtual function void draw_data_clocks(data_clock_plan clocks);
    super.draw_data_clocks(clocks);
    clocks.keep_pace();
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_close_stalls_sequence stimulus =
        adapter_close_stalls_sequence::type_id::create("stimulus");
    stimulus.only_passes_active = 1;
    situation_log::expect_one("old_word_beside_next_link");
    return stimulus;
  endfunction
endclass

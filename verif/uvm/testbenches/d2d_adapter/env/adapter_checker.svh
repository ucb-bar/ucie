// Base class of the checkers that compare the Adapter's behavior on one
// interface with the traffic on the others
virtual class adapter_checker #(type rule_t = no_rule_e) extends
    protocol_rule_checker #(rule_t) implements adapter_watcher;
  adapter_env_config cfg;
  adapter_link_state link;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Condition holds, or ended too recently for the Adapter to have sampled
  // the change
  protected function bit was_lately(timed_condition condition);
    return condition.held_between($realtime - cfg.crossing_time(), $realtime);
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!cfg.was_cut_short) check_end();
  endfunction

  // Called at the end of the test, with the link idle and nothing in flight
  protected virtual function void check_end();
  endfunction

  virtual function void restart();
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
  endfunction

  virtual function void note_rdi_event(layer_event item);
  endfunction

  virtual function void note_fdi_event(layer_event item);
  endfunction

  virtual function void note_message(sideband_packet packet);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
  endfunction

  virtual function void note_rdi_word(layer_flit word);
  endfunction

  virtual function void note_fdi_word(layer_flit word);
  endfunction
endclass

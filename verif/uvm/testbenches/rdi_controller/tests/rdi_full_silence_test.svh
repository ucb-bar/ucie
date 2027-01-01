// Adapter doesn't respond for the 8 ms of the spec. With the timeout
// disabled it doesn't respond for longer than the range of the block's counters
class rdi_full_silence_test extends rdi_silent_adapter_test;
  `uvm_component_utils(rdi_full_silence_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rounds = 1;
    silences_most = 1;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(rdi_full_timeout_test::FULL_TIME_LIMIT);
  endfunction

  protected virtual function void choose_timers();
    handshake_timeout = rdi_full_timeout_test::draw_timeout();
    adapter_cfg.linkerror_residency = $urandom_range(
        rdi_full_timeout_test::COUNTER_END, handshake_timeout + 1);
  endfunction

  protected virtual function int unsigned silence();
    return handshake_timeout != 0 ? handshake_timeout :
           rdi_full_timeout_test::COUNTER_END +
           rdi_full_timeout_test::CLOCKS_BEYOND;
  endfunction

  // Wait that started just before the Adapter responds again still lasts for
  // its full time, ends in LinkError with the timeout, and the full time in
  // LinkError follows
  protected virtual function realtime return_limit();
    return TRAINING_LIMIT +
           (silence() + adapter_cfg.linkerror_residency) * CLOCK_PERIOD;
  endfunction
endclass

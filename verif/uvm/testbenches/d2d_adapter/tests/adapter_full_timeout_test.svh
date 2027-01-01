// One wait slightly longer than the 8 ms of the spec at the clock of this
// testbench, so that the counter of the wait uses all of its bits once
class adapter_full_timeout_test extends adapter_timeout_test;
  localparam int unsigned TIMEOUT_LEAST = 24'h800000;
  localparam int unsigned TIMEOUT_MOST = 24'hA00000;
  localparam time FULL_TIME_LIMIT = 60ms;

  `uvm_component_utils(adapter_full_timeout_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(FULL_TIME_LIMIT);
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return $urandom_range(TIMEOUT_MOST, TIMEOUT_LEAST);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_timeout_sequence stimulus;
    if (!$cast(stimulus, super.create_sequence()))
      `uvm_fatal("stimulus", "no adapter_timeout_sequence")
    stimulus.is_long = 1;
    return stimulus;
  endfunction
endclass

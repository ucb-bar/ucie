// Enters Active repeatedly with free-running clocks, which either die
// requested, so that earlier words are still in transmission when RDI enters
// Active. All data has to arrive, as in retrain_test
class running_clock_test extends retrain_test;
  `uvm_component_utils(running_clock_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.requests_running_clock = 1;
    cfg.remote.requests_running_clock = 1;
  endfunction
endclass

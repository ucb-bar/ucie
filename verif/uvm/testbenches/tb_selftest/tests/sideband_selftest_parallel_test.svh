// Sends the random traffic of both dies over a parallel bus, as complete
// packets. Checks that all packets arrive unchanged
class sideband_selftest_parallel_test extends sideband_selftest_random_test;
  `uvm_component_utils(sideband_selftest_parallel_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    left_cfg.transport = SidebandTransportParallel;
    right_cfg.transport = SidebandTransportParallel;
  endfunction
endclass

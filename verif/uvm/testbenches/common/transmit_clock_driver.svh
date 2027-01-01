// Runs and stops the PHY's transmit clock for a design with a separate one. The
// clock may stop when it isn't needed, with a single edge after that, and
// during a reset
class transmit_clock_driver extends receive_clock_driver;
  `uvm_component_utils(transmit_clock_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);

    // Clock has to run again after each pause, which takes at least one
    // edge
    running.set_range(1, 40);
    running.vary();
  endfunction

  protected virtual function void let_run(bit runs);
    clock_reset_vif.transmit_clock_runs = runs;
  endfunction

  protected virtual task wait_clocks(int unsigned clocks);
    repeat (clocks) @(posedge clock_reset_vif.transmit_clock_source);
  endtask
endclass

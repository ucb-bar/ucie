// pl_trdy is high for a single clock directly after pl_stallreq falls, which
// often ends before lp_stallack falls
class adapter_early_ready_test extends adapter_short_ready_test;
  localparam int unsigned EARLY_PERCENT = 90;

  // In ps. pl_trdy lasts one clock of the data, and lp_stallack falls a few
  // clocks of the control side after pl_stallreq. So with a slower data clock
  // it is always down before pl_trdy is. adapter_short_ready_test keeps the
  // slow clocks
  localparam int unsigned HALF_PERIOD_SLOWEST = 800;

  `uvm_component_utils(adapter_early_ready_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void draw_data_clocks(data_clock_plan clocks);
    super.draw_data_clocks(clocks);
    if (clocks.transmit_period > 2ps * HALF_PERIOD_SLOWEST)
      clocks.transmit_period =
          2ps * $urandom_range(HALF_PERIOD_SLOWEST, HALF_PERIOD_MOST);
  endfunction

  protected virtual function int unsigned early_percent();
    return EARLY_PERCENT;
  endfunction
endclass

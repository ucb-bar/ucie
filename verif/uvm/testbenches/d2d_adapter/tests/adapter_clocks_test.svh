// Random traffic with three clocks of similar periods and no fixed phase
class adapter_clocks_test extends adapter_random_test;
  // In ps, compared with 500 for the other clock
  localparam int unsigned HALF_PERIOD_LEAST = 350;
  localparam int unsigned HALF_PERIOD_MOST = 700;

  `uvm_component_utils(adapter_clocks_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_separate_clocks(adapter_design_s built);
    return 1;
  endfunction

  protected virtual function void draw_data_clocks(data_clock_plan clocks);
    super.draw_data_clocks(clocks);
    clocks.transmit_period =
        2ps * $urandom_range(HALF_PERIOD_MOST, HALF_PERIOD_LEAST);
    clocks.receive_period =
        2ps * $urandom_range(HALF_PERIOD_MOST, HALF_PERIOD_LEAST);
  endfunction
endclass

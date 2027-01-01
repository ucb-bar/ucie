// Bursts with a whole number of idle groups between them, in both directions.
// The clock runs exactly for the postamble, on both sides
class even_idle_test extends burst_mode_test;
  // Postamble and one group with a parked clock
  localparam int unsigned SHORTEST_IDLE = HALF_RATE_POSTAMBLE + GROUP_UI;
  localparam int unsigned SHORTEST_PERCENT = 50;

  `uvm_component_utils(even_idle_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.extra_postamble_groups = 0;
    cfg.remote.requests_running_clock = 0;
    cfg.requests_running_clock = 0;
  endfunction

  protected virtual function void shape_idle(pattern_settings settings);
    if (happens(SHORTEST_PERCENT)) settings.idle_ui = SHORTEST_IDLE;
    settings.idle_ui -= settings.idle_ui % GROUP_UI;
    if (settings.idle_ui == 0) settings.idle_ui = GROUP_UI;
  endfunction
endclass

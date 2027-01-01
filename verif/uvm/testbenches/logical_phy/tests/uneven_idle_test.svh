// Bursts whose idle time isn't a whole number of groups. With this idle time
// the clock never stops before the last burst
class uneven_idle_test extends burst_mode_test;
  `uvm_component_utils(uneven_idle_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.requests_running_clock = 0;
    cfg.remote.requests_running_clock = 0;
  endfunction

  protected virtual function void shape_idle(pattern_settings settings);
    if (settings.idle_ui % GROUP_UI == 0)
      settings.idle_ui += 16'($urandom_range(GROUP_UI - 1, 1));
  endfunction
endclass

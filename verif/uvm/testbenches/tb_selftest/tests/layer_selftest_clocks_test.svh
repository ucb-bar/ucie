// Gives each data direction a separate clock, from slightly faster than the
// main one to the slowest of a PHY, and asynchronous to it
class layer_selftest_clocks_test
    #(type agent_t = int, type config_t = int) extends
    layer_selftest_test #(agent_t, config_t);
  localparam int unsigned HALF_PERIOD_LEAST = 350;
  localparam int unsigned HALF_PERIOD_NEAR = 700;
  localparam int unsigned HALF_PERIOD_MOST = 3200;
  localparam realtime CONTROL_PERIOD = 1ns;

  `uvm_component_param_utils(layer_selftest_clocks_test #(agent_t, config_t))

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    realtime transmit_half = choose_half_period();
    super.configure();
    if (!has_own_clocks()) return;
    upper_cfg.has_separate_clocks = 1;
    lower_cfg.has_separate_clocks = 1;
    clock_reset_vif.separate_clocks(transmit_half, choose_half_period());

    // Upper Layer deasserts lp_irdy with an edge of its data clock, and a
    // lower layer must not be in Reset before that edge
    if (lower_cfg.link_down_time < 2 * transmit_half + CONTROL_PERIOD)
      lower_cfg.link_down_time = 2 * transmit_half + CONTROL_PERIOD;
  endfunction

  protected virtual function bit has_own_clocks();
    return 1;
  endfunction

  local function realtime choose_half_period();
    int unsigned slowest = $urandom_range(1) ? HALF_PERIOD_NEAR
                                             : HALF_PERIOD_MOST;
    return $urandom_range(slowest, HALF_PERIOD_LEAST) * 1ps;
  endfunction
endclass

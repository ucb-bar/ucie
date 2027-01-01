// Link at each rate of either die, with a gated or free-running clock, at
// half or quarter rate
class every_rate_test extends link_up_test;
  localparam int unsigned RATES = 6;
  localparam int unsigned CLOCK_CHOICES = 4;

  protected data_rate_e expected_rate;
  protected link_width_s expected_width;

  `uvm_component_utils(every_rate_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    remote_choices drawn = cfg.remote;
    data_rate_e maximum_rate = cfg.maximum_rate;
    bit requests_quarter_rate = cfg.requests_quarter_rate;
    data_rate_e remote_rate = drawn.maximum_rate;
    bit remote_requests_quarter_rate = drawn.requests_quarter_rate;
    bit remote_requests_running_clock = drawn.requests_running_clock;
    int unsigned aggregate_percent = drawn.aggregate_percent;
    bit [15:0] error_threshold = drawn.error_threshold;
    super.adjust_config();
    draw_termination();
    draw_threshold();
    drawn.aggregate_percent = aggregate_percent;
    drawn.error_threshold = error_threshold;
    cfg.maximum_rate = maximum_rate;
    cfg.requests_quarter_rate = requests_quarter_rate;
    drawn.maximum_rate = remote_rate;
    drawn.requests_quarter_rate = remote_requests_quarter_rate;
    drawn.requests_running_clock = remote_requests_running_clock;
    if (get_type_name() inside {"every_rate_test", "retrain_test",
                                "framing_error_test", "recalibration_test",
                                "wake_up_test"})
      walk_links();
    cfg.post_randomize();
  endfunction

  // Seed selects the rate and the clocks, and 24 consecutive seeds cover
  // all combinations. Only the two highest rates allow a choice of the clock
  // phases
  local function void walk_links();
    int unsigned seed = $get_initial_random_seed();
    data_rate_e common = data_rate_e'(seed % RATES + 32'(DataRate4Gt));
    data_rate_e other = data_rate_e'($urandom_range(32'(DataRate32Gt),
                                                    32'(common)));
    bit [1:0] quarters = common == DataRate24Gt ? 2'b11 :
                         get_type_name() == "retrain_test" ? 2'b10 : 2'b01;
    bit is_local_lower_half = $urandom_range(1);
    cfg.maximum_rate = is_local_lower_half ? common : other;
    cfg.remote.maximum_rate = is_local_lower_half ? other : common;
    {cfg.requests_running_clock, cfg.remote.requests_running_clock} =
        2'(seed / RATES % CLOCK_CHOICES);
    {cfg.requests_quarter_rate, cfg.remote.requests_quarter_rate} =
        common >= DataRate24Gt ? quarters : 2'b00;
  endfunction

  virtual task run_stimulus();
    predict_link();
    super.run_stimulus();
    check_link();
  endtask

  protected virtual function void predict_link();
    expected_rate = common_rate();
    expected_width.transmit = full_map();
    expected_width.receive = full_map();
  endfunction

  protected virtual function void check_link();
    remote_link_status status = env.remote.status;
    if (status.rate != expected_rate)
      `uvm_error("link_rate", $sformatf("expected %s, actual %s",
                                        expected_rate.name(),
                                        status.rate.name()))
    if (status.transmit_map != expected_width.transmit ||
        status.receive_map != expected_width.receive)
      `uvm_error("link_width_summary", $sformatf(
          "expected to the design %s and from it %s, actual %s and %s",
          expected_width.transmit.name(), expected_width.receive.name(),
          status.transmit_map.name(), status.receive_map.name()))
  endfunction

  protected function bit is_x8();
    return cfg.offers_x8() || cfg.remote.is_x8;
  endfunction

  protected function lane_map_e full_map();
    return is_x8() ? LaneMapLowerHalf : LaneMapAll;
  endfunction

  protected function data_rate_e common_rate();
    return cfg.maximum_rate < cfg.remote.maximum_rate ?
           cfg.maximum_rate : cfg.remote.maximum_rate;
  endfunction
endclass

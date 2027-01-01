// x8 link of either die, reversed Lane order, and Lanes that fail in one
// half of the module. The link has to come up on the working Lanes
class width_test extends every_rate_test;
  localparam int unsigned X8_PERCENT = 25;
  localparam int unsigned FAULTY_PERCENT = 50;

  localparam int unsigned HALVES = 2;
  localparam int unsigned REVERSED_CHOICES = 4;

  // Both interpretations of the rule result in the same width
  localparam bit FOLLOWS_IN_THE_END = 1;

  // Lanes that fail in the direction to the remote and in the direction from it
  protected lane_set_t local_failing_lanes;
  protected lane_set_t remote_failing;

  `uvm_component_utils(width_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.is_x8 = happens(X8_PERCENT);
    cfg.remote.is_x8 = happens(X8_PERCENT);
    cfg.remote.names_x8_as_all = $urandom_range(1);
    if (walks_halves()) walk_rates();
  endfunction

  local function void walk_rates();
    data_rate_e common = data_rate_e'(choice() % RATES + 32'(DataRate4Gt));
    data_rate_e other = data_rate_e'($urandom_range(32'(DataRate32Gt),
                                                    32'(common)));
    bit is_local_lower_half = $urandom_range(1);
    cfg.is_x8 = 0;
    cfg.remote.is_x8 = 0;
    cfg.maximum_rate = is_local_lower_half ? common : other;
    cfg.remote.maximum_rate = is_local_lower_half ? other : common;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    choose_failing_lanes();
    set_up_wires(env.to_remote.faults, local_failing_lanes);
    set_up_wires(env.from_remote.faults, remote_failing);
    super.run_stimulus();
  endtask

  local function int unsigned choice();
    return $get_initial_random_seed();
  endfunction

  // With sixteen Lanes, 24 consecutive seeds cover each pair of halves at each
  // rate and in each Lane order. The tests derived from this one select them
  // randomly
  local function bit walks_halves();
    return get_type_name() == "width_test";
  endfunction

  protected function int unsigned module_lanes();
    return is_x8() ? HALF_LANES : DATA_LANES;
  endfunction

  protected virtual function void choose_failing_lanes();
    if (walks_halves()) begin
      local_failing_lanes = draw_lanes_in_half(choice() / RATES % HALVES);
      remote_failing =
          draw_lanes_in_half(choice() / RATES / HALVES % HALVES);
      return;
    end
    if (happens(FAULTY_PERCENT)) local_failing_lanes = draw_lanes_in_one_half();
    if (happens(FAULTY_PERCENT)) remote_failing = draw_lanes_in_one_half();
  endfunction

  // Complete half would leave no majority to determine the Lane order
  protected function lane_set_t draw_lanes_in_one_half();
    return draw_lanes_in_half($urandom_range(1));
  endfunction

  protected function lane_set_t draw_lanes_in_half(int unsigned which);
    int unsigned half = module_lanes() / 2;
    int unsigned first = which * half;
    lane_set_t lanes = '0;
    repeat ($urandom_range(half - 1, 1))
      lanes[first + $urandom_range(half - 1)] = 1;
    return lanes;
  endfunction

  protected virtual function void set_up_wires(channel_faults faults,
                                               lane_set_t failing);
    faults.module_lanes = module_lanes();
    faults.is_reversed = $urandom_range(1);
    if (walks_halves()) begin
      bit [1:0] reversal = 2'(choice() % RATES % REVERSED_CHOICES);
      faults.is_reversed = reversal[faults == env.to_remote.faults];
    end
    randcase
      1: faults.broken.data = failing;
      1: faults.stuck_low.data = failing;
      1: faults.stuck_high.data = failing;
    endcase
    `uvm_info("lane_levels", $sformatf("reversed %0d failing %04h from %s",
                                 faults.is_reversed, failing,
                                 faults.fails_from.name()), UVM_LOW)
  endfunction

  // Die whose own Lanes are all good uses the width of the other die
  protected virtual function void predict_link();
    super.predict_link();
    expected_width = settle_width(
        map_of_working_lanes(~remote_failing, full_map(), is_x8()),
        map_of_working_lanes(~local_failing_lanes, full_map(), is_x8()), full_map(),
        FOLLOWS_IN_THE_END);
  endfunction
endclass

// Lanes that work at 4 GT/s and fail from some higher rate on. The link has to
// disable the failing half, or reduce the rate until all Lanes work
class degrade_test extends width_test;
  localparam int unsigned BOTH_HALVES_PERCENT = 40;

  // 1 if the link disables Lanes and keeps its rate
  static bit keeps_rate;

  `uvm_component_utils(degrade_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();

    // Faults occur only above the lowest rate, so the link needs a higher
    // maximum rate
    if (cfg.maximum_rate == DataRate4Gt) cfg.maximum_rate = DataRate16Gt;
    if (cfg.remote.maximum_rate == DataRate4Gt)
      cfg.remote.maximum_rate = DataRate32Gt;
  endfunction

  protected virtual function void choose_failing_lanes();
    local_failing_lanes = draw_lanes_in_one_half();
    remote_failing = draw_lanes_in_one_half();
    if (happens(BOTH_HALVES_PERCENT)) local_failing_lanes |= draw_lanes_in_one_half();
    if (happens(BOTH_HALVES_PERCENT))
      remote_failing |= draw_lanes_in_one_half();
    env.to_remote.faults.fails_from = draw_rate();
    env.from_remote.faults.fails_from = draw_rate();
  endfunction

  local function data_rate_e draw_rate();
    return data_rate_e'($urandom_range(32'(DataRate32Gt), 32'(DataRate8Gt)));
  endfunction

  // A lower rate has priority over a narrower link, and either change restarts
  // the test of the link
  protected virtual function void predict_link();
    lane_map_e local_side;
    lane_map_e remote;
    expected_rate = common_rate();
    expected_width.transmit = full_map();
    expected_width.receive = full_map();
    forever begin
      local_side = working_map(env.to_remote.faults, local_failing_lanes,
                        expected_width.receive);
      remote = working_map(env.from_remote.faults, remote_failing,
                           expected_width.transmit);
      if (local_side == LaneMapNone || remote == LaneMapNone)
        expected_rate = data_rate_e'(expected_rate - 1);
      else if (local_side != expected_width.receive ||
               remote != expected_width.transmit)
        expected_width = settle_width(remote, local_side, full_map(),
                                      FOLLOWS_IN_THE_END);
      else break;
    end
    keeps_rate = expected_rate == common_rate();
  endfunction

  local function lane_map_e working_map(channel_faults faults,
                                        lane_set_t failing,
                                        lane_map_e in_use);
    lane_set_t now = expected_rate >= faults.fails_from ? failing : '0;
    return map_of_working_lanes(~now, in_use, is_x8());
  endfunction
endclass

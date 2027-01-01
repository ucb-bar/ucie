// Data with many zero bytes, and words with Valid low between their parts, on
// each set of Lanes on which the design can receive. The scoreboard compares
// each byte, so a byte from a wrong Lane or a wrong part of the word is
// detected
class zero_data_test extends width_test;
  localparam int unsigned WIDTHS = 5;
  localparam int unsigned ZERO_PERCENT = 40;
  localparam int unsigned SPLIT_PERCENT = 50;
  localparam int unsigned EXCHANGES = 4;

  typedef enum int {
    FailingLanesNone, FailingLanesLowerHalf, FailingLanesUpperHalf,
    FailingLanesLowerQuarter, FailingLanesSecondQuarter
  } failing_lanes_e;

  local failing_lanes_e fail;

  `uvm_component_utils(zero_data_test)

  covergroup widths with function sample(lane_map_e to_design);
    option.per_instance = 1;
    option.comment = "RXDOM-DATA, zero data on each set of Lanes";
    lanes: coverpoint to_design {
      bins maps[] = {LaneMapAll, LaneMapLowerHalf, LaneMapUpperHalf,
                     LaneMapLowerQuarter, LaneMapSecondQuarter};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    widths = new();
  endfunction

  // Five consecutive seeds cover each set of Lanes
  protected virtual function void adjust_config();
    super.adjust_config();
    fail = failing_lanes_e'($get_initial_random_seed() % WIDTHS);
    cfg.is_x8 = fail inside {FailingLanesLowerQuarter,
                             FailingLanesSecondQuarter};
    cfg.remote.is_x8 = 0;
    cfg.remote.zero_byte_percent = ZERO_PERCENT;
    cfg.remote.split_word_percent = SPLIT_PERCENT;
  endfunction

  protected virtual function void choose_failing_lanes();
    if (fail == FailingLanesNone) return;
    remote_failing = draw_lanes_in_half(
        fail inside {FailingLanesUpperHalf, FailingLanesSecondQuarter});
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EXCHANGES) exchange_data();
    widths.sample(env.remote.status.transmit_map);
  endtask
endclass

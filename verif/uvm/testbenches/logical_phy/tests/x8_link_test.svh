// Module of eight Lanes, offered by either die or by both, whose packages may
// be reversed. Some Lanes of one half fail in one or both directions, from the
// start on or only at the full rate. The link carries data on the remaining
// four
class x8_link_test extends width_test;
  localparam int unsigned OFFERS = 3;

  // Seed selects where the Lanes fail, which halves fail and the order of
  // the Lanes. The first COMBINATIONS seeds of each turn cover all of these
  // together
  localparam int unsigned PLACES = 2;
  localparam int unsigned COMBINATIONS = PLACES * HALVES * REVERSED_CHOICES;
  localparam int unsigned SEEDS_IN_TURN = 24;

  // Sufficient to use each of the four words that eight Lanes need for 64 bytes
  localparam int unsigned EXCHANGES = 2;

  typedef enum int {X8LossInRepairMb, X8LossInRepair} x8_loss_state_e;
  typedef enum int {X8LossDirectionTransmit, X8LossDirectionReceive,
      X8LossDirectionBoth} x8_loss_direction_e;

  local x8_loss_state_e place;
  local x8_loss_direction_e direction;

  `uvm_component_utils(x8_link_test)

  covergroup modules with function sample(x8_loss_state_e place, x8_loss_direction_e way,
                                          bit [1:0] offers,
                                          lane_map_e to_design,
                                          lane_map_e from_design,
                                          bit [1:0] reversed,
                                          bit takes_x8_as_degraded);
    option.per_instance = 1;
    option.comment = "MBI-WIDTH-01, MBI-RMB-05, MBTRAIN-30, four Lanes";
    narrows_in: coverpoint place;
    fails: coverpoint way;
    offered_by: coverpoint offers {bins sides[] = {[1:3]};}
    width_to_design: coverpoint to_design {
      bins maps[] = {LaneMapLowerQuarter, LaneMapSecondQuarter};
    }
    width_from_design: coverpoint from_design {
      bins maps[] = {LaneMapLowerQuarter, LaneMapSecondQuarter};
    }
    in_reverse: coverpoint reversed;
    literal: coverpoint takes_x8_as_degraded;
    literal_and_fails: cross literal, fails, narrows_in;
    to_design_in: cross width_to_design, in_reverse, narrows_in;
    from_design_in: cross width_from_design, in_reverse, narrows_in;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    modules = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    place = x8_loss_state_e'(turn() % PLACES);
    direction = turn() < COMBINATIONS ? X8LossDirectionBoth :
                                        x8_loss_direction_e'($urandom_range(2));
    {cfg.is_x8, cfg.remote.is_x8} = 2'($urandom_range(OFFERS, 1));
    cfg.remote.takes_x8_as_degraded = $urandom_range(1);
    if (place == X8LossInRepairMb) return;

    // Lanes fail only at a rate above that of the first repair
    if (cfg.maximum_rate == DataRate4Gt) cfg.maximum_rate = DataRate8Gt;
    if (cfg.remote.maximum_rate == DataRate4Gt)
      cfg.remote.maximum_rate = DataRate8Gt;
  endfunction

  local function int unsigned turn();
    return $get_initial_random_seed() % SEEDS_IN_TURN;
  endfunction

  protected virtual function void choose_failing_lanes();
    int unsigned half = turn() / PLACES / REVERSED_CHOICES % HALVES;
    if (direction != X8LossDirectionReceive) local_failing_lanes = draw_lanes_in_half(half);
    if (direction != X8LossDirectionTransmit)
      remote_failing = draw_lanes_in_half((half + turn() % PLACES) % HALVES);
  endfunction

  protected virtual function void set_up_wires(channel_faults faults,
                                               lane_set_t failing);
    int unsigned reversal = turn() / PLACES % REVERSED_CHOICES;
    super.set_up_wires(faults, failing);
    faults.is_reversed = faults == env.to_remote.faults ? reversal[0] :
                                                          reversal[1];
    if (place == X8LossInRepair) faults.fails_from = common_rate();
    `uvm_info("x8_link", $sformatf("%s %s, reversed %0d, failing %04h",
        place.name(), direction.name(), faults.is_reversed, failing), UVM_LOW)
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EXCHANGES) exchange_data();
    modules.sample(place, direction, {cfg.is_x8, cfg.remote.is_x8},
                   env.remote.status.transmit_map,
                   env.remote.status.receive_map,
                   {env.from_remote.faults.is_reversed,
                    env.to_remote.faults.is_reversed},
                   cfg.remote.takes_x8_as_degraded);
  endtask
endclass

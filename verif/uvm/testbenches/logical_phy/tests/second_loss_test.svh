// Link reduces its width because of failing Lanes, and then Lanes of the
// other half fail too, before the following test. In MBINIT no width is left,
// so the training ends. In MBTRAIN the next lower rate follows, at which all of
// these Lanes work
class second_loss_test extends width_test;
  localparam int unsigned PLACES = 2;
  localparam int unsigned WAYS = 2;

  typedef enum int {SecondLossInRepairMb, SecondLossInRepair} second_loss_state_e;

  local second_loss_state_e place;
  local bit is_from_remote;
  local lane_set_t second;
  local int unsigned losses_seen;

  `uvm_component_utils(second_loss_test)

  covergroup losses with function sample(second_loss_state_e place, bit is_from_remote,
                                         bit is_x8, bit is_upper_first);
    option.per_instance = 1;
    option.comment = "MBI-RMB-07, MBTRAIN-30, both halves one after the other";
    narrows_in: coverpoint place;
    way: coverpoint is_from_remote;
    module_is_x8: coverpoint is_x8;
    first_half: coverpoint is_upper_first;
    all: cross narrows_in, way, module_is_x8, first_half;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    losses = new();
  endfunction

  // Sixteen consecutive seeds cover all combinations
  local function int unsigned seed();
    return $get_initial_random_seed();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    place = second_loss_state_e'(seed() % PLACES);
    is_from_remote = seed() / PLACES % WAYS == 1;
    cfg.may_fail_trainings = place == SecondLossInRepairMb;
    {cfg.is_x8, cfg.remote.is_x8} = seed() / PLACES / WAYS % 2 == 0 ? 2'b00 :
                                    2'($urandom_range(3, 1));
    if (cfg.maximum_rate == DataRate4Gt) cfg.maximum_rate = DataRate8Gt;
    if (cfg.remote.maximum_rate == DataRate4Gt)
      cfg.remote.maximum_rate = DataRate12Gt;
  endfunction

  protected virtual function void choose_failing_lanes();
    int unsigned half = seed() / PLACES / WAYS / 2 % HALVES;
    if (is_from_remote) remote_failing = draw_lanes_in_half(half);
    else local_failing_lanes = draw_lanes_in_half(half);
    second = draw_lanes_in_half(1 - half);
    losses.sample(place, is_from_remote, is_x8(), half == 1);
    `uvm_info("messages_lost", $sformatf("%s, %s the remote, first %04h then %04h",
        place.name(), is_from_remote ? "from" : "to",
        local_failing_lanes | remote_failing, second), UVM_LOW)
  endfunction

  protected virtual function void set_up_wires(channel_faults faults,
                                               lane_set_t failing);
    super.set_up_wires(faults, failing);
    if (place == SecondLossInRepair) faults.fails_from = common_rate();
  endfunction

  protected virtual function void predict_link();
    super.predict_link();
    if (place == SecondLossInRepair) expected_rate = data_rate_e'(expected_rate - 1);
    else begin
      expected_width.transmit = full_map();
      expected_width.receive = full_map();
    end
  endfunction

  virtual task run_stimulus();
    fork
      drop_second_half();
    join_none
    super.run_stimulus();
    if (losses_seen == 0)
      `uvm_error("second_lane_loss", "expected a narrower link first, actual none")
    if (env.training_ends.trainings_failed != 32'(place == SecondLossInRepairMb))
      `uvm_error("second_loss_outcome", $sformatf(
          "expected %0d trainings to end because no width is left, actual %0d",
          place == SecondLossInRepairMb, env.training_ends.trainings_failed))
  endtask

  local task drop_second_half();
    channel_faults faults = is_from_remote ? env.from_remote.faults :
                                             env.to_remote.faults;
    lane_map_e full = full_map();
    wait (env.remote.status.state ==
          (place == SecondLossInRepairMb ? StateMbInitRepairMb : StateMbTrainRepair));
    wait (env.remote.status.receive_map != full ||
          env.remote.status.transmit_map != full);
    faults.broken.data |= second;
    losses_seen++;
    if (place == SecondLossInRepair) return;
    wait (env.remote.status.state == StateReset);
    faults.broken.data = '0;
    faults.stuck_low.data = '0;
    faults.stuck_high.data = '0;
  endtask
endclass

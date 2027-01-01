// Lanes fail in the direction to the design, and software masks them there.
// "Lane mask: Indicated the Lanes to mask during Rx comparison", so they have
// to be reported as good and the link keeps its width. They fail after data has
// crossed the link, and a Retrain and a training from RESET follow. Data can't
// cross any more, so none is sent
class masked_dead_lane_test extends masked_lanes_test;
  local lane_set_t constant_lanes;

  `uvm_component_utils(masked_dead_lane_test)

  covergroup lanes with function sample(lane_set_t constant_lanes, data_rate_e from);
    option.per_instance = 1;
    option.comment = "masked Lanes that are dead";
    amount: coverpoint $countones(constant_lanes) {bins amounts[] = {[1:7]};}
    lower_half: coverpoint constant_lanes[HALF_LANES-1:0] != 0;
    fails_from: coverpoint from {bins rates[] = {[DataRate4Gt:DataRate32Gt]};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    lanes = new();
  endfunction

  // Failing half of the Lanes would leave no majority for the Lane order
  protected virtual function void choose_failing_lanes();
    do constant_lanes = draw_lanes_in_one_half() & cfg.masked_lanes; while (constant_lanes == 0);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();

    // At least one Lane is masked, and at least one isn't
    cfg.masked_lanes[0] = 1;
    cfg.masked_lanes[1] = 0;
  endfunction

  // All Lanes are good at first
  protected virtual function void set_up_wires(channel_faults faults,
                                               lane_set_t failing);
    super.set_up_wires(faults, '0);
  endfunction

  local function void fail_lanes();
    data_rate_e from = data_rate_e'($urandom_range(32'(expected_rate),
                                                   32'(DataRate4Gt)));

    // MBINIT detects only Lanes that fail at its rate
    if ($urandom_range(1)) from = DataRate4Gt;
    super.set_up_wires(env.from_remote.faults, constant_lanes);
    env.from_remote.faults.fails_from = from;
    counted_errors::is_masked_lane_constant = 1;
    `uvm_info("failed_lanes", $sformatf("%04h of the masked %04h from %s", constant_lanes,
        cfg.masked_lanes, from.name()), UVM_LOW)
    lanes.sample(constant_lanes, from);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    fail_lanes();
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    bring_up_link();
    check_link();

    // Local Adapter causes this end
    env.training_ends.may_fail_trainings = 1;
    end_link();
    env.training_ends.may_fail_trainings = 0;
    bring_up_link();
    check_link();
  endtask
endclass

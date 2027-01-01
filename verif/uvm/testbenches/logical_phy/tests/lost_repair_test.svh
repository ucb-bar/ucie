// Software reduces the width of the link, and in the next REPAIR the remote has
// no width left. REPAIR follows directly from the next Retrain, or from
// LINKSPEED once Lanes of the active half fail too. "If a Degrade not possible
// encoding is sent or received in the {MBTRAIN.REPAIR apply degrade req}
// sideband message, the UCIe Module must exit to TRAINERROR". That repair
// results in no width, so the width and its initiator stay unchanged until
// RESET. The remote may respond late to the design's {TRAINERROR Entry req}
class lost_repair_test extends software_repair_test;
  localparam int unsigned EPISODES = 4;

  // In percent of the time limit of the response
  localparam int unsigned SLOW_LEAST = 20;
  localparam int unsigned SLOW_MOST = 80;
  localparam int unsigned PERCENT = 100;

  // Code for half of the module's Lanes. Four Lanes have no code
  localparam logic [2:0] HALF_WIDTH_CODE =
      logical_phy_config::IS_X8_MODULE ? 3'b000 : 3'b001;

  typedef enum int {RepairEntryFromPhyRetrain, RepairEntryFromLinkSpeed} repair_entry_e;

  local int unsigned ends_judged;

  `uvm_component_utils(lost_repair_test)

  covergroup lost_repairs with function sample(repair_entry_e way, int unsigned lane,
                                               bit is_slow);
    option.per_instance = 1;
    option.comment = "a REPAIR without a width after one that software requested";
    half: coverpoint lane {
      bins lower = {[0:HALF_LANES-1]};
      bins upper = {[HALF_LANES:DATA_LANES-1]};
    }
    from_state: coverpoint way;
    slow_end: coverpoint is_slow;
    both: cross half, from_state;
    ends: cross from_state, slow_end;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    lost_repairs = new();
  endfunction

  // Four Lanes have no separate code for software, so for an x8 module the
  // reported width is less precise
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.is_x8 = 0;
    cfg.remote.is_x8 = 0;
    cfg.may_fail_trainings = 1;
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    fork
      begin
        fork
          clear_busy();
        join_none
        start_training();
        for (int unsigned i = 0; i < EPISODES; i++) begin
          bring_up_link();
          predict_link();
          check_link();
          drop_repair_message(repair_entry_e'(i % 2), i / 2 % 2 == 1);
        end
        bring_up_link();
        predict_link();
        check_link();
        exchange_data();
        disable fork;
      end
    join
    if (ends_judged != EPISODES)
      `uvm_error("width_held_until_end", $sformatf(
          "expected %0d ends in REPAIR, actual %0d", EPISODES, ends_judged))
  endtask

  local task drop_repair_message(repair_entry_e way, bit is_slow);
    int unsigned lane = $urandom_range(cfg.module_lanes() - 1);
    lost_repairs.sample(way, lane, is_slow);
    cfg.remote.extra_end_delay = !is_slow ? 0 :
        env.remote.residency_limit * $urandom_range(SLOW_MOST, SLOW_LEAST) /
        PERCENT;
    @(control_vif.cb);
    request_repair(lane);
    retrain_for(lane, .remote_may_join(0));
    cfg.remote.keeps_old_width_in_repair = way == RepairEntryFromPhyRetrain;
    if ($urandom_range(1)) env.remote.request_retrain();
    else fork
      request_local_retrain();
    join_none
    if (way == RepairEntryFromLinkSpeed) begin
      wait (env.remote.status.state == StateMbTrainLinkSpeed);
      cfg.remote.keeps_old_width_in_repair = 1;
      env.from_remote.faults.broken.data = lanes_of(expected_width.transmit);
    end
    wait (env.remote.status.state == StateMbTrainRepair);
    cfg.remote.keeps_old_width_in_repair = 0;
    judge_to_end(way);
    wait (env.remote.status.state == StateReset);
    cfg.remote.extra_end_delay = 0;
    env.from_remote.faults.broken.data = '0;
  endtask

  local task judge_to_end(repair_entry_e way);
    logic [2:0] width = control_vif.link_width;
    bit has_failed;
    if (width !== HALF_WIDTH_CODE || control_vif.is_width_requested !== 1)
      `uvm_error("width_held_until_end", $sformatf(
          "%s expected 0b%b that software chose, actual 0b%b, 0b%b",
          way.name(), HALF_WIDTH_CODE, width, control_vif.is_width_requested))
    while (control_vif.cb.link_state !== RESET_CODE) begin
      if (!has_failed && (control_vif.cb.link_width !== width ||
                          control_vif.cb.is_width_requested !== 1)) begin
        has_failed = 1;
        `uvm_error("width_held_until_end", $sformatf(
            "%s expected 0b%b that software chose, actual 0b%b, 0b%b in state %0d",
            way.name(), width, control_vif.cb.link_width, control_vif.cb.is_width_requested,
            control_vif.cb.link_state))
      end
      @(control_vif.cb);
    end
    ends_judged++;
  endtask
endclass

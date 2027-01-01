// Remote breaks one message of an exchange that doesn't occur in an
// error-free training. These are the exits of LINKSPEED for a repair, a lower
// rate or another PHYRETRAIN, requested by either die, and the start of a sweep
// by the remote. Each occurs once per run
class speed_exit_fault_test extends message_fault_test;
  typedef enum int {LinkSpeedRemoteErrors, LinkSpeedLocalErrors, LinkSpeedRemoteChange,
                LinkSpeedLocalChange, LinkSpeedNoErrors, LinkSpeedRemoteSweep} linkspeed_outcome_e;

  typedef struct {
    sideband_msg_e message;
    linkspeed_outcome_e           reason;
    bit                fails_in_both_halves;
  } case_s;

  localparam case_s CASES[13] = '{
      '{SidebandMsgMbTrainLinkSpeedDoneReq, LinkSpeedNoErrors, 0},
      '{SidebandMsgMbTrainLinkSpeedDoneResp, LinkSpeedNoErrors, 0},
      '{SidebandMsgMbTrainLinkSpeedErrorReq, LinkSpeedRemoteErrors, 0},
      '{SidebandMsgMbTrainLinkSpeedErrorResp, LinkSpeedLocalErrors, 0},
      '{SidebandMsgMbTrainLinkSpeedExitToRepairReq, LinkSpeedRemoteErrors, 0},
      '{SidebandMsgMbTrainLinkSpeedExitToRepairResp, LinkSpeedLocalErrors, 0},
      '{SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq, LinkSpeedRemoteErrors, 1},
      '{SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeResp, LinkSpeedLocalErrors, 1},
      '{SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq, LinkSpeedRemoteChange, 0},
      '{SidebandMsgMbTrainLinkSpeedExitToPhyRetrainResp, LinkSpeedLocalChange, 0},
      '{SidebandMsgStartTxInitDToCEyeSweepReq, LinkSpeedRemoteSweep, 0},
      '{SidebandMsgStartRxInitDToCEyeSweepReq, LinkSpeedRemoteSweep, 0},
      '{SidebandMsgMbTrainDataTrainVrefStartResp, LinkSpeedNoErrors, 0}};

  // The only injected fault of the remote in this test. The remote drops its
  // response to the design's request for PHYRETRAIN and informs no checker, so
  // the design's report of the following start request has no excuse
  local bit drops_answer_without_report;

  `uvm_component_utils(speed_exit_fault_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Failing Lane has to work at the rate at which the training starts
  protected virtual function void adjust_config();
    super.adjust_config();
    drops_answer_without_report =
        injected_fault::name() == "answer_lost_untold";
    cfg.maximum_rate = DataRate16Gt;
    cfg.remote.maximum_rate = DataRate32Gt;
    cfg.remote.repair_percent = 0;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    case_s left[$];
    foreach (CASES[i]) left.push_back(CASES[i]);
    left.shuffle();
    prepare_faults();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    exchange_data();
    foreach (left[i]) run_case(left[i]);
  endtask

  local task run_case(case_s wanted);
    int unsigned failed_before;
    bit needs_retrain = wanted.reason inside {LinkSpeedRemoteChange,
                                              LinkSpeedLocalChange};
    if (!needs_retrain) end_link();
    prepare(wanted);
    spoiler.leaves_end_unanswered = $urandom_range(1);
    catcher.start_fault();
    failed_before = env.training_ends.trainings_failed;
    spoiler.is_unreported = drops_answer_without_report && wanted.reason == LinkSpeedLocalChange;
    spoiler.aim(spoiler.is_unreported ? MessageFaultLost : draw_message_fault(),
                state_of(wanted.message), wanted.message);
    fork
      begin
        fork
          give_way(wanted.reason);
        join_none
        if (needs_retrain) retrain_link();
        bring_up_link();
        disable fork;
      end
    join
    judge_episode(env.training_ends.trainings_failed - failed_before);
    spoiler.disarm();
    end_reason();

    // Data crosses with fewer Lanes or a lower rate, and then on a link with
    // all Lanes
    if (!spoiler.has_open_outcome()) exchange_data();
    take_link_down();
    bring_up_link();
    exchange_data();
  endtask

  local function void prepare(case_s wanted);
    case (wanted.reason)
      LinkSpeedRemoteErrors:
        break_lanes(env.from_remote.faults, wanted.fails_in_both_halves);
      LinkSpeedLocalErrors:
        break_lanes(env.to_remote.faults, wanted.fails_in_both_halves);
      LinkSpeedRemoteChange: cfg.remote.chained_retrain_percent = PERCENT;
      LinkSpeedRemoteSweep:  cfg.remote.sweep_percent = PERCENT;
      default:               ;
    endcase
  endfunction

  local function void break_lanes(channel_faults faults, bit both_halves);
    int unsigned half = $urandom_range(1);
    int unsigned half_lanes = cfg.module_lanes() / 2;
    faults.fails_from = DataRate16Gt;
    faults.broken.data = '0;
    faults.broken.data[half * half_lanes + $urandom_range(half_lanes - 1)] = 1;
    if (both_halves)
      faults.broken.data[(1 - half) * half_lanes +
                         $urandom_range(half_lanes - 1)] = 1;
  endfunction

  // One more PHYRETRAIN is sufficient, and with more of them the link would
  // never come up
  local task give_way(linkspeed_outcome_e reason);
    if (reason == LinkSpeedLocalChange) begin
      wait (env.remote.status.state == StatePhyRetrain);
      wait (env.remote.status.state == StateMbTrainRxClkCal);
      control_vif.cb.has_runtime_change <= 1;
    end
    @(spoiler.struck);
    if (spoiler.is_unreported)
      `uvm_info("fault_injected", "answer_lost_untold struck", UVM_LOW)
    if (reason == LinkSpeedRemoteChange) cfg.remote.chained_retrain_percent = 0;
    if (reason != LinkSpeedLocalChange) wait (0);
    wait (env.remote.status.state inside {StatePhyRetrain, StateTrainError, StateReset});
    control_vif.cb.has_runtime_change <= 0;
    wait (0);
  endtask

  local function void end_reason();
    env.from_remote.faults.broken = '0;
    env.to_remote.faults.broken = '0;
    cfg.remote.chained_retrain_percent = 0;
    cfg.remote.sweep_percent = 0;
    spoiler.is_unreported = 0;
    control_vif.cb.has_runtime_change <= 0;
  endfunction

  // Fault that belongs to another position and a loss of power don't affect
  // the selected message
  local function message_fault_e draw_message_fault();
    message_fault_e fault;
    if (!std::randomize(fault) with {
          !(fault inside {MessageFaultPowerLoss, MessageFaultOutOfOrder,
              MessageFaultUndefinedValue});})
      `uvm_fatal("randomize_failed", "fault")
    return fault;
  endfunction

  local function training_state_e state_of(sideband_msg_e message);
    training_state_e of_receiver[] = '{
        StateMbTrainValVref, StateMbTrainDataVref, StateMbTrainValTrainVref,
        StateMbTrainDataTrainVref, StateMbTrainRxDeskew};
    training_state_e of_transmitter[] = '{
        StateMbTrainValTrainCenter, StateMbTrainDataTrainCenter1,
        StateMbTrainDataTrainCenter2};
    case (message)
      SidebandMsgStartTxInitDToCEyeSweepReq:
        return of_transmitter[$urandom_range(2)];
      SidebandMsgStartRxInitDToCEyeSweepReq:
        return of_receiver[$urandom_range(4)];
      SidebandMsgMbTrainDataTrainVrefStartResp: return StateMbTrainDataTrainVref;
      default: return StateMbTrainLinkSpeed;
    endcase
  endfunction
endclass

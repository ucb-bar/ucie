// Local side ends the link, from each state of a training and from Active.
// The Adapter requests LinkError, LinkReset or Disabled, or software starts a
// training while one is already running. The link comes up again each time. A
// request for a power state has no effect, because this die doesn't support
// any, and the link can still end while the Adapter holds that request
class adapter_exit_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 10;
  localparam int unsigned PAUSE_NS_MOST = 600;
  localparam int unsigned PERCENT = 100;

  // Shorter than the fastest Retrain
  localparam int unsigned RESTART_NS_MOST = 3000;

  // Cycles for which the Adapter may hold a refused request. The spec defines
  // no time for this, and the range exceeds the data exchange and the exit that
  // follow
  localparam int unsigned HELD_LEAST = 6000;
  localparam int unsigned HELD_MOST = 8000;
  localparam int unsigned HELD_PERCENT = 75;

  // Two exchanges with the slowest responses of the remote
  localparam realtime LONGEST_END = 3us;

  typedef enum int {
    AdapterExitLinkError, AdapterExitSoftware, AdapterExitLinkReset, AdapterExitDisabled,
        AdapterExitRefusedL1, AdapterExitRefusedL2
  } adapter_exit_e;

  // Events that end Active.PMNAK other than the local Adapter's request for
  // Active
  typedef enum int {
    PmnakEndActiveReq, PmnakEndLocalLinkError, PmnakEndRemoteRetrain, PmnakEndRemoteLinkReset,
        PmnakEndRemoteDisabled
  } pmnak_end_e;

  // Seed selects them in turn, once for each of the two cases, so that ten
  // consecutive seeds cover all of them
  localparam training_state_e STATES[] = '{
      StateReset, StateSbInit, StateMbInitParam, StateMbInitCal, StateMbInitRepairClk,
      StateMbInitRepairVal, StateMbInitReversalMb, StateMbInitRepairMb, StateMbTrainValVref,
      StateMbTrainDataVref, StateMbTrainSpeedIdle, StateMbTrainTxSelfCal,
      StateMbTrainRxClkCal, StateMbTrainValTrainCenter, StateMbTrainValTrainVref,
      StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref, StateMbTrainRxDeskew,
      StateMbTrainDataTrainCenter2, StateMbTrainLinkSpeed, StateMbTrainRepair, StateLinkInit,
      StatePhyRetrain};

  local int unsigned restarts_judged;

  `uvm_component_utils(adapter_exit_test)

  covergroup exits with function sample(adapter_exit_e way, training_state_e left);
    option.per_instance = 1;
    option.comment = "LTSM-02, RDI exits that the local side requests";
    asked: coverpoint way;
    state: coverpoint left {
      bins training[] = {[StateReset:StateLinkInit]};
      bins link[] = {StateActive, StatePhyRetrain};
    }
    both: cross asked, state {
      // The Adapter requests these only while the link is up
      ignore_bins needs_link = !binsof(state) intersect {StateActive} &&
          !binsof(asked) intersect {AdapterExitLinkError, AdapterExitSoftware};

      // In RESET the same bit is an ordinary Start
      ignore_bins starts = binsof(state) intersect {StateReset} &&
          binsof(asked) intersect {AdapterExitSoftware};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    exits = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      if (i % 2 == 0)
        end_training($get_initial_random_seed() * EPISODES / 2 + i / 2);
      else if ($urandom_range(1)) end_active();
      else request_sleep();
      bring_up_link();
      exchange_data();
    end
    restart_retrain();
    bring_up_link();
    exchange_data();
  endtask

  // Software writes Start at a random time in a Retrain
  local task restart_retrain();
    if ($urandom_range(1)) env.remote.request_retrain();
    else fork
      request_local_retrain();
    join_none
    wait (rdi_vif.pl_state_sts === StatusRetrain);
    #($urandom_range(RESTART_NS_MOST) * 1ns);
    leave(AdapterExitSoftware);
  endtask

  // Remote starts the training on its own. LINKINIT follows only once the
  // local Adapter requests the link
  local task end_training(int unsigned turn);
    training_state_e state = STATES[turn % STATES.size()];
    adapter_exit_e way = state != StateReset && turn / STATES.size() % 2 == 1 ?
                AdapterExitSoftware : AdapterExitLinkError;
    fork
      begin
        fork
          if (state == StatePhyRetrain) env.remote.request_retrain();
          else if (state == StateMbTrainRepair) request_repair();
          else begin
            end_link();
            if (state != StateReset) request_active();
          end
          wait (env.remote.status.state == state);
        join_any
        wait (env.remote.status.state == state);
        #($urandom_range(PAUSE_NS_MOST) * 1ns);
        leave(way);
        wait fork;
      end
    join
    cfg.remote.repair_percent = 0;
  endtask

  // Repair disables Lanes, so it requires a link with all Lanes
  local task request_repair();
    end_link();
    bring_up_link();
    cfg.remote.repair_percent = PERCENT;
    env.remote.request_retrain();
  endtask

  // This recalibration is interrupted, so its result isn't checked
  local task request_active();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    active.goal = RequestActive;
    active.start(env.adapter.sequencer);
  endtask

  local task leave(adapter_exit_e way);
    int unsigned ended_before = env.training_ends.links_ended;
    bit is_in_retrain = rdi_vif.pl_state_sts === StatusRetrain;
    `uvm_info("rdi_exit", $sformatf("%s in %s", way.name(),
                                env.remote.status.state.name()), UVM_LOW)
    exits.sample(way, training_state_e'(control_vif.training_step));
    if (way != AdapterExitSoftware) take_link_down();
    else begin
      start_training();
      if (is_in_retrain) judge_restart(ended_before);
    end
  endtask

  // "If the Link is actively retraining", its status still reports that it is
  // up. Then "the Link will go through full training through Link Down state",
  // while a first training ignores a second Start. The spec defines no time for
  // this, so the time is a limit of the testbench
  local task judge_restart(int unsigned ended_before);
    fork
      begin
        fork
          wait (env.training_ends.links_ended > ended_before);
          #(LONGEST_END);
        join_any
        disable fork;
      end
    join
    restarts_judged++;
    if (env.training_ends.links_ended == ended_before)
      `uvm_error("start_ends_retrain", $sformatf(
          "expected the link to end within %0t, actual still there",
          LONGEST_END))
  endtask

  local task end_active();
    adapter_exit_e way = adapter_exit_e'($urandom_range(AdapterExitDisabled));
    int unsigned ended_before = env.training_ends.links_ended;
    case (way)
      AdapterExitLinkReset: change_to(way, RequestLinkReset, StatusLinkReset);
      AdapterExitDisabled:  change_to(way, RequestDisabled, StatusDisabled);
      default:              leave(way);
    endcase
    fork
      begin
        fork
          wait (env.training_ends.links_ended > ended_before);
          #(LONGEST_END);
        join_any
        disable fork;
      end
    join
    if (env.training_ends.links_ended == ended_before)
      `uvm_error("ends_without_delay", $sformatf(
          "expected the remote in TRAINERROR %0t after %s", LONGEST_END,
          way.name()))
  endtask

  // Remote's data continues, and so does the link
  local task request_sleep();
    int unsigned ended_before = env.training_ends.links_ended;
    if (happens(HELD_PERCENT))
      cfg.adapter.refusal_delay.set_range(HELD_LEAST, HELD_MOST);
    else cfg.adapter.refusal_delay.set_range(0, 0);
    if ($urandom_range(1))
      change_to(AdapterExitRefusedL1, RequestL1, StatusActivePmnak);
    else change_to(AdapterExitRefusedL2, RequestL2, StatusActivePmnak);
    env.remote.data_source.send_words(WORDS_FROM_REMOTE);
    wait_for_arrival();
    if (env.training_ends.links_ended != ended_before)
      `uvm_error("sleep_refused",
                 "expected the link to stay, actual TRAINERROR")
    end_refused_sleep();
  endtask

  // While the Adapter holds its refused request RDI is in Active.PMNAK
  local task end_refused_sleep();
    pmnak_end_e cause;
    training_state_e wanted = StateReset;
    if (!std::randomize(cause))
      `uvm_fatal("randomize_failed", "no legal value of cause")
    `uvm_info("pmnak_exit", cause.name(), UVM_LOW)
    case (cause)
      PmnakEndActiveReq: return;
      PmnakEndLocalLinkError: take_link_down();
      PmnakEndRemoteRetrain: begin
        wanted = StatePhyRetrain;
        env.remote.request_retrain();
      end
      PmnakEndRemoteLinkReset: env.remote.request_state(SidebandMsgLinkMgmtRdiReqLinkReset);
      default: env.remote.request_state(SidebandMsgLinkMgmtRdiReqDisable);
    endcase
    fork
      begin
        fork
          wait (env.remote.status.state == wanted);
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
    if (env.remote.status.state != wanted)
      `uvm_error("pmnak_exits", $sformatf("expected %s after %s, actual %s",
                                         wanted.name(), cause.name(),
                                         env.remote.status.state.name()))
  endtask

  local task change_to(adapter_exit_e way, state_request_e goal, state_status_e wanted);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    bit is_over;
    `uvm_info("rdi_exit", $sformatf("%s in %s", way.name(),
                                env.remote.status.state.name()), UVM_LOW)
    exits.sample(way, training_state_e'(control_vif.training_step));
    change.goal = goal;
    fork
      begin
        fork
          begin
            change.start(env.adapter.sequencer);
            is_over = 1;
          end
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
    if (!is_over)
      `uvm_fatal("exit_as_requested", $sformatf(
          "expected %s, actual still %s", wanted.name(),
          state_status_e'(rdi_vif.pl_state_sts)))
    if (change.final_status != wanted)
      `uvm_error("exit_as_requested", $sformatf("expected %s, actual %s",
                                            wanted.name(),
                                            change.final_status.name()))
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("training_restarts", $sformatf("%0d in a Retrain", restarts_judged),
              UVM_LOW)
  endfunction
endclass

// Local die gets a Domain Reset during one of the short handshakes, which a
// reset at a random time in a state rarely hits. These are SBINIT, the tests in
// a training, the end of LINKSPEED with a failing Lane, the stall of the local
// Adapter, a refused power state, a recalibration with the link up, the
// responses that lead to Active, the first message in which RDI has left
// Active, and the design's request to end the link
class reset_in_flow_test extends domain_reset_test;
  // Each flow occurs once per round. The seed and the round select the message
  // to wait for, so that five consecutive seeds cover each of them
  localparam int unsigned FLOWS = 15;
  localparam int unsigned ROUNDS = 2;
  localparam int unsigned FLOWS_IN_ALL = FLOWS * ROUNDS;
  localparam int unsigned MESSAGES_MOST = 5;

  // Shorter than a message with data and its response
  localparam int unsigned WAIT_NS_MOST = 300;
  localparam realtime LONGEST_FLOW = 200us;

  // Less than the shortest SBINIT
  localparam int unsigned SBINIT_NS_MOST = 1000;

  // Around the time in which the design evaluates a step of the remote's sweep
  // and continues or ends it
  localparam int unsigned DECISION_NS_LEAST = 10;
  localparam int unsigned DECISION_NS_MOST = 22;

  // Shorter than a message, and long enough for a reaction on RDI
  localparam int unsigned IN_MESSAGE_NS_LEAST = 10;
  localparam int unsigned IN_MESSAGE_NS_MOST = 70;

  // Longer than the two resets are apart, so that no response to the design's
  // request to end the link comes before them
  localparam realtime END_ANSWER_HELD = 1200ns;

  localparam int unsigned TRACKING_CLOCKS_MOST = 400;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;

  // Number of cycles, longer than the time from the refusal to the reset
  localparam int unsigned REFUSAL_HELD = 2000;

  typedef enum int {ResetDuringStallReq, ResetDuringStallAck, ResetDuringStallRelease,
      ResetDuringRecalibration,
                ResetDuringRemoteSweep, ResetDuringPointTest, ResetDuringSoftwareStep,
                    ResetDuringPmnak, ResetDuringSbInit, ResetDuringLinkSpeedDecision,
                ResetDuringLocalSweep, ResetDuringFailedLinkSpeed, ResetDuringHandshake,
                ResetDuringStateEntry, ResetDuringTrainErrorReq} interrupted_flow_e;

  local interrupted_flow_e flows_left[$];
  local training_state_e step_wanted;

  `uvm_component_utils(reset_in_flow_test)

  covergroup flows with function sample(interrupted_flow_e flow, int unsigned messages);
    option.per_instance = 1;
    option.comment = "LTSM-01, Domain Reset within a handshake";
    handshake: coverpoint flow;
    after_messages: coverpoint messages {bins counts[] = {[1:MESSAGES_MOST]};}
    far_in: cross handshake, after_messages {
      ignore_bins first_only =
          binsof(handshake) intersect {ResetDuringLinkSpeedDecision, ResetDuringLocalSweep,
                                       ResetDuringFailedLinkSpeed,
                                       ResetDuringTrainErrorReq} &&
          !binsof(after_messages) intersect {1};
      ignore_bins two_at_most = binsof(handshake) intersect {ResetDuringHandshake} &&
          !binsof(after_messages) intersect {1, 2};
      ignore_bins no_messages = binsof(handshake) intersect {
          ResetDuringStallReq, ResetDuringStallAck, ResetDuringStallRelease, ResetDuringPmnak,
              ResetDuringSbInit,
          ResetDuringStateEntry};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    flows = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.sweep_percent = 50;
    cfg.remote.most_sweep_steps = 3;

    // Failing Lane has to work at the rate at which the training starts
    cfg.maximum_rate = DataRate16Gt;
    cfg.remote.maximum_rate = DataRate32Gt;
    cfg.adjusts_at_runtime = 1;
    cfg.remote.adjusts_at_runtime = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    stalled_adjustment_catcher catcher =
        stalled_adjustment_catcher::type_id::create("stalled_adjustments");
    catcher.recalibration = env.remote.recalibration;
    uvm_report_cb::add(null, catcher);
    control_vif.recal_enable = 1;
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    for (int unsigned i = 0; i < FLOWS_IN_ALL; i++) begin
      interrupted_flow_e flow = draw_flow();
      int unsigned round = i / FLOWS;
      int unsigned messages =
          flow inside {ResetDuringLinkSpeedDecision, ResetDuringLocalSweep,
              ResetDuringFailedLinkSpeed,
                       ResetDuringTrainErrorReq} ? 1 :
              ($get_initial_random_seed() * ROUNDS + round) % MESSAGES_MOST + 1;
      bit is_there;
      if (flow == ResetDuringHandshake) messages = round % 2 + 1;
      env.remote.choices.extra_end_delay =
          flow == ResetDuringTrainErrorReq ? END_ANSWER_HELD : 0;
      fork
        begin
          fork
            begin_flow(flow);
          join_none
          go_into(flow, messages, is_there);
          if (flow == ResetDuringHandshake && is_there)
            uvm_event_pool::get_global("reset_is_near").trigger();
          #(draw_wait(flow) * 1ns);
          if (is_there) flows.sample(flow, messages);
          reset_dies($urandom_range(1));
          wait fork;
        end
      join
      env.remote.choices.extra_end_delay = 0;
      env.to_remote.faults.broken = '0;
      env.from_remote.faults.broken = '0;
      env.tuner.runs_tests = 0;
      if ($urandom_range(1)) start_training();
      bring_up_link();
      exchange_data();
    end
  endtask

  local task begin_flow(interrupted_flow_e flow);
    case (flow)
      ResetDuringStallReq, ResetDuringStallAck,
          ResetDuringStallRelease: env.remote.request_retrain();
      ResetDuringRecalibration: calibrate();
      ResetDuringPmnak: request_sleep();
      ResetDuringStateEntry: leave_active();
      ResetDuringTrainErrorReq: end_training();
      default: begin
        end_link();
        env.tuner.runs_tests = flow == ResetDuringLocalSweep ||
                                 flow == ResetDuringRemoteSweep && $urandom_range(1);
        env.tuner.sweeps = 1;

        // Lane fails above the rate at which the training starts
        if (flow == ResetDuringFailedLinkSpeed)
          break_lane($urandom_range(1) ? env.to_remote.faults :
                                         env.from_remote.faults);
        request_active();
      end
    endcase
  endtask

  // With the link up the remote's Adapter would end it at the same time, and
  // the remote's request would arrive before its response to the design's
  // request
  local task end_training();
    end_link();
    fork
      request_active();
    join_none
    fork
      begin
        fork
          await_step();
          #(LONGEST_FLOW);
        join_any
        disable fork;
      end
    join
    take_link_down();
    wait fork;
  endtask

  // A later step is also accepted, because a training may skip the selected one
  local task await_step();
    wait (env.remote.status.state inside {[step_wanted:StateMbTrainLinkSpeed]});
  endtask

  local task leave_active();
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    if ($urandom_range(1)) begin
      env.remote.request_retrain();
      return;
    end
    randcase
      1: change.goal = RequestRetrain;
      1: change.goal = RequestLinkReset;
      1: change.goal = RequestDisabled;
    endcase
    change.start(env.adapter.sequencer);
  endtask

  local function void break_lane(channel_faults faults);
    faults.fails_from = DataRate8Gt;
    faults.broken.data[$urandom_range(HALF_LANES - 1)] = 1;
  endfunction

  // Adapter holds the refused request until after the reset
  local task request_sleep();
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    cfg.adapter.refusal_delay.set_range(REFUSAL_HELD, REFUSAL_HELD);
    change.goal = $urandom_range(1) ? RequestL1 : RequestL2;
    change.start(env.adapter.sequencer);
  endtask

  local task calibrate();
    @(control_vif.cb);
    control_vif.cb.recal_start <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_start <= 0;
    while (control_vif.cb.recal_is_tracking !== 1 && control_vif.reset === 0)
      @(control_vif.cb);
    repeat ($urandom_range(TRACKING_CLOCKS_MOST))
      if (control_vif.reset === 0) @(control_vif.cb);
    if (control_vif.reset !== 0) return;
    if (env.remote.status.has_runtime_adjustment() && $urandom_range(1)) begin
      control_vif.cb.recal_adjustment <= ADJUSTMENT_BITS'($urandom());
      control_vif.cb.recal_adjust <= 1;
      @(control_vif.cb);
      control_vif.cb.recal_adjust <= 0;
    end else begin
      control_vif.cb.recal_finish <= 1;
      @(control_vif.cb);
      control_vif.cb.recal_finish <= 0;
    end
  endtask

  // Some flows are shorter than requested, and a training may have no sweep
  local task go_into(interrupted_flow_e flow, int unsigned messages, output bit is_there);
    bit has_come;
    fork
      begin
        fork
          begin
            case (flow)
              ResetDuringStallReq:     @(posedge rdi_vif.pl_stallreq);
              ResetDuringStallAck:     @(posedge rdi_vif.lp_stallack);
              ResetDuringStallRelease: @(negedge rdi_vif.pl_stallreq);
              ResetDuringPmnak:
                wait (rdi_vif.pl_state_sts === StatusActivePmnak);
              ResetDuringStateEntry:
                wait (rdi_vif.pl_state_sts inside {
                          StatusRetrain, StatusLinkReset, StatusDisabled});
              ResetDuringHandshake:
                repeat (messages)
                  do @(sideband_cuts.has_message);
                  while (!begins(flow, sideband_cuts.last.message));
              ResetDuringSbInit: begin
                wait (control_vif.link_state === RESET_CODE);
                wait (control_vif.link_state === SBINIT_CODE);
              end
              default: begin
                if (flow == ResetDuringTrainErrorReq) await_step();
                do @(sideband_cuts.has_message);
                while (!begins(flow, sideband_cuts.last.message));
                repeat (messages - 1) @(sideband_cuts.has_message);
              end
            endcase
            has_come = 1;
          end
          #(LONGEST_FLOW);
        join_any
        disable fork;
      end
    join
    is_there = has_come;
  endtask

  local function bit begins(interrupted_flow_e flow, sideband_msg_e message);
    case (flow)
      ResetDuringRecalibration: return message == SidebandMsgRecalTrackPatternInitReq;
      ResetDuringRemoteSweep: return message inside {SidebandMsgStartTxInitDToCEyeSweepReq,
                                       SidebandMsgStartRxInitDToCEyeSweepReq};
      ResetDuringLinkSpeedDecision: return message == SidebandMsgRxInitDToCResultsResp &&
                          sideband_cuts.last.direction == SidebandDirectionFromRemote;
      ResetDuringLocalSweep: return message == SidebandMsgRxInitDToCResultsReq &&
                           sideband_cuts.last.direction == SidebandDirectionFromRemote;
      ResetDuringHandshake: return message inside {SidebandMsgLinkMgmtRdiReqActive,
                                           SidebandMsgLinkMgmtRdiRspActive} &&
                           sideband_cuts.last.direction == SidebandDirectionFromRemote;
      ResetDuringFailedLinkSpeed: return message == SidebandMsgMbTrainLinkSpeedErrorReq;
      ResetDuringTrainErrorReq: return message == SidebandMsgTrainErrorEntryReq &&
                             sideband_cuts.last.direction == SidebandDirectionToRemote;
      ResetDuringPointTest: return message inside {SidebandMsgStartTxInitDToCPointTestReq,
                                      SidebandMsgStartRxInitDToCPointTestReq};
      default: return env.remote.status.state == step_wanted;
    endcase
  endfunction

  local function int unsigned draw_wait(interrupted_flow_e flow);
    case (flow)
      ResetDuringSbInit:            return $urandom_range(SBINIT_NS_MOST);
      ResetDuringLinkSpeedDecision: return $urandom_range(DECISION_NS_MOST, DECISION_NS_LEAST);
      ResetDuringHandshake, ResetDuringStateEntry, ResetDuringTrainErrorReq:
        return $urandom_range(IN_MESSAGE_NS_MOST, IN_MESSAGE_NS_LEAST);
      default:     return $urandom_range(WAIT_NS_MOST);
    endcase
  endfunction

  local function interrupted_flow_e draw_flow();
    if (flows_left.size() == 0) begin
      interrupted_flow_e flow = flow.first();
      do begin
        flows_left.push_back(flow);
        flow = flow.next();
      end while (flow != flow.first());
      flows_left.shuffle();
    end
    step_wanted = training_state_e'($urandom_range(32'(StateMbTrainLinkSpeed),
                                                   32'(StateMbInitParam)));
    return flows_left.pop_front();
  endfunction
endclass

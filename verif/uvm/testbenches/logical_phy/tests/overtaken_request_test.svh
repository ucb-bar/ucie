// Local Adapter requests a power state or Active, and before the remote's
// response arrives another event ends that request. That event is another state
// that either Adapter requests, or the timeout of the response. The link comes
// up again each time, and a response to the old request never arrives
class overtaken_request_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 12;
  localparam int unsigned PAUSE_NS_MOST = 2000;
  localparam logic [3:0] LINKINIT_CODE = 4;
  localparam logic [3:0] ACTIVE_CODE = 5;

  typedef enum int {OvertakenReqL1, OvertakenReqL2, OvertakenReqActive} overtaken_req_e;
  typedef enum int {
    OvertakingEventRespTimeout, OvertakingEventLocalLinkError, OvertakingEventLocalLinkReset,
        OvertakingEventLocalDisabled, OvertakingEventRemoteLinkError,
    OvertakingEventRemoteRetrain, OvertakingEventRemoteLinkReset, OvertakingEventRemoteDisabled
  } overtaking_event_e;

  local sideband_cut_watch messages;
  protected exit_watch watch;

  // "All timeout values specified are minus 0% and plus 50%"
  localparam real LATEST_SHARE = 1.5;
  localparam int unsigned PATIENCE = 4;
  local realtime linkinit_at;
  local realtime request_time;
  local int unsigned exits_blocked;

  `uvm_component_utils(overtaken_request_test)

  covergroup races with function sample(overtaken_req_e request, overtaking_event_e winner);
    option.per_instance = 1;
    option.comment = "RDI requests that end before their response";
    asked: coverpoint request;
    ended_by: coverpoint winner;
    both: cross asked, ended_by {
      // Only a link that was up can be trained again
      ignore_bins no_link = binsof(asked) intersect {OvertakenReqActive} &&
                            binsof(ended_by) intersect {OvertakingEventRemoteRetrain};

      // Local Adapter has to wait for the result of its power state request
      ignore_bins waits = !binsof(asked) intersect {OvertakenReqActive} &&
          binsof(ended_by) intersect {OvertakingEventLocalLinkError, OvertakingEventLocalLinkReset,
                                      OvertakingEventLocalDisabled};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    races = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    messages = sideband_cut_watch::type_id::create("messages", this);
    watch = exit_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.sideband.packet_port.connect(messages.analysis_export);
    env.sideband.packet_port.connect(watch.packet_imp);
    env.adapter.event_port.connect(watch.event_imp);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    run_races();
  endtask

  protected virtual task run_races();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      overtaken_req_e request;
      overtaking_event_e winner;

      // Each run contains one exit of the local Adapter during the design's
      // request
      bit is_exit = i == 0 || i == 1 && $urandom_range(1);
      if (!std::randomize(request, winner) with {
        is_exit -> request == OvertakenReqActive &&
                   winner inside {OvertakingEventLocalLinkReset, OvertakingEventLocalDisabled};
        request == OvertakenReqActive -> winner != OvertakingEventRemoteRetrain;
        request != OvertakenReqActive ->
            !(winner inside {OvertakingEventLocalLinkError, OvertakingEventLocalLinkReset,
                OvertakingEventLocalDisabled});
      })
        `uvm_fatal("randomize_failed", "no legal value of request, winner")
      `uvm_info("request_race", $sformatf("%s, ended by %s", request.name(),
                                  winner.name()), UVM_LOW)
      is_exit = winner inside {OvertakingEventLocalLinkReset, OvertakingEventLocalDisabled};

      // Remote's own timeout would end the link as well
      if (is_exit) make_remote_wait(PATIENCE);
      overtake(request, winner);
      if (is_exit) make_remote_wait(1);
      races.sample(request, winner);
      if (is_exit) judge_blocked(winner);
      bring_up_link();
      exchange_data();
    end
  endtask

  protected task overtake(overtaken_req_e request, overtaking_event_e winner);
    if (request == OvertakenReqActive) end_link();
    hold_back(1);
    fork
      begin
        fork
          ask(request);
          if (request == OvertakenReqActive) begin
            wait (control_vif.link_state === LINKINIT_CODE);
            linkinit_at = $realtime;
          end
        join_none
        await_request(request);
        request_time = $realtime;
        watch.start_over();
        await_moment();
        end_by(winner);
        follow_up();
        wait (control_vif.link_state !== (request == OvertakenReqActive ?
                                      LINKINIT_CODE : ACTIVE_CODE));
        hold_back(0);
        wait fork;
      end
    join
  endtask

  local function void make_remote_wait(int unsigned factor);
    env.remote.set_time_limits(factor * limit_of(control_vif.state_timeout),
                               env.remote.residency_minimum);
  endfunction

  // Design's request for Active stays pending, so the request for the other
  // state can't be sent, and LinkError follows at the timeout. That is the
  // timeout of the state or of the request, whichever is first
  local function void judge_blocked(overtaking_event_e exit);
    realtime earliest = linkinit_at + limit_of(control_vif.state_timeout);
    realtime latest = linkinit_at +
                      LATEST_SHARE * limit_of(control_vif.state_timeout);
    realtime shown = watch.time_shown(StatusLinkError);
    realtime answer_due = request_time + limit_of(control_vif.handshake_timeout);
    if (answer_due < earliest) begin
      earliest = answer_due;
      latest = request_time + LATEST_SHARE * limit_of(control_vif.handshake_timeout);
    end
    exits_blocked++;
    `uvm_info("exit_blocked_by_stall", $sformatf(
        "%s, LinkError %0t after the earliest time", exit.name(),
        shown - earliest), UVM_LOW)
    if (shown < earliest || shown > latest)
      `uvm_error("blocked_exit_completes", $sformatf(
          "expected LinkError from %0t to %0t, actual %0t", earliest, latest,
          shown))
    if (watch.has_answered(SidebandMsgLinkMgmtRdiReqLinkReset) ||
        watch.has_answered(SidebandMsgLinkMgmtRdiReqDisable))
      `uvm_error("local_exit_waits",
          "expected no other request with Active open, actual one")
  endfunction

  local function realtime limit_of(int unsigned clocks);
    return clocks * logical_phy_config::CLOCK_PERIOD;
  endfunction

  protected function state_status_e status_of(overtaking_event_e exit);
    return exit == OvertakingEventLocalDisabled ? StatusDisabled : StatusLinkReset;
  endfunction

  protected function sideband_msg_e request_of(overtaking_event_e exit);
    return exit == OvertakingEventLocalDisabled ? SidebandMsgLinkMgmtRdiReqDisable :
                                  SidebandMsgLinkMgmtRdiReqLinkReset;
  endfunction

  protected virtual function void hold_back(bit is_held);
    env.remote.rdi.holds_answers = is_held;
  endfunction

  // Event that ends the link while the remote's response is missing
  protected virtual task follow_up();
  endtask

  protected virtual task await_moment();
    #(pause_ns() * 1ns);
  endtask

  protected virtual function int unsigned pause_ns();
    return $urandom_range(PAUSE_NS_MOST);
  endfunction

  local task ask(overtaken_req_e request);
    case (request)
      OvertakenReqL1: change_to(RequestL1);
      OvertakenReqL2: change_to(RequestL2);
      default:        change_to(RequestActive);
    endcase
  endtask

  local task change_to(state_request_e goal);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.start(env.adapter.sequencer);
  endtask

  local task await_request(overtaken_req_e request);
    sideband_msg_e wanted =
        request == OvertakenReqL1 ? SidebandMsgLinkMgmtRdiReqL1 :
        request == OvertakenReqL2 ? SidebandMsgLinkMgmtRdiReqL2 : SidebandMsgLinkMgmtRdiReqActive;
    do @(messages.has_message);
    while (messages.last.message != wanted ||
           messages.last.direction != SidebandDirectionToRemote);
  endtask

  protected task end_by(overtaking_event_e winner);
    case (winner)
      OvertakingEventRespTimeout:     ;
      OvertakingEventLocalLinkError:  take_link_down();
      OvertakingEventLocalLinkReset:  change_to(RequestLinkReset);
      OvertakingEventLocalDisabled:   change_to(RequestDisabled);
      OvertakingEventRemoteLinkError: env.remote.request_state(SidebandMsgLinkMgmtRdiReqLinkError);
      OvertakingEventRemoteRetrain:   env.remote.request_retrain();
      OvertakingEventRemoteLinkReset: env.remote.request_state(SidebandMsgLinkMgmtRdiReqLinkReset);
      default:                        env.remote.request_state(SidebandMsgLinkMgmtRdiReqDisable);
    endcase
  endtask
endclass

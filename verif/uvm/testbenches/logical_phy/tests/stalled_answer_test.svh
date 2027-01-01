class stalling_rdi_partner extends remote_rdi_partner;
  // Number of Stalls before the next response, and the time between them
  int unsigned stalls;
  realtime stall_gap;
  bit suppresses_answer;

  // 1 if the design doesn't receive the Stalls. Used only by an injected fault
  bit drops_stalls;

  int unsigned stalls_sent;
  realtime last_stall;
  local int unsigned stalls_planned[sideband_msg_e];

  `uvm_object_utils(stalling_rdi_partner)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void plan(sideband_msg_e message,
                                       bit [15:0] message_info = 0,
                                       bit [63:0] data = 0);
    if (stalls > 0 && message inside {
          SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspRetrain,
          SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable})
      plan_stalls(message);
    else super.plan(message, message_info, data);
  endfunction

  function void send_stall(sideband_msg_e message);
    stalls_planned[message]++;
    super.plan(message, MESSAGE_STALL);
  endfunction

  local function void plan_stalls(sideband_msg_e message);
    int unsigned planned_in = generation;
    int unsigned amount = stalls;
    stalls = 0;
    fork
      begin
        repeat (amount) begin
          #(stall_gap);
          if (generation != planned_in) break;
          if (drops_stalls) begin
            `uvm_info("fault_injected", "stall_ignored struck", UVM_LOW)
            last_stall = $realtime;
            continue;
          end
          send_stall(message);
        end
        #(stall_gap);
        if (generation == planned_in && !suppresses_answer) super.plan(message);
      end
    join_none
  endfunction

  // Stall doesn't count as the response
  virtual function void note_departure(sideband_msg_e message);
    if (stalls_planned.exists(message) && stalls_planned[message] > 0)
      stalls_planned[message]--;
    else super.note_departure(message);
  endfunction

  virtual function void observe(sideband_packet packet);
    if (!packet.is_stall()) super.observe(packet);
    else if (packet.direction == SidebandDirectionFromRemote) begin
      stalls_sent++;
      last_stall = $realtime;
    end
  endfunction
endclass

// Remote responds to an RDI request with a Stall, twice per time limit, for
// longer than that limit. "If a requester receives a response with a Stall
// encoding, it resets the timeout counter", so the design has to keep waiting
// and accept the final response. Without one the timeout occurs after the last
// Stall and not earlier
class stalled_answer_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam realtime LIMIT = SHORT_TIMEOUT * logical_phy_config::CLOCK_PERIOD;
  localparam int unsigned STALLS_LEAST = 2;
  localparam int unsigned STALLS_MOST = 4;
  localparam int unsigned STALLS_IN_LIMIT = 2;

  // Each timeout of the spec may take 1.5 times the nominal value
  localparam realtime LONGEST_WAIT = LIMIT * 1.5 + 5us;

  typedef enum int {StalledReqActive, StalledReqRetrain, StalledReqLinkReset,
      StalledReqDisabled} stalled_req_e;

  // First substate of a Retrain's training with a separate request on each
  // side. The remote delays its request
  localparam training_state_e SLOW_STATE = StateMbTrainValTrainCenter;
  localparam int unsigned HELD_PERCENT = 90;

  protected stalling_rdi_partner partner;

  `uvm_component_utils(stalled_answer_test)

  covergroup stalls with function sample(stalled_req_e way, int unsigned amount,
                                         bit is_answered);
    option.per_instance = 1;
    option.comment = "Stalls before a response on RDI, or in place of it";
    requested_rates: coverpoint way;
    how_many: coverpoint amount {
      bins amounts[] = {[STALLS_LEAST:STALLS_MOST]};
    }
    answered: coverpoint is_answered;
    both: cross requested_rates, answered;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    stalls = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    remote_rdi_partner::type_id::set_type_override(
        stalling_rdi_partner::get_type());
    super.build_phase(phase);
  endfunction

  virtual task run_stimulus();
    if (!$cast(partner, env.remote.rdi))
      `uvm_fatal("remote_partner", "the remote has another RDI")
    partner.drops_stalls = injected_fault::name() == "stall_ignored";
    partner.stall_gap = LIMIT / STALLS_IN_LIMIT;

    // Remote needs a longer time limit as well, because it causes the
    // Stalls
    env.remote.set_time_limits(STALLS_MOST * LIMIT,
                               env.remote.residency_minimum);
    super.run_stimulus();
    run_episodes();
  endtask

  protected virtual task run_episodes();
    for (stalled_req_e way = way.first(); ; way = way.next()) begin
      wait_out(way);
      if (way == way.last()) break;
    end
    drop_answer(StalledReqActive);
    drop_answer(stalled_req_e'($urandom_range(StalledReqDisabled, StalledReqLinkReset)));
    stall_in_training($urandom_range(1));
  endtask

  // Design completes the request in the end, and the link comes up again
  local task wait_out(stalled_req_e way);
    int unsigned failed_before;
    int unsigned stalls_wanted;
    realtime request_time;
    if (way == StalledReqActive) end_link();
    draw_stalls(way, 1);
    failed_before = env.training_ends.trainings_failed;
    stalls_wanted = partner.stalls_sent + partner.stalls;
    request_time = $realtime;
    if (way == StalledReqActive) bring_up_link();
    else start_request_of(way);

    // State has been reached, which is allowed only after the last Stall
    if (partner.stalls_sent != stalls_wanted)
      `uvm_error("stall_time_extended", $sformatf(
          "expected all Stalls before the state, actual %0d still pending",
          int'(stalls_wanted) - int'(partner.stalls_sent)))
    if (way != StalledReqActive) bring_up_link();
    if (env.training_ends.trainings_failed != failed_before)
      `uvm_error("stall_does_not_end_training", $sformatf(
          "expected Active after the Stalls, actual %0d trainings that failed",
          env.training_ends.trainings_failed - failed_before))
    if ($realtime - request_time < LIMIT)
      `uvm_error("stall_time_extended", $sformatf(
          "expected more than %0t with the Stalls, actual %0t", LIMIT,
          $realtime - request_time))
    exchange_data();
  endtask

  local function void draw_stalls(stalled_req_e way, bit is_answered,
                                  int unsigned most = STALLS_MOST);
    partner.stalls = $urandom_range(most, STALLS_LEAST);
    partner.suppresses_answer = !is_answered;
    stalls.sample(way, partner.stalls, is_answered);
    `uvm_info("link_error_episode", $sformatf("%s, %0d Stalls, response 0b%0b", way.name(),
                                   partner.stalls, is_answered), UVM_LOW)
  endfunction

  local task start_request_of(stalled_req_e way);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    state_status_e wanted;
    case (way)
      StalledReqRetrain:   {change.goal, wanted} = {RequestRetrain, StatusRetrain};
      StalledReqLinkReset: {change.goal, wanted} = {RequestLinkReset,
                                              StatusLinkReset};
      default:       {change.goal, wanted} = {RequestDisabled,
                                              StatusDisabled};
    endcase
    change.start(env.adapter.sequencer);
    if (change.final_status != wanted)
      `uvm_error("stall_leaves_req_pending", $sformatf(
          "expected %s after the Stalls, actual %s", wanted.name(),
          change.final_status.name()))
  endtask

  // Local Adapter requests an exit from a Retrain while the training is in
  // a long substate, because the remote delays its own request. A Stall also
  // restarts the time limit of the substate. With the fewest Stalls the remote
  // completes within the maximum time of the substate
  local task stall_in_training(bit is_disabled);
    stalled_req_e way = is_disabled ? StalledReqDisabled : StalledReqLinkReset;
    message_spoiler spoiler = env.remote.messages.spoiler;
    int unsigned failed_before;
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    spoiler.held_least = HELD_PERCENT;
    spoiler.held_most = HELD_PERCENT;
    spoiler.aim(MessageFaultDelayed, SLOW_STATE,
                SidebandMsgMbTrainValTrainCenterStartReq);
    @(spoiler.struck);
    failed_before = env.training_ends.trainings_failed;
    draw_stalls(way, 1, STALLS_LEAST);
    start_request_of(way);
    if (env.training_ends.trainings_failed != failed_before)
      `uvm_error("stall_does_not_end_training", $sformatf(
          "expected the training to wait, actual %0d that failed",
          env.training_ends.trainings_failed - failed_before))
    spoiler.disarm();
    bring_up_link();
    exchange_data();
  endtask

  // After the last Stall the design has the complete time limit again
  local task drop_answer(stalled_req_e way);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    realtime waited;
    if (way == StalledReqActive) end_link();
    draw_stalls(way, 0);
    case (way)
      StalledReqActive:    change.goal = RequestActive;
      StalledReqLinkReset: change.goal = RequestLinkReset;
      default:             change.goal = RequestDisabled;
    endcase
    partner.last_stall = 0;
    fork
      change.start(env.adapter.sequencer);
    join_none
    wait (partner.last_stall != 0);
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError);
          forever begin
            #(LONGEST_WAIT);
            if ($realtime - partner.last_stall >= LONGEST_WAIT) break;
          end
        join_any
        disable fork;
      end
    join
    waited = $realtime - partner.last_stall;
    if (rdi_vif.pl_state_sts !== StatusLinkError || waited < LIMIT)
      `uvm_error("stall_restarts_time", $sformatf(
          "expected LinkError %0t after the last Stall, actual %h after %0t",
          LIMIT, rdi_vif.pl_state_sts, waited))
    partner.suppresses_answer = 0;
    if (rdi_vif.pl_state_sts !== StatusLinkError) take_link_down();
    wait (env.remote.status.state == StateReset);
    bring_up_link();
    exchange_data();
  endtask
endclass

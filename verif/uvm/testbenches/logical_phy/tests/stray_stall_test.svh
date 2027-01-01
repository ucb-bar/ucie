// Stall extends the time only for the side that sent the request. The remote
// sends one for a request that the design never sent, or of another kind than
// the pending one, shortly before LINKINIT or a substate of MBTRAIN times out.
// The spec doesn't allow such a packet, so the remote has a fault here, and the
// training still has to end in time
class stray_stall_test extends stalled_answer_test;
  localparam int unsigned EPISODES = 4;
  localparam logic [3:0] LINKINIT_CODE = 4;

  // Late enough that a restarted timer would exceed the maximum of the spec
  localparam int unsigned PERCENT_LEAST = 70;
  localparam int unsigned PERCENT_MOST = 95;
  localparam realtime SLACK = 1us;

  typedef enum int {PendingLocalReqNone, PendingLocalReqActive,
      PendingLocalReqMbTrain} pending_local_req_e;

  localparam sideband_msg_e ALL_KINDS[] = '{
      SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspRetrain,
      SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable};

  localparam sideband_msg_e OTHER_KINDS[] = '{
      SidebandMsgLinkMgmtRdiRspRetrain, SidebandMsgLinkMgmtRdiRspLinkReset,
      SidebandMsgLinkMgmtRdiRspDisable};

  `uvm_component_utils(stray_stall_test)

  covergroup unexpected_messages with function sample(pending_local_req_e open,
                                         sideband_msg_e answer);
    option.per_instance = 1;
    option.comment = "a Stall that no request of the design waits for";
    asked: coverpoint open;
    stalled: coverpoint answer {
      bins kinds[] = {SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspRetrain,
                      SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable};
    }
    both: cross asked, stalled {
      // This response belongs to the pending request
      ignore_bins local_wait = binsof(asked) intersect {PendingLocalReqActive} &&
                           binsof(stalled) intersect {SidebandMsgLinkMgmtRdiRspActive};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    unexpected_messages = new();
  endfunction

  protected virtual task run_episodes();
    int unsigned seed = $get_initial_random_seed();
    expected_fault_catcher::allow("sideband_link_response_has_request",
                               "*actual ?LinkMgmt?RDI?Rsp?");
    for (int unsigned i = 0; i < EPISODES; i++) begin
      pending_local_req_e open = pending_local_req_e'(i % 2);
      int unsigned turn = seed + i / 2;
      send_unexpected_message(open, open == PendingLocalReqNone && turn % 4 == 3 ?
                 SidebandMsgLinkMgmtRdiRspActive : OTHER_KINDS[turn % 3]);
      bring_up_link();
      exchange_data();
    end
    unexpected_message_in_training(ALL_KINDS[seed % 4]);
    bring_up_link();
    exchange_data();
  endtask

  // Remote is silent in a Retrain, so only the timeout ends the substate
  local task unexpected_message_in_training(sideband_msg_e answer);
    message_spoiler spoiler = env.remote.messages.spoiler;
    int unsigned share = $urandom_range(PERCENT_MOST, PERCENT_LEAST);
    realtime release_time;
    unexpected_messages.sample(PendingLocalReqMbTrain, answer);
    `uvm_info("link_error_episode", $sformatf("IN_MBTRAIN, %s after %0d percent",
                                   answer.name(), share), UVM_LOW)
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    spoiler.aim(MessageFaultLost, SLOW_STATE, SidebandMsgMbTrainValTrainCenterStartReq);
    @(spoiler.struck);
    release_time = spoiler.state_start + share * LIMIT / 100;
    #(release_time - $realtime);
    partner.send_stall(answer);
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError);
          #(LONGEST_WAIT);
        join_any
        disable fork;
      end
    join
    judge_end(rdi_vif.pl_state_sts === StatusLinkError, spoiler.state_start);
    if (rdi_vif.pl_state_sts !== StatusLinkError) take_link_down();
    wait (env.remote.status.state == StateReset);
  endtask

  local function void judge_end(bit has_ended, realtime entered_at);
    realtime waited = $realtime - entered_at;
    if (!has_ended || waited < LIMIT - SLACK || waited > LIMIT * 1.5 + SLACK)
      `uvm_error("unexpected_stall_extends_no_timeout", $sformatf(
          "expected an end %0t after the state began, actual %0d at %0t",
          LIMIT, has_ended, waited))
  endfunction

  local task send_unexpected_message(pending_local_req_e open, sideband_msg_e answer);
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    int unsigned share = $urandom_range(PERCENT_MOST, PERCENT_LEAST);
    realtime entered_at;
    active.goal = RequestActive;
    end_link();
    leave_to_reset();
    start_training();
    wait (control_vif.link_state === LINKINIT_CODE);
    entered_at = $realtime;
    unexpected_messages.sample(open, answer);
    `uvm_info("link_error_episode", $sformatf("%s, %s after %0d percent", open.name(),
                                   answer.name(), share), UVM_LOW)
    partner.holds_answers = 1;
    if (open == PendingLocalReqActive) fork
      active.start(env.adapter.sequencer);
    join_none
    #(share * LIMIT / 100);
    env.remote.messages.spoiler.note_undefined_message();
    partner.send_stall(answer);
    fork
      begin
        fork
          wait (control_vif.link_state !== LINKINIT_CODE);
          #(LONGEST_WAIT);
        join_any
        disable fork;
      end
    join
    judge_end(control_vif.link_state !== LINKINIT_CODE, entered_at);
    if (control_vif.link_state === LINKINIT_CODE) take_link_down();
    wait (env.remote.status.state == StateReset);
    partner.holds_answers = 0;
  endtask
endclass

// The Protocol Layer requests LinkReset and replaces that with Disabled while
// the link is up. Both requests have the same message code, and the source must
// "only have one outstanding request" of one code, so the second one waits for
// the answer to the first. FDI then enters LinkReset and after that Disabled,
// with a stall of the PHY in between
//
// In other rounds the remote requests LinkReset while our request for Disabled
// has no answer yet
class adapter_overtaken_exit_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 24;
  localparam int unsigned STEP_MOST = 20;

  // Time in ns that RDI stays in Active, so that the stall ends there
  localparam int unsigned HOLD = 600;

  // Clocks by which the stall is to begin before FDI leaves
  localparam int unsigned AHEAD_MOST = 8;

  // Clocks from the start of the answer until FDI leaves, and from the command
  // until the stall. Both depend on the clock rates and are measured in the
  // earlier rounds
  localparam int FIRST_LEAVING = 13;
  localparam int FIRST_REACTION = 3;
  localparam int LEARNT_MOST = 60;

  // FDI often leaves in the clock after our second request has left. A Protocol
  // Layer that closes its receiver slowly leaves time for a stall in between
  localparam int unsigned SHUT_LEAST = 30;
  localparam int unsigned SHUT_MOST = 60;
  localparam int unsigned BEHIND_MOST = 10;

  // Clocks from the stall to the answer to our own request
  localparam int unsigned ANSWER_LEAST = 20;
  localparam int unsigned ANSWER_MOST = 60;

  // Clocks for which the Protocol Layer waits for Disabled, longer than any
  // reply of the remote takes
  localparam int unsigned PATIENCE = 2000;

  local int leaving = FIRST_LEAVING;
  local int reaction = FIRST_REACTION;

  local realtime granted_at;
  local realtime disabled_sent_at;
  local bit disabled_was_sent;
  local realtime stalled_at;
  local realtime left_at;

  `uvm_object_utils(adapter_overtaken_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("stall_between_grant_and_link_reset");
    situation_log::expect_one("stall_with_own_disabled_unanswered");
    situation_log::expect_one("stall_with_disabled_requested_after_grant");
    p_sequencer.partner.exit_hold_clocks = HOLD;
    repeat (ROUNDS) play_round("");
    finish_scene("stall_between_grant_and_link_reset");
    finish_scene("stall_with_disabled_requested_after_grant");
    finish_scene("stall_with_own_disabled_unanswered");
    p_sequencer.partner.exit_hold_clocks = 0;
    settle();
  endtask

  protected virtual task play_round(string scene);
    bit is_asked_by_remote = $urandom_range(3) == 0;
    bit shuts_slowly = $urandom_range(1);
    if (scene != "") begin
      is_asked_by_remote = scene == "stall_with_own_disabled_unanswered";
      shuts_slowly = scene == "stall_with_disabled_requested_after_grant";
    end
    settle();
    listen_anew();
    watch_exit();
    slow_phy(0);
    if (is_asked_by_remote) cross_requests();
    else if (shuts_slowly) take_over_slowly();
    else take_over(scene == "" ? $urandom_range(AHEAD_MOST, 1) : 1);
    hurry_phy();
    p_sequencer.partner.withholds.delete();
    wait (rdi_has_left);
    wait fork;
  endtask

  local task take_over(int unsigned ahead);
    realtime started_at, told_at;
    ask_twice();
    started_at = $realtime;
    fork
      hand_over(SidebandMsgLinkMgmtAdapter0RspLinkReset);
      note_requests();
      note_leaving();
      begin
        if (leaving > int'(ahead) + reaction)
          wait_clocks(leaving - ahead - reaction);
        told_at = $realtime;
        stall_for_nothing();
      end
    join
    note_scenes();
    learn(int'((left_at - started_at) / clock_period), leaving);
    learn(int'((stalled_at - told_at) / clock_period), reaction);
    give_up_on_disabled();
  endtask

  // This round isn't used to measure the usual time
  local task take_over_slowly();
    random_delay shutting = p_sequencer.fdi_sequencer.cfg.acknowledge_delay;
    int unsigned usual_least = shutting.minimum;
    int unsigned usual_most = shutting.maximum;
    ask_twice();
    shutting.set_range(SHUT_LEAST, SHUT_MOST);
    fork
      hand_over(SidebandMsgLinkMgmtAdapter0RspLinkReset);
      note_requests();
      note_leaving();
      begin
        wait (disabled_was_sent || fdi_has_left);
        wait_clocks($urandom_range(BEHIND_MOST));
        stall_for_nothing();
      end
    join
    shutting.set_range(usual_least, usual_most);
    note_scenes();
    give_up_on_disabled();
  endtask

  // LinkReset gets no answer until the Protocol Layer requests Disabled
  local task ask_twice();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    disabled_was_sent = 0;
    withhold(SidebandMsgLinkMgmtAdapter0RspLinkReset);
    ask_above(RequestLinkReset);
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqLinkReset);
    wait_clocks($urandom_range(STEP_MOST, 1));
    ask_above(RequestDisabled, 1);
    wait (fdi.request == RequestDisabled);
    wait_clocks($urandom_range(STEP_MOST, 1));
  endtask

  local function void note_scenes();
    if (granted_at < stalled_at && stalled_at < left_at)
      situation_log::note("stall_between_grant_and_link_reset");
    if (disabled_was_sent && disabled_sent_at < stalled_at &&
        stalled_at < left_at)
      situation_log::note("stall_with_disabled_requested_after_grant");
  endfunction

  // Adapter that stays in LinkReset is judged as it leaves. So the Protocol
  // Layer requests Active in the end, which is allowed in LinkReset
  local task give_up_on_disabled();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    repeat (PATIENCE) begin
      if (fdi.status != StatusLinkReset) return;
      wait_clocks(1);
    end
    ask_above(RequestActive, 1);
  endtask

  // Event that was missing or delayed in this round isn't used
  local function void learn(int seen, ref int known);
    if (seen inside {[1:LEARNT_MOST]}) known = seen;
  endfunction

  // Our second request only matters here while FDI is still up
  local task note_requests();
    wait_for_message(SidebandDirectionFromRemote, SidebandMsgLinkMgmtAdapter0RspLinkReset);
    granted_at = $realtime;
    while (!fdi_has_left && !disabled_was_sent) begin
      wait_clocks(1);
      disabled_was_sent = was_heard(SidebandDirectionToRemote,
                                    SidebandMsgLinkMgmtAdapter0ReqDisable);
      disabled_sent_at = $realtime;
    end
  endtask

  local task note_leaving();
    wait (fdi_has_left);
    left_at = $realtime;
  endtask

  local task stall_for_nothing();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_stall_sequence stall = layer_stall_sequence::type_id::create("stall");
    fork
      stall.start(p_sequencer.rdi_sequencer, this);
      begin
        wait (rdi.asks_for_stall || rdi_has_left);
        stalled_at = $realtime;
      end
    join
  endtask

  local task cross_requests();
    withhold(SidebandMsgLinkMgmtAdapter0RspDisable);
    ask_above(RequestDisabled);
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0ReqDisable);
    ask_remote(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
    wait_for_message(SidebandDirectionToRemote, SidebandMsgLinkMgmtAdapter0RspLinkReset);
    wait_clocks($urandom_range(STEP_MOST, 1));
    if (!fdi_has_left)
      situation_log::note("stall_with_own_disabled_unanswered");
    stall_for_nothing();
    wait_clocks($urandom_range(ANSWER_MOST, ANSWER_LEAST));
    if (!rdi_has_left) hand_over(SidebandMsgLinkMgmtAdapter0RspDisable);
  endtask
endclass

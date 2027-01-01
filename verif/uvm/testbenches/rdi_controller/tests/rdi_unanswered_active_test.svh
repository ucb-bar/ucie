// Remote never responds to our Req.Active and requests LinkReset or
// Disabled in its place. Its entry into TRAINERROR is slow, so our request
// reaches its time limit in the new state or before RDI has reached it. Neither
// that nor a late response is a failure. The remote may also send a Stall at
// the time limit, and the Adapter may request LinkError while the request is
// open
class rdi_unanswered_active_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned ROUNDS_EXTRA = 100;

  // Request arrives shortly before the time limit, and our response to it
  // waits for a full queue
  localparam int unsigned LEAD_LEAST = 8;
  localparam int unsigned LEAD_MOST = 120;
  localparam int unsigned WORD_CLOCKS_LEAST = 60;
  localparam int unsigned WORD_CLOCKS_MOST = 120;
  localparam int unsigned ANSWER_MOST = 4;

  // Remote's driver may add a gap before each message. A late response is
  // therefore sent early enough to arrive before our time limit
  localparam int unsigned SENDING_CLOCKS = 250;

  // Request this close to our time limit may arrive too late
  localparam int unsigned CROSSING_CLOCKS = 4;

  // From our time limit to the Stall, and from there to `lp_linkerror`
  localparam int unsigned STALL_MOST = 600;
  localparam int unsigned FAILURE_MOST = 400;

  // Both occur in the short time in which RDI is still in Retrain, as our
  // response to the remote waits for the queue
  localparam int unsigned QUICK_CLOCKS = 30;

  // From the request to the state, without the wait for the queue
  localparam realtime FOLLOW_LIMIT = 2us;

  `uvm_component_utils(rdi_unanswered_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    // Remote omits the response on purpose
    remote_cfg.remote_may_be_late = 1;
    remote_cfg.response_delay.set_range(0, ANSWER_MOST);
    queue_cfg.training_delay.set_range(WORD_CLOCKS_LEAST, WORD_CLOCKS_MOST);
  endfunction

  // The two dies need up to 1.5 times 8 ms to agree on TRAINERROR
  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);

    // Block may drop a Stall for a request that has ended
    env.refusals.has_unasked_stalls = 1;
    env.training.has_own_events = 0;
    env.training.is_loss_hidden = 1;
    env.training.trainerror_delay.set_range(handshake_timeout / 2,
                                            3 * handshake_timeout / 2);
  endfunction

  virtual task run_stimulus();
    mailbox #(sideband_packet) heard = env.m_remote_agent.sequencer.listen();
    situation_log::expect_one({"active_overdue_in_",
                               status_name(StatusLinkReset)});
    situation_log::expect_one({"active_overdue_in_",
                               status_name(StatusDisabled)});
    situation_log::expect_one({"active_overdue_in_",
                               status_name(StatusRetrain)});
    situation_log::expect_one({"active_overdue_in_", status_name(StatusReset)});
    situation_log::expect_one("late_answer_to_active");
    situation_log::expect_one("stall_after_the_time");
    situation_log::expect_one({"active_open_in_link_error_from_",
                               status_name(StatusRetrain)});
    situation_log::expect_one({"active_open_in_link_error_from_",
                               status_name(StatusLinkReset)});
    situation_log::expect_one({"active_open_in_link_error_from_",
                               status_name(StatusDisabled)});
    situation_log::expect_one({"active_open_in_link_error_from_",
                               status_name(StatusReset)});
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (ROUNDS) leave_unanswered(heard);

    // Injected fault may need a rare case
    repeat (ROUNDS_EXTRA) if (!was_injected()) leave_unanswered(heard);
    #DRAIN_TIME;
  endtask

  local task leave_unanswered(mailbox #(sideband_packet) heard);
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    ask_adapter_for($urandom_range(1) ? RequestRetrain : RequestLinkReset);
    partner.is_left_to_test = 1;
    fork
      ask_adapter_for(RequestActive);
      overtake_request(heard);
    join
  endtask

  local task overtake_request(mailbox #(sideband_packet) heard);
    bit is_for_disabled = $urandom_range(1);
    realtime over_at;
    bit may_fail;
    int unsigned scene = $urandom_range(3);
    wait_for_active_request(heard);
    over_at = $realtime + handshake_timeout * CLOCK_PERIOD;
    if ($urandom_range(1))
      #($urandom_range(handshake_timeout / 2) * CLOCK_PERIOD);
    else begin
      #((handshake_timeout - $urandom_range(LEAD_MOST, LEAD_LEAST)) *
        CLOCK_PERIOD);
      env.queue.add_words(sideband_queue_config::DEPTH);
    end
    partner.bring(is_for_disabled ? SidebandMsgLinkMgmtRdiReqDisable
                                  : SidebandMsgLinkMgmtRdiReqLinkReset);
    may_fail = scene >= 2 ||
               $realtime > over_at - CROSSING_CLOCKS * CLOCK_PERIOD;
    partner.is_left_to_test = 0;
    fork
      follow(is_for_disabled ? StatusDisabled : StatusLinkReset, may_fail);
      case (scene)
        1: answer_late(over_at);
        2: give_up($urandom_range(1) ? CROSSING_CLOCKS : FAILURE_MOST);
        3: stall_late(over_at);
        default: ;
      endcase
    join
  endtask

  local task wait_for_active_request(mailbox #(sideband_packet) heard);
    sideband_packet packet;
    while (heard.try_get(packet));
    do heard.get(packet);
    while (packet.direction != SidebandDirectionToRemote ||
           packet.message != SidebandMsgLinkMgmtRdiReqActive);
  endtask

  local task give_up(int unsigned clocks_most);
    layer_link_error_sequence failure =
        layer_link_error_sequence::type_id::create("failure");
    #($urandom_range(clocks_most) * CLOCK_PERIOD);
    failure.start(env.m_rdi_agent.sequencer);
  endtask

  local task stall_late(realtime over_at);
    bit is_quick = $urandom_range(1);
    sideband_stall_sequence response =
        sideband_stall_sequence::type_id::create("response");
    bit is_lost;
    wait_with_link(over_at - $realtime + $urandom_range(
        is_quick ? QUICK_CLOCKS : STALL_MOST, CROSSING_CLOCKS) *
        CLOCK_PERIOD, is_lost);
    if (is_lost) return;

    // Driver may add a delay, and the next training waits for the message
    env.training.waits_for_old_word = 1;
    response.message = SidebandMsgLinkMgmtRdiRspActive;
    response.start(env.m_remote_agent.sequencer);
    env.training.waits_for_old_word = 0;
    if (is_quick) give_up(QUICK_CLOCKS);
    else if ($urandom_range(1)) give_up(FAILURE_MOST);
  endtask

  // Also ends when the next training starts, as no request is left to answer
  // then
  local task wait_with_link(realtime delay, output bit is_lost);
    bit is_down;
    fork begin
      fork
        if (delay > 0) #delay;
        begin
          wait (env.training.phy_control_vif.sideband_is_down === 1);
          is_down = 1;
        end
      join_any
      disable fork;
    end join
    is_lost = is_down;
  endtask

  local task answer_late(realtime over_at);
    sideband_message_sequence response =
        sideband_message_sequence::type_id::create("response");
    int clocks_left = int'((over_at - $realtime) / CLOCK_PERIOD) -
                      SENDING_CLOCKS;
    bit is_lost;
    if (clocks_left <= 0) return;
    wait_with_link($urandom_range(clocks_left) * CLOCK_PERIOD, is_lost);
    if (is_lost) return;

    // Driver may add a delay, and the next training waits for the message
    env.training.waits_for_old_word = 1;
    response.message = SidebandMsgLinkMgmtRdiRspActive;
    response.start(env.m_remote_agent.sequencer);
    env.training.waits_for_old_word = 0;
  endtask

  // Request that arrives too late, or with a failure directly behind it, may
  // find RDI already changing to LinkError
  local task follow(state_status_e goal, bit may_fail);
    realtime limit = FOLLOW_LIMIT + queue_cfg.longest_wait() * CLOCK_PERIOD;
    fork begin
      fork
        env.m_rdi_agent.link.wait_for_status(goal);
        if (may_fail) env.m_rdi_agent.link.wait_for_status(StatusLinkError);
        else wait (0);
        begin
          #limit;
          `uvm_error("not_followed", $sformatf(
              "expected %s after the request of the remote, actual %s",
              status_name(goal), status_name(env.m_rdi_agent.link.status)))
        end
      join_any
      disable fork;
    end join
  endtask
endclass

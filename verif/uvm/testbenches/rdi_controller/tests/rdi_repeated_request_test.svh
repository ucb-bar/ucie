// The remote requests Active two to four times in a row and gets a response
// each time. PHY messages are ahead of the responses, so the later responses
// are still in the queue when the first one has left. The remote breaks the
// rule of one open request with this. RDI must still enter Active with the
// first response, and the next state change must work once all responses have
// been sent
class rdi_repeated_request_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned REPEATS_MOST = 3;
  localparam int unsigned WORDS_AHEAD_MOST = 2;

  // Each message takes as long as two to four packets on the wires
  localparam int unsigned LEAST_CLOCKS = 240;
  localparam int unsigned MOST_CLOCKS = 480;

  // RDI may not wait for a second response, and the Adapter's clock is already
  // running
  localparam realtime ACTIVE_LIMIT = LEAST_CLOCKS / 2 * CLOCK_PERIOD;

  // Spec gives no time for it. This is the shortest time limit for a
  // response
  localparam realtime FOLLOW_LIMIT = HANDSHAKE_TIMEOUT * CLOCK_PERIOD;

  // Second request is an error of the remote, so the responses to it have
  // no open request
  local expected_error_catcher remote_fault;

  localparam string REMOTE_FAULT = "sideband_link_one_link_request_open";

  local int unsigned answers_behind;

  // Injected fault ends the run as soon as it is detected
  local bit has_ended_early;

  local bit has_asked;

  // No further round is possible on a link that didn't follow
  local bit is_stuck;

  // Allows one message at a time, with at least the distance of two messages on
  // the wires
  local semaphore wires = new(1);
  local realtime last_departure;

  `uvm_component_utils(rdi_repeated_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    queue_cfg.leaving_delay.set_range(LEAST_CLOCKS, MOST_CLOCKS);
    queue_cfg.training_delay.set_range(LEAST_CLOCKS, MOST_CLOCKS);

    // Messages ahead of a response take additional time on the wires
    remote_cfg.response_limit =
        (HANDSHAKE_TIMEOUT + queue_cfg.longest_wait()) * CLOCK_PERIOD;
    remote_fault = expected_error_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = REMOTE_FAULT;
    remote_fault.tolerated_ids = '{"sideband_link_response_has_request"};
    uvm_report_cb::add(null, remote_fault);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.refusals.has_repeated_requests = 1;
    env.message_checker.active_limit = ACTIVE_LIMIT;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
      watch_wires();
    join_none
    repeat (ROUNDS) begin
      partner.wait_for_exit();
      fork
        ask_adapter_for(RequestActive);
        ask_again();
        leave_after_answers();
      join
      if (is_stuck) return;
    end
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  local task ask_again();
    env.queue.add_words($urandom_range(WORDS_AHEAD_MOST));
    partner.wait_for_own_request(SidebandMsgLinkMgmtRdiReqActive);
    repeat ($urandom_range(REPEATS_MOST, 1))
      send_request(SidebandMsgLinkMgmtRdiReqActive);
    has_asked = 1;
  endtask

  local task leave_after_answers();
    bit has_followed;
    partner.wait_for_active();
    answers_behind += env.queue.holds_answer();
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    wait (has_asked);
    has_asked = 0;

    // Response to the last request may not have entered the queue yet
    #MESSAGE_TIME;
    while (env.queue.holds_answer() || env.queue.has_word_at_door())
      #(CLOCK_PERIOD);
    send_request(SidebandMsgLinkMgmtRdiReqRetrain);
    fork begin
      fork
        begin
          env.m_rdi_agent.link.wait_for_status(StatusRetrain);
          has_followed = 1;
        end
        #FOLLOW_LIMIT;
      join_any
      disable fork;
    end join
    if (has_followed) return;
    `uvm_error("retrain_not_followed", $sformatf(
        "expected Retrain within %0t of the remote's request, actual %s",
        FOLLOW_LIMIT, status_name(env.m_rdi_agent.link.status)))
    is_stuck = 1;
  endtask

  local task watch_wires();
    mailbox #(sideband_packet) heard = env.m_remote_agent.sequencer.listen();
    forever begin
      sideband_packet packet;
      heard.get(packet);
      if (packet.direction == SidebandDirectionFromRemote) last_departure = $realtime;
    end
  endtask

  local task send_request(sideband_msg_e message);
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = message;
    request.waits_for_response = 0;
    wires.get(1);
    while ($realtime < last_departure + MESSAGE_TIME) #(CLOCK_PERIOD);

    // Previous request is still open
    env.m_remote_agent.sequencer.release_link_request(message);
    request.start(env.m_remote_agent.sequencer);
    last_departure = $realtime;
    wires.put(1);
  endtask

  protected virtual function void note_early_end();
    super.note_early_end();
    has_ended_early = 1;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("repeated", $sformatf(
        "a later response was still queued %0d times after the first",
        answers_behind),
        UVM_LOW)
    if (!remote_fault.caught.is_on())
      `uvm_error("not_caught", {"expected ", REMOTE_FAULT, ", actual none"})
    if (answers_behind == 0 && !has_ended_early)
      `uvm_error("not_reached", "expected a response after the first, none")
  endfunction
endclass

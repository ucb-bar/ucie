// The PHY requests a Retrain, or the remote requests to leave Active, at about
// the clock in which RDI enters LinkError. LinkError ends that request, so it
// must have no effect later
class rdi_failed_exit_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 100;

  // Software may shorten LinkError, which allows more rounds per run
  localparam int unsigned RESIDENCY_MOST = 200;
  localparam int unsigned SAME_MOMENT = 6;
  localparam int unsigned REST_MOST = 100;

  // Maximum distance between the remote's request and the failure of our
  // Adapter
  localparam int unsigned OVERTAKEN_MOST = 10;
  localparam int unsigned USUAL_DELAY_MOST = 10;
  local held_stall_driver driver;

  // Time of the other request, for comparison with the failure
  local realtime wished_at;

  localparam int unsigned CLOCK_ANSWER_MOST = 4;
  localparam int unsigned CLOCK_RUNS_PERCENT = 70;

  `uvm_component_utils(rdi_failed_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    layer_upper_driver #(virtual rdi_if)::type_id::set_type_override(
        held_stall_driver::get_type());
    super.build_phase(phase);

    // Remote responds late on purpose
    remote_cfg.remote_may_be_late = 1;

    // RDI needs the clock for LinkError, and a slow one makes the time of the
    // entry less exact
    if ($urandom_range(1))
      adapter_cfg.acknowledge_delay.set_range(0, CLOCK_ANSWER_MOST);
  endfunction

  protected virtual function void choose_timers();
    super.choose_timers();
    adapter_cfg.linkerror_residency = $urandom_range(RESIDENCY_MOST, 1);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!$cast(driver, env.m_rdi_agent.driver)) `uvm_fatal("driver", "not replaced")
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    situation_log::expect_one("link_error_waited_for_gate");
    situation_log::expect_one("link_error_after_pulse");
    situation_log::expect_one("retrain_beside_failure");
    situation_log::expect_one("retrain_after_own_failure");
    situation_log::expect_one("adapter_fails_beside_request");
    situation_log::expect_one("answer_beside_exit");
    situation_log::expect_one("failure_after_exit");
    repeat (ROUNDS) begin
      ask_for_active();
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      driver.stall_delay.set_range(0, USUAL_DELAY_MOST);
      randcase
        2: fail_on_retrain();
        2: retrain_on_failure();
        1: fail_on_exit();
        2: fail_with_adapter();
        1: fail_after_exit();
      endcase
    end
    ask_for_active();
    #DRAIN_TIME;
  endtask

  // One of the two sides fails, and RDI follows a few clocks after the message
  local task fail_on_retrain();
    bit runs = happens(CLOCK_RUNS_PERCENT);
    env.training.hold_clock(runs);
    if (runs) #($urandom_range(REST_MOST) * CLOCK_PERIOD);
    #($urandom_range(REST_MOST) * CLOCK_PERIOD);
    fork
      begin
        wait_a_while();
        if ($urandom_range(1)) env.training.report_failure();
        else send_request(SidebandMsgLinkMgmtRdiReqLinkError);
      end
      begin
        wait_a_while(2 * SAME_MOMENT);
        if (env.m_rdi_agent.link.status == StatusActive)
          wish_for_retrain();
      end
      env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    join
    note_wish("retrain_beside_failure");
    env.training.hold_clock(0);
  endtask

  // This PHY has informed the remote of its failure and still requests a
  // Retrain
  local task retrain_on_failure();
    bit runs = happens(CLOCK_RUNS_PERCENT);
    env.training.hold_clock(runs);
    #($urandom_range(REST_MOST) * CLOCK_PERIOD);
    partner.hold_answers();
    env.training.report_failure();
    fork
      begin
        partner.wait_for_request(SidebandMsgLinkMgmtRdiReqLinkError);
        partner.give_answers();
        wait_a_while();
        if (env.m_rdi_agent.link.status == StatusActive)
          wish_for_retrain();
      end
      env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    join
    note_wish("retrain_after_own_failure");
    env.training.hold_clock(0);
  endtask

  // Our Adapter requests LinkError at about the clock of the remote's request,
  // often while it still has to acknowledge the stall for that request
  local task fail_with_adapter();
    layer_link_error_sequence failure =
        layer_link_error_sequence::type_id::create("failure");
    if ($urandom_range(1))
      driver.stall_delay.set_range(0, 2 * adapter_cfg.linkerror_residency);
    #($urandom_range(REST_MOST) * CLOCK_PERIOD);
    fork
      begin
        wait_a_while(OVERTAKEN_MOST);
        send_request($urandom_range(1) ? pick_exit() : pick_sleep());
      end
      begin
        wait_a_while(OVERTAKEN_MOST);
        failure.start(env.m_rdi_agent.sequencer);
      end
      env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    join
    note_wish("adapter_fails_beside_request");
  endtask

  // RDI fails together with the remote's response, which arrives directly
  // behind the request or just before it
  local task fail_on_exit();
    partner.hold_answers();
    env.training.report_failure();

    // Short LinkError may end before the remote is informed of it
    fork
      begin
        partner.wait_for_request(SidebandMsgLinkMgmtRdiReqLinkError);
        fork
          begin
            wait_a_while();
            send_request(pick_exit());
          end
          begin
            wait_a_while();
            partner.give_answers();
          end
        join
      end
      env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    join
    note_wish("answer_beside_exit");
  endtask

  // Remote detects a cause for LinkError after RDI has left Active. RDI may
  // already be in Reset, where no link is left to fail
  local task fail_after_exit();
    #($urandom_range(REST_MOST) * CLOCK_PERIOD);
    send_request($urandom_range(1) ? SidebandMsgLinkMgmtRdiReqLinkReset
                                   : SidebandMsgLinkMgmtRdiReqDisable);
    wait (env.m_rdi_agent.link.status != StatusActive);

    // Remote may send its next request only once it has the response
    env.queue.wait_until_empty();
    wait_a_while();
    send_request(SidebandMsgLinkMgmtRdiReqLinkError);
    wait (env.m_rdi_agent.link.status inside {StatusLinkError, StatusReset});
    if (env.m_rdi_agent.link.status == StatusLinkError)
      situation_log::note("failure_after_exit");
  endtask

  local function sideband_msg_e pick_exit();
    randcase
      1: return SidebandMsgLinkMgmtRdiReqRetrain;
      1: return SidebandMsgLinkMgmtRdiReqLinkReset;
      1: return SidebandMsgLinkMgmtRdiReqDisable;
    endcase
  endfunction

  local function sideband_msg_e pick_sleep();
    return $urandom_range(1) ? SidebandMsgLinkMgmtRdiReqL1 : SidebandMsgLinkMgmtRdiReqL2;
  endfunction

  local task send_request(sideband_msg_e message);
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");

    // Next link has its own training and keeps nothing of this one
    if (env.m_rdi_agent.link.status == StatusReset) return;
    wished_at = $realtime;
    request.message = message;
    request.waits_for_response = 0;

    // The open requests of the previous link ended with it
    env.m_remote_agent.sequencer.release_link_request(message);
    request.start(env.m_remote_agent.sequencer);
  endtask

  local task wish_for_retrain();
    wished_at = $realtime;
    env.training.ask_for_retrain();
  endtask

  // RDI has just failed
  local function void note_wish(string name);
    if ($realtime - wished_at <= OVERTAKEN_MOST * CLOCK_PERIOD)
      situation_log::note(name);
  endfunction

  local task ask_for_active();
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = RequestActive;
    change.start(env.m_rdi_agent.sequencer);
  endtask

  local task wait_a_while(int unsigned longest = SAME_MOMENT);
    repeat ($urandom_range(longest)) @(posedge clock_reset_vif.clock);
  endtask
endclass

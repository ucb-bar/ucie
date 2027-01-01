// Adapter holds `lp_stallack` and requests LinkReset or Disabled. The link
// is lost before the remote receives the request, and it trains again before
// the stall ends. RDI must follow the Adapter without waiting for a response.
// Our training state machine never trains again with RDI still up, so this test
// shows only the robustness of the block. No requirement and no coverage may
// depend on it
class rdi_held_stall_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned USUAL_DELAY_MOST = 10;

  // Training goes down and up again within the shortest hold time, and the
  // longest ends well before the timeout of a request. The sideband queue
  // empties before the training goes down, so the time of a full queue is added
  localparam int unsigned HOLD_LEAST = 500;
  localparam int unsigned HOLD_MOST = 1500;
  localparam int unsigned STEP_MOST = 40;

  // Time for a request to be sent before the link is lost, which not every
  // request achieves
  localparam int unsigned SENDING_TIME = 100;
  localparam int unsigned LOST_PERCENT = 70;

  // The other type of round holds the stall for up to this multiple of the
  // LinkError time, with the remote's request and the failure close together
  localparam int unsigned LINKERRORS_MOST = 2;
  localparam int unsigned SAME_MOMENT = 12;

  // From the end of the stall to the state, including a message in each
  // direction. Our request may also wait behind a full queue. The outcome
  // checker covers the delay of the block alone
  localparam realtime FOLLOW_LIMIT = 1us;

  local held_stall_driver driver;

  `uvm_component_utils(rdi_held_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    layer_upper_driver #(virtual rdi_if)::type_id::set_type_override(
        held_stall_driver::get_type());
    super.build_phase(phase);
    adapter_cfg.request_delay.set_range(0, USUAL_DELAY_MOST);
    adapter_cfg.acknowledge_delay.set_range(0, USUAL_DELAY_MOST);
    remote_cfg.response_delay.set_range(0, STEP_MOST);

    // Remote waits as long as the Adapter holds the stall
    remote_cfg.local_may_be_late = 1;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!$cast(driver, env.m_rdi_agent.driver)) `uvm_fatal("driver", "not replaced")
    env.training.has_own_events = 0;
    env.training_order.trains_with_rdi_up = 1;
    env.training.trainerror_delay.set_range(1, STEP_MOST);
    env.training.step_delay.set_range(1, $urandom_range(STEP_MOST, 1));
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("trained_in_held_stall");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (ROUNDS) begin
      driver.stall_delay.set_range(0, USUAL_DELAY_MOST);
      ask_adapter_for(RequestActive);
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      randcase
        1: lose_link_from(RequestActive, RequestLinkReset);
        1: lose_link_from(RequestActive, RequestDisabled);
        1: lose_link_from(RequestRetrain, RequestLinkReset);
        1: lose_link_from(RequestRetrain, RequestDisabled);
        1: lose_link_from(RequestLinkReset, RequestDisabled);
        may_ask_for_sleep(): lose_link_from(RequestL1, RequestLinkReset);
        may_ask_for_sleep(): lose_link_from(RequestL1, RequestDisabled);
        3 * may_ask_for_sleep(): fail_in_stall();
      endcase
    end
    #DRAIN_TIME;
  endtask

  local task lose_link_from(state_request_e start, state_request_e goal);
    state_status_e awaited = goal == RequestDisabled ? StatusDisabled
                                                      : StatusLinkReset;
    env.training.expect_loss(awaited);
    if (start == RequestActive) lose_answers();
    fork
      hold_stall($urandom_range(HOLD_MOST, HOLD_LEAST) +
                 queue_cfg.longest_wait());
      begin
        if (start != RequestActive) ask_adapter_for(start);

        // After a PM refusal the link stays in Active with the stall open
        if (start == RequestL1) ask_adapter_for(RequestActive);
        lose_answers();
        fork
          ask_adapter_for(goal);
          lose_request();
        join
      end
      judge(awaited);
    join
  endtask

  // If the remote has already responded, RDI waits only for the stall
  local function void lose_answers();
    if (happens(LOST_PERCENT)) partner.hold_answers();
  endfunction

  // Holds only this stall, as the next one may lead to the awaited state
  local task hold_stall(int unsigned hold);
    driver.wait_for_stall();
    driver.stall_delay.set_range(hold, hold);
    driver.wait_for_stall_end();
    driver.stall_delay.set_range(0, USUAL_DELAY_MOST);
  endtask

  // Adapter still acknowledges the stall of a PM refusal when the remote
  // requests an exit and the link fails. No second stall is needed for that
  local task fail_in_stall();
    int unsigned hold = $urandom_range(LINKERRORS_MOST *
                                       adapter_cfg.linkerror_residency);
    fork
      hold_stall(hold);
      begin
        ask_adapter_for($urandom_range(1) ? RequestL1 : RequestL2);
        fork
          begin
            #($urandom_range(SAME_MOMENT) * CLOCK_PERIOD);
            randcase
              1: remote.ask_from_active(SidebandMsgLinkMgmtRdiReqRetrain);
              1: remote.ask_from_active(SidebandMsgLinkMgmtRdiReqLinkReset);
              1: remote.ask_from_active(SidebandMsgLinkMgmtRdiReqDisable);
            endcase
          end
          begin
            #($urandom_range(SAME_MOMENT) * CLOCK_PERIOD);
            env.training.report_failure();
          end
        join
      end
    join
  endtask

  local task lose_request();
    #($urandom_range(SENDING_TIME) * CLOCK_PERIOD);
    env.training.lose_link();
  endtask

  local task judge(state_status_e awaited);
    driver.wait_for_stall();
    driver.wait_for_stall_end();
    if (env.m_rdi_agent.link.status == awaited) return;
    if (!env.training.is_up_for_remote())
      `uvm_error("stall_too_short", "expected a trained link, actual none")
    else situation_log::note("trained_in_held_stall");
    fork begin
      fork
        env.m_rdi_agent.link.wait_for_status(awaited);
        begin
          #(FOLLOW_LIMIT + queue_cfg.longest_wait() * CLOCK_PERIOD);
          `uvm_error("not_followed", $sformatf(
              "expected %s soon after the stall's end, actual %s",
              status_name(awaited),
              status_name(env.m_rdi_agent.link.status)))
        end
      join_any
      disable fork;
    end join
    env.m_rdi_agent.link.wait_for_status(awaited);
  endtask
endclass

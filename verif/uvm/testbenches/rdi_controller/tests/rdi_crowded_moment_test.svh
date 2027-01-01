// Two to four events occur within a few clocks of each other, in each stable
// state of RDI. The Adapter changes its request or drops the link, the PHY
// fails or requests a Retrain, and the remote sends a request. Random runs
// contain each event often, but rarely several together
class rdi_crowded_moment_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 60;
  localparam int unsigned EVENTS_LEAST = 2;
  localparam int unsigned EVENTS_MOST = 4;

  // Clocks between the events. Most are close together, and in some rounds the
  // distance is about that of two messages
  localparam int unsigned SAME_MOMENT = 8;
  localparam int unsigned MESSAGE_CLOCKS = 200;
  localparam int unsigned REST_MOST = 60;

  // Software may shorten LinkError, which allows more rounds per run. The
  // response to an earlier request must still arrive while LinkError lasts
  localparam int unsigned RESIDENCY_MOST = 200;
  localparam int unsigned FAILED_TRAININGS_PERCENT = 30;
  localparam int unsigned QUICK_CLOCKS = 6;

  // Remote has one request open at a time. A request that had to wait until
  // the end of a LinkError would come from a remote that no longer has one
  local bit remote_asks;

  `uvm_component_utils(rdi_crowded_moment_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    adapter_cfg.request_delay.set_range(0, QUICK_CLOCKS);
    adapter_cfg.wakes_partner_for_pulse = 1;
    if ($urandom_range(1))
      adapter_cfg.acknowledge_delay.set_range(0, QUICK_CLOCKS);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.training.failed_trainings_percent = FAILED_TRAININGS_PERCENT;
    env.training.is_loss_hidden = $urandom_range(1);
    env.training.trainerror_delay.set_range(1, 4 * MESSAGE_CLOCKS);
  endfunction

  protected virtual function void choose_timers();
    super.choose_timers();
    adapter_cfg.linkerror_residency = 2 * queue_cfg.longest_wait() +
                                      MESSAGE_CLOCKS +
                                      $urandom_range(RESIDENCY_MOST, 1);
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("crowded_moment");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (ROUNDS) begin
      ask_adapter_for(RequestActive);
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      crowd_moment(MESSAGE_CLOCKS);
    end
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  // Some of the events occur while RDI is still changing its state
  local task crowd_moment(int unsigned longest);
    int unsigned apart = $urandom_range(1) ? SAME_MOMENT : longest;
    fork begin
      if ($urandom_range(1)) move_first();
      situation_log::note("crowded_moment");
      repeat ($urandom_range(EVENTS_MOST, EVENTS_LEAST))
        fork
          begin
            #($urandom_range(apart) * CLOCK_PERIOD);
            cause_event();
          end
        join_none
      wait fork;
    end join
  endtask

  // Each of these states is followed by a training and a bring-up
  local task move_first();
    state_request_e goal = pick_goal();
    ask_adapter_for(goal);
    #($urandom_range(REST_MOST) * CLOCK_PERIOD);
    if ($urandom_range(1)) return;
    fork
      ask_adapter_for(RequestActive);
    join_none
    randcase
      1: return;
      2: wait_in_training();
      1: wait_for_bring_up();
    endcase
  endtask

  // Link that is lost again never reaches this state
  local task wait_in_training();
    fork begin
      fork
        env.training.wait_for_training();
        env.m_rdi_agent.link.wait_for_status(StatusActive);
      join_any
      disable fork;
    end join
    #($urandom_range(REST_MOST) * CLOCK_PERIOD);
  endtask

  local task wait_for_bring_up();
    fork begin
      fork
        env.training.wait_for_bring_up();
        env.m_rdi_agent.link.wait_for_status(StatusActive);
      join_any
      disable fork;
    end join
  endtask

  local task cause_event();
    randcase
      2: ask_adapter_for(pick_goal());
      1: ask_adapter_for(RequestActive);
      1: fail_adapter();
      1: env.training.report_failure();
      1: env.training.ask_for_retrain();
      3: ask_from_remote();
    endcase
  endtask

  // Our Adapter never requests L1 or L2
  local function state_request_e pick_goal();
    randcase
      2: return RequestRetrain;
      2: return RequestLinkReset;
      2: return RequestDisabled;
    endcase
  endfunction

  local task fail_adapter();
    layer_link_error_sequence failure =
        layer_link_error_sequence::type_id::create("failure");
    failure.start(env.m_rdi_agent.sequencer);
  endtask

  // Requests that a remote may send depend on its own state. It may request
  // a move down as soon as the sideband works
  local task ask_from_remote();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    bit is_up = remote.rdi.is_in_active();
    bit is_training = env.training.is_sideband_up() &&
                      env.m_rdi_agent.link.status inside {StatusReset,
                                                      StatusRetrain};
    if (remote_asks || !is_up && !is_training) return;
    remote_asks = 1;
    randcase
      is_up ? 2 : 0: request.message = SidebandMsgLinkMgmtRdiReqRetrain;
      is_up ? 1 : 0: request.message = SidebandMsgLinkMgmtRdiReqL1;
      is_up ? 1 : 0: request.message = SidebandMsgLinkMgmtRdiReqL2;
      2:             request.message = SidebandMsgLinkMgmtRdiReqLinkReset;
      2:             request.message = SidebandMsgLinkMgmtRdiReqDisable;
      2:             request.message = SidebandMsgLinkMgmtRdiReqLinkError;
    endcase
    request.start(env.m_remote_agent.sequencer);
    remote_asks = 0;
  endtask
endclass

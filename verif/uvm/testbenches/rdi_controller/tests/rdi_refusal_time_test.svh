// Remote sends a PM request, and another event starts at about the time
// when the refusal is due. The wires run at the speed of the spec, so the
// refusal must be sent in time behind all other messages. The training sends
// the most messages, so a Retrain by our Adapter is the hardest case. The
// remote has one request open at a time, so its own next one only follows
// directly behind the refusal
class rdi_refusal_time_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 300;
  localparam int unsigned REQUESTS_MOST = 3;
  localparam int unsigned REMOTE_PERCENT = 25;

  // Most events target the time just before the refusal is due, in which the
  // training starts
  localparam int unsigned AIMED_PERCENT = 80;
  localparam int unsigned AIM_BEFORE = 500;

  `uvm_component_utils(rdi_refusal_time_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    realtime leaving_time;
    super.build_phase(phase);
    queue_cfg.keep_wire_speed();
    leaving_time = queue_cfg.longest_wait() * CLOCK_PERIOD;
    remote_cfg.pm_response_limit = PM_RESPONSE_LIMIT + leaving_time;
    remote_cfg.response_limit = HANDSHAKE_TIMEOUT * CLOCK_PERIOD + leaving_time;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.message_checker.times_leaving_refusal = 1;
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("requested_to_sleep_before_gate_closed");
    fork
      remote.start(env.m_remote_agent.sequencer);
      let_training_talk();
    join_none
    ask_adapter_for(RequestActive);
    repeat (ROUNDS) begin
      queue_cfg.adapter_packet_percent = 50 * $urandom_range(2);
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      #($urandom_range(PM_DEADLINE) * CLOCK_PERIOD);
      fork
        ask_to_sleep();
        disturb();
      join
      ask_adapter_for(RequestActive);
    end
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  // Training sends messages only while it is active
  local task let_training_talk();
    forever begin
      queue_cfg.training_word_percent =
          env.m_rdi_agent.link.status inside {StatusRetrain, StatusReset} ? 100
                                                                        : 0;
      @(env.m_rdi_agent.link.status);
    end
  endtask

  // Requests follow directly behind each other
  local task ask_to_sleep();
    repeat ($urandom_range(REQUESTS_MOST, 1))
      remote.ask_from_active($urandom_range(1) ? SidebandMsgLinkMgmtRdiReqL1
                                               : SidebandMsgLinkMgmtRdiReqL2);
  endtask

  local task disturb();
    if (happens(AIMED_PERCENT))
      #($urandom_range(PM_NAK_FLOOR, PM_NAK_FLOOR - AIM_BEFORE) * CLOCK_PERIOD);
    else #($urandom_range(PM_DEADLINE) * CLOCK_PERIOD);
    if (happens(REMOTE_PERCENT)) remote.ask_from_active(draw_way_out());
    else
      randcase
        2: ask_adapter_for(RequestRetrain);
        1: ask_adapter_for(RequestLinkReset);
        1: ask_adapter_for(RequestDisabled);
      endcase
  endtask

  local function sideband_msg_e draw_way_out();
    randcase
      2: return SidebandMsgLinkMgmtRdiReqRetrain;
      1: return SidebandMsgLinkMgmtRdiReqLinkReset;
      1: return SidebandMsgLinkMgmtRdiReqDisable;
    endcase
  endfunction
endclass

// Remote repeats its PM request as soon as it receives our refusal and
// never waits the 2 us that the spec requires. At the same time our Adapter
// requests another state, and the training has messages to send. The Adapter's
// request must be on the wires behind at most one refusal, even if the queue
// for the wires holds only a few PHY messages
class rdi_restless_sleeper_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 60;

  // At least the 64 bits of the next request
  localparam int unsigned REQUEST_CLOCKS = 64;
  localparam int unsigned PAUSE_MOST = 8;

  // Covers several consecutive refusals
  localparam int unsigned DELAY_MOST = 3 * PM_DEADLINE;

  `uvm_component_utils(rdi_restless_sleeper_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    realtime leaving_time;
    super.build_phase(phase);
    queue_cfg.keep_wire_speed();
    queue_cfg.training_word_percent = 100;
    leaving_time = queue_cfg.longest_wait() * CLOCK_PERIOD;
    remote_cfg.pm_response_limit = PM_RESPONSE_LIMIT + leaving_time;
    remote_cfg.response_limit = HANDSHAKE_TIMEOUT * CLOCK_PERIOD + leaving_time;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("refusal_before_request");
    fork
      remote.start(env.m_remote_agent.sequencer);
      ask_without_end();
    join_none
    ask_adapter_for(RequestActive);
    repeat (ROUNDS) begin
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      queue_cfg.adapter_packet_percent = 50 * $urandom_range(2);
      queue_cfg.depth = $urandom_range(sideband_queue_config::DEPTH, 1);
      #($urandom_range(DELAY_MOST) * CLOCK_PERIOD);
      randcase
        2: ask_adapter_for(RequestRetrain);
        1: ask_adapter_for(RequestLinkReset);
        1: ask_adapter_for(RequestDisabled);
      endcase
      ask_adapter_for(RequestActive);
    end
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  local task ask_without_end();
    mailbox #(sideband_packet) heard = env.m_remote_agent.sequencer.listen();
    sideband_packet old;
    forever begin
      partner.wait_for_active();
      while (heard.try_get(old));
      remote.ask_from_active($urandom_range(1) ? SidebandMsgLinkMgmtRdiReqL1
                                               : SidebandMsgLinkMgmtRdiReqL2);
      wait_for_refusal(heard);
      #((REQUEST_CLOCKS + $urandom_range(PAUSE_MOST)) * CLOCK_PERIOD);
    end
  endtask

  // Also ends when the link leaves Active
  local task wait_for_refusal(mailbox #(sideband_packet) heard);
    fork begin
      fork
        begin
          sideband_packet packet;
          do heard.get(packet);
          while (packet.message != SidebandMsgLinkMgmtRdiRspPmnak ||
                 packet.is_stall());
        end
        partner.wait_for_exit();
      join_any
      disable fork;
    end join
  endtask
endclass

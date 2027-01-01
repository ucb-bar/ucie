// Changes the request while RDI lacks only one response for the entry into
// Active. The Adapter requests to take the link down, the remote requests that
// directly behind its response, the PHY fails, or it loses the newly trained
// link. RDI must reach a stable state after each case
class rdi_entry_moment_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 80;
  localparam int unsigned SAME_MOMENT = 6;
  localparam int unsigned QUICK_CLOCKS = 2;
  localparam int unsigned LOSS_MOST = 12;

  // After all events RDI settles in a stable state before the next round
  localparam int unsigned SETTLED_CLOCKS = 600;

  `uvm_component_utils(rdi_entry_moment_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    queue_cfg.leaving_delay.set_range(1, QUICK_CLOCKS);
    queue_cfg.training_word_percent = 0;
    adapter_cfg.request_delay.set_range(0, QUICK_CLOCKS);
    adapter_cfg.acknowledge_delay.set_range(0, QUICK_CLOCKS);
    adapter_cfg.wakes_partner_for_pulse = 1;
    remote_cfg.response_delay.set_range(0, QUICK_CLOCKS);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.training.is_loss_hidden = 1;
    env.training.trainerror_delay.set_range(1, LOSS_MOST);
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("plan_changed_before_active");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (ROUNDS) begin
      fork
        ask_adapter_for(RequestActive);
        change_plans();
      join
      #(SETTLED_CLOCKS * CLOCK_PERIOD);
      ask_adapter_for(RequestActive);
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      ask_adapter_for($urandom_range(1) ? RequestLinkReset : RequestDisabled);
    end
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  local task change_plans();
    partner.hold_answers();
    env.training.wait_for_bring_up();
    partner.wait_for_request(SidebandMsgLinkMgmtRdiReqActive);
    situation_log::note("plan_changed_before_active");
    fork
      begin
        wait_a_while();
        partner.give_answers();
      end
      if ($urandom_range(1)) change_adapter();
      if ($urandom_range(1)) ask_from_remote();
      if ($urandom_range(3) == 0) fail_phy();
      if ($urandom_range(1)) begin
        wait_a_while(2);
        env.training.lose_bring_up_now();
      end
    join
  endtask

  // Adapter replaces its request for Active with one for LinkReset or
  // Disabled
  local task change_adapter();
    wait_a_while();
    ask_adapter_for($urandom_range(1) ? RequestLinkReset : RequestDisabled);
  endtask

  local task fail_phy();
    wait_a_while(2);
    env.training.report_failure();
  endtask

  // Remote may request the next state once both responses for Active have
  // been sent
  local task ask_from_remote();
    mailbox #(sideband_packet) heard = env.m_remote_agent.sequencer.listen();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    sideband_packet packet;
    bit was_answered;
    fork begin
      fork
        do heard.get(packet);
        while (packet.message != SidebandMsgLinkMgmtRdiRspActive ||
               packet.direction != SidebandDirectionFromRemote);
        #(SETTLED_CLOCKS * CLOCK_PERIOD);
      join_any
      disable fork;
    end join
    env.m_remote_agent.sequencer.stop_listening(heard);
    was_answered = packet != null && packet.direction == SidebandDirectionFromRemote &&
                   packet.message == SidebandMsgLinkMgmtRdiRspActive;
    if (!was_answered || !remote.rdi.is_in_active()) return;
    randcase
      1: request.message = SidebandMsgLinkMgmtRdiReqLinkReset;
      1: request.message = SidebandMsgLinkMgmtRdiReqDisable;
      1: request.message = SidebandMsgLinkMgmtRdiReqLinkError;
    endcase
    if ($urandom_range(1)) wait_a_while();
    if (!remote.rdi.is_in_active()) return;
    request.start(env.m_remote_agent.sequencer);
  endtask

  local task wait_a_while(int unsigned times = 1);
    #($urandom_range(times * SAME_MOMENT) * CLOCK_PERIOD);
  endtask
endclass

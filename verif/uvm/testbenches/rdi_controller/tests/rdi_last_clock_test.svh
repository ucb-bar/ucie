// Remote's request arrives in the last clock of TRAINERROR, just before
// RESET stops the sideband. In most rounds the Adapter also makes a request at
// that time
class rdi_last_clock_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 60;
  localparam int unsigned STEP_MOST = 12;
  localparam int unsigned SAME_MOMENT = 6;

  // Long enough for the first responses of the Active handshake
  localparam int unsigned ANSWER_MOST = 150;
  localparam int unsigned STUCK_CLOCKS = 2000;

  local virtual sideband_parallel_if from_remote_vif;

  local bit is_last_link;

  // Our request for Active was made after this time
  local realtime brought_up_at;

  `uvm_component_utils(rdi_last_clock_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    adapter_cfg.request_delay.set_range(0, 1);
    if (!uvm_config_db #(virtual sideband_parallel_if)::get(
            null, "uvm_test_top.env.m_remote_agent.driver", "from_remote_vif", from_remote_vif))
      `uvm_fatal("no_interface", "no parallel interface from_remote_vif")
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.refusals.has_late_answers = 1;
    env.training.has_own_events = 0;
    env.training.is_loss_hidden = 1;
    env.training.step_delay.set_range(1, STEP_MOST);
    env.training.trainerror_delay.set_range(1, STEP_MOST);
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
      ask_when_stuck();
      fail_when_up();
    join_none
    situation_log::expect_one("request_in_last_clock");
    situation_log::expect_one("answer_just_before_it");
    repeat (ROUNDS) begin
      fork
        ask_adapter_for(RequestActive);
      join_none
      env.training.wait_for_training();
      if ($urandom_range(1)) lose_training();
      else lose_bring_up();
    end
    env.training.failed_trainings_percent = 0;
    is_last_link = 1;
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  // Request of an earlier round may have withdrawn the last one
  local task ask_when_stuck();
    logic [3:0] state;
    int unsigned clocks;
    forever begin
      @(from_remote_vif.sender_cb);
      clocks = env.training.phy_control_vif.ltsm_state === state ? clocks + 1 : 0;
      state = env.training.phy_control_vif.ltsm_state;
      if (clocks == STUCK_CLOCKS) begin
        clocks = 0;
        fork
          ask_adapter_for(RequestActive, 1);
        join_none
      end
    end
  endtask

  local task lose_training();
    env.training.failed_trainings_percent = 100;
    wait (env.training.phy_control_vif.ltsm_state ==
          link_training_model::LtsmStateTrainError);
    env.training.failed_trainings_percent = 0;
    ask_in_last_clock();
  endtask

  // In most rounds the remote responds to our Active request only at the end
  // and never requests Active itself
  local task lose_bring_up();
    bit is_half_way = $urandom_range(2) != 0;
    if (is_half_way) begin
      partner.is_left_to_test = 1;
      partner.hold_answers();
    end
    env.training.wait_for_bring_up();
    brought_up_at = $realtime;
    repeat ($urandom_range(ANSWER_MOST)) @(from_remote_vif.sender_cb);

    // Next request of the Adapter is then ready for that same clock
    if ($urandom_range(1))
      fork
        ask_adapter_for(RequestNop, 1);
      join_none
    env.training.lose_bring_up_now();
    ask_in_last_clock();
  endtask

  // Link may have come up before the training could lose it
  local task fail_when_up();
    forever begin
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      if (is_last_link) return;
      env.training.report_failure();
      env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    end
  endtask

  // Remote responds to our Active request one clock before it sends its own
  // request
  local task answer_just_before();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {opcode == SidebandOpcodeMessageWithoutData;})
      `uvm_fatal("randomize", "packet")
    packet.set_message(SidebandMsgLinkMgmtRdiRspActive);

    // TRAINERROR lasts as long as a message of this die waits in the queue
    do @(env.training.ends_trainerror);
    while (!env.queue.is_empty());
    if (partner.has_request(SidebandMsgLinkMgmtRdiReqActive) &&
        $realtime - brought_up_at < remote_cfg.request_timeout) begin
      from_remote_vif.sender_cb.valid <= 1;
      from_remote_vif.sender_cb.packet <= {packet.pack_data(), packet.pack_header()};
      situation_log::note("answer_just_before_it");
    end
    partner.forget_requests();
    partner.is_left_to_test = 0;
  endtask

  local task ask_in_last_clock();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {opcode == SidebandOpcodeMessageWithoutData;})
      `uvm_fatal("randomize", "packet")

    // Adapter first needs its clock, so its request takes some time
    if ($urandom_range(3))
      fork begin
        state_request_e exit = $urandom_range(2) ? RequestDisabled
                                                 : RequestLinkReset;
        repeat ($urandom_range(2 * STEP_MOST)) @(from_remote_vif.sender_cb);
        ask_adapter_for(exit, 1);
      end join_none
    if (partner.is_left_to_test) answer_just_before();
    @(env.training.leaves_trainerror);

    // Remote has only one request open at a time
    if (env.m_remote_agent.sequencer.has_open_link_request(SidebandMsgLinkMgmtRdiReqActive))
    begin
      from_remote_vif.sender_cb.valid <= 0;
      return;
    end
    packet.set_message($urandom_range(2) ? SidebandMsgLinkMgmtRdiReqLinkReset
                                         : SidebandMsgLinkMgmtRdiReqDisable);
    from_remote_vif.sender_cb.valid <= 1;
    from_remote_vif.sender_cb.packet <= {packet.pack_data(), packet.pack_header()};
    @(from_remote_vif.sender_cb);
    from_remote_vif.sender_cb.valid <= 0;
    if ($urandom_range(3) == 0) env.training.report_failure();
    situation_log::note("request_in_last_clock");
    repeat ($urandom_range(SAME_MOMENT)) @(from_remote_vif.sender_cb);
  endtask
endclass

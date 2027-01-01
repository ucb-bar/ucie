// Link fails or goes down in clocks that random delays rarely hit, each
// time close to an open request of one of the dies
class rdi_failure_moment_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 100;
  localparam int unsigned ROUNDS_EXTRA = 200;
  localparam int unsigned STEP_MOST = 12;
  localparam int unsigned QUEUE_MOST = 2;
  localparam int unsigned SAME_MOMENT = 6;

  // From the clock in which the training ends to the end of the bring-up
  localparam int unsigned STEP_AIMED = 12;

  // From the request of the remote to the RDI state that follows it, and to the
  // last clock before that
  localparam int unsigned FOLLOW_CLOCKS = 3;
  localparam int unsigned TURN_MOST = 3;

  // Adapter passes through NOP before another request
  localparam int unsigned REQUEST_CLOCKS = 8;

  local virtual sideband_parallel_if from_remote_vif;

  `uvm_component_utils(rdi_failure_moment_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    adapter_cfg.request_delay.set_range(0, 1);
    adapter_cfg.acknowledge_delay.set_range(0, 2);
    adapter_cfg.asks_down_in_linkerror = 1;

    // Slow queue would hide the intended clock
    queue_cfg.leaving_delay.set_range(1, QUEUE_MOST);
    queue_cfg.training_word_percent = 0;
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
    join_none
    situation_log::expect_one("link_error_in_last_clock");
    situation_log::expect_one("way_down_as_link_comes_up");
    situation_log::expect_one("error_cleared_beside_request");
    situation_log::expect_one("link_fails_in_stall");
    situation_log::expect_one("left_for_answered_request");
    repeat (ROUNDS) begin
      ask_for_a_link();
      randcase
        1: fail_in_last_clock();
        4: go_down_as_link_comes_up();
        2: clear_error_beside_request();
        2: fail_in_stall();
        2: turn_after_answer();
      endcase
    end

    // Injected fault may need a case that is rare even here
    repeat (ROUNDS_EXTRA) if (!was_injected()) begin
      ask_for_a_link();
      turn_after_answer();
    end
    env.training.failed_trainings_percent = 0;
    ask_for_a_link();
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  // Starts from any RDI state that the last round has left. A link that is
  // still up is taken down, so that each round starts with a new training
  local task ask_for_a_link();
    if (env.training.is_sideband_up() &&
        env.m_rdi_agent.link.status != StatusLinkError) begin
      env.training.report_failure();
      env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    end
    fork
      ask_adapter_for(RequestActive, 1);
    join_none
    wait (env.training.phy_control_vif.ltsm_state inside {
        link_training_model::LtsmStateReset, link_training_model::LtsmStateSbInit});
    env.training.wait_for_training();
  endtask

  // Our response can't be sent any more, and the Adapter requests a new link
  local task fail_in_last_clock();
    env.training.failed_trainings_percent = 100;
    wait (env.training.phy_control_vif.ltsm_state ==
          link_training_model::LtsmStateTrainError);
    env.training.failed_trainings_percent = 0;
    @(env.training.leaves_trainerror);
    if (is_waiting()) return;
    send_now(SidebandMsgLinkMgmtRdiReqLinkError);
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    situation_log::note("link_error_in_last_clock");
  endtask

  // Training ends in the clock in which RDI goes down for the remote, and
  // the Adapter requests the other of LinkReset and Disabled
  local task go_down_as_link_comes_up();
    bit is_for_disabled = $urandom_range(1);
    bit is_down;

    // Remote that takes the link down doesn't request Active as well
    partner.is_left_to_test = 1;
    env.training.step_delay.set_range(STEP_AIMED, STEP_AIMED);
    wait (env.training.phy_control_vif.ltsm_state inside {
        link_training_model::LtsmStateMbTrain,
        link_training_model::LtsmStateTrainError});
    fork
      begin
        wait_a_while(STEP_AIMED - FOLLOW_CLOCKS - 1,
                     STEP_AIMED - FOLLOW_CLOCKS + 1);
        if (!is_waiting())
          send_now(is_for_disabled ? SidebandMsgLinkMgmtRdiReqDisable
                                   : SidebandMsgLinkMgmtRdiReqLinkReset);
      end
      begin
        wait_a_while(STEP_AIMED - REQUEST_CLOCKS, STEP_AIMED);
        ask_adapter_for(is_for_disabled ? RequestLinkReset : RequestDisabled,
                        1);
      end
      begin
        wait (env.training.phy_control_vif.ltsm_state inside {
            link_training_model::LtsmStateLinkInit,
            link_training_model::LtsmStateTrainError});
        if (env.training.phy_control_vif.ltsm_state ==
            link_training_model::LtsmStateLinkInit) repeat (SAME_MOMENT) begin
          @(from_remote_vif.sender_cb);
          is_down |= env.m_rdi_agent.link.status inside {StatusLinkReset,
                                                     StatusDisabled};
        end
      end
    join
    env.training.step_delay.set_range(1, STEP_MOST);
    wait (env.m_rdi_agent.link.status == StatusActive ||
          env.training.phy_control_vif.ltsm_state inside {
              link_training_model::LtsmStateTrainError,
              link_training_model::LtsmStateReset,
              link_training_model::LtsmStateSbInit});
    partner.is_left_to_test = 0;
    if (is_down) situation_log::note("way_down_as_link_comes_up");
  endtask

  // Only the remote has failed, so software may end the LinkError. The Adapter
  // requests LinkReset or Disabled, or changes to Active in that same clock
  local task clear_error_beside_request();
    virtual phy_control_if phy_control_vif = env.training.phy_control_vif;
    bit turns_to_active = $urandom_range(1);
    if (is_waiting() || !env.training.is_sideband_up()) return;
    send_now(SidebandMsgLinkMgmtRdiReqLinkError);
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    ask_adapter_for(turns_to_active ? RequestNop :
                    $urandom_range(1) ? RequestLinkReset : RequestDisabled,
                    1);
    env.training.wait_for_trainerror();
    repeat (adapter_cfg.linkerror_residency + SAME_MOMENT) @(from_remote_vif.sender_cb);
    if (phy_control_vif.ltsm_state != link_training_model::LtsmStateTrainError ||
        phy_control_vif.only_remote_failed !== 1) return;
    fork
      env.training.end_linkerror();
      if (turns_to_active) begin
        wait_a_while(0, SAME_MOMENT);
        ask_adapter_for(RequestActive, 1);
      end
    join
    situation_log::note("error_cleared_beside_request");
  endtask

  // Remote has failed and thereby moves our PHY out of ACTIVE. RDI is
  // informed one clock later, with the stall for the Adapter's request still
  // open
  local task fail_in_stall();
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    fork
      ask_adapter_for($urandom_range(1) ? RequestLinkReset : RequestDisabled,
                      1);
    join_none
    wait (env.m_rdi_agent.link.asks_for_stall ||
          env.m_rdi_agent.link.status != StatusActive);
    wait_a_while(0, SAME_MOMENT);
    if (env.m_rdi_agent.link.status != StatusActive) return;
    env.training.lose_active_now();
    situation_log::note("link_fails_in_stall");
    wait (env.training.phy_control_vif.ltsm_state != link_training_model::LtsmStateActive);
  endtask

  // Remote has our response to its LinkReset or Disabled request and RDI is
  // about to follow. The Adapter changes from Active to the same state or to
  // the other one
  local task turn_after_answer();
    bit is_for_disabled = $urandom_range(1);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    partner.is_left_to_test = 1;
    ask_adapter_for(RequestRetrain);
    fork
      ask_adapter_for(RequestActive, 1);
    join_none
    wait_a_while(REQUEST_CLOCKS, 2 * REQUEST_CLOCKS);
    if (env.m_rdi_agent.link.status != StatusRetrain || is_waiting()) begin
      partner.is_left_to_test = 0;
      return;
    end
    fork
      send_now(is_for_disabled ? SidebandMsgLinkMgmtRdiReqDisable
                               : SidebandMsgLinkMgmtRdiReqLinkReset);
      begin
        wait_a_while(0, TURN_MOST);
        ask_adapter_for($urandom_range(1) ? RequestLinkReset
                                          : RequestDisabled, 1);
      end
    join
    env.m_rdi_agent.link.wait_for_link_end();
    partner.is_left_to_test = 0;
  endtask

  // Message is on the pins in the next clock, as the case lasts only a
  // short time
  local task send_now(sideband_msg_e message);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {opcode == SidebandOpcodeMessageWithoutData;})
      `uvm_fatal("randomize", "packet")
    packet.set_message(message);
    from_remote_vif.sender_cb.valid <= 1;
    from_remote_vif.sender_cb.packet <= {packet.pack_data(), packet.pack_header()};
    @(from_remote_vif.sender_cb);
    from_remote_vif.sender_cb.valid <= 0;
  endtask

  // Remote has only one request open at a time
  local function bit is_waiting();
    sideband_msg_e requests[$] = '{
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqRetrain,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable,
        SidebandMsgLinkMgmtRdiReqLinkError};
    foreach (requests[i])
      if (env.m_remote_agent.sequencer.has_open_link_request(requests[i])) return 1;
    return 0;
  endfunction

  local task wait_a_while(int unsigned least, int unsigned most);
    repeat ($urandom_range(most, least)) @(from_remote_vif.sender_cb);
  endtask
endclass

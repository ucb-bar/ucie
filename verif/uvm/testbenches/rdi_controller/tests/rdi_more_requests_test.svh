// Remote has requested LinkError and sends more requests in that state,
// including LinkError again. It only has to wait for the response to each
// request. The block must respond to each LinkError request and drop the
// others, also when software ends the LinkError
class rdi_more_requests_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 60;
  localparam int unsigned REST_MOST = 60;
  localparam int unsigned RESIDENCY_LEAST = 40;
  localparam int unsigned RESIDENCY_MOST = 200;
  localparam int unsigned MORE_MOST = 3;
  localparam int unsigned GAP_MOST = 8;

  // From a request to the response on the wire, plus some clocks
  localparam int unsigned ANSWER_MOST = 200;

  local virtual sideband_parallel_if from_remote_vif;
  local virtual phy_control_if phy_control_vif;

  `uvm_component_utils(rdi_more_requests_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void choose_timers();
    super.choose_timers();
    adapter_cfg.linkerror_residency =
        $urandom_range(RESIDENCY_MOST, RESIDENCY_LEAST);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!uvm_config_db #(virtual sideband_parallel_if)::get(
            null, "uvm_test_top.env.m_remote_agent.driver", "from_remote_vif", from_remote_vif))
      `uvm_fatal("no_interface", "no parallel interface from_remote_vif")
    phy_control_vif = env.training.phy_control_vif;
    env.refusals.has_late_answers = 1;
    env.training.has_own_events = 0;
    env.training.is_loss_hidden = 1;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    situation_log::expect_one("request_after_own_link_error");
    situation_log::expect_one("request_as_software_clears");
    repeat (ROUNDS) begin
      fork
        ask_adapter_for(RequestActive);
      join_none
      env.training.wait_for_training();

      // Remote's part of the entry into Active isn't relevant here
      partner.is_left_to_test = 1;
      repeat ($urandom_range(REST_MOST)) @(from_remote_vif.sender_cb);
      fail_and_go_on();
      partner.is_left_to_test = 0;
    end
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  local task fail_and_go_on();
    ask(SidebandMsgLinkMgmtRdiReqLinkError);
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);

    // RDI would follow a request of the Adapter before software ends the
    // LinkError
    if ($urandom_range(1)) ask_adapter_for(RequestNop);
    repeat ($urandom_range(MORE_MOST)) begin
      repeat ($urandom_range(REST_MOST)) @(from_remote_vif.sender_cb);
      if (phy_control_vif.sideband_is_down || is_waiting()) break;
      ask(pick_request());
      situation_log::note("request_after_own_link_error");
    end
    wait (phy_control_vif.ltsm_state inside {link_training_model::LtsmStateTrainError,
                                 link_training_model::LtsmStateReset});
    repeat (adapter_cfg.linkerror_residency) @(from_remote_vif.sender_cb);
    if (phy_control_vif.ltsm_state == link_training_model::LtsmStateTrainError &&
        env.m_rdi_agent.link.status == StatusLinkError && !is_waiting() &&
        phy_control_vif.only_remote_failed === 1) ask_as_software_clears();
  endtask

  local task ask_as_software_clears();
    fork
      send(pick_request());
      begin
        repeat ($urandom_range(GAP_MOST)) @(phy_control_vif.driver_cb);
        phy_control_vif.driver_cb.internal_reset <= 1;
        @(phy_control_vif.driver_cb);
        phy_control_vif.driver_cb.internal_reset <= 0;
      end
    join
    situation_log::note("request_as_software_clears");
  endtask

  // Returns with the response, or after a time limit if there is none
  local task ask(sideband_msg_e message);
    send(message);
    repeat (ANSWER_MOST) begin
      @(from_remote_vif.sender_cb);
      if (!is_waiting()) return;
    end
  endtask

  local function bit is_waiting();
    sideband_msg_e requests[$] = '{
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqRetrain,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable,
        SidebandMsgLinkMgmtRdiReqLinkError};
    foreach (requests[i])
      if (env.m_remote_agent.sequencer.has_open_link_request(requests[i])) return 1;
    return 0;
  endfunction

  local function sideband_msg_e pick_request();
    randcase
      1: return SidebandMsgLinkMgmtRdiReqActive;
      1: return SidebandMsgLinkMgmtRdiReqRetrain;
      1: return SidebandMsgLinkMgmtRdiReqLinkReset;
      1: return SidebandMsgLinkMgmtRdiReqDisable;
      1: return SidebandMsgLinkMgmtRdiReqLinkError;
    endcase
  endfunction

  // Request counts as open until the response arrives
  local task send(sideband_msg_e message);
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = message;
    request.waits_for_response = 0;
    request.start(env.m_remote_agent.sequencer);
  endtask
endclass

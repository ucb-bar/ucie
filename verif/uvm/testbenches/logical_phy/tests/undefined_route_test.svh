// Messages and completions with an undefined source or destination, from the
// remote in the row undefined_route_from_remote and from the local Adapter in
// undefined_route_from_adapter. One from the remote has to end the link, and
// one from the local Adapter must have no effect. At the end of MBTRAIN it is
// the message that the design waits for, so accepting it would bring up a link.
// In SBINIT it is one of the three messages that start a link, and the remote
// sends no valid one. route_checker has the rules for all of them
class undefined_route_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 48000;
  localparam int unsigned TRAINING_EPISODES = 4;
  localparam realtime TIME_TO_ACT = 1us;
  localparam realtime LINE_IS_FREE = 200ns;
  localparam int unsigned RESET_CLOCKS = 20;
  localparam logic [3:0] MBINIT_CODE = 2;
  localparam logic [3:0] MBTRAIN_CODE = 3;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] TRAINERROR_CODE = 7;

  local exit_watch watch;

  `uvm_component_utils(undefined_route_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
  endfunction

  virtual task run_stimulus();
    routed_packet_sequence::allow_invalid_routes();
    env.routes.needs_judged = '{is_sender("remote"), is_sender("adapter")};
    super.run_stimulus();
    if (is_sender("remote")) begin
      start_with_invalid_route(SidebandMsgSbInitOutOfReset);
      start_with_invalid_route(SidebandMsgSbInitDoneReq);
      start_with_invalid_route(SidebandMsgSbInitDoneResp);
    end
    for (int unsigned i = 0; i < TRAINING_EPISODES; i++) begin
      if (!is_sender(i % 2 ? "adapter" : "remote")) continue;
      send_at_end_of_training(.is_from_above(i % 2));
      bring_up_link();
      exchange_data();
    end

    // Each of the messages in turn, and a completion after the last one
    for (int unsigned i = 0; i <= routed_packet_sequence::ENDS_ACTIVE.size();
         i++) begin
      if (is_sender("remote")) send_in_active(.is_from_above(0), .kind(i));
      if (is_sender("adapter")) send_in_active(.is_from_above(1), .kind(i));
    end
    end_with_domain_reset();
    start_training();
    bring_up_link();
    exchange_data();
  endtask

  // +SENDER excludes the packets of the other sender
  local function bit is_sender(string name);
    string wanted;
    return !$value$plusargs("SENDER=%s", wanted) || wanted == name;
  endfunction

  // Status bits stay set until then, and each packet has to set one again
  local task end_with_domain_reset();
    end_link();
    leave_to_reset();
    testbench_clock_vif.apply_reset(RESET_CLOCKS);
  endtask

  local task start_with_invalid_route(sideband_msg_e message);
    `uvm_info("invalid_route", {"the remote in SBINIT, ", message.name()}, UVM_LOW)
    end_with_domain_reset();
    cfg.remote.misrouted_message = message;
    start_training();
    while (control_vif.link_state !== TRAINERROR_CODE) begin
      @(control_vif.cb);
      if (control_vif.link_state inside {[MBINIT_CODE:ACTIVE_CODE]})
        `uvm_fatal("invalid_route_has_no_effect", $sformatf(
            "expected no way out of SBINIT, actual state %0d",
            control_vif.link_state))
    end
    wait (env.remote.status.state == StateReset);
    cfg.remote.misrouted_message = SidebandMsgUndefined;
    bring_up_link();
    exchange_data();
  endtask

  local task send_in_active(bit is_from_above, int unsigned kind);
    routed_packet_sequence invalid_route_sequence =
        routed_packet_sequence::type_id::create("bad");
    end_with_domain_reset();
    start_training();
    bring_up_link();
    exchange_data();
    invalid_route_sequence.sends_completion = kind == routed_packet_sequence::ENDS_ACTIVE.size();
    if (!invalid_route_sequence.sends_completion)
      invalid_route_sequence.message = routed_packet_sequence::ENDS_ACTIVE[kind];
    invalid_route_sequence.draw_route(is_from_above);
    send(is_from_above, invalid_route_sequence);
    if (!is_from_above) wait (env.remote.status.state == StateReset);
    else if (rdi_vif.pl_state_sts !== StatusActive)
      `uvm_error("invalid_route_has_no_effect", $sformatf(
          "expected Active, actual %s",
          state_status_e'(rdi_vif.pl_state_sts)))
  endtask

  // Remote withholds its last request
  local task send_at_end_of_training(bit is_from_above);
    routed_packet_sequence invalid_route_sequence =
        routed_packet_sequence::type_id::create("bad");
    invalid_route_sequence.message = SidebandMsgMbTrainLinkSpeedDoneReq;
    invalid_route_sequence.draw_route(is_from_above);
    end_with_domain_reset();
    env.remote.status.holds_done_request = 1;
    start_training();
    watch.start_over();
    while (!watch.was_asked(SidebandMsgMbTrainLinkSpeedDoneResp)) @(control_vif.cb);
    #(LINE_IS_FREE);
    send(is_from_above, invalid_route_sequence);
    if (is_from_above && control_vif.link_state !== MBTRAIN_CODE ||
        watch.has_answered(SidebandMsgMbTrainLinkSpeedDoneResp))
      `uvm_error("invalid_route_has_no_effect", $sformatf(
          "expected the design to keep waiting, actual state %0d, response 0b%0b",
          control_vif.link_state, watch.has_answered(SidebandMsgMbTrainLinkSpeedDoneResp)))
    if (!is_from_above) wait (env.remote.status.state == StateReset);
    env.remote.status.holds_done_request = 0;
  endtask

  local task send(bit is_from_above, routed_packet_sequence invalid_route_sequence);
    `uvm_info("invalid_route", $sformatf("%s, %s from 0b%b to 0b%b",
        is_from_above ? "the local Adapter" : "the remote",
        invalid_route_sequence.sends_completion ? "a completion" :
            invalid_route_sequence.message.name(), invalid_route_sequence.source,
        invalid_route_sequence.destination), UVM_LOW)
    if (is_from_above) invalid_route_sequence.start(env.adapter_messages.bus.sequencer);
    else begin
      env.remote.messages.spoiler.note_undefined_message();
      invalid_route_sequence.start(env.sideband.sequencer);
    end
    #(TIME_TO_ACT);
  endtask
endclass

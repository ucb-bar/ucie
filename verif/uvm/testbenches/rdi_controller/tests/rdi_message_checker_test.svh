// Sends a short sequence of events and messages to the message checker. With an
// injected error one step of the sequence is missing or too early, and the
// checker must report it
class rdi_message_checker_test extends agent_base_test;
  typedef enum int {
    StoryErrorNone,
    StoryErrorActiveWithoutResponse,
    StoryErrorActiveLate,
    StoryErrorActiveRequestEarly,
    StoryErrorActiveRequestOnOldLink,
    StoryErrorActiveResponseEarly,
    StoryErrorPmMessageEarly,
    StoryErrorPmnakWithoutMessage,
    StoryErrorRemoteSleepGranted,
    StoryErrorRefusalEarly,
    StoryErrorRefusalLate,
    StoryErrorRetryEarly,
    StoryErrorRetrainUnannounced,
    StoryErrorAnswerInLinkError,
    StoryErrorRequestRefused,
    StoryErrorRefusedOnNextLink,
    StoryErrorRefusedOnWayToLinkError,
    StoryErrorRefusedInLinkError,
    StoryErrorExitUnannounced,
    StoryErrorExitAnsweredBefore,
    StoryErrorExitRequestedOnOldLink,
    StoryErrorLinkErrorUnannounced
  } story_error_e;

  rdi_message_checker message_checker;
  refused_packet_checker refusals;
  layer_link_status link;

  localparam realtime CLOCK_PERIOD = 1ns;
  localparam realtime WATCH_TIME = 20ns;
  localparam realtime ANSWER_LIMIT = 40ns;
  localparam realtime RETRY_TIME = 30ns;
  localparam realtime ACTIVE_LIMIT = 10ns;

  local story_error_e error;
  local layer_pins_s pins;

  `uvm_component_utils(rdi_message_checker_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string error_name;
    super.build_phase(phase);
    message_checker =
        rdi_message_checker::type_id::create("message_checker", this);
    refusals = refused_packet_checker::type_id::create("refusals", this);
    link = layer_link_status::type_id::create("link");
    refusals.link = link;
    message_checker.checks_linkerror_request = 1;
    message_checker.clock_period = CLOCK_PERIOD;
    message_checker.pm_watch_time = WATCH_TIME;
    message_checker.pm_answer_limit = ANSWER_LIMIT;
    message_checker.pm_retry_time = RETRY_TIME;
    message_checker.active_limit = ACTIVE_LIMIT;
    if (leaves_fault_out || !$value$plusargs("error=%s", error_name)) return;
    if (!enum_from_id #(story_error_e)::find(error_name, error))
      `uvm_fatal("error_name", {"unknown error ", error_name})
  endfunction

  virtual task run_stimulus();
    #1ns;
    pins.pl_state_sts = StatusReset;
    pins.lp_state_req = RequestNop;
    link.in_reset = 0;
    tell(LayerEventResetEnded);
    enter_active();
    if (error == StoryErrorRequestRefused) ask_to_sleep(1);
    ask_for_power_management();
    if (error != StoryErrorRetryEarly) #RETRY_TIME;
    ask_for_power_management();
    refuse_sleep();

    // Remote's own request makes the wait unnecessary
    ask_for_power_management();
    enter_retrain();
    enter_active();
    lose_link();
    enter_active();
    if (error == StoryErrorRefusedOnNextLink) ask_to_sleep(1);
    leave_through_active(SidebandMsgLinkMgmtRdiReqLinkReset, StatusLinkReset,
                         SidebandDirectionFromRemote, SidebandDirectionToRemote);
    enter_active();
    leave_through_active(SidebandMsgLinkMgmtRdiReqDisable, StatusDisabled,
                         SidebandDirectionToRemote, SidebandDirectionFromRemote);
  endtask

  // One die requests an exit before the two agree on Active, and the other
  // responds after that. RDI follows from the new Active
  local task leave_through_active(
      sideband_msg_e request, state_status_e target,
      sideband_direction_e asking, sideband_direction_e answering);
    sideband_msg_e response =
        sideband_message_table::get().response_to(request);
    if (error == StoryErrorExitRequestedOnOldLink) begin
      say(asking, request);
      lose_link();
    end else begin
      enter_retrain();
      if (error != StoryErrorExitUnannounced) say(asking, request);
      if (error == StoryErrorExitAnsweredBefore) say(answering, response);
    end
    enter_active();
    if (error == StoryErrorNone) say(answering, response);
    enter(target);
    show_presence(0);
    enter(StatusReset);
  endtask

  local task enter_active();
    ask(RequestNop);
    show_presence(1);
    if (error == StoryErrorActiveRequestEarly)
      say(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiReqActive);
    if (error == StoryErrorActiveResponseEarly)
      say(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiRspActive);
    ask(RequestActive);
    say(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiReqActive);
    say(SidebandDirectionFromRemote, SidebandMsgLinkMgmtRdiReqActive);
    say(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiRspActive);
    if (error != StoryErrorActiveWithoutResponse)
      say(SidebandDirectionFromRemote, SidebandMsgLinkMgmtRdiRspActive);
    if (error == StoryErrorActiveLate) #ACTIVE_LIMIT;
    enter(StatusActive);
  endtask

  local task ask_for_power_management();
    ask(RequestL1);
    if (error != StoryErrorPmMessageEarly) tell(LayerEventStallAcknowledged);
    say(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiReqL1);
    if (error != StoryErrorPmnakWithoutMessage)
      say(SidebandDirectionFromRemote, SidebandMsgLinkMgmtRdiRspPmnak);
    enter(StatusActivePmnak);
    ask(RequestActive);
    enter(StatusActive);
  endtask

  local task refuse_sleep();
    say(SidebandDirectionFromRemote, SidebandMsgLinkMgmtRdiReqL1);
    if (error != StoryErrorRefusalEarly) #WATCH_TIME;
    if (error == StoryErrorRefusalLate) #ANSWER_LIMIT;
    say(SidebandDirectionToRemote, error == StoryErrorRemoteSleepGranted
        ? SidebandMsgLinkMgmtRdiRspL1
                                                 : SidebandMsgLinkMgmtRdiRspPmnak);
  endtask

  local task enter_retrain();
    if (error != StoryErrorRetrainUnannounced) begin
      say(SidebandDirectionFromRemote, SidebandMsgLinkMgmtRdiReqRetrain);
      say(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiRspRetrain);
    end
    enter(StatusRetrain);
  endtask

  // LinkError overtakes the remote's request, and its next requests cross ours.
  // The block responds to none of them but must accept them
  local task lose_link();
    say(SidebandDirectionFromRemote, SidebandMsgLinkMgmtRdiReqRetrain);
    if (error != StoryErrorLinkErrorUnannounced) begin
      say(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiReqLinkError);
      ask_to_sleep(error == StoryErrorRefusedOnWayToLinkError);
    end
    enter(StatusLinkError);
    ask_to_sleep(error == StoryErrorRefusedInLinkError);
    if (error == StoryErrorAnswerInLinkError)
      say(SidebandDirectionToRemote, SidebandMsgLinkMgmtRdiRspRetrain);
    if (error != StoryErrorActiveRequestOnOldLink) show_presence(0);
    enter(StatusReset);
  endtask

  local task ask_to_sleep(bit was_refused);
    say(SidebandDirectionFromRemote, SidebandMsgLinkMgmtRdiReqL2, was_refused);
  endtask

  local task show_presence(bit is_present);
    layer_pins_s past = pins;
    if (pins.pl_inband_pres == is_present) return;
    pins.pl_inband_pres = is_present;
    tell(LayerEventPresenceChanged, past);
  endtask

  local task tell(layer_event_e kind, layer_pins_s past = pins);
    layer_event item = layer_event::type_id::create("item");
    item.kind = kind;
    item.past = past;
    item.now = pins;
    message_checker.write(item);
    #1ns;
  endtask

  local task ask(state_request_e request);
    layer_pins_s past = pins;
    pins.lp_state_req = request;
    tell(LayerEventRequestChanged, past);
  endtask

  local task enter(state_status_e status);
    layer_pins_s past = pins;
    pins.pl_state_sts = status;
    link.status = status;
    tell(LayerEventStatusChanged, past);
  endtask

  local task say(sideband_direction_e direction, sideband_msg_e message,
                 bit was_refused = 0);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.set_message(message);
    packet.direction = direction;
    packet.was_refused = was_refused;
    refusals.write(packet);
    message_checker.write_message(packet);
    #1ns;
  endtask
endclass

// Checker of the Adapter's messages with a planted fault. It receives one of
// these errors, as if the design had made it:
//   - RDI gets a request for a power management state
//   - Reset of the registers counts as a request for LinkReset
//   - PM request in Retrain is refused as late as in Active
//   - FDI returns to Active after an agreed exit
//   - Active is requested again after its answer
//   - Timeout follows our answer to an exit request
//   - FDI enters Active twice on its way down
//   - Our answer for Active is sent again after the one for the exit
//   - Answer that arrives after a Retrain has lost the link causes a new
//     request for Active, or takes FDI to Active
class faulty_message_checker extends adapter_message_checker;
  access_fault_e fault;
  int unsigned moments;

  // Our request for Active was sent since RDI last entered Active
  local bit has_asked;

  localparam int unsigned CLOCKS_LATE = 16;

  `uvm_component_utils(faulty_message_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault set for this checker")
  endfunction

  virtual function void note_rdi_event(layer_event item);
    layer_event changed = layer_event::type_id::create("changed");
    changed.kind = item.kind;
    changed.past = item.past;
    changed.now = item.now;
    if (fault == AccessFaultRequestsRdiForSleep && item.kind == LayerEventRequestChanged) begin
      changed.now.lp_state_req = RequestL1;
      moments++;
    end
    super.note_rdi_event(changed);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    super.note_register_event(item);
    if (fault == AccessFaultTakesResetBitForRequest && is_active(link.fdi) &&
        is_active(link.rdi) && item.settings.link_reset &&
        !item.past_settings.link_reset) begin
      sideband_packet request = sideband_packet::type_id::create("request");
      request.location = SidebandLocationRdi;
      request.direction = SidebandDirectionToRemote;
      request.set_message(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
      request.start_time = $realtime;
      moments++;
      super.note_message(request);
    end
  endfunction

  protected virtual function bit exit_answer_has_left();
    if (fault != AccessFaultTimesOutAfterAnswer) return super.exit_answer_has_left();
    moments++;
    return 1;
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    logic [3:0] actual = link.fdi;
    if (fault == AccessFaultEntersActiveTwice && from == StatusActive &&
        is_passing_active() &&
        actual inside {StatusLinkReset, StatusDisabled}) begin
      link.fdi = StatusRetrain;
      super.note_fdi_change(StatusActive, item);
      link.fdi = StatusActive;
      super.note_fdi_change(StatusRetrain, item);
      link.fdi = actual;
      moments++;
    end
    if (fault == AccessFaultAnswersActiveAgain && link.fdi == StatusActive &&
        owes_answered_exit()) moments++;
    if (fault == AccessFaultStaysAfterAgreedExit && from == StatusRetrain &&
        actual inside {StatusLinkReset, StatusDisabled} &&
        is_active(link.rdi)) begin
      link.fdi = StatusActive;
      moments++;
    end
    super.note_fdi_change(from, item);
    link.fdi = actual;
  endfunction

  virtual function void note_message(sideband_packet packet);
    sideband_packet changed;
    if (!$cast(changed, packet.clone())) `uvm_fatal("clone", "not a packet")
    if (fault == AccessFaultAnswersLateInRetrain && link.fdi === StatusRetrain &&
        packet.message == SidebandMsgLinkMgmtAdapter0RspPmnak) begin
      changed.start_time = packet.start_time + CLOCKS_LATE * cfg.clock_period;
      moments++;
    end
    super.note_message(changed);
    if (fault == AccessFaultRequestsTwiceForActive) ask_twice(packet);
    if (fault inside {AccessFaultRequestsInLostRetrain, AccessFaultEntersInLostRetrain} &&
        packet.direction == SidebandDirectionFromRemote && link.is_lost_in_retrain() &&
        packet.message == SidebandMsgLinkMgmtAdapter0RspActive)
      follow_lost_answer();
    if (fault == AccessFaultAnswersActiveAgain && packet.direction == SidebandDirectionToRemote &&
        packet.message inside {SidebandMsgLinkMgmtAdapter0RspLinkReset,
                               SidebandMsgLinkMgmtAdapter0RspDisable} &&
        owes_answered_exit()) begin
      sideband_packet again = sideband_packet::type_id::create("again");
      again.location = SidebandLocationRdi;
      again.direction = SidebandDirectionToRemote;
      again.set_message(SidebandMsgLinkMgmtAdapter0RspActive, 0);
      again.start_time = $realtime;
      super.note_message(again);
    end
  endfunction

  local function void follow_lost_answer();
    logic [3:0] actual = link.fdi;
    moments++;
    if (fault == AccessFaultRequestsInLostRetrain) begin
      super.note_message(make_request());
      return;
    end
    link.fdi = StatusActive;
    super.note_fdi_change(actual, null);
    link.fdi = actual;
  endfunction

  local function sideband_packet make_request();
    make_request = sideband_packet::type_id::create("request");
    make_request.location = SidebandLocationRdi;
    make_request.direction = SidebandDirectionToRemote;
    make_request.set_message(SidebandMsgLinkMgmtAdapter0ReqActive, 0);
    make_request.start_time = $realtime;
  endfunction

  local function void ask_twice(sideband_packet packet);
    if (packet.direction == SidebandDirectionToRemote) begin
      if (packet.message == SidebandMsgLinkMgmtAdapter0ReqActive)
        has_asked = is_active(link.rdi);
      return;
    end
    if (packet.message != SidebandMsgLinkMgmtAdapter0RspActive || packet.is_stall() ||
        !has_asked || !is_active(link.rdi)) return;
    has_asked = 0;
    moments++;
    super.note_message(make_request());
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (!is_active(link.rdi)) has_asked = 0;
    super.note_rdi_change(from, item);
  endfunction
endclass

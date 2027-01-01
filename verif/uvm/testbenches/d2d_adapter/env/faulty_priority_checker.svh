// Checker of the priority of the two exits with a planted fault. FDI appears in
// Reset as it enters Disabled, or its visit to Disabled or LinkReset is hidden
// or shown twice. Other faults add an answer that leaves with RDI down, on an
// idle bus or right behind a packet that was already in flight
class faulty_priority_checker extends exit_priority_checker;
  access_fault_e fault;
  int unsigned moments;

  `uvm_component_utils(faulty_priority_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault set for this checker")
  endfunction

  // Checker reads the state of FDI again as RDI changes and as an answer
  // leaves
  local function logic [3:0] hide_visit();
    logic [3:0] actual = link.fdi;
    if (is_hidden(actual)) link.fdi = StatusReset;
    return actual;
  endfunction

  local function bit is_hidden(logic [3:0] status);
    return fault == AccessFaultForgetsRemoteDisabled && status == StatusDisabled ||
           fault == AccessFaultForgetsRemoteLinkReset && status == StatusLinkReset;
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    logic [3:0] actual = hide_visit();
    super.note_rdi_change(from, item);
    link.fdi = actual;
  endfunction

  virtual function void note_rdi_event(layer_event item);
    logic [3:0] actual = hide_visit();
    super.note_rdi_event(item);
    link.fdi = actual;
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    logic [3:0] actual = link.fdi;
    if (is_hidden(actual)) begin
      moments++;
      return;
    end
    if (actual == StatusDisabled &&
        fault inside {AccessFaultStopsAtLinkReset, AccessFaultForgetsSeenDisabled}) begin
      moments++;
      link.fdi = StatusReset;
    end
    super.note_fdi_change(from, item);
    link.fdi = actual;
    if (fault == AccessFaultShowsExitTwice &&
        actual inside {StatusLinkReset, StatusDisabled}) repeat_visit(item);
  endfunction

  local function void repeat_visit(layer_event item);
    logic [3:0] actual = link.fdi;
    moments++;
    link.fdi = StatusReset;
    super.note_fdi_change(actual, item);
    link.fdi = actual;
    super.note_fdi_change(StatusReset, item);
  endfunction

  virtual function void note_message(sideband_packet packet);
    logic [3:0] actual = hide_visit();
    super.note_message(packet);
    link.fdi = actual;
    if (fault == AccessFaultAnswersWithoutLink && packet.direction == SidebandDirectionFromRemote &&
        packet.message == SidebandMsgLinkMgmtAdapter0ReqDisable &&
        is_link_down(link.rdi) && !link.has_new_link() &&
        packet.start_time > link.went_down_at + cfg.crossing_time())
      answer($realtime);
    if (fault == AccessFaultAnswersBehindTraffic && is_first_behind_fall(packet))
      answer($realtime + cfg.clock_period);
  endfunction

  // All conditions that would excuse the answer hold, except for the request
  local function bit is_first_behind_fall(sideband_packet packet);
    realtime start = $realtime + cfg.clock_period;
    return packet.direction == SidebandDirectionToRemote &&
           waiting.is_request_open() && !waiting.was_request_taken() &&
           waiting.is_late(start) && waiting.has_kept_bus(start);
  endfunction

  local function void answer(realtime start);
    sideband_packet response = sideband_packet::type_id::create("response");
    response.location = SidebandLocationRdi;
    response.direction = SidebandDirectionToRemote;
    response.set_message(SidebandMsgLinkMgmtAdapter0RspDisable, 0);
    response.start_time = start;
    moments++;
    super.note_message(response);
  endfunction
endclass

`uvm_analysis_imp_decl(_message)

// Status that software reads while a link is up and after a link ended. Each
// value has to match the remote and the wires, because software has no other
// source
class software_status_checker extends uvm_subscriber #(layer_event);
  uvm_analysis_imp_message #(sideband_packet,
                             software_status_checker) message_imp;

  remote_link_status status;

  // Channel between the design's Transmitters and the remote
  channel_faults wires;

  // Fewer Lanes than the module has aren't a degrade if software requested that
  // width
  lane_map_e target_width = LaneMapAll;

  realtime handshake_limit;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] MBTRAIN_CODE = 3;

  // From a message on the wire to the log
  localparam realtime LOG_TIME = 400ns;

  int unsigned links_judged;
  int unsigned ends_judged;

  // Message whose last bit has arrived still has to pass through the design's
  // Receiver. The design leaves TRAINERROR "as soon as possible", so a message
  // in the Receiver when RESET starts is lost like one that arrives in RESET
  localparam realtime TIME_IN_RECEIVER = 8 * 1.25ns;
  local int unsigned ends_lost;
  local realtime longest_to_log;

  // Remote's requests for LinkError by the state in which their last bit
  // arrived
  local int unsigned ends_in_state[logic [3:0]];
  local int unsigned logged_in_state[logic [3:0]];
  int unsigned edges_judged;

  // Remote performs a sweep for the design
  local bit is_sweeping;

  local virtual control_if control_vif;

  // Software clears both bits of the log, and each cycle with the pin high
  // would set the bit again. So each cause sets the bit once. These causes are
  // still pending
  local realtime ends_unlogged[$];
  local bit has_timed_out;

  // Active completes with the response and the remote's own request
  typedef struct {
    sideband_msg_e request;
    realtime request_time;
    bit has_answer;
    bit has_request;
  } open_request_s;

  // Requests of the design that may still time out
  local open_request_s open_requests[$];
  int unsigned ends_logged;
  int unsigned timeouts_logged;

  // Remote requested LinkError since the design was last in RESET
  local bit is_end_requested;

  // Delay that an injected fault adds to the design's messages
  local realtime added_delay;

  `uvm_component_utils(software_status_checker)

  covergroup links with function sample(lane_map_e map, bit is_reversed,
                                        bit is_x8);
    option.per_instance = 1;
    option.comment = "PHY Status, Current Lane Map and Error Log 0";
    lanes: coverpoint map {ignore_bins none = {LaneMapNone};}
    reversal: coverpoint is_reversed;
    half_module: coverpoint is_x8;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    message_imp = new("message_imp", this);
    links = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write(layer_event t);
    remote_link_status link = status.trained;
    if (t.kind == LayerEventResetStarted || t.kind == LayerEventStatusChanged &&
        t.now.pl_state_sts == StatusReset) begin
      is_end_requested = 0;
      has_timed_out = 0;
      ends_unlogged.delete();
      open_requests.delete();
    end
    if (is_active(t.now.pl_state_sts)) close_request(SidebandMsgLinkMgmtRdiReqActive);
    if (t.kind == LayerEventStatusChanged && t.now.pl_state_sts == StatusLinkError)
      drop_overtaken();
    if (t.kind != LayerEventStatusChanged || !is_active(t.now.pl_state_sts) ||
        is_active(t.past.pl_state_sts)) return;
    judging_log::note(get_name());
    links_judged++;
    links.sample(link.receive_map, wires.is_reversed, link.is_x8());
    expect_value("the width", 32'(control_vif.link_width), 32'(width_code()));
    expect_value("the rate", 32'(control_vif.rate_select), 32'(link.rate));
    expect_value("the reversal", 32'(control_vif.is_reversed),
                 32'(wires.is_reversed));
    expect_value("the degrade", 32'(control_vif.is_degraded),
                 32'(link.narrower_lanes() <
                     $countones(lanes_of(link.full_width()) &
                                lanes_of(target_width))));
    expect_value("the Lane map", 32'(control_vif.receive_lanes),
                 32'(lanes_of(link.transmit_map)));
    expect_value("the remote's clock phase",
                 32'(control_vif.remote_requests_quarter_rate),
                 32'(link.local_parameters.requests_quarter_rate));
    expect_value("the remote's swing", 32'(view().swing),
                 32'(link.local_parameters.voltage_swing));
    expect_value("the equalizer of the PHY", 32'(control_vif.has_equalizer),
                 32'(control_vif.requests_equalizer));
    expect_value("the termination of the PHY", 32'(control_vif.has_termination),
                 32'(control_vif.is_receiver_terminated));
  endfunction

  // Values of the active tuner, either software or hardware
  local function remote_view_s view();
    return control_vif.software_is_active === 1 ? control_vif.software_sees :
                                              control_vif.tuner_sees;
  endfunction

  // Remote ends a sweep for the design with its result
  local task await_edges(sideband_packet result);
    remote_view_s seen;
    bit is_over;
    fork
      begin
        fork
          begin
            wait (control_vif.reset === 1 || control_vif.link_state !== MBTRAIN_CODE);
            is_over = 1;
          end
          #LOG_TIME;
        join_any
        disable fork;
      end
    join
    if (is_over) return;
    judging_log::note(get_name());
    edges_judged++;
    seen = view();
    expect_value("the edges of the remote's sweep",
                 32'({seen.has_edges, seen.right_edge, seen.left_edge}),
                 32'({1'b1, result.data[15:0]}));
  endtask

  // Width code that software reads, which is the code of RDI
  local function bit [2:0] width_code();
    case (status.trained.narrower_lanes())
      DATA_LANES: return 3'b010;
      HALF_LANES: return 3'b001;
      default:    return 3'b000;
    endcase
  endfunction

  local function void expect_value(string what, int unsigned actual,
                                   int unsigned wanted);
    if (actual !== wanted)
      `uvm_error("status_matches_link", $sformatf("expected %s as %0h, actual %0h",
                                               what, wanted, actual))
  endfunction

  virtual function void write_message(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionToRemote) begin
      if (t.message == SidebandMsgStartRxInitDToCEyeSweepReq) is_sweeping = 1;
      if (is_request(t.message))
        open_requests.push_back('{t.message, $realtime, 0, 0});
      return;
    end

    // Design doesn't accept these messages
    if (!counts_for_design(t)) return;
    if (t.message == SidebandMsgRxInitDToCSweepDoneWithResults && is_sweeping &&
        t.message_info == 0) begin
      is_sweeping = 0;
      fork
        await_edges(t);
      join_none
    end

    // Any other value isn't a valid response
    if (t.message_info == 0) note_answer(t.message);
    if (t.message == SidebandMsgLinkMgmtRdiReqActive) begin
      foreach (open_requests[i])
        if (open_requests[i].request == SidebandMsgLinkMgmtRdiReqActive)
          open_requests[i].has_request = 1;
      close_if_through();
    end
    if (t.message != SidebandMsgLinkMgmtRdiReqLinkError) return;
    is_end_requested = 1;
    ends_in_state[control_vif.link_state]++;
    ends_unlogged.push_back($realtime);

    // Design accepts only patterns until a new training has its first
    // message
    if (control_vif.link_state inside {RESET_CODE, SBINIT_CODE}) return;
    fork
      await_log();
    join_none
  endfunction

  local static function bit is_request(sideband_msg_e message);
    return message inside {
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqRetrain,
        SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2,
        SidebandMsgLinkMgmtRdiReqLinkReset,
        SidebandMsgLinkMgmtRdiReqDisable, SidebandMsgLinkMgmtRdiReqLinkError};
  endfunction

  // PM refusal is the response to a request for either power state
  local static function bit answers(sideband_msg_e answer,
                                    sideband_msg_e request);
    case (answer)
      SidebandMsgLinkMgmtRdiRspActive: return request == SidebandMsgLinkMgmtRdiReqActive;
      SidebandMsgLinkMgmtRdiRspPmnak:  return request inside {SidebandMsgLinkMgmtRdiReqL1,
                                                         SidebandMsgLinkMgmtRdiReqL2};
      SidebandMsgLinkMgmtRdiRspRetrain:   return request == SidebandMsgLinkMgmtRdiReqRetrain;
      SidebandMsgLinkMgmtRdiRspLinkReset: return request == SidebandMsgLinkMgmtRdiReqLinkReset;
      SidebandMsgLinkMgmtRdiRspDisable:   return request == SidebandMsgLinkMgmtRdiReqDisable;
      SidebandMsgLinkMgmtRdiRspLinkError: return request == SidebandMsgLinkMgmtRdiReqLinkError;
      default:                            return 0;
    endcase
  endfunction

  local function void note_answer(sideband_msg_e answer);
    foreach (open_requests[i])
      if (!open_requests[i].has_answer &&
          answers(answer, open_requests[i].request)) begin
        open_requests[i].has_answer = 1;
        break;
      end
    close_if_through();
  endfunction

  local function void close_if_through();
    open_requests = open_requests.find(r) with (
        !r.has_answer || r.request == SidebandMsgLinkMgmtRdiReqActive &&
                         !r.has_request);
  endfunction

  // Only LinkError is relevant from here on. An earlier timeout may be its
  // cause, so that timeout stays recorded
  local function void drop_overtaken();
    open_requests = open_requests.find(r) with (
        r.request == SidebandMsgLinkMgmtRdiReqLinkError || is_late(r));
  endfunction

  local function bit is_late(open_request_s request);
    return $realtime >= request.request_time + handshake_limit - added_delay;
  endfunction

  local function void close_request(sideband_msg_e request);
    open_requests = open_requests.find(r) with (r.request != request);
  endfunction

  local task await_log();
    bit is_logged;
    realtime logged_at;
    logic [3:0] state = control_vif.link_state;
    realtime ended_at = $realtime;
    realtime reset_after = 1s;
    judging_log::note(get_name());
    ends_judged++;
    fork
      begin
        fork
          begin
            wait (control_vif.remote_requested_linkerror === 1);
            is_logged = 1;
            logged_at = $realtime;
          end
          wait (control_vif.reset === 1);
          #LOG_TIME;
          begin
            wait (control_vif.link_state === RESET_CODE);
            reset_after = $realtime - ended_at;
            wait (0);
          end
        join_any
        disable fork;
      end
    join
    if (is_logged) begin
      logged_in_state[state]++;
      if (logged_at - ended_at > longest_to_log)
        longest_to_log = logged_at - ended_at;
    end else if (reset_after < TIME_IN_RECEIVER) ends_lost++;
    else if (control_vif.reset === 0)
      `uvm_error("remote_end_logged", $sformatf(
          {"expected the remote's LinkError in the log, actual none. It came ",
           "in state %0d, with RESET %0t later"}, state, reset_after))
  endtask

  // This task checks the reverse direction, that neither bit is set without a
  // reason
  virtual task run_phase(uvm_phase phase);
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         added_delay))
      added_delay = 0;
    fork
      forever begin
        @(control_vif.cb iff control_vif.cb.remote_requested_linkerror === 1);
        if (control_vif.cb.reset === 0) judge_end_event();
      end
      forever begin
        @(control_vif.cb iff control_vif.cb.sideband_timeout_event === 1);
        if (control_vif.cb.reset === 0) judge_timeout_event();
      end
    join
  endtask

  // Request that the design didn't accept in SBINIT isn't a valid reason
  // later
  local function void judge_end_event();
    ends_logged++;
    while (ends_unlogged.size() > 0 &&
           $realtime > ends_unlogged[0] + LOG_TIME)
      void'(ends_unlogged.pop_front());
    if (ends_unlogged.size() > 0) begin
      void'(ends_unlogged.pop_front());
      return;
    end
    if (!is_end_requested)
      `uvm_error("remote_end_logged",
                 "expected a request of the remote first, actual none")
    else
      `uvm_error("logged_once", {"expected one clock for a LinkError request ",
                                 "of the remote, actual another"})
  endfunction

  // Each request may time out once, and only while it has no response
  local function void judge_timeout_event();
    timeouts_logged++;
    if (open_requests.size() > 0 && is_late(open_requests[0])) begin
      void'(open_requests.pop_front());
      has_timed_out = 1;
      return;
    end
    if (has_timed_out)
      `uvm_error("logged_once", $sformatf({"expected one pulse for a request ",
          "without a response, actual one more with %0d of them open"},
          open_requests.size()))
    else
      `uvm_error("sideband_timeout_logged", $sformatf(
          "expected a request without a response for %0t first, actual none",
          handshake_limit))
  endfunction

  // Checker that detects a missing response also requires the entry in the
  // log
  function void expect_timeout();
    if (control_vif.has_sideband_timeout !== 1)
      `uvm_error("sideband_timeout_logged",
                 "expected the timeout in the log at LinkError, actual none")
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("software_status_summary", $sformatf(
        {"%0d links, %0d ends by the remote and %0d of its sweeps checked, ",
         "%0d ends and %0d timeouts in the log"},
        links_judged, ends_judged, edges_judged, ends_logged,
        timeouts_logged), UVM_LOW)
    if (longest_to_log > 0 || ends_lost > 0)
      `uvm_info("remote_end_times", $sformatf(
          {"%0t at most from the last bit to the log, %0d lost in the ",
           "receiver as RESET began within %0t"},
          longest_to_log, ends_lost, TIME_IN_RECEIVER), UVM_LOW)
    foreach (ends_in_state[state])
      `uvm_info("remote_end_requests", $sformatf(
          "%0d requests for LinkError in state %0d, %0d logged",
          ends_in_state[state], state, logged_in_state.exists(state) ?
          logged_in_state[state] : 0), UVM_LOW)
  endfunction
endclass

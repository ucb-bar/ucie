// Edge of pl_clk_req or pl_stallreq that the local Adapter doesn't
// acknowledge. "The Adapter must respond", but the spec defines no time limit.
// The design waits for the time limit of a handshake. After that it enters
// LinkError and reports this once in the error log as an "implementation
// specific internal error"
class adapter_edge_watch extends uvm_component;
  typedef enum int {HandshakeEdgeClock, HandshakeEdgeStall} handshake_edge_e;

  // From the end of the time limit to the pins. The stall crosses to the data
  // clock. The spec gives no time, so this is a tolerance of the testbench
  localparam realtime TIME_TO_SHOW = 8 * 1.25ns;

  // Design counts from its decision to assert pl_stallreq, and the pin
  // follows after a crossing to the data clock. An Adapter that responds at the
  // very end of the time has exceeded it. pl_clk_req has no crossing
  localparam int unsigned CROSSING_PERIODS = 3;
  localparam realtime CROSSING_MORE = 1.25ns;

  // Same value as for a failed training
  localparam realtime LONGEST_ESCALATION = 1us;

  // Time limit of a handshake, 0 for no limit
  realtime handshake_limit;

  typedef struct {
    bit is_open;
    bit is_used_up;
    bit is_missed;
    realtime opened_at;
    realtime crossing;
    int unsigned reports;
    realtime reported_at;
    bit was_open_at_report;
  } wait_s;
  local wait_s waits[handshake_edge_e];
  local realtime longest_to_show[handshake_edge_e];
  local realtime longest_before[handshake_edge_e];

  // Last edges of the data clock, newest first
  local realtime data_edges[$];
  int unsigned missed[handshake_edge_e];
  int unsigned missed_with_link[handshake_edge_e];

  local virtual control_if control_vif;
  local virtual rdi_if rdi_vif;

  `uvm_component_utils(adapter_edge_watch)

  // RDI leaves Reset only with pl_clk_req asserted, and Active follows the
  // acknowledgment. So with the link up each edge has been acknowledged
  covergroup misses with function sample(handshake_edge_e kind, logic [3:0] status);
    option.per_instance = 1;
    option.comment = "edges that the local Adapter left without a response";
    which: coverpoint kind;
    in_status: coverpoint status {
      bins reset = {StatusReset};
      bins active = {StatusActive, StatusActivePmnak};
      bins retrain = {StatusRetrain};
      bins linkerror = {StatusLinkError};
      bins down = {StatusLinkReset, StatusDisabled};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    misses = new();
    longest_to_show = '{default: 0};
    longest_before = '{default: 0};
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  // 1 if the current report belongs to that edge
  function bit is_due(handshake_edge_e kind);
    realtime late;
    if (!waits.exists(kind) || handshake_limit == 0 ||
        !(waits[kind].is_open || waits[kind].is_used_up)) return 0;
    late = $realtime - waits[kind].opened_at - handshake_limit;
    return late >= -waits[kind].crossing && late <= TIME_TO_SHOW;
  endfunction

  local function void note_report(handshake_edge_e kind);
    realtime late = $realtime - waits[kind].opened_at - handshake_limit;
    waits[kind].reports++;
    waits[kind].reported_at = $realtime;
    waits[kind].was_open_at_report = waits[kind].is_open;
    if (late > longest_to_show[kind]) longest_to_show[kind] = late;
    if (-late > longest_before[kind]) longest_before[kind] = -late;
  endfunction

  local function realtime crossing_of(handshake_edge_e kind);
    if (kind != HandshakeEdgeStall || data_edges.size() <= CROSSING_PERIODS) return 0;
    return data_edges[0] - data_edges[CROSSING_PERIODS] + CROSSING_MORE;
  endfunction

  function bit explains_report();
    return is_due(HandshakeEdgeClock) || is_due(HandshakeEdgeStall);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      follow_data_clock();
    join_none
    forever begin
      layer_pins_s pins;
      @(control_vif.cb);
      pins = rdi_vif.monitor_cb.pins;
      if (control_vif.cb.reset !== 0) begin
        waits.delete();
        continue;
      end
      follow(HandshakeEdgeClock, pins.pl_clk_req !== pins.lp_clk_ack, pins);
      follow(HandshakeEdgeStall, pins.pl_stallreq !== pins.lp_stallack, pins);
      if (control_vif.cb.has_fatal_packet === 1)
        foreach (waits[kind]) if (is_due(kind)) note_report(kind);
    end
  endtask

  local task follow_data_clock();
    forever begin
      @(rdi_vif.monitor_transmit_cb);
      data_edges.push_front($realtime);
      if (data_edges.size() > CROSSING_PERIODS + 1)
        void'(data_edges.pop_back());
    end
  endtask

  local function void follow(handshake_edge_e kind, bit is_open, layer_pins_s pins);
    if (is_open && !(waits.exists(kind) && waits[kind].is_open))
      waits[kind] = '{is_open: 1, opened_at: $realtime,
                      crossing: crossing_of(kind), default: 0};
    waits[kind].is_open = is_open;
    if (!is_open || waits[kind].is_missed || !is_due(kind)) return;
    waits[kind].is_used_up = 1;
    if ($realtime < waits[kind].opened_at + handshake_limit) return;
    waits[kind].is_missed = 1;
    missed[kind]++;
    misses.sample(kind, pins.pl_state_sts);
    fork
      judge_report(kind);
    join_none
    if (!(is_active(pins.pl_state_sts) ||
          pins.pl_state_sts === StatusRetrain)) return;
    missed_with_link[kind]++;
    if (kind == HandshakeEdgeClock)
      `uvm_error("no_clock_edge_in_link", $sformatf(
          "expected a response to pl_clk_req 0b%0b before %s, actual none",
          pins.pl_clk_req, status_name(pins.pl_state_sts)))
    fork
      judge_escalation(kind);
    join_none
  endfunction

  // 1 if that edge caused the current LinkError. The edge was still missing at
  // the time of the report, was reported once, and the report is recent
  function bit has_ended_link(handshake_edge_e kind);
    return waits.exists(kind) && waits[kind].reports == 1 &&
           waits[kind].was_open_at_report &&
           $realtime - waits[kind].reported_at <= LONGEST_ESCALATION;
  endfunction

  // Two edges may time out together and share one cycle of the pin
  local task judge_report(handshake_edge_e kind);
    #(TIME_TO_SHOW);
    if (control_vif.reset !== 0) return;
    judging_log::note(get_name());
    if (waits[kind].reports == 1) return;
    if (waits[kind].reports == 2 && waits[HandshakeEdgeClock].is_missed &&
        waits[HandshakeEdgeStall].is_missed) return;
    `uvm_error("missing_handshake_edge_logged", $sformatf(
        "expected one report of a %s without a response, actual %0d",
        kind.name(), waits[kind].reports))
  endtask

  local task judge_escalation(handshake_edge_e kind);
    fork
      begin
        fork
          wait (rdi_vif.pl_state_sts === StatusLinkError &&
                rdi_vif.pl_trainerror === 1);
          @(posedge control_vif.reset);
          #(LONGEST_ESCALATION);
        join_any
        disable fork;
      end
    join
    if (control_vif.reset === 0 && (rdi_vif.pl_state_sts !== StatusLinkError ||
                                rdi_vif.pl_trainerror !== 1))
      `uvm_error("missing_handshake_edge_ends_link", $sformatf(
          "expected LinkError and pl_trainerror after a %s, actual %s, 0b%b",
          kind.name(), status_name(rdi_vif.pl_state_sts), rdi_vif.pl_trainerror))
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    foreach (missed[kind])
      `uvm_info("missing_handshake_edges", $sformatf(
          {"%0d of %s, %0d with the link up, shown at most %0t before and ",
           "%0t after the limit"},
          missed[kind], kind.name(), missed_with_link.exists(kind) ?
          missed_with_link[kind] : 0, longest_before[kind],
          longest_to_show[kind]), UVM_LOW)
  endfunction
endclass

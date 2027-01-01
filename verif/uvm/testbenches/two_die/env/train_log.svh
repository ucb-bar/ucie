`uvm_analysis_imp_decl(_packet_out)
`uvm_analysis_imp_decl(_packet_in)

// Record of one die's training. Software and the monitors add entries, and the
// record is printed at the end of the run, for a pass and for a fail.
class train_log extends uvm_component;
  // Number of recent sideband messages kept, to show where a training stopped
  localparam int LAST_MESSAGES = 6;
  localparam string GIVES_UP = "TRAINERROR Entry req";
  localparam string TX_RESULTS = "Tx Init D to C results resp";

  // First message of the two data Lane repairs, and the last one
  localparam string REPAIR_BEGINS [] = '{
    "MBINIT.REPAIRMB start req", "MBTRAIN.REPAIR init req"};
  localparam string REPAIR_ENDS [] = '{
    "MBINIT.REPAIRMB end resp", "MBTRAIN.REPAIR end resp"};

  // Registers of PhyTest's address space for one kind of setting
  typedef struct {
    uvm_reg_addr_t first;
    uvm_reg_addr_t last;
    string         steps;
    string         last_step;
  } phytest_use_t;

  uvm_analysis_imp #(link_window, train_log)          window_export;
  uvm_analysis_imp_packet_out #(sb_packet, train_log) packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, train_log)  packet_in_export;

  int           die_index;
  train_step    steps          [$];
  string        settings       [$];
  phytest_use_t phytest_writes [string];
  int unsigned  coarse_phase;
  int unsigned  phase_taps;
  bit           edge_sel;
  string        last_messages  [$];

  // Time at which each message was last sent, by its name
  realtime     sent_at [string];

  // Time at which a test last removed each message. The die still sent the
  // message.
  realtime     lost_at [string];

  // Time at which the last bit of each message last arrived
  realtime     arrived_at [string];

  // Last answer to a clock test that this die's transmitter started
  sb_packet    last_results;

  // Last Lane report of each die about its transmitter
  lane_map_e map_sent     = LaneMapAllLanes;
  lane_map_e map_received = LaneMapAllLanes;

  // Lanes of the receiver after the last repair that this die completed.
  // Empty before the first repair of a training from SBINIT on.
  lanes_t      kept_rx_lanes;

  // Message that completed this repair
  string       kept_since;

  // All Lane reports of this die since a test cleared the list
  lane_map_e   maps_sent [$];

  // Rounds in which this die has both reported its Lanes and answered the
  // remote's request, used by the checker of its Lanes
  width_round_t       width_rounds [$];
  local width_round_t round;
  local bit           round_named;

  // Lanes that this die found working in the first test of
  // MBINIT.REVERSALMB
  lanes_t   first_reversal;
  local bit reversal_seen;

  // Path that this die requested in each retrain, and the path that it
  // agreed to, since a test cleared the lists
  logic [2:0] retrain_asked  [$];
  logic [2:0] retrain_agreed [$];

  // One of the dies has only the lower 8 Lanes
  bit    narrow;
  string waiting_for = "software to start";

  // Time at which software last reset the controller or its link
  realtime reset_time;
  event    state_changed;

  // Last change of the clock phase, which stops the clock briefly. An end
  // time before the start time means that the change is still in progress.
  realtime clock_move_start;
  realtime clock_move_end;

  // Step that software works on. It can begin before the first message of the
  // step is on the wires
  string      software_step = "setup";
  link_window windows [$];

  // UI measured in the last test that this die received
  real ui_ps;
  bit  link_up;

  // Software has enabled the Raw Format
  bit          wants_raw_format;

  // Capabilities that the die advertised last, unless the testbench changed
  // them on the wires
  bit [63:0] last_offer;
  bit        offer_changed;

  // Dies agreed to take the link down, so a link that doesn't come up isn't
  // an error
  bit          taken_down;

  // Lanes with errors injected by the hardware at the request of a test, on
  // which no clock phase can pass
  lanes_t      stuck;

  // Test removes messages of either die, so the log no longer matches the
  // state of the dies
  bit          cut_off;

  // Sweeps of the remote for which software moved the local clock, and the
  // edges last reported to the remote
  int unsigned sweeps_answered;
  logic [7:0]  told_left;
  logic [7:0]  told_right;

  // Number of the next result in the test queue, or -1 after a reset, and
  // the training for which software last emptied that queue
  int          next_result = -1;
  int unsigned results_cleared;

  // Results of the local tests whose number was judged, and those without a
  // previous number to compare with. The latter is correct only for the first
  // result after a reset
  int unsigned results_numbered;
  int unsigned results_unnumbered;
  int unsigned resets_noted;
  int          link_rate_gts;
  int          link_width_code;
  bit [31:0]   uncorrectable;
  bit [31:0]   correctable;

  `uvm_component_utils(train_log)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    window_export     = new("window_export", this);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  function void note_reset();
    reset_time  = $realtime;
    next_result = -1;
    resets_noted++;
    kept_rx_lanes = '0;
  endfunction

  function void start_clock_move();
    clock_move_end   = 0;
    clock_move_start = $realtime;
  endfunction

  function void end_clock_move();
    clock_move_end = $realtime;
  endfunction

  function bit clock_moved_at(realtime moment);
    return clock_move_start > 0 && moment >= clock_move_start &&
           (clock_move_end < clock_move_start || moment <= clock_move_end);
  endfunction

  function void enter_state(ltsm_state_e state);
    train_step step;
    if (steps.size() > 0 && steps[$].state == state) return;
    step = train_step::type_id::create("step");
    step.state = state;
    step.start = $realtime;
    steps.push_back(step);
    -> state_changed;
    run_progress::tell({get_name(), " ", state.name()});
    `uvm_info("ltsm_state_entered", $sformatf("%s after %0.2f us", state.name(),
                                 $realtime / 1us), UVM_LOW)
  endfunction

  function int unsigned visits(ltsm_state_e state);
    foreach (steps[i]) visits += steps[i].state == state;
  endfunction

  function ltsm_state_e state();
    return steps.size() > 0 ? steps[$].state : LtsmStateReset;
  endfunction

  function void note(
    string measured, string chosen, int left_margin = -1, int right = -1,
    bit left_seen = 0, bit right_seen = 0
  );
    train_step step;
    if (steps.size() == 0) return;
    step              = steps[$];
    step.measured     = {step.measured, measured};
    step.chosen       = {step.chosen, chosen};
    step.margin_left  = left_margin;
    step.margin_right = right;
    step.left_seen    = left_seen;
    step.right_seen   = right_seen;
    `uvm_info("training_step", $sformatf("%s measured %s, chose %s",
                                 step.state.name(), measured, chosen), UVM_LOW)
  endfunction

  // Records the address of a setting and the training steps in which it was
  // written
  function void note_phytest(string reason, uvm_reg_addr_t address);
    phytest_use_t use_of_it;
    if (phytest_writes.exists(reason)) use_of_it = phytest_writes[reason];
    else use_of_it = '{first: address, last: address, default: ""};
    if (address < use_of_it.first) use_of_it.first = address;
    if (address > use_of_it.last) use_of_it.last = address;
    if (software_step != use_of_it.last_step)
      use_of_it.steps = {use_of_it.steps, " ", software_step};
    use_of_it.last_step = software_step;
    phytest_writes[reason] = use_of_it;
  endfunction

  function void remark(string text);
    if (steps.size() == 0) return;
    steps[$].remarks = {steps[$].remarks, ", ", text};
    `uvm_info("training_step", $sformatf("%s, %s", state().name(), text), UVM_LOW)
  endfunction

  // Training step is derived from the messages of the die
  function void write_packet_out(sb_packet packet);
    if (packet.is_message()) begin
      if (!was_under_way(packet)) follow_state(packet.msg_name());
      follow_error(packet.msg_name());
      follow_down(packet.msg_name());
      sent_at[packet.msg_name()] = packet.start_time;
      if (follow_width(packet, map_sent)) maps_sent.push_back(map_sent);
      follow_round(packet);
      follow_retrain(packet);
      follow_reversal(packet);
      follow_repair_end(packet.msg_name());
    end
    keep_message("sent    ", packet);
  endfunction

  // Request that was already in transmission when the training ended has to
  // finish. One that begins later counts, as TRAINERROR allows no such request.
  local function bit was_under_way(sb_packet packet);
    return state() == LtsmStateTrainError && packet.start_time < steps[$].start;
  endfunction

  // Returns the state that a packet belongs to
  function ltsm_state_e state_of(sb_packet packet);
    return was_under_way(packet) && steps.size() > 1 ?
           steps[$ - 1].state : state();
  endfunction

  function bit sent_since(string message, realtime since);
    return sent_at.exists(message) && sent_at[message] > since;
  endfunction

  local function bit lost_since(string message, realtime since);
    return lost_at.exists(message) && lost_at[message] > since;
  endfunction

  function void note_lost(string message);
    lost_at[message] = $realtime;
    follow_repair_end(message);
  endfunction

  function bit broken_off_since(realtime since);
    return sent_since(GIVES_UP, since) || arrived_since(GIVES_UP, since);
  endfunction

  function bit arrived_since(string message, realtime since);
    return arrived_at.exists(message) && arrived_at[message] > since;
  endfunction

  function void write_packet_in(sb_packet packet);
    if (packet.is_message()) begin
      follow_error(packet.msg_name());
      follow_down(packet.msg_name());
      arrived_at[packet.msg_name()] = $realtime;
      if (packet.msg_name() == TX_RESULTS) last_results = packet;
      void'(follow_width(packet, map_received));
      follow_repair_end(packet.msg_name());
    end
    keep_message("received", packet);
  endfunction

  local function bit follow_width(sb_packet packet, ref lane_map_e lane_map);
    if (packet.msg_name() == "SBINIT done req") lane_map = LaneMapAllLanes;
    if (!(packet.msg_name() inside {"MBINIT.REPAIRMB apply degrade req",
                                    "MBTRAIN.REPAIR Apply degrade req"}))
      return 0;
    lane_map = lane_map_e'(packet.msginfo());
    return 1;
  endfunction

  // Die has completed a repair once its answer was sent completely and that
  // of the other die has arrived. This also holds if a test then removed the
  // answer that it sent. Lanes reported in a repair that is given up before
  // that are never used.
  local function void follow_repair_end(string name);
    if (name == "SBINIT done req") kept_rx_lanes = '0;
    foreach (REPAIR_ENDS[i])
      if (name == REPAIR_ENDS[i]) begin
        realtime since = sent_at.exists(REPAIR_BEGINS[i]) ?
                         sent_at[REPAIR_BEGINS[i]] : 0;
        if ((sent_since(name, since) || lost_since(name, since)) &&
            arrived_since(name, since)) begin
          kept_rx_lanes = rx_lanes();
          kept_since    = name;
          `uvm_info("lanes_kept", $sformatf(
            "sent and got %s, so the Lanes 0x%0h stay in use", name,
            kept_rx_lanes), UVM_LOW)
        end
      end
  endfunction

  // The two messages may be sent in either order. The Lanes in use are known
  // only after both.
  local function void follow_round(sb_packet packet);
    case (packet.msg_name())
      "MBINIT.REPAIRMB start req", "MBTRAIN.REPAIR init req": begin
        round_named    = 0;
        round.answered = 0;
      end
      "MBINIT.REPAIRMB apply degrade req", "MBTRAIN.REPAIR Apply degrade req":
        round_named = 1;
      "MBINIT.REPAIRMB apply degrade resp", "MBTRAIN.REPAIR Apply degrade resp":
        round.answered = packet.start_time;
      default: return;
    endcase
    if (!round_named || round.answered == 0) return;
    round.in_use = tx_lanes();
    round.good   = good_tx_lanes();
    if (!no_lane_works() && map_received != LaneMapNoLanes)
      width_rounds.push_back(round);
    round_named    = 0;
    round.answered = 0;
  endfunction

  local function void follow_reversal(sb_packet packet);
    case (packet.msg_name())
      "MBINIT.REVERSALMB init req": reversal_seen = 0;
      "MBINIT.REVERSALMB result resp": begin
        if (!reversal_seen) first_reversal = lanes_t'(packet.data);
        reversal_seen = 1;
      end
      default: ;
    endcase
  endfunction

  local function void follow_retrain(sb_packet packet);
    case (packet.msg_name())
      "PHYRETRAIN.retrain start req":
        retrain_asked.push_back(packet.msginfo());
      "PHYRETRAIN.retrain start resp":
        retrain_agreed.push_back(packet.msginfo());
      default: ;
    endcase
  endfunction

  // Returns the data Lanes in use in each direction. No register shows those of
  // the transmitter, so both are derived from the messages.
  function lanes_t tx_lanes();
    return used_lanes(map_sent, map_received);
  endfunction

  // Returns the Lanes that the die's own test of its transmitter found working.
  // A remote that reports fewer only narrows the receiver in that pass.
  function lanes_t good_tx_lanes();
    return used_lanes(map_sent, LaneMapAllLanes);
  endfunction

  function lanes_t rx_lanes();
    return used_lanes(map_received, map_sent);
  endfunction

  // Returns whether the current or the last training began with a Retrain
  function bit in_retrain();
    for (int i = steps.size() - 1; i >= 0; i--) begin
      if (steps[i].state == LtsmStatePhyRetrain) return 1;
      if (steps[i].state == LtsmStateSbinit) return 0;
    end
    return 0;
  endfunction

  // Returns a label of the case for the statistics of the Current Lane Map
  function string map_case();
    return $sformatf("a %s with %s", in_retrain() ? "retrain" :
                     "first training", kept_since);
  endfunction

  function bit no_lane_works();
    return map_sent == LaneMapNoLanes;
  endfunction

  // Die without a bad Lane uses the report of the die that has some
  local function lanes_t used_lanes(lane_map_e lane_map, lane_map_e other);
    return lanes_of(lane_map == LaneMapAllLanes ? other : lane_map) &
           lanes_of(narrow ? LaneMapLanes0To7 : LaneMapAllLanes);
  endfunction

  // Answer takes the sender and the receiver to TRAINERROR
  local function void follow_error(string message);
    if (message == "TRAINERROR Entry resp") enter_state(LtsmStateTrainError);
  endfunction

  local function void follow_down(string message);
    if (!(message inside {"LinkMgmt.RDI.Rsp.LinkReset",
                          "LinkMgmt.RDI.Rsp.Disable"})) return;
    link_up    = 0;
    taken_down = 1;
    enter_state(LtsmStateReset);
  endfunction

  local function void follow_state(string message);
    ltsm_state_e parsed_state = LtsmStateReset;
    string       step;

    // Answers can still arrive during the next step, so only requests count
    if (message == "LinkMgmt.RDI.Req.Active" && state() == LtsmStateLinkSpeed) begin
      enter_state(LtsmStateLinkInit);
      return;
    end
    if (message.len() < 3 || message.substr(message.len() - 3,
                                            message.len() - 1) != "req") return;
    if (starts_with(message, "TRAINERROR")) return;
    do begin
      step = step_name(parsed_state);
      if (starts_with(message, {"MBINIT.", step, " "}) ||
          starts_with(message, {"MBTRAIN.", step, " "}) ||
          starts_with(message, {step, " "}) ||
          starts_with(message, {step, "."})) begin
        enter_state(parsed_state);
        return;
      end
      parsed_state = parsed_state.next();
    end while (parsed_state != parsed_state.first());
  endfunction

  static function bit starts_with(string text, string head);
    return text.len() >= head.len() && text.substr(0, head.len() - 1) == head;
  endfunction

  local function void keep_message(string way, sb_packet packet);
    last_messages.push_back($sformatf(
      "%10.3f us  %s %s", packet.start_time / 1us, way,
      packet.convert2string()));
    if (last_messages.size() > LAST_MESSAGES) void'(last_messages.pop_front());
  endfunction

  // Sweep creates one window per point under the same label. The last one is
  // kept, since it belongs to the setting in use at the end of the step.
  function void write(link_window window);
    if (window.mean_ui() > 0.0) ui_ps = window.mean_ui();
    foreach (windows[i])
      if (windows[i].label == window.label) begin
        windows[i] = window;
        return;
      end
    windows.push_back(window);
  endfunction

  function void report_phase(uvm_phase phase);
    string text = "\n";
    text = {text, $sformatf("==== Training report, %s ====\n", get_name())};
    text = {text, $sformatf("Link       %s", link_up ? "up" : "DOWN")};
    if (link_up)
      text = {text, $sformatf(" at %0d GT/s, width code %0d", link_rate_gts,
                        link_width_code)};
    text = {text, $sformatf("\nLast state %s\nWaiting on %s\n", state().name(),
                      waiting_for)};
    text = {text, $sformatf("Errors     uncorrectable %h, correctable %h\n",
                      uncorrectable, correctable)};
    text = {text, $sformatf(
      "Clock phase %0d taps at the end, coarse %0d, gate edge select %b\n",
      phase_taps, coarse_phase, edge_sel)};
    text = {text, $sformatf(
      "Results    %0d numbers checked, %0d not, software resets %0d\n",
      results_numbered, results_unnumbered, resets_noted)};
    foreach (settings[i]) text = {text, "Setting    ", settings[i], "\n"};
    text = {text, "Step                 at us     what software did\n"};
    foreach (steps[i]) text = {text, step_row(steps[i])};
    text = {text, "Wires into this die, clock edge against data edges, in ps\n"};
    text = {text, "  data lead/lag    Valid lead/lag   UI      after message\n"};
    foreach (windows[i]) text = {text, window_row(windows[i])};
    text = {text, "Last sideband messages\n"};
    foreach (last_messages[i]) text = {text, "  ", last_messages[i], "\n"};
    text = {text, "PhyTest-space registers written\n"};
    foreach (phytest_writes[reason])
      text = {text, $sformatf("  %h to %h, %s, in%s\n",
                        16'(phytest_writes[reason].first),
                        16'(phytest_writes[reason].last), reason,
                        phytest_writes[reason].steps)};
    `uvm_info("training_report", text, UVM_LOW)
  endfunction

  local function string step_row(train_step step);
    string text = $sformatf("  %-20s %8.2f", step.state.name(), step.start / 1us);
    if (step.measured != "")
      text = {text, "  measured ", step.measured, ", chose ", step.chosen};
    return {text, margins(step), step.remarks, "\n"};
  endfunction

  // Sweep without a failing point has no margin, only the range that was
  // tried
  local function string margins(train_step step);
    if (step.margin_left < 0 && step.margin_right < 0) return "";
    if (!step.left_seen && !step.right_seen)
      return ", NO EDGE SEEN, so this is no evidence for the setting";
    return {side("left", step.margin_left, step.left_seen),
            side("right", step.margin_right, step.right_seen)};
  endfunction

  local function string side(string name, int margin, bit seen);
    if (margin < 0) return "";
    if (seen) return $sformatf(", margin %0d %s", margin, name);
    return $sformatf(", margin at least %0d %s with no edge seen", margin,
                     name);
  endfunction

  local function string window_row(link_window w);
    return $sformatf("  %s  %s  %6.2f  %s\n",
                     pair(w.worst_lead(0, UCIE_LANES - 1),
                          w.worst_lag(0, UCIE_LANES - 1)),
                     pair(w.worst_lead(LINK_VALID, LINK_VALID),
                          w.worst_lag(LINK_VALID, LINK_VALID)),
                     w.mean_ui(), w.label);
  endfunction

  local function string pair(real lead, real lag);
    if (lead >= LINK_NO_MARGIN || lag >= LINK_NO_MARGIN)
      return "      -        ";
    return $sformatf("%6.1f / %6.1f", lead, lag);
  endfunction
endclass

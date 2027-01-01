// In MBINIT.REPAIRVAL the design's Valid Transmitter is enabled only for its
// pattern, "When not transmitting the VALTRAIN pattern, the transmitters for
// TVLD_L and TRDVLD_L are disabled (tri-stated)". The steps of the spec define
// the limits.
// 2. "After receiving the sideband message {MBINIT.REPAIRVAL init resp}, the
//   UCIe Module sends 128 iterations of VALTRAIN pattern", so not before that.
// 4. "After completing pattern transmission, the UCIe Module must send
//   {MBINIT.REPAIRVAL result req}". The PHY still transmits words that it
//   accepted, so the design may send this message with the Transmitter enabled.
// 5. "The UCIe Module Partner must stop comparison and respond with
//   {MBINIT.REPAIRVAL result resp}", so the pattern has ended by then.
class valid_window_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_packet #(sideband_packet, valid_window_checker) packet_imp;
  uvm_analysis_imp_event #(layer_event, valid_window_checker) event_imp;
  uvm_analysis_imp_wire #(mainband_slice, valid_window_checker) wire_imp;

  typedef enum int {WindowPositionOutside, WindowPositionBefore, WindowPositionInside,
      WindowPositionAfter} window_position_e;

  local virtual word_port_if word_port_vif;
  local window_position_e place;
  local bit has_pattern;
  local realtime off_at;
  local realtime last_word_at;

  // Last UI of the pattern and its postamble have ended on the wire
  local realtime wire_is_done;
  int unsigned windows_judged;

  `uvm_component_utils(valid_window_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
    wire_imp = new("wire_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual word_port_if)::get(this, "", "vif", word_port_vif))
      `uvm_fatal("missing_interface", "no word_port_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever @(negedge word_port_vif.transmit_valid_enable) off_at = $realtime;
      forever @(posedge word_port_vif.transmit_valid_enable) judge_on();
    join
  endtask

  local function void judge_on();
    if (place == WindowPositionBefore)
      `uvm_error("valid_released",
                 "expected Valid off until the remote's {init resp}, actual on")
    if (place == WindowPositionAfter)
      `uvm_error("valid_released",
                 "expected Valid off after its pattern, actual on again")
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted || t.now.pl_trainerror) place = WindowPositionOutside;
  endfunction

  // Design may leave the state once it has the remote's {done resp}
  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern || t.message == SidebandMsgTrainErrorEntryReq)
      place = WindowPositionOutside;
    else if (t.direction == SidebandDirectionToRemote &&
             t.message == SidebandMsgMbInitRepairValInitReq) enter();
    else if (t.direction == SidebandDirectionFromRemote) note_remote(t.message);
  endfunction

  local function void enter();
    place = WindowPositionBefore;
    has_pattern = 0;
    if (word_port_vif.transmit_valid_enable === 1) judge_on();
  endfunction

  local function void note_remote(sideband_msg_e message);
    case (message)
      SidebandMsgMbInitRepairValInitResp:
        if (place == WindowPositionBefore) place = WindowPositionInside;
      SidebandMsgMbInitRepairValResultResp: if (place == WindowPositionInside) judge_end();
      SidebandMsgMbInitRepairValDoneResp: place = WindowPositionOutside;
      default: ;
    endcase
  endfunction

  local function void judge_end();
    place = WindowPositionAfter;
    judging_log::note(get_name());
    windows_judged++;
    if (word_port_vif.transmit_valid_enable !== 0) begin
      `uvm_error("valid_released",
                 "expected Valid off by the remote's {result resp}, actual on")
      return;
    end
    if (!has_pattern) return;
    `uvm_info("valid_window_summary", $sformatf(
        "off %.2f ns after the last word was taken, %.2f ns after the wire",
        (off_at - last_word_at) / 1ns, (off_at - wire_is_done) / 1ns), UVM_LOW)
    if (off_at < wire_is_done)
      `uvm_error("valid_receiver_stays_enabled", $sformatf(
          "expected Valid on until %0t, actual off %.2f ns before",
          wire_is_done, (wire_is_done - off_at) / 1ns))
  endfunction

  local function bit has_high_valid(mainband_slice t);
    foreach (t.levels[ui]) if (t.levels[ui].valid) return 1;
    return 0;
  endfunction

  // Word at the pins of the design when the PHY accepts it
  virtual function void write(mainband_slice t);
    if (place != WindowPositionInside || !has_high_valid(t)) return;
    has_pattern = 1;
    last_word_at = t.start;
  endfunction

  // Same word on the wire. A frame ends half a group after its last high UI
  virtual function void write_wire(mainband_slice t);
    if (place != WindowPositionInside || !has_high_valid(t)) return;
    foreach (t.levels[ui])
      if (t.levels[ui].valid)
        wire_is_done = t.start + t.unit_interval() *
            (ui + 1 + GROUP_UI / 2 + postamble_groups(0) * GROUP_UI);
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("valid_windows", $sformatf("%0d checked", windows_judged), UVM_LOW)
  endfunction
endclass

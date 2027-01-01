`uvm_analysis_imp_decl(_flit)

// Valid group in Active that is neither a frame nor empty has to be reported
// and has to result in a Retrain, "Local PHY must initiate retrain on detecting
// a Valid framing error". The wires show when such a group was sent
class framing_error_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_event #(layer_event, framing_error_checker) event_imp;
  uvm_analysis_imp_packet #(sideband_packet, framing_error_checker) packet_imp;
  uvm_analysis_imp_flit #(layer_flit, framing_error_checker) flit_imp;

  remote_link_status status;
  valid_error_checker valid_errors;

  // Spec defines no time for either one. The first value is much longer
  // than the delay of the data to RDI, the second one is a fraction of the 8 ms
  // timeout of a state
  localparam realtime REPORT_LIMIT = 1us;
  realtime retrain_limit;

  int unsigned word_bytes;

  local virtual rdi_if rdi_vif;

  // Bytes since the last entry into Active, on the wires until the first broken
  // group and on RDI without an error
  local int unsigned bytes_sent;
  local int unsigned bytes_delivered;

  local bit is_message_corrupted_now;
  local bit is_reported;
  local bit is_requested_now;

  // 1 if RDI has been in Retrain since the last broken frame
  bit is_retrained;
  local bit is_link_lost;
  int unsigned errors_judged;

  `uvm_component_utils(framing_error_checker)

  covergroup corrupted_frames with function sample(
      data_rate_e rate, bit [GROUP_UI-1:0] wrong_ui, bit is_first,
      bit is_in_gap);
    option.per_instance = 1;
    option.comment = "VALID-03, frames of Valid broken in Active";
    at_rate: coverpoint rate {
      bins rates[] = {DataRate4Gt, DataRate8Gt, DataRate12Gt, DataRate16Gt, DataRate24Gt,
                      DataRate32Gt};
    }
    how_many: coverpoint $countones(wrong_ui) {bins ui[] = {1, 2, 3};}
    starts_wrong: coverpoint wrong_ui[0];
    first_in_active: coverpoint is_first;
    in_gap: coverpoint is_in_gap;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    packet_imp = new("packet_imp", this);
    flit_imp = new("flit_imp", this);
    corrupted_frames = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  // Group as it arrives at the design's PHY
  virtual function void write(mainband_slice t);
    bit [GROUP_UI-1:0] valid;
    if (status.state != StateActive || is_message_corrupted_now) return;
    foreach (t.levels[ui]) valid[ui] = t.levels[ui].valid;
    if (valid == 0) return;
    if (valid == VALID_FRAME) begin
      bytes_sent += $countones(lanes_of(status.transmit_map));
      return;
    end
    is_message_corrupted_now = 1;
    is_reported = 0;
    is_requested_now = 0;
    is_retrained = 0;
    is_link_lost = 0;
    valid_errors.corrupted_frames = 1;
    note_frame(t.rate, valid);
    fork
      judge_report();
      judge_retrain();
    join_none
  endfunction

  // At most three UI are wrong, so a group differs less from its original value
  // than from the other one
  local function void note_frame(data_rate_e rate, bit [GROUP_UI-1:0] valid);
    bit is_in_gap = $countones(valid) < $countones(valid ^ VALID_FRAME);
    corrupted_frames.sample(rate, is_in_gap ? valid : valid ^ VALID_FRAME,
                         bytes_sent == 0, is_in_gap);
    `uvm_info("corrupted_message_group", $sformatf("Valid 0b%08b, UI 0 on the right, %s",
        valid, is_in_gap ? "in a gap" : "a frame"), UVM_LOW)
  endfunction

  local task judge_report();
    judging_log::note(get_name());
    errors_judged++;
    fork
      begin
        fork
          wait (is_reported || is_link_lost);
          #(REPORT_LIMIT);
        join_any
        disable fork;
      end
    join
    if (!is_reported && !is_link_lost)
      `uvm_error("framing_error_reported",
                 "expected pl_error for a broken frame of Valid, actual none")
  endtask

  local task judge_retrain();
    fork
      begin
        fork
          wait (is_retrained || is_link_lost);
          #(retrain_limit);
        join_any
        disable fork;
      end
    join
    if (!is_retrained && !is_link_lost)
      `uvm_error("framing_error_retrains",
                 "expected a Retrain after a broken frame, actual none")
  endtask

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(rdi_vif.monitor_receive_cb);
      if (is_message_corrupted_now && !is_reported &&
          rdi_vif.monitor_receive_cb.pins.pl_error === 1) note_report();
    end
  endtask

  // "the error indication reaches the Adapter before or at the same time as the
  // corrupted data", so correct words directly before it may be lost with it
  local function void note_report();
    is_reported = 1;
    `uvm_info("framing_error_latency", $sformatf("%0d good words lost before it",
        int'(bytes_sent / word_bytes) - int'(bytes_delivered / word_bytes)),
        UVM_LOW)
  endfunction

  // Neither the broken group nor anything after it may be delivered as correct
  virtual function void write_flit(layer_flit t);
    if (t.direction != LayerDirectionUpward || t.has_error) return;
    bytes_delivered += t.data.size();
    if (is_message_corrupted_now && bytes_delivered > bytes_sent)
      `uvm_error("data_parity_error_marked", $sformatf(
          "expected at most %0d good bytes before a broken frame, actual %0d",
          bytes_sent, bytes_delivered))
  endfunction

  // Remote may have requested a Retrain first
  virtual function void write_packet(sideband_packet t);
    if (!t.is_clock_pattern && t.message == SidebandMsgLinkMgmtRdiReqRetrain)
      is_requested_now = 1;
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) is_link_lost = 1;
    if (t.kind != LayerEventStatusChanged) return;
    if (is_link_down(t.now.pl_state_sts)) is_link_lost = 1;
    if (t.now.pl_state_sts == StatusRetrain) begin
      if (is_message_corrupted_now && !is_requested_now)
        `uvm_error("framing_error_requests_retrain",
                   "expected {LinkMgmt.RDI.Req.Retrain} first, actual none")
      is_retrained = 1;
    end
    if (is_active(t.now.pl_state_sts) && !is_active(t.past.pl_state_sts)) begin
      is_message_corrupted_now = 0;
      bytes_sent = 0;
      bytes_delivered = 0;
    end
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("framing_errors_summary", $sformatf("%0d checked", errors_judged), UVM_LOW)
  endfunction
endclass

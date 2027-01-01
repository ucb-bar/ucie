// Order of the design's responses in MBTRAIN.RXCLKCAL. The forwarded clock and
// Track run before the response to the start request, and are parked before the
// response to the done request unless the remote requested a free-running
// clock. At the pins of the design the first bit of the response counts. On the
// wire, after the PHY, the last bit counts, because the remote acts only on
// complete messages
class calibration_order_checker extends uvm_subscriber #(mainband_slice);
  uvm_analysis_imp_packet #(sideband_packet, calibration_order_checker)
      packet_imp;

  remote_link_status status;
  bit is_on_wire;

  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam int unsigned MESSAGE_BITS = 64;

  // Word is complete only at its end, so the check waits for the last words
  localparam int unsigned WORDS_TO_WAIT = 2;

  local virtual sideband_start_if sideband_start_vif;
  local lane_motion clock;
  local lane_motion track;
  local bit is_ending;

  `uvm_component_utils(calibration_order_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    clock = lane_motion::type_id::create("clock");
    track = lane_motion::type_id::create("track");
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual sideband_start_if)::get(this, "", "starts",
                                                         sideband_start_vif))
      `uvm_fatal("missing_interface", "no sideband_start_if named starts")
  endfunction

  virtual function void write(mainband_slice t);
    if (t.drives.clock) clock.start_word(t);
    if (t.drives.track) track.start_word(t);
    foreach (t.levels[ui]) begin
      realtime start = t.start + ui * t.unit_interval();
      if (t.drives.clock)
        clock.take(t.levels[ui].clock_p, start, t.unit_interval());
      if (t.drives.track)
        track.take(t.levels[ui].track, start, t.unit_interval());
    end
  endfunction

  // Response that was queued may still be sent after {TRAINERROR Entry req}
  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) is_ending = 0;
    else if (t.message == SidebandMsgTrainErrorEntryReq) is_ending = 1;
    if (is_ending || t.is_clock_pattern || t.direction != SidebandDirectionToRemote) return;
    if (t.message inside {SidebandMsgMbTrainRxClkCalStartResp,
                          SidebandMsgMbTrainRxClkCalDoneResp})
      judge_later(t.message == SidebandMsgMbTrainRxClkCalStartResp, deadline());
  endfunction

  local function realtime deadline();
    return is_on_wire ? sideband_start_vif.first_bit + (MESSAGE_BITS - 1) * SIDEBAND_UI :
                        sideband_start_vif.first_bit;
  endfunction

  local function void judge_later(bit is_start, realtime latest);
    realtime wait_time =
        WORDS_TO_WAIT * WORD_UI * unit_interval_of(status.rate);
    fork
      begin
        #(wait_time);
        if (is_start) judge_start(latest);
        else judge_end(latest);
      end
    join_none
  endfunction

  local function void judge_start(realtime latest);
    judge(is_on_wire ? "clock_enabled_in_time" : "clock_before_resp",
          "a running clock", clock.runs_since, latest);
    judge(is_on_wire ? "track_enabled_in_time" : "track_before_resp",
          "a running Track", track.runs_since, latest);
  endfunction

  local function void judge_end(realtime latest);
    if (!status.local_parameters.requests_running_clock)
      judge(is_on_wire ? "clock_disabled_in_time" : "clock_idle_before_resp",
            "a low clock", clock.level ? $realtime : clock.moved_at, latest);
    judge(is_on_wire ? "track_disabled_in_time" : "track_idle_before_resp",
          "a low Track", track.level ? $realtime : track.moved_at, latest);
  endfunction

  local function void judge(string rule_id, string wanted, realtime moment,
                            realtime latest);
    judging_log::note(get_name());
    `uvm_info("calibration_margin", $sformatf(
        "%s at %s by %.2f ns", rule_id, status.rate.name(),
        (latest - moment) / 1ns), UVM_LOW)
    if (moment > latest)
      `uvm_error(rule_id, $sformatf(
          "expected %s by %0t at %s, actual %.2f ns later", wanted, latest,
          status.rate.name(), (moment - latest) / 1ns))
  endfunction
endclass

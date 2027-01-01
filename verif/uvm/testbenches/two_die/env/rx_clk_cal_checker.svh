// Checks one die as the sender of the clock and Track while the remote
// calibrates its clock receiver. Both have to run before the answer to the
// start request and up to the end request. Track, and with it a gated clock,
// has to be idle before the answer to the end request. At the interface where
// the PHY takes the words, the first bit of the answer counts. On the wire the
// last bit counts, as the remote acts on whole messages, and the PHY's delay
// lies between the two.
class rx_clk_cal_checker extends uvm_component;
  localparam string START_REQ  = "MBTRAIN.RXCLKCAL start req";
  localparam string START_RESP = "MBTRAIN.RXCLKCAL start resp";
  localparam string DONE_REQ   = "MBTRAIN.RXCLKCAL done req";
  localparam string DONE_RESP  = "MBTRAIN.RXCLKCAL done resp";

  // First request of a training, which can also follow a reset
  localparam string   TRAINING = "SBINIT done req";
  localparam string   GIVES_UP = "TRAINERROR Entry req";
  localparam string   GAVE_UP  = "TRAINERROR Entry resp";
  localparam realtime BIT_TIME = sb_monitor::BIT_TIME;

  uvm_analysis_imp_packet_out #(sb_packet, rx_clk_cal_checker)
    packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, rx_clk_cal_checker)
    packet_in_export;

  virtual link_if      link_vif;
  virtual phy_words_if phy_words_vif;
  virtual phy_port_if  phy_port_vif;
  ucie_env_cfg         cfg;
  int                  die_index;

  // Both have run since the first answer, and the time at which this began
  local bit          running;
  local realtime     answered;
  local realtime     clk_start;
  local realtime     track_start;
  local int unsigned starts;
  local int unsigned stops;

  // Time at which the remote last requested the calibration, and at which one
  // of its messages last sent this die to TRAINERROR
  local realtime     asked;
  local realtime     given_up;
  local int unsigned relayed;

  // Shortest time from a word at the PHY to the first bit of the answer, and
  // the largest delay of its Lanes relative to its sideband
  local realtime least_start;
  local realtime least_stop;
  local realtime most_delay;

  `uvm_component_utils(rx_clk_cal_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  function void write_packet_out(sb_packet packet);
    // Packet starts half a bit before its first sample
    realtime first = packet.start_time - BIT_TIME / 2;
    if (!packet.is_message()) return;

    // Die may already have continued when the testbench's relay forwards a
    // packet
    if (link_vif.sb_relay &&
        packet.msg_name() inside {START_RESP, DONE_RESP}) begin
      running = 0;
      relayed++;
      return;
    end
    case (packet.msg_name())
      TRAINING:   running = 0;
      START_RESP: check_start(first);
      DONE_RESP:  check_stop(first);
      default: ;
    endcase
  endfunction

  function void write_packet_in(sb_packet packet);
    if (!packet.is_message()) return;
    if (packet.msg_name() == START_REQ) asked = $realtime;
    if (packet.msg_name() inside {GIVES_UP, GAVE_UP}) given_up = $realtime;
    if (packet.msg_name() != DONE_REQ) return;
    if (!running || was_reset()) return;
    if (!runs(link_vif.t_clk) || !runs(link_vif.t_track) ||
        link_vif.clk_run_start != clk_start ||
        link_vif.track_run_start != track_start)
      `uvm_error("rxclkcal_pattern", $sformatf(
        "expected the clock and Track to run until %s, the clock %s and %s",
        DONE_REQ, state(link_vif.t_clk, link_vif.clk_run_start),
        {"Track ", state(link_vif.t_track, link_vif.track_run_start)}))
  endfunction

  // Reset of this die ends its calibration without a message
  local function bit was_reset();
    return phy_port_vif.reset_start > answered;
  endfunction

  local static function bit runs(realtime last_edge);
    return $realtime - last_edge < LINK_REST;
  endfunction

  local static function string state(realtime last_edge, realtime since);
    if (!runs(last_edge)) return "is still";
    return $sformatf("runs since %0.2f ns", since / 1ns);
  endfunction

  local static function realtime later(realtime first_time, realtime second_time);
    return first_time > second_time ? first_time : second_time;
  endfunction

  local static function realtime last_bit(realtime first);
    return first + (sb_monitor::PACKET_BITS - 1) * BIT_TIME;
  endfunction

  local function void check_start(realtime first);
    realtime taken = phy_words_vif.first_bit(first);
    realtime early = taken - later(phy_words_vif.clk_start(), phy_words_vif.track_start());
    realtime late;
    running     = 1;
    answered    = first;
    clk_start   = link_vif.clk_run_start;
    track_start = link_vif.track_run_start;
    late        = later(clk_start, track_start) - first;
    if (!runs(phy_words_vif.clk_end()) || !runs(phy_words_vif.track_end()) || early < 0)
      `uvm_error("rxclkcal_start", $sformatf(
        "expected the PHY to have both before %s at %0.2f ns, the clock %s %s",
        START_RESP, taken / 1ns,
        state(phy_words_vif.clk_end(), phy_words_vif.clk_start()),
        {"and Track ", state(phy_words_vif.track_end(), phy_words_vif.track_start())}))

    // End of the training stops both. An answer that was already queued is
    // still sent.
    if (given_up <= asked && (!runs(link_vif.t_clk) || !runs(link_vif.t_track) ||
        later(clk_start, track_start) > last_bit(first)))
      `uvm_error("rxclkcal_wire_start", $sformatf(
        "expected both on the wire by the last bit of %s at %0.2f ns, %s %s",
        START_RESP, last_bit(first) / 1ns,
        {"the clock ", state(link_vif.t_clk, clk_start)},
        {"and Track ", state(link_vif.t_track, track_start)}))
    if (starts == 0 || early < least_start) least_start = early;
    starts++;
    note(START_RESP, early, late);
  endfunction

  // Free running clock continues after the end of the calibration
  local function void check_stop(realtime first);
    bit      gated = cfg.clock_of(die_index) == ClkModeGated;
    realtime taken = phy_words_vif.first_bit(first);
    realtime early = phy_words_vif.track_end();
    realtime late  = link_vif.t_track;
    if (!running) return;
    running = 0;
    if (gated) begin
      early = later(early, phy_words_vif.clk_end());
      late  = later(late, link_vif.t_clk);
    end
    early = taken - early;
    late  = late - first;
    if (early < 0)
      `uvm_error("rxclkcal_stop", $sformatf(
        "expected the PHY to have %s still before %s at %0.2f ns, actual %0.2f ns",
        gated ? "the clock and Track" : "Track", DONE_RESP, taken / 1ns,
        (taken - early) / 1ns))
    if (first + late > last_bit(first))
      `uvm_error("rxclkcal_wire_end", $sformatf(
        "expected %s still by the last bit of %s at %0.2f ns, actual %0.2f ns",
        gated ? "the clock and Track" : "Track", DONE_RESP,
        last_bit(first) / 1ns, (first + late) / 1ns))
    if (stops == 0 || early < least_stop) least_stop = early;
    stops++;
    note(DONE_RESP, early, late);
  endfunction

  local function void note(string answer, realtime early, realtime late);
    if (starts + stops == 1 || early + late > most_delay)
      most_delay = early + late;
    `uvm_info("rx_clock_calibration_checked", $sformatf(
      {"the PHY has the words %0.2f ns before the first bit of %s, the wire ",
       "%0.2f ns %s it"}, early / 1ns, answer, (late > 0 ? late : -late) / 1ns,
      late > 0 ? "behind" : "before"), UVM_LOW)
  endfunction

  function void report_phase(uvm_phase phase);
    if (relayed > 0)
      `uvm_info("rx_clock_calibration_checked", $sformatf(
        "%0d answers not checked, as the testbench forwarded them", relayed),
        UVM_LOW)
    if (starts > 0)
      `uvm_info("rx_clock_calibration_checked", $sformatf(
        {"%0d starts and %0d ends, words at least %0.2f ns and %0.2f ns ",
         "before the first bit, the PHY's Lanes up to %0.2f ns slower than ",
         "its sideband"}, starts, stops, least_start / 1ns, least_stop / 1ns,
        most_delay / 1ns), UVM_LOW)
  endfunction
endclass

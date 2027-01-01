`uvm_analysis_imp_decl(_pattern_out)
`uvm_analysis_imp_decl(_pattern_in)
`uvm_analysis_imp_decl(_start_in)

// Checks how one die ends the pattern that opens a training. It has to detect
// the remote's pattern first, which takes two rounds of it, and then starts
// four more rounds of its own before its first message.
//
// Pins don't show the time of the detection. The earliest possible time is
// the end of the second round that arrives. The receiver can't miss any round
// that begins after the die's own first one, so the latest time is the end of
// the second of those, plus the die's reaction time.
//
// Remote that gives up its training has no information that this die has just
// left reset. Its request has to be answered in any state, so this answer may
// be sent before the detection. The spec allows a die to stay silent until
// then, but this design has to answer. A broken request, or one that is not for
// the PHY, needs no answer.
//
// Die that detects the pattern while its own is low continues at once, and
// doesn't wait for the end of its low time.
//
// Die that detects no pattern alternately sends its own for 1 ms and stays
// low for 1 ms. The time is counted in UI of the die's own pattern, so its
// clock may be slightly fast or slow.
//
// If software allows more tries, a new training can follow a failed one without
// a state change on FDI. It begins from RESET, so that state ends the old one.
class sbinit_checker extends uvm_component;
  localparam int MORE_ROUNDS = 4;
  localparam int TO_FIND     = 2;

  // Round that has begun when the die detects the pattern isn't one of the
  // four. The wires only show when the pattern was complete, so there can be
  // one such round after that time.
  localparam int    REACTION = 1;
  localparam string GIVES_UP = "TRAINERROR Entry req";
  localparam string AGREES   = "TRAINERROR Entry resp";

  // Possible senders, and the remote's PHY as destination
  localparam logic [2:0] SENDERS [] = '{3'b001, 3'b010, 3'b011};
  localparam logic [2:0] FAR_PHY    = 3'b110;
  localparam realtime    BIT_TIME   = sb_monitor::BIT_TIME;

  // 1 ms at 800 MHz, and a round with its 32 UI low
  localparam real PHASE_UI = 800_000;
  localparam real ROUND_UI = 96;

  // From the first rising edge of a round to its last falling one
  localparam real SPAN_UI  = 63.5;

  // Spec allows no phase shorter than 1 ms. The upper limit of 1.5 times
  // this value is chosen by the testbench.
  localparam real MOST_UI  = 1.5 * PHASE_UI;

  // Spec requires the pattern to be detected at any time, but gives no
  // number for how soon the die continues. This limit is chosen by the
  // testbench. It is one round for the word being received and one for the word
  // being sent.
  localparam real AT_ONCE_UI = 2 * ROUND_UI;

  typedef struct {
    realtime first;
    realtime last;
  } round_t;

  uvm_analysis_imp_pattern_out #(sb_packet, sbinit_checker) pattern_out_export;
  uvm_analysis_imp_pattern_in  #(sb_packet, sbinit_checker) pattern_in_export;
  uvm_analysis_imp_packet_out  #(sb_packet, sbinit_checker) packet_out_export;

  uvm_analysis_imp_start_in    #(sb_packet, sbinit_checker) packet_in_export;

  virtual phy_port_if phy_port_vif;
  virtual fdi_if      fdi_vif;
  virtual phy_log_if  phy_log_vif;

  local round_t      sent    [$];
  local round_t      arrived [$];
  local int unsigned starts;
  local int unsigned fewest;
  local int unsigned most;

  // Request without an answer yet, and whether it arrived during the pattern,
  // in which the die has to answer
  local bit          asked;
  local bit          owes;
  local realtime     asked_to_end;
  local int unsigned answers;

  // Die's pattern since it was last silent, while the remote sends none
  local round_t      last_out;
  local realtime     stretch;
  local bit          alone;
  local int unsigned silences;
  local real         shortest_silence;
  local real         first_sends;

  // Number of stretches of at least 1 ms since the die was last silent for
  // another reason
  local int unsigned whole;
  local int unsigned found_low;
  local real         slowest_ui;

  `uvm_component_utils(sbinit_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    pattern_out_export = new("pattern_out_export", this);
    pattern_in_export  = new("pattern_in_export", this);
    packet_out_export  = new("packet_out_export", this);
    packet_in_export   = new("packet_in_export", this);
  endfunction

  local static function round_t round_of(sb_packet pattern);
    round_of.first = pattern.start_time - BIT_TIME / 2;
    round_of.last  = $realtime;
  endfunction

  function void write_pattern_out(sb_packet pattern);
    sent.push_back(round_of(pattern));
    check_times(sent[$]);
  endfunction

  // Only a stretch between two rounds is judged, and not one that a reset, a
  // message or the end of the training interrupts. A training that ends by its
  // timeout sends no message, but takes the die to LinkError.
  local function void check_times(round_t current_round);
    real     ui     = (current_round.last - current_round.first) / SPAN_UI;
    real     silent = (current_round.first - last_out.last) / ui;
    real     sends  = stretch_ui(ui);
    realtime found;
    if (!alone || !is_new(last_out.first)) begin
      // Low time that the end of the training interrupts is still complete on
      // the wire, as nothing is sent after it
      if (alone && last_out.first > phy_port_vif.reset_start && sends >= PHASE_UI &&
          silent < PHASE_UI)
        `uvm_error("sbinit_times_last", $sformatf(
          {"expected %0.0f UI low at least after the last pattern of a ",
           "training, actual %0.0f"}, PHASE_UI, silent))
      stretch = current_round.first;
      whole   = 0;
    end else if (silent > ROUND_UI && found_after(last_out.last, found)) begin
      real waited = (current_round.first - found) / ui;
      found_low++;
      if (waited > slowest_ui) slowest_ui = waited;
      if (waited > AT_ONCE_UI)
        `uvm_error("sbinit_found_late", $sformatf(
          {"expected the pattern again immediately when the remote's is found in ",
           "the low time, it took %0.1f UI"}, waited))
      stretch = current_round.first;
    end else if (silent > ROUND_UI) begin
      whole += sends >= PHASE_UI;
      silences++;
      if (silences == 1 || silent < shortest_silence) shortest_silence = silent;
      if (sends < PHASE_UI || sends > MOST_UI ||
          silent < PHASE_UI || silent > MOST_UI)
        `uvm_error("sbinit_times_each", $sformatf(
          {"expected %0.0f UI of the pattern at least and then as many low, ",
           "actual %0.0f and %0.0f"}, PHASE_UI, sends, silent))
      if (silences == 1) first_sends = sends;
      stretch = current_round.first;
    end
    alone    = 1;
    last_out = current_round;
  endfunction

  local function real stretch_ui(real ui);
    return (last_out.last - stretch) / ui + ROUND_UI - SPAN_UI;
  endfunction

  // For a die that has given up. No completed silence follows the last stretch.
  function int unsigned whole_stretches();
    return whole + ended_whole();
  endfunction

  // Returns whether the pattern ended normally, and not by the end of the
  // training
  function bit ended_whole();
    return stretch_ui((last_out.last - last_out.first) / SPAN_UI) >= PHASE_UI;
  endfunction

  function int unsigned found_in_low();
    return found_low;
  endfunction

  function realtime low_since();
    return last_out.last;
  endfunction

  function void write_pattern_in(sb_packet pattern);
    arrived.push_back(round_of(pattern));
  endfunction

  function void write_start_in(sb_packet packet);
    if (!packet.is_message() || packet.msg_name() != GIVES_UP) return;
    if (!packet.control_parity_ok() || !packet.data_parity_ok() ||
        !(packet.header[sb_packet::SOURCE_BIT +: 3] inside {SENDERS}) ||
        packet.header[sb_packet::DESTINATION_BIT +: 3] != FAR_PHY) return;
    asked        = 1;
    owes         = in_pattern_until(packet.start_time);
    asked_to_end = $realtime;
  endfunction

  // Die sends its pattern and has sent no message since the pattern began.
  // The request takes FDI to LinkError within a few cycles, so only a state
  // change before it shows that the pattern is an old one.
  local function bit in_pattern_until(realtime moment);
    return alone && last_out.first > phy_port_vif.reset_start &&
           !fdi_vif.moved_between(last_out.first, moment) &&
           !(phy_log_vif.went_to_reset > last_out.first &&
             phy_log_vif.went_to_reset < moment);
  endfunction

  local function bit is_new(realtime moment);
    return moment > phy_port_vif.reset_start && moment > fdi_vif.last_move &&
           moment > phy_log_vif.went_to_reset;
  endfunction

  // Each request gets one answer, and no other packet in its place. A packet
  // that was in transmission when the request arrived may finish.
  local function bit is_due_answer(sb_packet packet);
    bit is_answer_owed = owes;
    if (!asked || packet.start_time < asked_to_end) return 0;
    asked = 0;
    owes  = 0;
    if (packet.is_message() && packet.msg_name() == AGREES) return 1;
    if (is_answer_owed)
      `uvm_error("answer_owed_late", $sformatf(
        "expected %s to a remote that gave up at %0.3f us, actual %s", AGREES,
        asked_to_end / 1us, packet.convert2string()))
    return 0;
  endfunction

  function void write_packet_out(sb_packet packet);
    // Packets before a reset of this die don't count. A training that timed out
    // doesn't count either, and it ends in LinkError without a message
    while (sent.size() > 0 && !is_new(sent[0].first))
      void'(sent.pop_front());

    // Round that was arriving when the die enabled its receiver counts
    while (arrived.size() > 0 && !is_new(arrived[0].last))
      void'(arrived.pop_front());
    alone = 0;
    if (is_due_answer(packet)) answers += sent.size() > 0;
    else if (sent.size() > 0 && packet.is_message() &&
             packet.msg_name() == AGREES)
      `uvm_error("sbinit_answer_needs_request", $sformatf(
        "expected no %s without a good request for it, actual one", AGREES))
    else if (sent.size() > 0) judge();
    sent.delete();
    arrived.delete();
  endfunction

  local function void judge();
    realtime earliest, latest;
    int      later, at_most;
    starts++;
    if (!found_after(0, earliest)) begin
      `uvm_error("sbinit_rounds_found", $sformatf(
        {"expected %0d rounds of the remote's pattern before a message, ",
         "actual %0d"}, TO_FIND, arrived.size()))
      return;
    end
    later = sent_after(earliest);
    if (later < MORE_ROUNDS)
      `uvm_error("sbinit_rounds_few", $sformatf(
        {"expected %0d more rounds of the pattern once the remote's is found, ",
         "%0.3f us at the earliest, actual %0d"}, MORE_ROUNDS, earliest / 1us,
        later))
    if (!found_after(sent[0].first, latest)) return;
    at_most = sent_after(latest);
    if (at_most > MORE_ROUNDS + REACTION)
      `uvm_error("sbinit_rounds_many", $sformatf(
        {"expected no more than %0d rounds of the pattern once the ",
         "remote's is found, %0.3f us at the latest, actual %0d"}, MORE_ROUNDS,
        latest / 1us, at_most))
    if (fewest == 0 || at_most < fewest) fewest = at_most;
    if (at_most > most) most = at_most;
  endfunction

  // Returns the end of the second round of the remote that began after this
  // time
  local function bit found_after(realtime moment, output realtime found);
    int count;
    foreach (arrived[i]) if (arrived[i].first > moment) begin
      count++;
      found = arrived[i].last;
      if (count == TO_FIND) return 1;
    end
    return 0;
  endfunction

  local function int sent_after(realtime moment);
    foreach (sent[i]) if (sent[i].first > moment) sent_after++;
  endfunction

  // Reset of the die cancels its pending answer, so the answer is judged at
  // the reset. Every run ends with a new training, which would otherwise clear
  // a missing answer before the end of the run.
  task run_phase(uvm_phase phase);
    forever begin
      @(phy_port_vif.reset_start);
      judge_owed(phy_port_vif.reset_start);
      asked = 0;
      owes  = 0;
    end
  endtask

  // Remote waits this long before it continues without the answer
  local function void judge_owed(realtime moment);
    if (owes && moment - asked_to_end > 8ms)
      `uvm_error("answer_owed_at_end", $sformatf(
        "expected %s to a remote that gave up at %0.3f us, actual none by %0.3f",
        AGREES, asked_to_end / 1us, moment / 1us))
  endfunction

  function void check_phase(uvm_phase phase);
    judge_owed($realtime);
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("sbinit_rounds", $sformatf(
      {"%0d starts, %0d to %0d rounds of the pattern after the remote's was ",
       "found, %0d answers to a remote that gave up"}, starts, fewest, most,
      answers), UVM_LOW)
    if (silences > 0)
      `uvm_info("sbinit_times", $sformatf(
        {"%0d silences between stretches of the pattern, %0.1f UI at the ",
         "least, and %0.1f UI of pattern before the first"}, silences,
        shortest_silence, first_sends), UVM_LOW)
    if (found_low > 0)
      `uvm_info("sbinit_times", $sformatf(
        "%0d patterns found in the low time, the die continued after %0.1f UI",
        found_low, slowest_ui), UVM_LOW)
  endfunction
endclass

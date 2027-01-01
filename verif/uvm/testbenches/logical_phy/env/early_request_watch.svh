// Requests of the remote after the {SBINIT out of Reset} of both sides and
// before the design is in MBINIT. "Any sideband message exchange can now be
// performed", but the design still evaluates each 64 UI separately at that time
// and drops these requests. That is a known deviation. Outside of this time the
// requests are checked as usual, and so are all following ones.
//
// Data of a write is evaluated separately as well. If the data equals
// {SBINIT done req} or {SBINIT done resp}, the design accepts it as that
// message and may respond to it or continue to MBINIT. The valid message is
// then redundant, so a valid request gets no response of its own. If the valid
// response never arrives, the design ends the training by the rules of MBINIT.
// The design accepts a message from any source of the Link, which matters only
// here, because a compliant remote sends the valid messages from its PHY
typedef enum int {
  EarlyReqEffectRespWithoutReq, EarlyReqEffectRespRepeated, EarlyReqEffectMbInitWithoutResp,
  EarlyReqEffectNextReqEarly, EarlyReqEffectEndWithHandshake, EarlyReqEffectValidReqUnanswered
} early_req_effect_e;

class early_request_watch extends uvm_subscriber #(sideband_packet);
  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] MBINIT_CODE = 2;
  localparam logic [3:0] TRAINERROR_CODE = 7;
  localparam realtime WORD_TIME = 64 * SIDEBAND_BIT_TIME;
  localparam int unsigned CONTROL_PARITY_BIT = 62;

  // From the last bit of a word to its report, and to the end of the training
  localparam realtime TIME_TO_SHOW = 50ns;
  localparam realtime TIME_TO_END = 3us;

  // Queued response may start this long after the design left SBINIT. The
  // value belongs to this testbench and equals the one of training_end_checker
  localparam realtime SBINIT_WAY_OUT = 20ns;

  typedef enum int {EarlyReqKindState, EarlyReqKindRegisterRead,
      EarlyReqKindRegisterWrite} early_req_kind_e;

  // Each word may be reported once
  typedef struct {
    realtime ended_at;
    bit is_of_write;
    bit is_failure_reported;
  } word_s;
  local word_s words[$];

  // Write whose data is such a message, as long as this training lasts
  typedef struct {
    sideband_msg_e message;
    bit has_other_sender;
    bit [5:0] is_used;
    bit has_true_one;
  } look_alike_s;
  local look_alike_s look_alikes[$];

  // Valid response after such data, received before any sign that the design
  // accepted the data. If the design reports the valid response, it has
  // discarded it, so it can enter MBINIT only with the response from the data.
  // The report stays pending until then
  typedef enum int {EarlyDataOutcomePending, EarlyDataOutcomeTakenAsResp,
      EarlyDataOutcomeDiscarded} early_data_outcome_e;
  typedef struct {
    realtime message_receive_time;
    bit is_failure_reported;
    realtime failure_report_time;
    early_data_outcome_e outcome;
  } true_answer_s;
  local true_answer_s true_answers[$];
  int unsigned reports_without_effect;

  // Time limit of a state in the design, 0 for no limit
  realtime residency_limit;
  local realtime mbinit_since;

  // Injected fault may delay the design's whole sideband
  local realtime sideband_delay;
  local bit [63:0] done_request;
  local bit [63:0] done_answer;
  int unsigned data_taken;
  int unsigned other_senders_taken;
  bit is_from_other_sender;
  int unsigned effects_excused;
  int unsigned requests_unanswered;

  local virtual control_if control_vif;
  local bit has_received;
  local bit has_reported_failure;
  local realtime opened_at = -1;
  local realtime left_at = -1;
  local realtime last_write_at = -1;

  int unsigned lost[early_req_kind_e];
  int unsigned trainings_ended;

  `uvm_component_utils(early_request_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    done_request = header_of(SidebandMsgSbInitDoneReq);
    done_answer = header_of(SidebandMsgSbInitDoneResp);
  endfunction

  local static function bit [63:0] header_of(sideband_msg_e message);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.location = SidebandLocationLink;
    packet.set_message(message);
    return packet.pack_header();
  endfunction

  virtual task run_phase(uvm_phase phase);
    logic [3:0] last_state;
    fork
      begin
        // Build with injected faults sets it after time 0
        #1ns;
        if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                             sideband_delay))
          sideband_delay = 0;
      end
      forever begin
        @(control_vif.link_state);
        mbinit_since = $realtime;
        settle(control_vif.link_state === MBINIT_CODE ? EarlyDataOutcomeTakenAsResp :
            EarlyDataOutcomeDiscarded);
        if (control_vif.link_state inside {RESET_CODE, SBINIT_CODE,
                                       TRAINERROR_CODE}) look_alikes.delete();
      end
    join_none
    forever begin
      last_state = control_vif.link_state;
      @(control_vif.link_state);
      if (last_state === SBINIT_CODE) begin
        if (control_vif.link_state === TRAINERROR_CODE && last_write_at >= 0 &&
            $realtime - last_write_at <= TIME_TO_END) begin
          trainings_ended++;
          `uvm_info("known_deviation",
                    "early request, a write ended the training",
                    UVM_LOW)
        end
        left_at = $realtime;

        // Message may still be in transmission and belongs to the time before
        #(2 * WORD_TIME + TIME_TO_SHOW);
      end
      has_received = 0;
      has_reported_failure = 0;
      opened_at = -1;
      left_at = -1;
      last_write_at = -1;
    end
  endtask

  // 1 for a packet of the remote that the design is known to drop
  function bit is_early(sideband_packet t);
    return t.direction == SidebandDirectionFromRemote &&
           !t.is_clock_pattern && opened_at >= 0 && t.start_time >= opened_at &&
           (left_at < 0 || t.start_time < left_at) &&
           (is_register_request(t.opcode) ||
            t.message inside {SidebandMsgLinkMgmtRdiReqLinkReset,
                              SidebandMsgLinkMgmtRdiReqDisable});
  endfunction

  virtual function void write(sideband_packet t);
    early_req_kind_e kind;
    if (t.is_clock_pattern) return;
    if (is_early(t)) begin
      kind = !is_register_request(t.opcode) ? EarlyReqKindState :
             is_register_read(t.opcode) ? EarlyReqKindRegisterRead : EarlyReqKindRegisterWrite;
      lost[kind]++;
      note_words(t, kind == EarlyReqKindRegisterWrite);
      if (kind == EarlyReqKindRegisterWrite) last_write_at = $realtime;
      if (kind == EarlyReqKindRegisterWrite && is_like(t, done_request))
        look_alikes.push_back('{SidebandMsgSbInitDoneReq, has_other_sender(t), 0, 0});
      if (kind == EarlyReqKindRegisterWrite && is_like(t, done_answer))
        look_alikes.push_back('{SidebandMsgSbInitDoneResp, has_other_sender(t), 0, 0});
      `uvm_info("known_deviation", $sformatf(
          "early request, %s: %s", kind.name(),
                                             t.convert2string()), UVM_LOW)
    end
    if (t.direction == SidebandDirectionFromRemote) note_true_one(t);
    if (t.message != SidebandMsgSbInitOutOfReset || control_vif.link_state !== SBINIT_CODE)
      return;
    if (t.direction == SidebandDirectionFromRemote) has_received = 1;
    else has_reported_failure = 1;
    if (has_received && has_reported_failure && opened_at < 0) opened_at = $realtime;
  endfunction

  // 1 if the data equals the message except for reserved bits and the source,
  // has a source that the Link uses, and has correct parity
  local static function bit is_like(sideband_packet write,
                                    bit [63:0] message);
    message_header_s data = write.data_seen;
    message_header_s difference = write.data_seen ^ message;
    if (!(data.source inside {SidebandLayerAdapter, SidebandLayerPhy,
                              SidebandLayerManagementGateway})) return 0;
    difference.source = 0;
    difference.reserved_high = 0;
    difference.reserved_middle = 0;
    difference.reserved_low = 0;
    difference.control_parity = 0;
    return difference == 0 &&
           ^write.data_seen[CONTROL_PARITY_BIT:0] == 0;
  endfunction

  local static function bit has_other_sender(sideband_packet write);
    message_header_s data = write.data_seen;
    return data.source != SidebandLayerPhy;
  endfunction

  // Design already has the message, so it reports this one once
  local function void note_true_one(sideband_packet t);
    if (t.message == SidebandMsgSbInitDoneResp) settle(EarlyDataOutcomeDiscarded);
    foreach (look_alikes[i])
      if (look_alikes[i].message == t.message && !look_alikes[i].has_true_one &&
          (look_alikes[i].is_used != 0 || t.message == SidebandMsgSbInitDoneResp)) begin
        look_alikes[i].has_true_one = 1;
        if (look_alikes[i].is_used != 0) words.push_back('{$realtime, 0, 0});
        else await_step();
        return;
      end
  endfunction

  local function void await_step();
    realtime message_receive_time = $realtime;
    true_answers.push_back('{
        message_receive_time, 0, 0, control_vif.link_state === MBINIT_CODE ?
            EarlyDataOutcomeTakenAsResp : EarlyDataOutcomePending});
    if (residency_limit != 0) fork
      begin
        #(residency_limit);
        settle(EarlyDataOutcomeDiscarded, message_receive_time);
      end
    join_none
  endfunction

  // Applies to the messages received up to that time
  local function void settle(early_data_outcome_e outcome, realtime up_to = $realtime);
    foreach (true_answers[i])
      if (true_answers[i].outcome == EarlyDataOutcomePending &&
          true_answers[i].message_receive_time <= up_to) begin
        true_answers[i].outcome = outcome;
        if (true_answers[i].is_failure_reported) judge_report(true_answers[i]);
      end
  endfunction

  local function void judge_report(true_answer_s answer);
    if (answer.outcome == EarlyDataOutcomeTakenAsResp) begin
      reports_without_effect++;
      `uvm_info("known_deviation", $sformatf(
          "early request, true message reported with no other effect at %0t",
          answer.failure_report_time), UVM_LOW)
    end else
      `uvm_error("fatal_packet_has_reason", $sformatf(
          {"expected nothing wrong with {SBINIT done resp} at %0t, actual a ",
           "report of it, and the design didn't enter MBINIT without it"},
          answer.failure_report_time))
  endfunction

  // Report follows some time after the pin, so the training step may
  // already be determined
  local function bit takes_answer_report(realtime risen_at);
    foreach (true_answers[i])
      if (!true_answers[i].is_failure_reported &&
          ends_near(true_answers[i].message_receive_time, risen_at)) begin
        true_answers[i].is_failure_reported = 1;
        true_answers[i].failure_report_time = risen_at;
        if (true_answers[i].outcome != EarlyDataOutcomePending) judge_report(true_answers[i]);
        return 1;
      end
    return 0;
  endfunction

  // Only a design that entered MBINIT without the response sends requests from
  // there or ends with a handshake, and the first bit of that message has to be
  // from MBINIT too. A response to the data belongs to SBINIT, including its
  // last bits in transmission
  local function bit fits_state(early_req_effect_e effect);
    realtime first_bit = $realtime - WORD_TIME - sideband_delay;
    case (effect)
      EarlyReqEffectNextReqEarly, EarlyReqEffectEndWithHandshake:
        return control_vif.link_state === MBINIT_CODE && mbinit_since <= first_bit;
      EarlyReqEffectRespWithoutReq, EarlyReqEffectRespRepeated:
        return control_vif.link_state === SBINIT_CODE ||
               control_vif.link_state === MBINIT_CODE &&
                   first_bit <= mbinit_since + SBINIT_WAY_OUT;
      default: return 1;
    endcase
  endfunction

  function bit excuses(early_req_effect_e effect);
    sideband_msg_e cause =
        effect inside {EarlyReqEffectRespWithoutReq, EarlyReqEffectRespRepeated,
                       EarlyReqEffectValidReqUnanswered} ?
            SidebandMsgSbInitDoneReq : SidebandMsgSbInitDoneResp;
    if (!fits_state(effect)) return 0;
    foreach (look_alikes[i])
      if (look_alikes[i].message == cause && !look_alikes[i].is_used[effect] &&
          (effect != EarlyReqEffectValidReqUnanswered ||
           look_alikes[i].is_used[EarlyReqEffectRespWithoutReq] ||
           look_alikes[i].is_used[EarlyReqEffectRespRepeated])) begin
        is_from_other_sender = look_alikes[i].has_other_sender;
        if (look_alikes[i].is_used == 0) begin
          data_taken++;
          other_senders_taken += is_from_other_sender;
        end
        look_alikes[i].is_used[effect] = 1;
        effects_excused++;
        requests_unanswered += effect == EarlyReqEffectValidReqUnanswered;
        return 1;
      end
    return 0;
  endfunction

  local function void note_words(sideband_packet t, bit is_write);
    words.push_back('{t.start_time + WORD_TIME, is_write, 0});
    if (carries_data(t.opcode)) words.push_back('{$realtime, is_write, 0});
  endfunction

  // Report of a packet that wasn't consumed or that appeared broken
  function bit takes_report(realtime risen_at);
    foreach (words[i])
      if (!words[i].is_failure_reported && ends_near(words[i].ended_at, risen_at)) begin
        words[i].is_failure_reported = 1;
        return 1;
      end
    return takes_answer_report(risen_at);
  endfunction

  // Bits for parity and for the route, which only a write can set
  function bit explains_bit(realtime risen_at);
    foreach (words[i])
      if (words[i].is_of_write && ends_near(words[i].ended_at, risen_at))
        return 1;
    return 0;
  endfunction

  local static function bit ends_near(realtime ended_at, realtime risen_at);
    return risen_at >= ended_at - SIDEBAND_BIT_TIME &&
           risen_at <= ended_at + TIME_TO_SHOW;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    settle(EarlyDataOutcomeDiscarded);
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("defined_reqs", $sformatf(
        {"early state requests %0d, reads %0d, writes %0d, trainings that ",
         "a write ended %0d, data taken for a done message %0d, %0d of them ",
         "with another sender, %0d effects, %0d true requests unanswered, ",
         "%0d true messages reported with no other effect"},
        lost[EarlyReqKindState],
        lost[EarlyReqKindRegisterRead], lost[EarlyReqKindRegisterWrite], trainings_ended,
            data_taken,
        other_senders_taken, effects_excused, requests_unanswered,
        reports_without_effect), UVM_LOW)
  endfunction
endclass

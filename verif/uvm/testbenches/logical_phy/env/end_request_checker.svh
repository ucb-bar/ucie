// Activity of the design after its {TRAINERROR Entry req}. The design may
// finish its current step and continue with one more if the expected message
// arrives before the response. This is a choice of the implementation and not a
// requirement of the spec, so the cases are counted here. The design never
// leaves MBINIT or MBTRAIN this way
class end_request_checker extends uvm_component;
  uvm_analysis_imp_packet #(sideband_packet, end_request_checker) packet_imp;
  uvm_analysis_imp_event #(layer_event, end_request_checker) event_imp;

  virtual word_port_if word_port_vif;
  virtual phy_port_if phy_port_vif;

  // Time from the last bit of the response at the pins to the first bit of a
  // message that was already in the design's pipeline
  localparam realtime REACTION = 100ns;
  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam int unsigned PART_UI = 64;
  localparam int unsigned GAP_UI = 32;
  localparam int unsigned STEPS_MOST = 1;

  // Packet that waited in the sideband queue follows the previous one
  // directly, after the minimum gap and a few cycles
  localparam realtime LONGEST_QUEUE_GAP = 50ns;

  // End of the last packet that may have been in the queue at the response
  local realtime queue_end;

  // Additional delay of the design's messages in a run that modifies them
  // outside of the design
  local realtime added_delay;

  // State of the design as derived from its requests
  local training_state_e state = StateReset;
  local training_state_e request_ltsm_state;

  // Requests of the design in this state. None repeats after the end request,
  // regardless of earlier faults of the remote
  local bit was_asked[sideband_msg_e];

  local bit is_ending;
  local bit is_answered;

  // Sides that sent {PHYRETRAIN.retrain start resp} since the design
  // requested it
  local bit has_retrain_answer[sideband_direction_e];

  // Remote also requested the end and waits for the response of the design
  local bit owes_answer;
  local realtime answered_at;
  local int unsigned steps_on;
  local data_rate_e rate_when_requested;

  // Lanes in use on both sides, while at least one is enabled
  local lane_set_t transmitters;
  local lane_set_t receivers;

  int unsigned requests_followed;
  int unsigned steps_taken;

  `uvm_component_utils(end_request_checker)

  covergroup steps_after_request;
    option.per_instance = 1;
    option.comment = "Our side goes on for a step while it waits, a choice";
    asked: coverpoint request_ltsm_state {
      bins mbinit = {[StateMbInitParam:StateMbInitRepairMb]};
      bins mbtrain = {[StateMbTrainValVref:StateMbTrainRepair]};
    }
    steps: coverpoint steps_on {
      bins stays = {0};
      bins continues = {1};
    }
    both: cross asked, steps;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
    steps_after_request = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual word_port_if)::get(this, "", "vif", word_port_vif) ||
        !uvm_config_db #(virtual phy_port_if)::get(this, "", "phy_pins",
                                                    phy_port_vif))
      `uvm_fatal("missing_interface", "the pins to the PHY are missing")
  endfunction

  virtual function void write_packet(sideband_packet t);
    if (t.is_clock_pattern) begin
      if (t.direction == SidebandDirectionToRemote) restart(StateSbInit);
      return;
    end
    if (t.message == SidebandMsgPhyRetrainRetrainStartResp) note_retrain_answer(t);
    if (t.direction == SidebandDirectionToRemote) note_design(t);
    else if (t.message == SidebandMsgTrainErrorEntryReq) owes_answer = 1;
    else if (t.message == SidebandMsgTrainErrorEntryResp && is_ending) begin
      is_answered = 1;
      answered_at = $realtime;
      queue_end = 0;
    end
  endfunction

  // "Once UCIe Module sends and receives the sideband message
  // {PHYRETRAIN.retrain start resp}, it must exit to corresponding training
  // state", which the design may have entered before its first request of that
  // state is sent
  local function void note_retrain_answer(sideband_packet t);
    if (state != StatePhyRetrain || is_ending) return;
    has_retrain_answer[t.direction] = 1;
    if (has_retrain_answer.size() != 2) return;
    state = state_after_retrain(retrain_encoding_e'(t.message_info[2:0]));
    was_asked.delete();
    has_retrain_answer.delete();
  endfunction

  local function void restart(training_state_e next);
    has_retrain_answer.delete();
    if (is_ending) steps_after_request.sample();
    is_ending = 0;
    is_answered = 0;
    owes_answer = 0;
    state = next;
    was_asked.delete();
    transmitters = '0;
    receivers = '0;
  endfunction

  local function void note_design(sideband_packet t);
    training_state_e wanted;
    if (t.message == SidebandMsgTrainErrorEntryResp && owes_answer) begin
      owes_answer = 0;
      return;
    end
    if (is_answered) judge_start(t);
    if (t.message == SidebandMsgTrainErrorEntryReq && !is_ending) begin
      is_ending = 1;
      steps_on = 0;
      request_ltsm_state = state;
      rate_when_requested = data_rate_e'(phy_port_vif.rate_requested_by_remote);
      judging_log::note(get_name());
      requests_followed++;
    end
    if (!training_order_checker::find_state(t.message, wanted)) return;
    if (wanted != state) begin
      if (is_ending) judge_step(wanted, t.message);
      state = wanted;
      was_asked.delete();
      has_retrain_answer.delete();
    end else if (is_ending && was_asked.exists(t.message) &&
                 !training_order_checker::may_repeat(t.message))
      `uvm_error("no_repeated_message_at_end", $sformatf(
          "expected no second %s after {TRAINERROR Entry req}, actual one",
          t.message.name()))
    was_asked[t.message] = 1;
  endfunction

  local function void judge_step(training_state_e wanted,
                                 sideband_msg_e message);
    judging_log::note(get_name());
    steps_on++;
    steps_taken++;
    if (steps_on > STEPS_MOST || !is_same_part(request_ltsm_state, wanted))
      `uvm_error("trainerror_stops_training", $sformatf(
          {"expected at most the next step after {TRAINERROR Entry req} in ",
           "%s, actual %s"}, request_ltsm_state.name(), message.name()))
  endfunction

  local function bit is_same_part(training_state_e from, training_state_e to);
    return from inside {[StateMbInitParam:StateMbInitRepairMb]} &&
           to inside {[StateMbInitParam:StateMbInitRepairMb]} ||
           from inside {[StateMbTrainValVref:StateMbTrainRepair]} &&
           to inside {[StateMbTrainValVref:StateMbTrainRepair]};
  endfunction

  // Packet is reported at its last bit, but this rule applies to its first
  // bit. Messages that were queued at the response are still sent, and no
  // others
  local function void judge_start(sideband_packet t);
    sideband_message_table messages = sideband_message_table::get();
    realtime started_at = $realtime - length_of(t) * SIDEBAND_UI;
    if (started_at <= answered_at + REACTION + added_delay ||
        started_at <= queue_end + LONGEST_QUEUE_GAP) begin
      queue_end = $realtime;
      return;
    end
    if (!messages.is_training_request(t.message) &&
        !messages.is_training_response(t.message)) return;
    `uvm_error("no_new_message_at_end", $sformatf(
        "expected no message after the response at %0t, actual %s from %0t on",
        answered_at, t.message.name(), started_at))
  endfunction

  local function int unsigned length_of(sideband_packet t);
    return carries_data(t.opcode) ? 2 * PART_UI + GAP_UI : PART_UI;
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) begin
      restart(StateReset);
      return;
    end
    if (t.kind != LayerEventStatusChanged || t.now.pl_state_sts != StatusActive)
      return;
    if (is_ending)
      `uvm_error("trainerror_stops_training",
                 "expected no Active after {TRAINERROR Entry req}, actual one")
    state = StateActive;
  endfunction

  virtual task run_phase(uvm_phase phase);
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         added_delay))
      added_delay = 0;
    fork
      forever begin
        @(word_port_vif.transmit_data_enable);
        judge_width("Transmitters", word_port_vif.transmit_data_enable, transmitters);
      end
      forever begin
        @(word_port_vif.receive_data_enable);
        judge_width("Receivers", word_port_vif.receive_data_enable, receivers);
      end
      forever begin
        @(phy_port_vif.rate_requested_by_remote);
        if (is_ending && !is_back_to_start() &&
            data_rate_e'(phy_port_vif.rate_requested_by_remote) != rate_when_requested)
          `uvm_error("rate_unchanged_at_end", $sformatf(
              "expected %s after {TRAINERROR Entry req}, actual code %0d",
              rate_when_requested.name(), phy_port_vif.rate_requested_by_remote))
      end
    join
  endtask

  // TRAINERROR and RESET release the Lanes and select the lowest rate
  local function bit is_back_to_start();
    return !word_port_vif.transmit_clock_enable &&
           data_rate_e'(phy_port_vif.rate_requested_by_remote) == DataRate4Gt;
  endfunction

  // All Lanes may turn off and on again, but the number of active Lanes stays
  // the same
  local function automatic void judge_width(string side, lane_set_t now,
                                            ref lane_set_t in_use);
    if (now == 0) return;
    if (is_ending && in_use != 0 && now != in_use)
      `uvm_error("width_unchanged_at_end", $sformatf(
          "expected %s %04h after {TRAINERROR Entry req}, actual %04h", side,
          in_use, now))
    in_use = now;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("end_reqs", $sformatf(
        "%0d followed, %0d steps begun after them", requests_followed,
        steps_taken), UVM_LOW)
  endfunction
endclass

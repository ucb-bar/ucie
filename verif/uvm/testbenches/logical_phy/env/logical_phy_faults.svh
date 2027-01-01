  // Body of `FaultyLogicalPhy`, which `fault_wrapper.py` generates.
  // `+error=NAME` selects the single fault of a run, and without it all pins
  // are connected through
  import uvm_pkg::*;
  import sideband_packet_pkg::*;
  import test_common_pkg::injected_fault;

  localparam int unsigned LANES = 16;
  localparam int unsigned WORD_UI = verif_cfg_pkg::SER_RATIO;
  localparam logic [3:0] SBINIT_STATE = 1;
  localparam logic [3:0] MBTRAIN_STATE = 3;
  localparam logic [3:0] LINKINIT_STATE = 4;
  localparam logic [3:0] ACTIVE_STATE = 5;
  localparam logic [3:0] PHYRETRAIN_STATE = 6;
  localparam int unsigned SPEEDIDLE_STEP = 10;
  localparam int unsigned SLOWEST_QUARTER_RATE = 4;

  // Index of the word that a fault of one word changes, well after the start of
  // the traffic
  localparam int unsigned STRUCK_WORD = 20;

  // Shortest pattern is that of Valid with 32 words
  localparam int unsigned STRUCK_PATTERN_WORD = 10;

  // Burst may end in the middle of a word, so part of the postamble of a
  // quarter-rate clock may be in a second one
  localparam int unsigned LONGEST_POSTAMBLE_WORDS = 2;

  // Name is kept as plain bits as well. Each use compares `fault` directly,
  // because a wire isn't sensitive to a signal that a function reads
  typedef bit [255:0] fault_name_t;

  string fault_name = "NONE";
  fault_name_t fault;
  bit has_struck;

  // Name with this prefix is active only in a training after one with a
  // broken message
  localparam string LATE = "late_";
  fault_name_t late_bits;
  bit is_late_one;

  function automatic fault_name_t bits_of(string text);
    bits_of = '0;
    foreach (text[i])
      bits_of = {bits_of[$high(bits_of)-8:0], text[i]};
  endfunction

  // Name without this prefix, for the faults that change a message
  string message_fault = "NONE";

  initial begin
    fault_name = injected_fault::name();
    message_fault = fault_name;
    if (fault_name.len() > LATE.len() &&
        fault_name.substr(0, LATE.len() - 1) == LATE) begin
      is_late_one = 1;
      message_fault = fault_name.substr(LATE.len(), fault_name.len() - 1);
      late_bits = bits_of(message_fault);
      forever begin
        wait (remote_agent_pkg::message_spoiler::is_after_interruption);
        fault = late_bits;
        wait (!remote_agent_pkg::message_spoiler::is_after_interruption);
        fault = "NONE";
      end
    end else fault = bits_of(fault_name);
  end

  function automatic void note_strike();
    if (!has_struck)
      `uvm_info("fault_injected", $sformatf("%s struck at %0.3f ns", fault_name,
                                            $realtime / 1ns), UVM_LOW)
    has_struck = 1;
  endfunction

  // Status is relevant only with the link up
  bit counts_when_up;
  always_comb counts_when_up =
      fault == "status_width_dead" || fault == "status_rate_dead" ||
      fault == "status_reversal_dead" || fault == "status_degrade_dead" ||
      fault == "status_lanes_dead" || fault == "status_phase_dead" ||
      fault == "width_choice_dead" || fault == "width_choice_stuck";

  // Only the die that found errors has to idle its Transmitters, and the other
  // one its Receivers. The error request and its response show which one that is
  bit counts_with_error;
  always_comb counts_with_error =
      fault == "transmitters_not_idle" || fault == "receivers_not_idle";

  // These pins already differ before the first clock edge, where no checker
  // samples them
  bit counts_out_of_reset;
  always_comb counts_out_of_reset =
      fault == "fatal_packet_hidden" || fault == "speed_report_wrong" ||
      fault == "width_report_wrong";
  always @(posedge clock)
    if (counts_out_of_reset && reset === 0 && differs === 1) note_strike();

  always @(posedge differs) begin
    #1ps;
    if (differs === 1 && !counts_when_up && !counts_with_error &&
        !counts_out_of_reset) note_strike();
  end

  // Values that software and the hardware tuner wrote before the newest edges
  typedef logic [15:0] edges_t;
  edges_t software_edges[2] = '{default: '0};
  edges_t tuner_edges[2] = '{default: '0};
  wire edges_t software_writes = {io_ctrl_trainerCtrl_ourEdges_right,
                                  io_ctrl_trainerCtrl_ourEdges_left};
  wire edges_t tuner_writes = {io_hwTuner_ourEdges_right,
                               io_hwTuner_ourEdges_left};
  wire edges_t software_before = software_writes == software_edges[0] ?
                                 software_edges[1] : software_edges[0];
  wire edges_t tuner_before = tuner_writes == tuner_edges[0] ?
                              tuner_edges[1] : tuner_edges[0];
  wire has_stale_edges = software_before != software_writes ||
                       tuner_before != tuner_writes;
  always @(posedge clock) begin
    if (software_writes != software_edges[0])
      software_edges <= '{software_writes, software_edges[0]};
    if (tuner_writes != tuner_edges[0])
      tuner_edges <= '{tuner_writes, tuner_edges[0]};
  end

  // Visible once the design reports to the remote
  wire swaps_edges = fault == "own_edges_swapped";
  wire drops_edges = fault == "own_edges_lost";
  wire reports_stale_edges = fault == "own_edges_behind";
  wire has_two_edges =
      io_hwTuner_ourEdges_left != io_hwTuner_ourEdges_right ||
      io_ctrl_trainerCtrl_ourEdges_left != io_ctrl_trainerCtrl_ourEdges_right;

  wire is_training = real_io_status_ltState == MBTRAIN_STATE;
  wire is_active = real_io_status_ltState == ACTIVE_STATE;

  // Request for a free-running clock with wrong parity, in Active
  bit has_corrupted_request;
  always @(posedge clock) if (!is_active) has_corrupted_request <= 0;

  // ---- Sideband output ----------------------------------------------------

  // Delay line holds a whole packet with its data, so that a fault can
  // change any bit and correct the parity
  localparam int unsigned DELAY = 256;
  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam int unsigned PACKET_BITS = 64;

  // Swap of two packets has to be noted ahead of the last bit of the header,
  // with which the checker of the wire already reports it
  localparam int unsigned JUDGED_BITS = PACKET_BITS - 8;
  localparam int unsigned CONTROL_PARITY_BIT = 62;
  localparam int unsigned DATA_PARITY_BIT = 63;
  localparam int unsigned STRUCK_LANE = 3;

  // Valid had a high UI after its pattern in REPAIRVAL
  bit was_high_after_burst;

  localparam bit [2:0] REMOTE_PHY = 3'b110;

  bit edits_sideband;

  // Response without a fault must not delay the others
  localparam int unsigned SHORT_DELAY = 200;
  wire [$clog2(DELAY):0] delay_used =
      fault == "undue_wish_answered" ? SHORT_DELAY : DELAY;
  logic [DELAY-1:0] strobes = '0;
  logic [DELAY-1:0] firsts = '0;
  logic [DELAY-1:0] seconds = '0;

  // Not passed by reference, because one simulator loses single bits in that
  // case
  logic [DELAY-1:0] next_strobes;
  logic [DELAY-1:0] next_firsts;
  logic [DELAY-1:0] next_seconds;

  // Design's last request other than those of tests, which identifies its
  // state
  sideband_msg_e local_request = SidebandMsgUndefined;
  bit repairs_after_retrain;
  bit has_lost_width;
  bit is_answer_out;
  bit has_requested_active;

  bit is_ready_answer;

  bit is_end_request;

  // Before an adjustment its status has no meaning
  bit has_adjusted;

  localparam logic [3:0] RESET_STATE_CODE = 0;
  localparam logic [3:0] MBINIT_STATE = 2;
  localparam logic [3:0] TRAINERROR_STATE_CODE = 7;
  wire is_in_trainerror = real_io_status_ltState == TRAINERROR_STATE_CODE;

  // Set from the end request until the design is in TRAINERROR
  bit has_end_been_requested;
  int unsigned clocks_since_request;

  // Domain Reset occurred while the request had no response
  bit was_reset_while_asking;

  bit was_in_pmnak;
  always @(real_io_rdi_plStateSts)
    if (real_io_rdi_plStateSts == layer_types_pkg::StatusActivePmnak)
      was_in_pmnak = 1;
    else if (real_io_rdi_plStateSts inside {
                 layer_types_pkg::StatusActive, layer_types_pkg::StatusReset})
      was_in_pmnak = 0;
  always @(posedge reset) if (has_end_been_requested) was_reset_while_asking = 1;

  // Remote responded to that request, and no new training has started
  bit has_end_answer;

  // Response before the request doesn't end a wait
  bit is_end_answered;
  wire waits_for_end = has_end_been_requested && !is_end_answered;

  // Long after all messages that were pending when LinkError occurred.
  // LinkError and TRAINERROR last much longer in each run
  localparam int unsigned LATE_IN_LINKERROR = 1000;
  int unsigned clocks_in_linkerror;
  int unsigned clocks_in_trainerror;
  localparam logic [3:0] LINKERROR_STATUS = 4'b1010;
  localparam logic [3:0] LINKRESET_STATUS = 4'b1001;
  localparam logic [3:0] DISABLED_STATUS = 4'b1100;

  bit was_cut_off;
  logic [3:0] last_training_state;
  always @(posedge clock) begin
    clocks_in_linkerror <= real_io_rdi_plStateSts == LINKERROR_STATUS ?
                           clocks_in_linkerror + 1 : 0;
    clocks_in_trainerror <=
        real_io_status_ltState == TRAINERROR_STATE_CODE ?
        clocks_in_trainerror + 1 : 0;
    if (is_active) was_cut_off <= 0;
    else if (local_request != SidebandMsgUndefined &&
             real_io_status_ltState == TRAINERROR_STATE_CODE &&
             last_training_state inside {MBINIT_STATE, MBTRAIN_STATE})
      was_cut_off <= 1;
    if (real_io_status_ltState != TRAINERROR_STATE_CODE)
      last_training_state <= real_io_status_ltState;
  end

  // First message after the request may start once the gap has ended. A
  // message after the response is an error if no earlier message of the design
  // is still in transmission
  localparam int unsigned GAP_CLOCKS = 100;
  localparam int unsigned LEAST_GAP = 32;
  localparam int unsigned ROOM_FOR_ANSWER = PACKET_BITS + 3 * LEAST_GAP;

  // After the messages that the added delay shifts
  localparam int unsigned LATE_AFTER_END = 2 * DELAY;
  int unsigned clocks_since_answer;
  always @(posedge clock)
    clocks_since_answer <= !has_end_answer ? 0 : clocks_since_answer + 1;

  // Design requested the end of TXSELFCAL and has no response yet
  int unsigned clocks_since_local_request;
  bit has_local_response_sent;
  always @(posedge clock)
    clocks_since_local_request <=
        local_request == SidebandMsgMbTrainTxSelfCalDoneReq && !has_local_response_sent ?
        clocks_since_local_request + 1 : 0;

  // Software ended a recalibration, and the design's request for that isn't
  // completely sent. If the link ends there, the fault sends it in the next
  // one, in a gap of the sideband
  localparam int unsigned OLD_END_AT = 300;
  localparam int unsigned PAUSE_CLOCKS = 100;
  int unsigned clocks_without_message;
  bit has_end_due;
  bit has_sent_flow_end;
  bit previous_end_pending;
  int unsigned clocks_to_wire;
  int unsigned clocks_since_up;
  always @(posedge reset) begin
    previous_end_pending |= has_end_due;
    has_end_due = 0;
    has_sent_flow_end = 0;
  end
  always @(posedge clock) if (!reset) begin
    clocks_since_up <= is_active ? clocks_since_up + 1 : 0;
    clocks_without_message <= real_io_analog_sidebandLink_out_fwClockD0 ?
                    0 : clocks_without_message + 1;
    if (io_ctrl_rxRecalCtrl_finish) has_end_due = 1;
    clocks_to_wire <= has_sent_flow_end ? clocks_to_wire + 1 : 0;
    if (clocks_to_wire == DELAY + PACKET_BITS) begin
      has_end_due = 0;
      has_sent_flow_end = 0;
    end
    if (real_io_status_ltState == RESET_STATE_CODE) begin
      previous_end_pending |= has_end_due;
      has_end_due = 0;
    end
  end

  // Design continues an adjustment that it had to stop, and responds late.
  // The response follows its response to the end of the flow, or the design
  // delays both
  localparam int unsigned LONG_PAUSE_CLOCKS = 300;
  typedef enum int {WithheldRespNone, WithheldRespWithheld, WithheldRespPending,
      WithheldRespFlowEndPending} withheld_resp_e;
  withheld_resp_e kept;
  int unsigned clocks_since_added;
  always @(posedge clock)
    if (reset || real_io_status_ltState == SBINIT_STATE) kept = WithheldRespNone;
  always @(posedge clock)
    clocks_since_added <= kept == WithheldRespFlowEndPending ? clocks_since_added + 1 : 0;
  wire adds_flow_end = kept == WithheldRespFlowEndPending &&
                       clocks_since_added >= 2 * PAUSE_CLOCKS &&
                       clocks_without_message >= PAUSE_CLOCKS;

  // Clocks since an unexpected message in SBINIT, and in the RESET that follows
  // LinkError
  int unsigned clocks_since_message_not_due;
  int unsigned clocks_since_exit;
  localparam int unsigned LATE_IN_RESET = 200;
  int unsigned clocks_in_reset;
  bit was_in_linkerror;
  always @(posedge clock) begin
    clocks_since_message_not_due <=
        logical_phy_test_pkg::undue_message_checker::has_message_not_due ?
        clocks_since_message_not_due + 1 : 0;
    was_in_linkerror <= real_io_rdi_plStateSts == LINKERROR_STATUS ||
        was_in_linkerror && real_io_status_ltState inside {
            RESET_STATE_CODE, TRAINERROR_STATE_CODE};
    clocks_in_reset <= was_in_linkerror &&
        real_io_status_ltState == RESET_STATE_CODE ? clocks_in_reset + 1 : 0;
  end

  // Response to the remote's Retrain request is sent after its limit. The
  // local state timeout is doubled shortly before that limit, so that the link
  // is still up
  localparam int unsigned CLOCKS_BEFORE_LIMIT = 1000;
  bit retrain_response_pending;
  bit extends_state;
  int unsigned clocks_since_retrain_answer;
  always @(posedge clock) begin
    if (reset) retrain_response_pending = 0;
    if (reset || real_io_status_ltState inside {
            RESET_STATE_CODE, ACTIVE_STATE, TRAINERROR_STATE_CODE})
      extends_state <= 0;
    else if (retrain_response_pending &&
             clocks_since_retrain_answer + CLOCKS_BEFORE_LIMIT ==
                 io_ctrl_timers_handshakeTimeout) extends_state <= 1;
    clocks_since_retrain_answer <=
        retrain_response_pending ? clocks_since_retrain_answer + 1 : 0;
  end
  wire adds_retrain_answer =
      retrain_response_pending && clocks_without_message >= PAUSE_CLOCKS &&
      clocks_since_retrain_answer > io_ctrl_timers_handshakeTimeout;

  // After all pending messages of the design
  localparam realtime END_AFTER_LOSS = 250ns;
  wire asks_without_width =
      fault == "end_asked_without_width" &&
      logical_phy_test_pkg::lane_code_checker::width_lost_at != 0 &&
      $realtime - logical_phy_test_pkg::lane_code_checker::width_lost_at >
          END_AFTER_LOSS && clocks_without_message >= PAUSE_CLOCKS;
  wire asks_before_answer =
      fault == "end_asked_before_answer" &&
      logical_phy_test_pkg::lane_code_checker::width_awaited_since != 0 &&
      $realtime -
              logical_phy_test_pkg::lane_code_checker::width_awaited_since >
          END_AFTER_LOSS && clocks_without_message >= PAUSE_CLOCKS;
  wire asks_for_end = asks_without_width || asks_before_answer;
  wire adds_message =
      asks_for_end || adds_retrain_answer ||
      fault == "old_flow_lives" && previous_end_pending &&
          clocks_since_up >= OLD_END_AT && clocks_without_message == PAUSE_CLOCKS ||
      kept == WithheldRespPending &&
          clocks_without_message >= (fault == "answer_after_pause" ? LONG_PAUSE_CLOCKS
                                                       : PAUSE_CLOCKS) ||
      fault == "undue_answered" && clocks_since_message_not_due == GAP_CLOCKS ||
      fault == "undue_wish_answered" && clocks_since_message_not_due >= GAP_CLOCKS &&
          clocks_without_message >= ROOM_FOR_ANSWER &&
          logical_phy_test_pkg::undue_message_checker::has_message_not_due &&
          real_io_status_ltState == SBINIT_STATE ||
      fault == "message_in_reset" && clocks_in_reset == LATE_IN_RESET ||
      fault == "state_left_at_end" && has_end_been_requested &&
          clocks_since_request == GAP_CLOCKS ||
      fault == "message_after_end" && clocks_since_answer == LATE_AFTER_END ||
      fault == "answer_in_linkerror" &&
          clocks_in_linkerror == LATE_IN_LINKERROR ||
      fault == "second_request_sent" && clocks_since_exit == GAP_CLOCKS ||
      fault == "answer_not_awaited" && clocks_since_local_request == GAP_CLOCKS;

  // RDI went down in SBINIT, or was down when it started, and a training
  // continues
  wire is_in_training = real_io_status_ltState inside {MBINIT_STATE,
                                                       MBTRAIN_STATE};
  bit is_down_early;
  always @(posedge clock)
    if (real_io_status_ltState == SBINIT_STATE)
      is_down_early <= real_io_rdi_plStateSts inside {LINKRESET_STATUS,
                                                      DISABLED_STATUS};
    else if (real_io_status_ltState != MBINIT_STATE) is_down_early <= 0;

  // Link was up and no new training has started
  bit has_been_up;
  always @(posedge clock)
    if (is_active) has_been_up <= 1;
    else if (reset || real_io_status_ltState == SBINIT_STATE) has_been_up <= 0;

  // Design waited for the response to its own request with its Lanes
  // enabled
  bit ends_on_answer;
  always @(posedge clock)
    if (real_io_status_ltState != TRAINERROR_STATE_CODE)
      ends_on_answer <= has_end_been_requested && has_end_answer &&
                        real_io_analog_phy_lanes_mbTxDataEn_lanes != 0;

  // Residency in the current step, for the faults of the timers
  int unsigned clocks_in_step;

  // From the start of a request in the design to its end on the wire
  localparam int unsigned SEND_CLOCKS = 200;

  // Requests for Active and responses to them since the last training
  int unsigned active_requests;
  int unsigned active_answers;
  bit shows_real_active;

  // First pattern of the remote has been received, and one more is required
  bit has_received_pattern;

  int unsigned bits_seen;
  int unsigned header_age;
  bit [PACKET_BITS-1:0] arriving;
  bit [PACKET_BITS-1:0] header;
  bit awaits_data;

  // Faults of one message occur once
  bit is_message_struck;

  // Data of an early write arrived corrupted, and the valid request after
  // it
  bit has_early_data;
  bit has_true_request;
  always @(real_io_status_ltState)
    if (real_io_status_ltState == RESET_STATE_CODE) begin
      has_early_data = 0;
      has_true_request = 0;
    end
  bit is_result_falsified;

  initial begin
    #0;
    edits_sideband = is_message_fault();
  end

  function automatic bit is_message_fault();
    return message_fault inside {
        "sideband_delay_only", "control_parity", "data_parity",
        "reserved_info_bit", "reserved_data_bit", "burst_count_wrong",
        "idle_count_wrong", "tx_test_by_receiver",
        "rx_test_by_transmitter",
        "answer_lost", "end_answer_lost", "lane_code_wrong",
        "done_answered_twice",
        "repair_code_wrong", "bad_half_kept", "tested_lanes_forgotten",
        "rate_advertised_wrong", "parameter_answer_wrong", "strobe_missing",
        "request_twice", "end_request_again", "state_skipped",
        "good_lane_reported_bad",
        "bad_lane_reported_good", "error_count_wraps",
        "done_of_leaver_ignored", "answer_to_nothing",
        "lost_clock_reported_good",
        "clock_lane_reported_bad", "retrain_answer_wrong", "rdi_answer_lost",
        "end_request_lost", "lone_end_request_lost",
        "end_request_lost_after_reset",
        "state_left_at_end", "message_after_end",
        "recalibration_end_lost", "adjustment_wrong", "exit_answer_lost",
        "old_flow_lives", "adjustment_answer_lost", "answer_kept",
        "answer_after_pause", "answer_twice", "later_pattern_ignored",
        "stray_answered_twice", "stray_compensated", "end_lost_behind_sbinit",
        "undue_answered", "undue_wish_answered", "message_in_reset",
        "framing_retrain_lost", "start_too_early", "answer_in_linkerror",
        "linkerror_answer_lost",
        "sleep_granted", "own_source_wrong", "sum_bit_by_lanes",
        "high_behind_end_counts", "lost_end_forgiven", "early_result_fails",
        "end_in_phy_passes",
        "cut_word_fails", "last_frame_uncompared", "noisy_start_passes",
        "noisy_lanes_good", "noisy_lanes_bad", "early_result_passes",
        "errors_behind_start_lost", "three_words_borne", "lone_start_lost",
        "crowd_not_seen", "eight_words_borne", "old_start_spares_lane",
        "one_word_too_many_borne", "idle_word_forgiven", "start_splits_errors",
        "valid_judged_behind_pattern",
        "errors_so_far_lost",
        "sum_counts_each_lane", "sum_without_valid", "sum_counts_valid_twice",
        "own_info_odd", "mask_covers_clock",
        "mask_covers_valid", "mask_used_for_transmitter", "extensions_offered",
        "no_width_hidden", "word_without_width", "trains_without_width",
        "answer_of_another", "request_from_sbinit", "rounds_too_many",
        "local_access_sent", "fabric_request_sent",
        "lane_code_unlisted", "retrain_code_unlisted",
        "test_phase_unlisted", "test_valid_unlisted", "test_data_unlisted",
        "four_lanes_without_x8", "four_lanes_in_repair",
        "paused_test_unanswered", "called_once", "calls_after_answer",
        "call_left_out", "done_copy_answered",
        "mbinit_asked_in_sbinit", "done_answered_in_mbinit",
        "valid_errors_hidden", "valid_test_fails_lanes", "lanes_beyond_module",
        "fast_remote_is_slow", "speed_before_width", "order_hidden",
        "answer_not_awaited", "order_found_late", "second_loss_ends_link",
        "sleep_answer_lost", "pmnak_keeps_link", "second_request_sent",
        "retrain_answer_lost", "retrain_answer_late",
        "message_starts_in_reset", "end_asked_without_width",
        "end_asked_before_answer", "test_left_open",
        "tuner_test_left_open"};
  endfunction

  wire sends_to_other_die =
      fault == "local_access_sent" || fault == "fabric_request_sent";

  // Rules that compare the design's messages with RDI need the delay
  initial begin
    #1ps;
    if (edits_sideband)
      uvm_config_db #(realtime)::set(null, "*", "sideband_delay",
                                     delay_used * SIDEBAND_UI);
  end

  // Reset at the start of a run doesn't interrupt a message
  bit was_up;
  always @(posedge clock)
    if (!reset && real_io_status_ltState == ACTIVE_STATE) was_up <= 1;

  // Delay line receives a message with its last bit. In a reset of a few
  // clocks the message would therefore count as completed before the reset, so
  // it is inserted one message length after such a reset
  localparam int unsigned SHORT_RESET_CLOCKS = 4;
  int unsigned reset_length;
  int unsigned clocks_since_reset;
  wire starts_after_short_reset =
      fault == "message_starts_in_reset" && was_up && !is_message_struck &&
      reset_length inside {[1:SHORT_RESET_CLOCKS-1]} &&
      clocks_since_reset == PACKET_BITS - 1;
  always @(posedge clock) begin
    clocks_since_reset <= reset ? 0 : clocks_since_reset + 1;
    if (reset)
      reset_length <= clocks_since_reset != 0 ? 1 : reset_length + 1;
  end

  always @(posedge real_io_analog_sidebandLink_out_clk) if (!reset) begin
    next_strobes = {strobes, real_io_analog_sidebandLink_out_fwClockD0};
    next_firsts = {firsts, real_io_analog_sidebandLink_out_d0};
    next_seconds = {seconds, real_io_analog_sidebandLink_out_d1};
    header_age++;
    is_ready_answer = 0;
    is_end_request = 0;
    if (real_io_analog_sidebandLink_out_fwClockD0) begin
      arriving = {real_io_analog_sidebandLink_out_d0,
                  arriving[PACKET_BITS-1:1]};
      bits_seen++;
      if (bits_seen == JUDGED_BITS && !awaits_data)
        judge_swap(arriving[PACKET_BITS-1-:JUDGED_BITS]);
    end
    if (bits_seen == PACKET_BITS) begin
      bits_seen = 0;
      if (awaits_data) begin
        awaits_data = 0;
        change_packet(header,
                      arriving, 1);
      end else begin
        header = arriving;
        header_age = 0;
        awaits_data = !is_clock_pattern(header) && carries_data(header[4:0]);
        if (awaits_data) mark_wrong_edges(header);
        if (!awaits_data && !is_clock_pattern(header))
          change_packet(header, 0, 0);

        // Replaces one of the design's own patterns
        if (fault == "start_too_early" && is_clock_pattern(header) &&
            has_received_pattern && !is_message_struck)
          add_message(SidebandMsgSbInitOutOfReset);
      end
    end
    if (adds_flow_end) begin
      add_message(SidebandMsgRecalTrackPatternDoneResp);
      kept = WithheldRespNone;
    end else if (adds_message && !is_message_struck) begin
      add_message(kept == WithheldRespPending || fault == "undue_wish_answered" ?
                      SidebandMsgRecalTrackTxAdjustResp :
                  fault == "undue_answered" ?
                      sideband_message_table::get().response_to(
                          logical_phy_test_pkg::undue_message_checker::
                              request_not_due) :
                  fault == "answer_not_awaited" ? SidebandMsgMbTrainRxClkCalStartReq :
                  asks_for_end ? SidebandMsgMbTrainRepairEndReq :
                  fault == "second_request_sent" ? SidebandMsgLinkMgmtRdiReqLinkReset :
                  fault == "retrain_answer_late" ? SidebandMsgLinkMgmtRdiRspRetrain :
                  fault == "answer_in_linkerror" ? SidebandMsgLinkMgmtRdiRspDisable :
                  fault == "old_flow_lives" ? SidebandMsgRecalTrackPatternDoneReq :
                                                 SidebandMsgPhyRetrainRetrainStartReq);
      kept = fault == "answer_after_pause" ? WithheldRespFlowEndPending : WithheldRespNone;
    end
    if (starts_after_short_reset) add_message(SidebandMsgMbTrainRxClkCalStartReq);
    strobes <= next_strobes;
    firsts <= next_firsts;
    seconds <= next_seconds;
  end else begin
    // Bits that a reset cuts off in the design must not reach the wire later
    next_strobes = '0;
    next_firsts = '0;
    next_seconds = '0;
    if (fault == "message_starts_in_reset" && was_up) begin
      if (is_message_struck) begin
        next_strobes = {strobes, 1'b0};
        next_firsts = {firsts, 1'b0};
        next_seconds = {seconds, 1'b0};
      end else if (clocks_since_reset == 0 &&
                   reset_length >= SHORT_RESET_CLOCKS)
        add_message(SidebandMsgMbTrainRxClkCalStartReq);
    end
    strobes <= next_strobes;
    firsts <= next_firsts;
    seconds <= next_seconds;
    bits_seen = 0;
    awaits_data = 0;
  end

  // Sends a message that the design never sent, in the format of the design's
  // last header if there was one
  function automatic void add_message(sideband_msg_e message);
    sideband_header_u head;
    int unsigned first;
    head.bits = is_clock_pattern(header) ? '0 : header;
    head.message.opcode = SidebandOpcodeMessageWithoutData;
    head.message.source = SidebandLayerPhy;
    head.message.destination = REMOTE_PHY;
    head.message.data_parity = 0;
    rename(head, message);
    if (message == SidebandMsgRecalTrackTxAdjustResp)
      head.message.info = 16'(fault == "stray_answered_twice" ||
                              fault == "undue_wish_answered" ?
                              training_types_pkg::TxAdjustStatusNotCompensated :
                              training_types_pkg::TxAdjustStatusCompensated);
    if (message inside {SidebandMsgRecalTrackPatternDoneResp,
                        SidebandMsgMbTrainRepairEndReq,
                        SidebandMsgLinkMgmtRdiRspRetrain}) head.message.info = 0;
    head.message.control_parity = ^head.bits[CONTROL_PARITY_BIT-1:0];

    // Design may start another message directly after a response that isn't
    // faulty
    first = PACKET_BITS - 1 + (fault == "undue_wish_answered" ? LEAST_GAP : 0);
    for (int i = 0; i < PACKET_BITS; i++) begin
      next_firsts[first-i] = head.bits[i];
      next_seconds[first-i] = head.bits[i];
      next_strobes[first-i] = 1;
    end
    is_message_struck = 1;
    note_strike();
  endfunction

  function automatic bit is_clock_pattern(bit [PACKET_BITS-1:0] bits);
    return bits == {(PACKET_BITS / 2){2'b01}} ||
           bits == {(PACKET_BITS / 2){2'b10}};
  endfunction

  // Checker receives the message with its last bit, so the strike is recorded
  // at the header, before the wrong edges
  function automatic void mark_wrong_edges(input bit [PACKET_BITS-1:0] top);
    sideband_message_table messages = sideband_message_table::get();
    sideband_header_u head;
    head.bits = top;
    if (messages.decode(1, head.message.code, head.message.subcode) ==
            SidebandMsgRxInitDToCSweepDoneWithResults &&
        ((swaps_edges || drops_edges) && has_two_edges ||
         reports_stale_edges && has_stale_edges)) note_strike();
  endfunction

  function automatic void change_packet(
      input bit [PACKET_BITS-1:0] top, input bit [PACKET_BITS-1:0] data,
      input bit has_data);
    sideband_message_table messages = sideband_message_table::get();
    sideband_header_u head;
    sideband_msg_e message;
    bit is_lost;
    bit has_short_header;
    head.bits = top;
    message = messages.decode(has_data, head.message.code,
                              head.message.subcode);
    if (message == SidebandMsgMbTrainRepairInitReq)
      repairs_after_retrain = local_request == SidebandMsgPhyRetrainRetrainStartReq;
    if (messages.is_training_request(message) && !is_of_test(message))
      local_request = message;
    is_ready_answer = message == SidebandMsgLfsrClearErrorResp;
    is_end_request = message == SidebandMsgTrainErrorEntryReq;
    if (message == SidebandMsgRecalTrackTxAdjustReq) has_adjusted = 1;
    if (message == SidebandMsgRecalTrackPatternDoneReq) has_sent_flow_end = 1;
    if (message == SidebandMsgLinkMgmtRdiRspActive) active_answers++;
    if (message == SidebandMsgLinkMgmtRdiReqActive) has_requested_active = 1;
    is_answer_out |= message == SidebandMsgLinkMgmtRdiRspActive &&
                     head.message.info != MESSAGE_STALL;
    if (fault == "transmitters_not_idle" &&
            message == SidebandMsgMbTrainLinkSpeedErrorReq &&
            real_io_analog_phy_doElectricalIdleTx ||
        fault == "receivers_not_idle" &&
            message == SidebandMsgMbTrainLinkSpeedErrorResp &&
            real_io_analog_phy_doElectricalIdleRx) note_strike();
    note_local_test(message, data);
    if (fault == "change_ignored" &&
        message == SidebandMsgMbTrainLinkSpeedDoneReq &&
        io_ctrl_changeInRuntimeLinkCtrlRegsDetected) note_strike();

    // With bad Lanes in the upper half the design would name the lower one
    // regardless of the setting
    if (fault == "target_width_ignored" &&
        message == SidebandMsgMbInitRepairMbApplyDegradeReq &&
        head.message.info[2:0] == 3'b011 && io_ctrl_targetWidthCode != 3'b011)
      note_strike();
    if (!edits_sideband) return;
    strike(message, head, data, is_lost, has_short_header);
    if (sends_to_other_die) set_local_phy_name(head);
    if (fault != "control_parity" && !is_clock_pattern(head.bits))
      head.message.control_parity = ^head.bits[CONTROL_PARITY_BIT-1:0];
    if (fault != "data_parity") head.message.data_parity = ^data;
    for (int i = 0; i < PACKET_BITS; i++) begin
      int unsigned place = header_age + PACKET_BITS - 1 - i;
      next_firsts[place] = head.bits[i] && !is_lost;
      next_seconds[place] = head.bits[i] && !is_lost;
      next_strobes[place] = !is_lost && !(has_short_header && i == 0);
      if (!has_data) continue;
      place = PACKET_BITS - 1 - i;
      next_firsts[place] = data[i] && !is_lost;
      next_seconds[place] = data[i] && !is_lost;
      next_strobes[place] = !is_lost;
    end
  endfunction

  // UI count of the design's own test, if it ends inside a frame
  int unsigned cut_ui;
  int unsigned cut_frame_ui;
  int unsigned local_pattern_words;

  function automatic void note_local_test(input sideband_msg_e message,
                                        input bit [PACKET_BITS-1:0] data);
    case (message)
      SidebandMsgStartTxInitDToCPointTestReq,
      SidebandMsgStartTxInitDToCEyeSweepReq: begin
        cut_frame_ui = data[2:0] != 1 || real_io_status_currentState inside {
            training_types_pkg::StateMbTrainValVref,
            training_types_pkg::StateMbTrainValTrainCenter,
            training_types_pkg::StateMbTrainValTrainVref} ? 8 : 16;
        cut_ui = data[10] || data[26:11] < cut_frame_ui ? 0 : data[26:11];
      end
      SidebandMsgLfsrClearErrorReq: local_pattern_words = 0;
      SidebandMsgEndTxInitDToCPointTestReq, SidebandMsgEndTxInitDToCEyeSweepReq:
        cut_ui = 0;
      default: ;
    endcase
  endfunction

  function automatic bit is_of_test(sideband_msg_e message);
    return message inside {
        SidebandMsgLfsrClearErrorReq, SidebandMsgStartTxInitDToCPointTestReq,
        SidebandMsgTxInitDToCResultsReq, SidebandMsgEndTxInitDToCPointTestReq,
        SidebandMsgRxInitDToCTxCountDoneReq};
  endfunction

  function automatic void rename(ref sideband_header_u head,
                                 input sideband_msg_e message);
    sideband_message_s wanted = sideband_message_table::get().describe(message);
    head.message.code = wanted.code;
    head.message.subcode = wanted.subcode;
  endfunction

  // Taken from the remote's parameters
  bit is_remote_x8;
  wire depends_on_width =
      fault == "lane_code_wrong" || fault == "tested_lanes_forgotten" ||
      fault == "four_lanes_without_x8" || fault == "four_lanes_in_repair" ||
      fault == "error_count_wraps" || fault == "noisy_lanes_good";

  function automatic bit is_x8_link();
    return is_remote_x8 || io_ctrl_localPhyParamSettings_bits_ucieSx8;
  endfunction

  // Maximum rate
  localparam int unsigned RATE_BITS = 4;
  localparam bit [RATE_BITS-1:0] FASTEST_RATE = 5;
  bit [RATE_BITS-1:0] remote_rate;
  bit has_called;

  localparam int unsigned EXTRA_ROUNDS = 4;
  int unsigned orders_hidden;
  int unsigned extra_rounds;

  function automatic void strike(
      input sideband_msg_e message, ref sideband_header_u head,
      ref bit [PACKET_BITS-1:0] data, output bit is_lost,
      output bit has_short_header);
    bit is_hit = 1;
    automatic sideband_header_u head_before = head;
    automatic bit [PACKET_BITS-1:0] data_before = data;
    is_lost = 0;
    has_short_header = 0;
    if (is_message_struck || is_late_one &&
        !remote_agent_pkg::message_spoiler::is_after_interruption) return;
    case ({message_fault, " ", message.name()})
      "control_parity SidebandMsgMbTrainValVrefStartReq":
        head.message.control_parity ^= 1;
      "data_parity SidebandMsgStartTxInitDToCPointTestReq":
        head.message.data_parity ^= 1;
      "reserved_info_bit SidebandMsgMbInitCalDoneReq": head.message.info[3] = 1;
      "own_source_wrong SidebandMsgMbInitCalDoneReq": head.message.source = 3'b111;
      "reserved_data_bit SidebandMsgMbInitParamConfigurationReq": data[60] = 1;
      "burst_count_wrong SidebandMsgStartTxInitDToCPointTestReq": data[11] ^= 1;

      // Changes the count by one group, in Burst mode only
      "idle_count_wrong SidebandMsgStartTxInitDToCPointTestReq":
        data[30] ^= data[10];
      "tx_test_by_receiver SidebandMsgStartTxInitDToCPointTestReq":
        rename(head, SidebandMsgStartRxInitDToCPointTestReq);
      "rx_test_by_transmitter SidebandMsgStartRxInitDToCPointTestReq":
        rename(head, SidebandMsgStartTxInitDToCPointTestReq);
      "rx_test_by_transmitter SidebandMsgStartRxInitDToCEyeSweepReq":
        rename(head, SidebandMsgStartTxInitDToCEyeSweepReq);
      "answer_lost SidebandMsgMbTrainDataVrefStartResp": is_lost = 1;

      // Design's first message without data after SBINIT
      "done_answered_twice SidebandMsgMbInitCalDoneReq":
        rename(head, SidebandMsgSbInitDoneResp);
      "paused_test_unanswered SidebandMsgStartRxInitDToCPointTestResp",
      "paused_test_unanswered SidebandMsgStartTxInitDToCPointTestResp":
        is_lost = real_io_ctrl_trainingPaused;
      "end_answer_lost SidebandMsgTrainErrorEntryResp": is_lost = 1;

      // With an x8 die on either side the code for eight Lanes is equivalent to
      // the one for all Lanes
      "lane_code_wrong SidebandMsgMbInitRepairMbApplyDegradeReq":
        head.message.info[2:0] = is_x8_link() ? 3'b100 : 3'b001;
      "repair_code_wrong SidebandMsgMbTrainRepairApplyDegradeReq":
        head.message.info[2:0] =
            head.message.info[2:0] == 3'b010 ? 3'b001 : 3'b010;

      // Reports all Lanes as good, regardless of the last test
      "tested_lanes_forgotten SidebandMsgMbTrainRepairApplyDegradeReq":
        if (repairs_after_retrain)
          head.message.info[2:0] = is_x8_link() ? 3'b001 : 3'b011;

      // Names the half with the bad Lane instead of the other one
      "bad_half_kept SidebandMsgMbTrainRepairApplyDegradeReq":
        if (repairs_after_retrain)
          case (head.message.info[2:0])
            3'b001: head.message.info[2:0] = 3'b010;
            3'b010: head.message.info[2:0] = 3'b001;
            3'b100: head.message.info[2:0] = 3'b101;
            3'b101: head.message.info[2:0] = 3'b100;
            default: ;
          endcase

      // These values are undefined
      "lane_code_unlisted SidebandMsgMbInitRepairMbApplyDegradeReq":
        head.message.info[2:0] = 3'b110;
      "retrain_code_unlisted SidebandMsgPhyRetrainRetrainStartReq":
        head.message.info[2:0] = 3'b011;
      "test_phase_unlisted SidebandMsgStartTxInitDToCPointTestReq":
        data[9:6] = 4'd3;
      "test_valid_unlisted SidebandMsgStartTxInitDToCPointTestReq":
        data[5:3] = 3'd1;
      "test_data_unlisted SidebandMsgStartTxInitDToCPointTestReq":
        data[2:0] = 3'd2;
      "four_lanes_without_x8 SidebandMsgMbInitRepairMbApplyDegradeReq",
      "four_lanes_in_repair SidebandMsgMbTrainRepairApplyDegradeReq":
        if (!is_x8_link()) head.message.info[2:0] = 3'b100;
      "rate_advertised_wrong SidebandMsgMbInitParamConfigurationReq": data[3:0] = 0;
      "parameter_answer_wrong SidebandMsgMbInitParamConfigurationResp": data[3:0] ^= 1;
      "strobe_missing SidebandMsgMbTrainValVrefStartReq": has_short_header = 1;
      "request_twice SidebandMsgMbTrainDataVrefEndReq":
        rename(head, SidebandMsgMbTrainDataVrefStartReq);

      // Remote ends the training after the design's end request, and the
      // design repeats its request instead of sending the response
      "end_request_again SidebandMsgTrainErrorEntryResp":
        if (local_request inside {
                SidebandMsgMbTrainValVrefEndReq, SidebandMsgMbTrainDataVrefEndReq,
                SidebandMsgMbTrainValTrainCenterDoneReq, SidebandMsgMbTrainValTrainVrefDoneReq,
                SidebandMsgMbTrainDataTrainCenter1EndReq, SidebandMsgMbTrainDataTrainVrefEndReq,
                SidebandMsgMbTrainRxDeskewEndReq, SidebandMsgMbTrainDataTrainCenter2EndReq})
          rename(head, local_request);

      // End request of the step replaces the end request of the test
      "test_left_open SidebandMsgEndTxInitDToCPointTestReq":
        if (local_request == SidebandMsgMbInitRepairMbStartReq)
          rename(head, SidebandMsgMbInitRepairMbEndReq);
        else if (local_request == SidebandMsgMbTrainLinkSpeedStartReq)
          rename(head, SidebandMsgMbTrainLinkSpeedDoneReq);
      "tuner_test_left_open SidebandMsgEndTxInitDToCPointTestReq",
      "tuner_test_left_open SidebandMsgEndTxInitDToCEyeSweepReq",
      "tuner_test_left_open SidebandMsgEndRxInitDToCPointTestReq",
      "tuner_test_left_open SidebandMsgEndRxInitDToCEyeSweepReq":
        case (local_request)
          SidebandMsgMbTrainValVrefStartReq: rename(head, SidebandMsgMbTrainValVrefEndReq);
          SidebandMsgMbTrainDataVrefStartReq: rename(head, SidebandMsgMbTrainDataVrefEndReq);
          SidebandMsgMbTrainValTrainCenterStartReq:
            rename(head, SidebandMsgMbTrainValTrainCenterDoneReq);
          SidebandMsgMbTrainValTrainVrefStartReq:
            rename(head, SidebandMsgMbTrainValTrainVrefDoneReq);
          SidebandMsgMbTrainDataTrainCenter1StartReq:
            rename(head, SidebandMsgMbTrainDataTrainCenter1EndReq);
          SidebandMsgMbTrainDataTrainVrefStartReq:
            rename(head, SidebandMsgMbTrainDataTrainVrefEndReq);
          SidebandMsgMbTrainRxDeskewStartReq: rename(head, SidebandMsgMbTrainRxDeskewEndReq);
          SidebandMsgMbTrainDataTrainCenter2StartReq:
            rename(head, SidebandMsgMbTrainDataTrainCenter2EndReq);
          default: ;
        endcase
      "state_skipped SidebandMsgMbTrainValTrainCenterStartReq":
        rename(head, SidebandMsgMbTrainDataTrainCenter1StartReq);
      "good_lane_reported_bad SidebandMsgTxInitDToCResultsResp":
        data[STRUCK_LANE] = 0;
      "bad_lane_reported_good SidebandMsgTxInitDToCResultsResp": begin
        // In the first round all Lanes are in use, so a 0 there is a bad one
        is_hit = local_request == SidebandMsgMbInitRepairMbStartReq &&
                 data[LANES/2-1:0] != '1;
        is_result_falsified |= is_hit;
        if (is_result_falsified) data[LANES-1:0] = '1;
        if (is_result_falsified) head.message.info[4] = 1;
      end

      // Remainder of a count above 65535 is within the threshold
      "error_count_wraps SidebandMsgTxInitDToCResultsResp": begin
        automatic int unsigned half = is_x8_link() ? LANES / 4 : LANES / 2;
        automatic mainband_pkg::wrong_ui_count count =
            mainband_pkg::wrong_ui_count::newest;
        automatic bit [LANES-1:0] good = count.wrapped_lanes();

        // Half without a good Lane isn't in use
        for (int unsigned lane = 0; lane < LANES; lane += half)
          if (((data_before >> lane) & ((1 << half) - 1)) != 0)
            data[LANES-1:0] |= good & LANES'(((1 << half) - 1) << lane);
        if (count.is_sum_wrapped()) head.message.info[4] = 1;
      end

      // Only the first pattern is sent. A remote that receives from the start
      // needs only that one
      "called_once SidebandMsgSbInitOutOfReset": begin
        is_lost = has_called;
        has_called = 1;
        is_hit = remote_agent_pkg::remote_sbinit_state::has_been_deaf;
      end

      // Design sends no pattern after an early pattern of the remote
      "call_left_out SidebandMsgSbInitOutOfReset": begin
        is_lost = logical_phy_test_pkg::start_pattern_checker::has_early_call;
        is_hit = is_lost;
      end

      // Remote is about to enter RESET when its request arrives
      "done_of_leaver_ignored SidebandMsgSbInitDoneResp": begin
        is_lost = remote_agent_pkg::message_spoiler::has_late_done;
        is_hit = is_lost;
      end
      "mbinit_asked_in_sbinit SidebandMsgSbInitDoneResp":
        if (has_early_data) rename(head, SidebandMsgMbInitCalDoneReq);
      "done_answered_in_mbinit SidebandMsgMbInitCalDoneReq":
        if (has_early_data) rename(head, SidebandMsgSbInitDoneResp);
      "done_copy_answered SidebandMsgMbInitCalDoneReq":
        if (logical_phy_test_pkg::done_copy_checker::has_copy)
          rename(head, SidebandMsgSbInitDoneResp);
      "calls_after_answer SidebandMsgSbInitDoneReq": rename(head, SidebandMsgSbInitOutOfReset);
      "valid_errors_hidden SidebandMsgTxInitDToCResultsResp",
      "valid_errors_hidden SidebandMsgRxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_valid_above_threshold)
          head.message.info[5:4] = 2'b11;

      // One high UI of Valid after the last burst exceeds the threshold
      "high_behind_end_counts SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_full_at_end)
          head.message.info[5:4] = 0;
      "lost_end_forgiven SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_by_loss &&
            !mainband_pkg::counted_errors::is_end_hidden)
          head.message.info[5:4] = 2'b11;

      // End of the pattern is still in the PHY, behind an idle word
      "end_in_phy_passes SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_end_inside) begin
          head.message.info[5:4] = 2'b11;
          data[LANES-1:0] = '1;
        end
      "early_result_fails SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_still_running)
          head.message.info[5:4] = 0;
      "early_result_passes SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_far_too_early)
          head.message.info[5:4] = 2'b11;
      "errors_so_far_lost SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_without_end) begin
          head.message.info[5:4] = 2'b11;
          data[LANES-1:0] = '1;
        end
      "cut_word_fails SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_word_cut)
          head.message.info[5:4] = 0;
      "last_frame_uncompared SidebandMsgTxInitDToCResultsResp":
        data[LANES-1:0] |= mainband_pkg::counted_errors::failed_lanes_at_end;
      "noisy_start_passes SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_in_noise)
          head.message.info[5:4] = 2'b11;

      // Good test with more than three words still in the PHY
      "three_words_borne SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::words_missing > 3) begin
          head.message.info[5:4] = 0;
          data[LANES-1:0] = '0;
        end

      // Up to eight words are missing at the start and at the end together,
      // while each number alone is allowed
      "eight_words_borne SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_in_words &&
            data[LANES-1:0] == '1) head.message.info[5:4] = 2'b11;

      // Exactly one word more than the PHY may hold
      "one_word_too_many_borne SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_by_one_word &&
            data[LANES-1:0] == '1) head.message.info[5:4] = 2'b11;

      // Idle word marked the end of the pattern although a word is missing
      "idle_word_forgiven SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_after_idle)
          head.message.info[5:4] = 2'b11;

      // Too many wrong UI in total, but neither part of a pattern with a late
      // start exceeds the threshold
      "start_splits_errors SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_in_sum)
          head.message.info[5:4] = 2'b11;

      // Stale start in the words of the PHY fails every Lane except one
      "old_start_spares_lane SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_stale_start_only &&
            io_ctrl_rxCompareLaneMask == 0 && data[LANES-1:0] == 0)
          data[STRUCK_LANE] = 1;

      // One wrong UI at the start of a data pattern is hidden
      "lone_start_lost SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_single_error_at_start) begin
          head.message.info[5:4] = 0;
          data[LANES-1:0] = '0;
        end

      // Fault is inside the design, and this code only detects whether a
      // test passed because of it
      "crowd_not_seen SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_in_burst_group &&
            head.message.info[5]) note_strike();
      "errors_behind_start_lost SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_after_start)
          head.message.info[5:4] = 2'b11;
      "noisy_lanes_good SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::has_lanes_with_noise)
          data[LANES-1:0] = is_x8_link() ? '1 >> (LANES / 2) : '1;
      "noisy_lanes_bad SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::has_clean_start)
          data[LANES-1:0] = '0;

      // In a test of Valid the data Lanes aren't relevant
      "valid_test_fails_lanes SidebandMsgTxInitDToCResultsResp",
      "valid_test_fails_lanes SidebandMsgRxInitDToCResultsResp":

        // Design's own test may already have ended
        if (head.message.info[5] && local_request inside {
                SidebandMsgMbTrainValVrefStartReq, SidebandMsgMbTrainValVrefEndReq,
                SidebandMsgMbTrainValTrainCenterStartReq,
                SidebandMsgMbTrainValTrainCenterDoneReq,
                SidebandMsgMbTrainValTrainVrefStartReq, SidebandMsgMbTrainValTrainVrefDoneReq})
          head.message.info[4] = 0;
      "lanes_beyond_module SidebandMsgTxInitDToCResultsResp",
      "lanes_beyond_module SidebandMsgRxInitDToCResultsResp": data[LANES] = 1;
      "fast_remote_is_slow SidebandMsgMbInitParamConfigurationResp":
        if (remote_rate > FASTEST_RATE) data[RATE_BITS-1:0] = 0;
      "speed_before_width SidebandMsgMbTrainLinkSpeedExitToRepairReq":

        // If the rate has to be reduced in the end, this fault has no effect
        if (logical_phy_test_pkg::degrade_test::keeps_rate)
          rename(head, SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq);

      // Design ends the training although a lower rate would be sufficient
      "second_loss_ends_link SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq":
        rename(head, SidebandMsgTrainErrorEntryReq);
      "order_hidden SidebandMsgMbInitReversalMbResultResp": data[LANES-1:0] = 0;

      // Hides both orders in two trainings, one more than a test allows to fail
      "order_found_late SidebandMsgMbInitReversalMbResultResp":
        if (orders_hidden < 4 && data[LANES-1:0] != 0) begin
          data[LANES-1:0] = 0;
          orders_hidden++;
        end

      // Bit 4 reports that no Lane failed, although the aggregate did. In a
      // test of Valid neither is relevant
      "sum_bit_by_lanes SidebandMsgTxInitDToCResultsResp":
        if (data[LANES-1:0] == '1 && head.message.info[5] &&
            !(local_request inside {SidebandMsgMbTrainValVrefStartReq,
                                  SidebandMsgMbTrainValTrainCenterStartReq,
                                  SidebandMsgMbTrainValTrainVrefStartReq}))
          head.message.info[4] = 1;
      "own_info_odd SidebandMsgLinkMgmtRdiRspActive": head.message.info[0] = 1;
      "answer_of_another SidebandMsgLinkMgmtRdiRspActive":
        rename(head, SidebandMsgLinkMgmtRdiRspDisable);
      "request_from_sbinit SidebandMsgSbInitDoneReq": rename(head, SidebandMsgTrainErrorEntryReq);

      // Sends more rounds of the pattern in place of the first messages
      "rounds_too_many SidebandMsgSbInitOutOfReset":
        head.bits = {(PACKET_BITS / 2){2'b01}};

      // Aggregate that counts a UI once for each Lane with an error
      "sum_counts_each_lane SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_lane_sum_above_threshold)
          head.message.info[4] = 0;
      "sum_without_valid SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_above_threshold_with_valid)
          head.message.info[4] = 1;
      "sum_counts_valid_twice SidebandMsgTxInitDToCResultsResp":
        if (mainband_pkg::counted_errors::is_twice_with_valid)
          head.message.info[4] = 0;

      // If a Lane is missing, one good iteration too few is sufficient for the
      // error
      "lost_clock_reported_good SidebandMsgMbInitRepairClkResultResp":
        head.message.info[2:0] = 3'b111;

      // Software's mask applies to data Lanes and to the local Receiver only
      "mask_covers_clock SidebandMsgMbInitRepairClkResultResp":
        if (io_ctrl_rxCompareLaneMask == '1) head.message.info[2:0] = 3'b111;

      // Activity on Valid after the pattern fails the test
      "valid_judged_behind_pattern SidebandMsgMbInitRepairValResultResp":
        if (was_high_after_burst) head.message.info[0] = 0;
      "mask_covers_valid SidebandMsgMbInitRepairValResultResp":
        if (io_ctrl_rxCompareLaneMask == '1) head.message.info[0] = 1;
      "mask_covers_valid SidebandMsgTxInitDToCResultsResp":
        if (io_ctrl_rxCompareLaneMask == '1) head.message.info[5:4] = 2'b11;
      "mask_used_for_transmitter SidebandMsgMbInitRepairMbApplyDegradeReq":
        if (io_ctrl_rxCompareLaneMask != 0) head.message.info[2:0] = 3'b011;

      // Hides that no usable width remains
      "no_width_hidden SidebandMsgMbInitRepairMbApplyDegradeReq":
        if (head.message.info[2:0] == 0) head.message.info[2:0] = 3'b001;
      "word_without_width SidebandMsgMbInitRepairMbApplyDegradeReq",
      "trains_without_width SidebandMsgMbInitRepairMbApplyDegradeReq",
      "trains_without_width SidebandMsgMbTrainRepairApplyDegradeReq":
        has_lost_width = head.message.info[2:0] == 0;
      "extensions_offered SidebandMsgMbInitParamConfigurationReq": data[14] = 1;
      "clock_lane_reported_bad SidebandMsgMbInitRepairClkResultResp":
        head.message.info[1] = 0;
      "retrain_answer_wrong SidebandMsgPhyRetrainRetrainStartResp":

        // Changes the code to another one of the three
        head.message.info[2:0] = head.message.info[2:0] == 3'b100 ? 3'b001 :
                                 head.message.info[2:0] << 1;
      "rdi_answer_lost SidebandMsgLinkMgmtRdiRspActive",
      "framing_retrain_lost SidebandMsgLinkMgmtRdiReqRetrain": is_lost = 1;
      "exit_answer_lost SidebandMsgLinkMgmtRdiRspLinkReset",
      "exit_answer_lost SidebandMsgLinkMgmtRdiRspDisable": is_lost = 1;
      "linkerror_answer_lost SidebandMsgLinkMgmtRdiRspLinkError": is_lost = 1;
      "sleep_answer_lost SidebandMsgLinkMgmtRdiRspPmnak": is_lost = 1;
      "pmnak_keeps_link SidebandMsgLinkMgmtRdiRspRetrain": is_lost = was_in_pmnak;
      "retrain_answer_lost SidebandMsgLinkMgmtRdiRspRetrain": is_lost = 1;
      "retrain_answer_late SidebandMsgLinkMgmtRdiRspRetrain": begin
        is_lost = 1;
        retrain_response_pending = 1;

        // Delayed message still has to be sent
        is_hit = 0;
        note_strike();
      end
      "sleep_granted SidebandMsgLinkMgmtRdiRspPmnak": rename(head, SidebandMsgLinkMgmtRdiRspL1);
      "end_request_lost SidebandMsgTrainErrorEntryReq": is_lost = 1;
      "lone_end_request_lost SidebandMsgTrainErrorEntryReq":
        is_lost = logical_phy_test_pkg::no_width_test::ends_alone;
      "end_request_lost_after_reset SidebandMsgTrainErrorEntryReq":
        is_lost = was_reset_while_asking;
      "recalibration_end_lost SidebandMsgRecalTrackPatternDoneReq": is_lost = 1;
      "adjustment_wrong SidebandMsgRecalTrackTxAdjustReq": head.message.info[0] ^= 1;
      "adjustment_answer_lost SidebandMsgRecalTrackTxAdjustResp": is_lost = 1;

      // Remote requested the pattern in ACTIVE and has left that state
      "later_pattern_ignored SidebandMsgRecalTrackPatternInitResp": begin
        is_lost = remote_agent_pkg::message_spoiler::is_in_retrain;
        is_hit = is_lost;
      end

      // Strike is recorded when the response is sent
      "answer_kept SidebandMsgRecalTrackTxAdjustResp",
      "answer_after_pause SidebandMsgRecalTrackTxAdjustResp": begin
        is_lost = remote_agent_pkg::message_spoiler::is_in_retrain;
        if (is_lost) kept = WithheldRespWithheld;
        is_hit = 0;
      end
      "answer_kept SidebandMsgRecalTrackPatternDoneResp",
      "answer_after_pause SidebandMsgRecalTrackPatternDoneResp": begin
        is_lost = fault == "answer_after_pause" && kept == WithheldRespWithheld;
        if (kept == WithheldRespWithheld) kept = WithheldRespPending;
        is_hit = 0;
      end
      "answer_twice SidebandMsgRecalTrackTxAdjustResp": begin
        kept = WithheldRespPending;
        is_hit = 0;
      end

      // Response to a TX adjust request without a pending recalibration
      "stray_answered_twice SidebandMsgRecalTrackTxAdjustResp": begin
        if (is_in_training) kept = WithheldRespPending;
        is_hit = 0;
      end
      "stray_compensated SidebandMsgRecalTrackTxAdjustResp":
        if (is_in_training)
          head.message.info = 16'(training_types_pkg::TxAdjustStatusCompensated);
      "end_lost_behind_sbinit SidebandMsgTrainErrorEntryReq": is_lost = is_down_early;
      "answer_to_nothing SidebandMsgMbTrainTxSelfCalDoneResp":
        rename(head, SidebandMsgMbTrainRxDeskewEndResp);
      default: is_hit = 0;
    endcase

    // If the bits already had the faulty values, the fault changed nothing
    is_hit &= is_lost || has_short_header ||
              head.bits != head_before.bits || data != data_before;

    // False report about bad Lanes has to continue, or the next test detects
    // them
    is_message_struck = is_hit && fault != "bad_lane_reported_good" &&
                        fault != "called_once" && fault != "order_hidden" &&
                        fault != "order_found_late";
    if (fault == "rounds_too_many" && is_hit) begin
      extra_rounds++;
      is_message_struck = extra_rounds == EXTRA_ROUNDS;
    end
    if (is_hit) note_strike();
  endfunction

  // This fault changes the design's message during transmission, without a
  // delay. At the first bit of the info all bits that identify the message have
  // been sent, and the parity follows later
  localparam int unsigned INFO_BIT = 40;
  localparam int unsigned RESULT_BITS = 3;
  bit parity_flips;
  bit is_info_struck;
  sideband_header_u so_far;
  bit is_clock_result;
  always_comb begin
    so_far.bits = arriving >> (PACKET_BITS - bits_seen);
    is_clock_result =
        fault == "old_test_counts" && was_cut_off && !awaits_data &&
        bits_seen >= INFO_BIT &&
        sideband_message_table::get().decode(0, so_far.message.code,
            so_far.message.subcode) == SidebandMsgMbInitRepairClkResultResp;
  end

  // Has an effect only if a test passes that exceeds the smallest count
  always @(negedge real_io_analog_sidebandLink_out_clk)
    if (fault == "kept_count_stuck" && !awaits_data &&
        bits_seen == CONTROL_PARITY_BIT &&
        mainband_pkg::counted_errors::is_above_threshold_in_words &&
        so_far.message.info[5] &&
        sideband_message_table::get().decode(1, so_far.message.code,
            so_far.message.subcode) == SidebandMsgTxInitDToCResultsResp)
      note_strike();
  wire flips_info = is_clock_result && bits_seen < INFO_BIT + RESULT_BITS &&
                    real_io_analog_sidebandLink_out_d0;
  wire flips_bit = flips_info || is_clock_result && parity_flips &&
                                 bits_seen == CONTROL_PARITY_BIT;
  always @(negedge real_io_analog_sidebandLink_out_clk) begin
    if (bits_seen == 0) parity_flips <= 0;
    else if (real_io_analog_sidebandLink_out_fwClockD0 && flips_info) begin
      parity_flips <= !parity_flips;
      if (!is_info_struck) note_strike();
      is_info_struck <= 1;
    end
  end

  // Removes rounds of the design's pattern from the wire. A pattern starts with
  // 1 and a message with 0, so the first bit distinguishes them
  localparam int unsigned PATTERNS_TO_FIND = 2;
  localparam int unsigned ROUNDS_KEPT = 2;
  localparam int unsigned HALF_STRETCH_CLOCKS = 400000;
  int unsigned patterns_received;
  int unsigned rounds_with_message_held;
  bit was_muted;
  wire is_first_bit = real_io_analog_sidebandLink_out_fwClockD0 &&
                      bits_seen == 0;
  wire is_past_half = clocks_in_step > HALF_STRETCH_CLOCKS &&
                      clocks_in_step < 2 * HALF_STRETCH_CLOCKS;
  wire mutes_answer = fault == "true_request_ignored" && has_true_request &&
                      !real_io_analog_sidebandLink_out_d0;
  wire mutes_next = mutes_answer || real_io_status_ltState == SBINIT_STATE &&
      real_io_analog_sidebandLink_out_d0 &&
      (fault == "pattern_ends_early" && rounds_with_message_held >= ROUNDS_KEPT ||
       fault == "pattern_stretch_short" && is_past_half &&
           patterns_received == 0);
  wire is_muted = is_first_bit ? mutes_next : was_muted && bits_seen != 0;
  always @(negedge real_io_analog_sidebandLink_out_clk) begin
    if (is_first_bit) begin
      was_muted <= mutes_next;
      if (mutes_next) note_strike();
      else if (patterns_received >= PATTERNS_TO_FIND)
        rounds_with_message_held <= rounds_with_message_held + 1;
    end else if (was_muted) has_true_request = 0;
    if (real_io_status_ltState != SBINIT_STATE) rounds_with_message_held <= 0;
  end

  // Output is released one clock after the edge that samples the reset,
  // also if the last bit of a message was sent just before that edge
  bit sends_on;
  bit was_sending;
  always @(posedge clock) begin
    was_sending <= real_io_analog_sidebandLink_out_fwClockD0;
    sends_on <= fault == "strobe_held_in_reset" && reset && !sends_on &&
                (real_io_analog_sidebandLink_out_fwClockD0 || was_sending);
    if (sends_on) note_strike();
  end

  // Delay line is cleared at a clock edge, so its last bit would remain
  // after the assertion of a reset, during which the design is silent
  wire is_held_low = reset && fault != "message_starts_in_reset";
  assign io_analog_sidebandLink_out_fwClockD0 =
      edits_sideband ? strobes[delay_used-1] && !is_held_low :
          real_io_analog_sidebandLink_out_fwClockD0 && !is_muted || sends_on;
  assign io_analog_sidebandLink_out_d0 =
      edits_sideband ? firsts[delay_used-1] && !is_held_low :
      (real_io_analog_sidebandLink_out_d0 ^ flips_bit) && !is_muted;
  assign io_analog_sidebandLink_out_d1 =
      edits_sideband ? seconds[delay_used-1] && !is_held_low :
      (real_io_analog_sidebandLink_out_d1 ^ flips_bit) && !is_muted;

  // ---- Mainband words, output ----------------------------------------------

  wire [WORD_UI-1:0] sent_valid = real_io_analog_mainband_tx_bits_valid;
  wire [WORD_UI-1:0] sent_clock_p = real_io_analog_mainband_tx_bits_clkP;
  wire [WORD_UI-1:0] sent_clock_n = real_io_analog_mainband_tx_bits_clkN;

  // From that UI to the end of the frame
  bit [WORD_UI-1:0] cut_rest;
  always_comb begin
    automatic int unsigned first = local_pattern_words * WORD_UI;
    automatic int unsigned whole = cut_frame_ui == 0 ? 0 :
        (cut_ui + cut_frame_ui - 1) / cut_frame_ui * cut_frame_ui;
    foreach (cut_rest[ui])
      cut_rest[ui] = cut_ui != 0 && first + ui >= cut_ui && first + ui < whole;
  end
  wire leaves_frame_open = fault == "cut_frame_left_open" && cut_rest != 0 &&
                           real_io_analog_mainband_tx_bits_valid != 0;
  wire holds_valid_high = fault == "cut_frame_ends_high" && cut_rest != 0 &&
                          real_io_analog_mainband_tx_bits_valid != 0;
  always @(posedge io_clkRst_txDivClk) begin
    if (real_io_analog_mainband_tx_bits_valid != 0) local_pattern_words++;
    if (leaves_frame_open && (cut_rest & (sent_valid |
            real_io_analog_mainband_tx_bits_data_lanes[0])) != 0 ||
        holds_valid_high && (cut_rest & ~sent_valid) != 0) note_strike();
  end

  // High UI of a half-rate clock, with the first UI at the right
  localparam bit [WORD_UI/2-1:0] HIGH_UI = {(WORD_UI / 4){2'b01}};

  logic [WORD_UI-1:0] last_valid = '0;
  int unsigned words_in_active;
  int unsigned idle_words;
  int unsigned clock_words;
  int unsigned words_in_pattern;
  sideband_msg_e last_request = SidebandMsgUndefined;
  wire is_after_burst = sent_valid == 0 && last_valid != 0;
  bit has_sent_data;
  always @(posedge io_clkRst_txDivClk)
    has_sent_data <= is_active && (has_sent_data || sent_valid != 0);
  wire is_struck_word = is_active && words_in_active == STRUCK_WORD;

  // Design's own link test sends the LFSR pattern, and the steps of MBINIT
  // the others
  wire is_pattern_word = sent_valid != 0;
  wire is_struck_pattern_word = is_pattern_word &&
                                words_in_pattern == STRUCK_PATTERN_WORD;
  wire tests_link = local_request == SidebandMsgMbTrainLinkSpeedStartReq;
  wire finds_reversal = local_request == SidebandMsgMbInitReversalMbClearErrorReq;
  wire repairs_valid = local_request == SidebandMsgMbInitRepairValInitReq;

  wire is_parked_word = sent_valid == 0 && !is_after_burst &&
                        sent_clock_p inside {'0, '1};
  wire is_quarter_rate = real_io_status_remoteClockPhase &&
                         real_io_analog_phy_freqSel >= SLOWEST_QUARTER_RATE;
  wire changes_rate = real_io_status_currentState == SPEEDIDLE_STEP;
  wire centers_data = is_training &&
                      local_request == SidebandMsgMbTrainDataTrainCenter1StartReq;
  wire calibrates_clock = is_training &&
                          local_request == SidebandMsgMbTrainRxClkCalStartReq;

  // Clock that the remote didn't request to be free running may stop
  wire has_to_run_free = is_training &&
      real_io_status_negotiatedPhyParamSettings_bits_clockMode;

  // Design's last request in that state remains the last one until the
  // design continues
  wire ends_calibration = is_training &&
                          local_request == SidebandMsgMbTrainRxClkCalDoneReq;
  wire [WORD_UI-1:0] running_clock = is_quarter_rate ?
      {(WORD_UI / 4){4'b0011}} : {(WORD_UI / 2){2'b01}};
  wire centers_valid = is_training &&
                       local_request == SidebandMsgMbTrainValTrainCenterStartReq;

  always @(posedge io_clkRst_txDivClk) begin
    last_valid <= sent_valid;
    if (!is_active) words_in_active <= 0;
    else if (sent_valid != 0) words_in_active <= words_in_active + 1;
    if (local_request != last_request) clock_words <= 0;
    else if (sent_clock_p != 0) clock_words <= clock_words + 1;
    idle_words <= sent_valid == 0 ? idle_words + 1 : 0;
    last_request <= local_request;
    if (local_request != last_request) words_in_pattern <= 0;
    else if (is_pattern_word) words_in_pattern <= words_in_pattern + 1;
  end

  always_comb begin
    io_analog_mainband_tx_bits_data_lanes =
        real_io_analog_mainband_tx_bits_data_lanes;
    if (fault == "lane_stuck" && is_active)
      io_analog_mainband_tx_bits_data_lanes[STRUCK_LANE] = '0;
    if (fault == "lanes_swapped" && is_active) begin
      io_analog_mainband_tx_bits_data_lanes[0] =
          real_io_analog_mainband_tx_bits_data_lanes[1];
      io_analog_mainband_tx_bits_data_lanes[1] =
          real_io_analog_mainband_tx_bits_data_lanes[0];
    end
    if (fault == "data_bit_flipped" && is_struck_word)
      io_analog_mainband_tx_bits_data_lanes[STRUCK_LANE][0] ^= 1;
    if (fault == "pattern_bit_flipped" && tests_link && is_struck_pattern_word)
      io_analog_mainband_tx_bits_data_lanes[STRUCK_LANE][0] ^= 1;
    if (fault == "lane_id_bit_flipped" && finds_reversal &&
        is_struck_pattern_word)
      io_analog_mainband_tx_bits_data_lanes[STRUCK_LANE][0] ^= 1;
    if (fault == "data_high_in_linkinit" &&
            real_io_status_ltState == LINKINIT_STATE ||
        fault == "data_high_in_retrain" &&
            real_io_status_ltState == PHYRETRAIN_STATE)
      io_analog_mainband_tx_bits_data_lanes[STRUCK_LANE] = '1;
    if (fault == "idle_data_toggles" && is_active && sent_valid == 0)
      io_analog_mainband_tx_bits_data_lanes[STRUCK_LANE] = {(WORD_UI / 2){2'b01}};
    if (leaves_frame_open)
      foreach (io_analog_mainband_tx_bits_data_lanes[lane])
        io_analog_mainband_tx_bits_data_lanes[lane] &= ~cut_rest;
    if (fault == "data_in_valid_training" && centers_valid)
      io_analog_mainband_tx_bits_data_lanes[STRUCK_LANE] = '1;
  end

  // Frame while RDI still exchanges its messages for Active
  bit has_seen_linkinit;
  wire sends_early_word =
      fault == "first_word_early" && !has_seen_linkinit &&
      real_io_status_ltState == LINKINIT_STATE;
  always @(posedge io_clkRst_txDivClk) begin
    has_seen_linkinit <= real_io_status_ltState == LINKINIT_STATE;
    if (sends_early_word) note_strike();
  end

  // Design continues although no Lane of the local side works
  wire sends_without_width =
      has_lost_width && fault == "word_without_width" &&
      real_io_status_ltState inside {MBINIT_STATE, TRAINERROR_STATE_CODE};
  wire trains_without_width =
      has_lost_width && fault == "trains_without_width" &&
      real_io_status_ltState == TRAINERROR_STATE_CODE;
  always @(posedge io_clkRst_txDivClk)
    if (sends_without_width || trains_without_width) note_strike();

  assign io_analog_mainband_tx_bits_valid =
      (sent_valid & (leaves_frame_open ? ~cut_rest : '1) |
       (holds_valid_high ? cut_rest : '0)) ^
                   (fault == "frame_broken" && is_struck_word ||
                    fault == "valid_pattern_bit_flipped" && repairs_valid &&
                    is_struck_pattern_word ? 32'h10 :
                    fault == "valid_high_at_rest" &&
                    real_io_status_ltState == LINKINIT_STATE ? '1 :
                    sends_early_word || sends_without_width ?
                        {(WORD_UI / 8){8'h0F}} : 32'h0);

  // Word in which a clock that was parked high falls for its start. The
  // fault holds it low for the whole word
  wire goes_low_for_start = is_active && sent_valid == 0 &&
                            !(sent_clock_p inside {'0, '1}) &&
                            (sent_clock_p & (sent_clock_p + 1)) == 0;

  // After the postamble, with a clock that the design had stopped
  wire is_resting = sent_valid == 0 && idle_words >= LONGEST_POSTAMBLE_WORDS;
  wire status_requests_running = !(sent_clock_p inside {'0, '1});

  // First words in PHYRETRAIN without a clock. A free-running clock stops
  // within a few words, so only a longer time is a fault
  localparam int unsigned FREE_RUN_WORDS = 5;
  logic [WORD_UI-1:0] last_clock_p;
  bit was_gated;
  int unsigned words_on;
  wire stops_in_retrain = real_io_status_ltState == PHYRETRAIN_STATE &&
                          sent_clock_p == 0 && last_clock_p != 0;
  always @(posedge io_clkRst_txDivClk) begin
    last_clock_p <= sent_clock_p;
    if (real_io_status_ltState == LINKINIT_STATE) was_gated <= 0;
    else if (is_active && is_parked_word) was_gated <= 1;
    if (real_io_status_ltState != PHYRETRAIN_STATE) words_on <= 0;
    else if (stops_in_retrain || words_on > 0) words_on <= words_on + 1;
  end
  wire runs_on_in_retrain =
      fault == "postamble_too_long_in_retrain" && was_gated &&
          stops_in_retrain ||
      fault == "free_clock_stops_late" && !was_gated &&
          (stops_in_retrain || words_on inside {[1:FREE_RUN_WORDS-1]});

  logic [WORD_UI-1:0] clock_p;
  logic [WORD_UI-1:0] clock_n;
  assign io_analog_mainband_tx_bits_clkP = clock_p;
  assign io_analog_mainband_tx_bits_clkN = clock_n;
  always_comb begin
    clock_p = sent_clock_p;
    clock_n = sent_clock_n;
    if (fault == "clock_repair_bit_flipped" &&
        local_request == SidebandMsgMbInitRepairClkInitReq && sent_clock_p != 0 &&
        clock_words == STRUCK_PATTERN_WORD)
      clock_p[0] ^= 1;
    if (fault == "postamble_short" && is_active && is_after_burst) begin
      clock_p[WORD_UI-1:8] = '0;
      clock_n[WORD_UI-1:8] = '1;
    end
    if (is_resting && !status_requests_running &&
        (fault == "clock_not_gated" && is_active ||
         fault == "broken_request_runs_clock" && has_corrupted_request ||
         fault == "postamble_setting_in_mbinit" &&
             real_io_status_ltState == MBINIT_STATE &&
             idle_words < 32'(io_ctrl_remoteRxPostambleWords) ||
         fault == "clock_runs_in_training" && is_training && !changes_rate &&
             !calibrates_clock && !ends_calibration)) begin
      clock_p = running_clock;
      clock_n = is_quarter_rate ? {running_clock[WORD_UI-2:0],
                                   running_clock[WORD_UI-1]} : ~running_clock;
    end
    if (fault == "start_low_too_long" && goes_low_for_start) begin
      clock_p = '0;
      clock_n = is_quarter_rate ? '0 : '1;
    end
    if (fault == "clock_in_phase" && (is_training || is_active))
      clock_n = sent_clock_p;
    if (fault == "clock_stops" && is_active && sent_valid == 0 &&
        idle_words >= LONGEST_POSTAMBLE_WORDS &&
        sent_clock_p inside {{(WORD_UI / 2){2'b01}},
                             {(WORD_UI / 4){4'b0011}}}) begin
      clock_p = '0;
      clock_n = (sent_clock_n ^ sent_clock_p) == '1 ? '1 : '0;
    end

    // Postamble after the last burst has ended by the second word
    if (fault == "clock_gap_in_idle" && is_training && sent_valid == 0 &&
        idle_words == 1 && !calibrates_clock &&
        sent_clock_p inside {{(WORD_UI / 2){2'b01}},
                             {(WORD_UI / 4){4'b0011}}}) begin
      clock_p = '0;
      clock_n = is_quarter_rate ? '0 : '1;
    end
    if (fault == "calibration_clock_lost" && calibrates_clock ||
        fault == "free_clock_stops" && has_to_run_free && !calibrates_clock &&
            sent_valid == 0 && idle_words >= LONGEST_POSTAMBLE_WORDS) begin
      clock_p = '0;
      clock_n = is_quarter_rate ? '0 : '1;
    end
    if (fault == "clock_left_on" && ends_calibration) begin
      clock_p = running_clock;
      clock_n = is_quarter_rate ? {running_clock[WORD_UI-2:0],
                                   running_clock[WORD_UI-1]} : ~running_clock;
    end
    if (fault == "clock_runs_in_repair" && is_training &&
        local_request inside {SidebandMsgMbTrainRepairInitReq,
                            SidebandMsgMbTrainRepairApplyDegradeReq}) begin
      clock_p = running_clock;
      clock_n = is_quarter_rate ? {running_clock[WORD_UI-2:0],
                                   running_clock[WORD_UI-1]} : ~running_clock;
    end
    if (runs_on_in_retrain) begin
      clock_p = running_clock;
      clock_n = is_quarter_rate ? {running_clock[WORD_UI-2:0],
                                   running_clock[WORD_UI-1]} : ~running_clock;
    end
    if (fault == "clock_parks_high" && is_parked_word && is_training &&
        !changes_rate) begin
      clock_p = '1;
      clock_n = is_quarter_rate ? '1 : '0;
    end
    if (fault == "clock_not_held" &&
        real_io_status_ltState inside {LINKINIT_STATE, PHYRETRAIN_STATE})
      {clock_p, clock_n} = {{(WORD_UI / 2){2'b01}}, {(WORD_UI / 2){2'b10}}};
    if (fault == "parks_all_low" && is_active && sent_valid == 0) begin
      clock_p = is_after_burst ? sent_clock_p & WORD_UI'(HIGH_UI) : '0;
      clock_n = ~clock_p;
    end
    if (fault == "parked_phases_apart" && is_parked_word && is_quarter_rate)
      clock_n = ~sent_clock_p;
    if (fault == "parked_phases_alike" && is_parked_word && !is_quarter_rate &&
        is_training && !changes_rate)
      clock_n = sent_clock_p;
    if (fault == "clock_high_in_rate_change" && is_parked_word && changes_rate)
      clock_p = '1;
  end

  // In ACTIVE a word of Track that is neither all low nor all high belongs to
  // the pattern. At the highest rate the response takes about 80 words
  localparam int unsigned STRUCK_TRACK_WORD = 200;

  wire [WORD_UI-1:0] sent_track = real_io_analog_mainband_tx_bits_trk;
  wire is_track_word = is_active && !(sent_track inside {'0, '1});
  int unsigned track_words;

  always @(posedge io_clkRst_txDivClk)
    track_words <= is_track_word ? track_words + 1 : 0;

  // First pattern after a Retrain is followed by the level that Track had
  // before the Retrain, as if the Retrain had cleared the stored level
  bit has_sent_track, has_retrained, forgets_level;

  // One level alone doesn't show whether the next one differs from it
  int unsigned track_is_idle;
  bit was_track_word;
  always @(posedge io_clkRst_txDivClk) begin
    was_track_word <= is_track_word;
    if (was_track_word && !is_track_word) track_is_idle <= track_is_idle + 1;
  end
  wire is_resting_track = is_active && !is_track_word && track_is_idle > 1 &&
                          !io_ctrl_remoteRxTerminated;

  always @(posedge io_clkRst_txDivClk) begin
    if (is_track_word) has_sent_track <= 1;
    if (has_sent_track && !is_active) has_retrained <= 1;
    if (has_retrained && is_track_word) forgets_level <= 1;
  end

  // Remote is already in PHYRETRAIN, and the design runs Track again
  bit is_remote_in_retrain;
  initial forever begin
    wait (remote_agent_pkg::message_spoiler::is_in_retrain);
    is_remote_in_retrain = 1;
    wait (!remote_agent_pkg::message_spoiler::is_in_retrain);
    is_remote_in_retrain = 0;
  end

  assign io_analog_mainband_tx_bits_trk =
      fault == "track_runs_at_exit" && is_active && is_remote_in_retrain &&
          !io_ctrl_remoteRxTerminated ? running_clock :
      fault == "track_high" && centers_data ? '1 :
      fault == "track_high_in_retrain" &&
          real_io_status_ltState == PHYRETRAIN_STATE ? '1 :
      fault == "track_lost_in_training" && is_training ? '0 :
      fault == "track_left_on" && ends_calibration ? running_clock :
      fault == "track_pattern_lost" && is_track_word ? '0 :
      fault == "track_out_of_phase" && is_track_word ? ~sent_track :
      fault == "track_pattern_short" && is_track_word &&
          track_words >= STRUCK_TRACK_WORD ? '0 :
      fault == "track_rests_low" && is_resting_track ? '0 :
      fault == "track_forgets_level" && forgets_level && is_resting_track ?
          ~sent_track :
      sent_track;

  assign io_ctrl_rxRecalStatus_lastStatus =
      fault == "recalibration_status_wrong" && has_adjusted ?
          ~real_io_ctrl_rxRecalStatus_lastStatus :
          real_io_ctrl_rxRecalStatus_lastStatus;

  // ---- What software reads -------------------------------------------------

  assign io_status_linkWidth =
      fault == "status_width_dead" ? '0 : real_io_status_linkWidth;
  assign io_status_freqSel =
      fault == "status_rate_dead" ? '0 : real_io_status_freqSel;
  assign io_status_doLaneReversal =
      fault == "status_reversal_dead" ? '0 : real_io_status_doLaneReversal;

  // First cycle of a training still shows the previous link
  logic had_degrade;
  logic [3:0] state_before;
  always @(posedge clock) begin
    had_degrade <= real_io_status_widthDegraded;
    state_before <= real_io_status_ltState;
  end
  wire shows_last_width = fault == "width_kept_into_start" && had_degrade &&
                          real_io_status_ltState == SBINIT_STATE &&
                          state_before != SBINIT_STATE;
  assign io_status_widthIsAsked =
      real_io_status_widthIsAsked && fault != "width_choice_dead" &&
          !(fault == "width_choice_lost" && is_in_trainerror) ||
      fault == "width_choice_stuck";
  assign io_ctrl_trainerStatus_refused =
      real_io_ctrl_trainerStatus_refused && fault != "refusal_hidden" ||
      fault == "refusal_stuck";
  assign io_status_widthDegraded =
      fault == "status_degrade_dead" ? '0 :
      real_io_status_widthDegraded || shows_last_width;
  assign io_status_rxLaneMask =
      fault == "status_lanes_dead" ? '0 : real_io_status_rxLaneMask;
  assign io_status_remoteClockPhase =
      fault == "status_phase_dead" ? '0 : real_io_status_remoteClockPhase;
  assign io_ctrl_trainerStatus_remoteSwing_bits =
      real_io_ctrl_trainerStatus_remoteSwing_bits ^
      (fault == "remote_swing_wrong");
  assign io_ctrl_trainerStatus_remoteEdges_bits_left =
      fault == "remote_edges_swapped" ?
          real_io_ctrl_trainerStatus_remoteEdges_bits_right :
          real_io_ctrl_trainerStatus_remoteEdges_bits_left;
  assign io_ctrl_trainerStatus_remoteEdges_bits_right =
      fault == "remote_edges_swapped" ?
          real_io_ctrl_trainerStatus_remoteEdges_bits_left :
          real_io_ctrl_trainerStatus_remoteEdges_bits_right;
  assign io_hwTuner_remoteSwing_bits =
      real_io_hwTuner_remoteSwing_bits ^
      (fault == "remote_swing_wrong");
  assign io_hwTuner_remoteEdges_bits_left =
      fault == "remote_edges_swapped" ?
          real_io_hwTuner_remoteEdges_bits_right :
          real_io_hwTuner_remoteEdges_bits_left;
  assign io_hwTuner_remoteEdges_bits_right =
      fault == "remote_edges_swapped" ?
          real_io_hwTuner_remoteEdges_bits_left :
          real_io_hwTuner_remoteEdges_bits_right;

  // First result is missing, or it is repeated
  bit had_result;
  bit has_result_again;
  always @(posedge clock) begin
    had_result <= had_result || real_io_hwTuner_result_valid;
    has_result_again <= fault == "result_twice" && !had_result &&
                        real_io_hwTuner_result_valid;
  end

  // No thread waits for a result of the remote's sweeps, so the training
  // continues
  wire hides_remote_result = fault == "remote_results_lost" &&
      real_io_hwTuner_result_valid && real_io_hwTuner_result_bits_isRemote;
  always @(posedge clock) if (hides_remote_result) note_strike();
  assign io_hwTuner_result_valid = real_io_hwTuner_result_valid &&
      !(fault == "result_lost" && !had_result) &&
      !hides_remote_result || has_result_again;

  wire hides_failure = fault == "failure_hidden_from_tuner" &&
      real_io_hwTuner_result_valid;
  assign io_hwTuner_result_bits_passVec =
      hides_failure ? '1 : real_io_hwTuner_result_bits_passVec;
  assign io_hwTuner_result_bits_aggregatePass =
      hides_failure || real_io_hwTuner_result_bits_aggregatePass &&
      !(fault == "success_hidden_from_tuner" &&
        real_io_hwTuner_result_valid);
  wire hides_from_software = fault == "failure_hidden_from_software" &&
      real_io_ctrl_trainerStatus_result_valid;

  // Design's first result in a step after the aborted one
  bit has_abort;
  bit [4:0] aborted_step;
  wire is_after_abort = fault == "result_after_abort_wrong" && has_abort &&
      real_io_status_currentState != aborted_step &&
      real_io_ctrl_trainerStatus_result_valid &&
      !real_io_ctrl_trainerStatus_result_bits_isRemote;
  always @(posedge clock)
    if (io_ctrl_trainerCtrl_abort) begin
      has_abort <= 1;
      aborted_step <= real_io_status_currentState;
    end else if (is_after_abort && io_ctrl_trainerCtrl_fifoPop)
      has_abort <= 0;

  assign io_ctrl_trainerStatus_result_bits_passVec =
      is_after_abort ? ~real_io_ctrl_trainerStatus_result_bits_passVec :
      hides_from_software ? '1 : real_io_ctrl_trainerStatus_result_bits_passVec;
  assign io_ctrl_trainerStatus_result_bits_aggregatePass =
      hides_from_software || is_after_abort !=
      real_io_ctrl_trainerStatus_result_bits_aggregatePass;

  // Pulse of zero length, as logic before the pin would cause
  bit drops_pins;
  bit [4:0] step_before;
  assign io_analog_phy_doElectricalIdleTx =
      real_io_analog_phy_doElectricalIdleTx &&
      fault != "transmitters_not_idle" && !(drops_pins && fault == "idle_drops");

  always @(posedge clock) begin
    step_before <= real_io_status_currentState;
    if (step_before != real_io_status_currentState && is_training &&
        (fault == "enables_drop" &&
             real_io_analog_phy_lanes_mbTxDataEn_lanes != 0 ||
         fault == "idle_drops" && real_io_analog_phy_doElectricalIdleTx))
    begin
      drops_pins = 1;
      note_strike();
      #0 drops_pins = 0;
    end
  end
  assign io_analog_phy_doElectricalIdleRx =
      real_io_analog_phy_doElectricalIdleRx && fault != "receivers_not_idle";
  assign io_analog_phy_txEqEnable =
      real_io_analog_phy_txEqEnable && fault != "equalizer_left_off";
  assign io_analog_phy_rxTermEnable =
      real_io_analog_phy_rxTermEnable && fault != "termination_left_off";

  // End by the remote and the timeout are reported again some time later
  localparam int unsigned CLOCKS_BETWEEN = 20;
  bit [CLOCKS_BETWEEN-1:0] past_ends;
  bit [CLOCKS_BETWEEN-1:0] past_timeouts;
  always @(posedge clock) begin
    past_ends <= reset ? '0 :
        {past_ends, real_io_status_remoteLinkErrorRequest};
    past_timeouts <= reset ? '0 :
        {past_timeouts, real_io_status_sideband_rdiTimeoutEvent};
  end
  assign io_status_remoteLinkErrorRequest =
      fault == "remote_end_not_logged" ? '0 :
      real_io_status_remoteLinkErrorRequest ||
      fault == "end_logged_twice" && past_ends[CLOCKS_BETWEEN-1];
  wire logs_timeout = real_io_status_sideband_rdiTimeoutEvent;
  bit had_timeout;
  always @(posedge clock) had_timeout <= logs_timeout && !reset;

  // Timeout after all requests of the link have a response, later than any of
  // them could have timed out
  localparam int unsigned CLOCKS_IN_ACTIVE = 40000;
  int unsigned clocks_in_active;
  always @(posedge clock)
    clocks_in_active <= is_active && !reset ? clocks_in_active + 1 : 0;
  wire logs_answered = fault == "answered_times_out" &&
                       clocks_in_active == CLOCKS_IN_ACTIVE;
  assign io_status_sideband_rdiTimeoutEvent =
      logs_timeout && fault != "timeout_not_logged" ||
      fault == "timeout_event_stays" && had_timeout ||
      fault == "timeout_logged_twice" && past_timeouts[CLOCKS_BETWEEN-1] ||
      logs_answered;
  wire hides_status = is_active && (
      fault == "status_width_dead" && real_io_status_linkWidth != 0 ||
      fault == "status_rate_dead" && real_io_status_freqSel != 0 ||
      fault == "status_reversal_dead" && real_io_status_doLaneReversal ||
      fault == "status_degrade_dead" && real_io_status_widthDegraded ||
      fault == "width_choice_dead" && real_io_status_widthIsAsked ||
      fault == "width_choice_lost" && is_in_trainerror &&
          real_io_status_widthIsAsked ||
      shows_last_width ||
      fault == "refusal_hidden" && real_io_ctrl_trainerStatus_refused ||
      fault == "refusal_stuck" ||
      fault == "width_choice_stuck" &&
          real_io_status_widthDegraded && !real_io_status_widthIsAsked ||
      fault == "status_lanes_dead" && real_io_status_rxLaneMask != 0 ||
      fault == "status_phase_dead" && real_io_status_remoteClockPhase) ||
      fault == "remote_end_not_logged" &&
          real_io_status_remoteLinkErrorRequest ||
      fault == "timeout_not_logged" && logs_timeout;

  // Registers have random initial values, so all counters start after the first
  // reset
  bit has_been_reset;
  always @(posedge clock) if (reset) has_been_reset <= 1;
  wire hides_status_now = !reset && has_been_reset && hides_status;
  always @(posedge hides_status_now) note_strike();

  // ---- Lanes and rate ------------------------------------------------------

  // From the response that the Receiver is ready until it is actually ready
  localparam int unsigned LATE_CLOCKS = 40;

  int unsigned late_for;

  always @(posedge clock)
    if (is_ready_answer) late_for <= LATE_CLOCKS;
    else if (late_for > 0) late_for <= late_for - 1;

  always_comb begin
    io_analog_phy_lanes_mbTxDataEn_lanes =
        real_io_analog_phy_lanes_mbTxDataEn_lanes;
    io_analog_phy_lanes_mbRxDataEn_lanes =
        real_io_analog_phy_lanes_mbRxDataEn_lanes;
    if (fault == "data_off_in_linkinit" &&
            real_io_status_ltState == LINKINIT_STATE ||
        fault == "data_off_in_retrain" &&
            real_io_status_ltState == PHYRETRAIN_STATE ||
        fault == "data_off_in_calibration" && calibrates_clock ||
        fault == "data_off_in_valid_test" && repairs_valid ||
        fault == "data_off_in_idle" && is_active && has_sent_data &&
            sent_valid == 0)
      io_analog_phy_lanes_mbTxDataEn_lanes = '0;
    if (drops_pins && fault == "enables_drop")
      io_analog_phy_lanes_mbTxDataEn_lanes = '0;
    if (fault == "driven_after_answer" && ends_on_answer &&
            real_io_status_ltState == TRAINERROR_STATE_CODE ||
        fault == "driven_in_trainerror" && has_been_up &&
            real_io_status_ltState == TRAINERROR_STATE_CODE ||
        fault == "driven_in_reset" && has_been_up &&
            real_io_status_ltState == RESET_STATE_CODE)
      io_analog_phy_lanes_mbTxDataEn_lanes = '1;
    if (fault == "unused_lanes_driven" && (is_training || is_active) &&
        real_io_analog_phy_lanes_mbTxDataEn_lanes != 0)
      io_analog_phy_lanes_mbTxDataEn_lanes = '1;
    if (fault == "width_changed_at_end" && has_end_been_requested)
      io_analog_phy_lanes_mbTxDataEn_lanes[LANES-1:LANES/2] = '0;
    if (fault == "unused_receivers_on" && is_active)
      io_analog_phy_lanes_mbRxDataEn_lanes = '1;
  end

  assign io_analog_phy_lanes_mbTxClkEn =
      real_io_analog_phy_lanes_mbTxClkEn &&
      !(fault == "clock_off_in_linkinit" &&
            real_io_status_ltState == LINKINIT_STATE ||
        fault == "clock_off_in_retrain" &&
            real_io_status_ltState == PHYRETRAIN_STATE);
  assign io_analog_phy_lanes_mbTxTrackEn =
      real_io_analog_phy_lanes_mbTxTrackEn &&
      !(fault == "track_off_in_training" && centers_data ||
        fault == "track_off_in_reversal" && finds_reversal) ||
      fault == "track_kept_on" && is_active;

  // Directly after the last word of the pattern was accepted
  wire has_taken_valid_pattern = local_request == SidebandMsgMbInitRepairValInitReq &&
                                 words_in_pattern > 0 && sent_valid == 0;
  assign io_analog_phy_lanes_mbTxValidEn =
      real_io_analog_phy_lanes_mbTxValidEn &&
          !(fault == "valid_off_too_early" && has_taken_valid_pattern) &&
          !(fault == "valid_off_in_calibration" && calibrates_clock) &&
          !(fault == "valid_off_in_linkinit" &&
                real_io_status_ltState == LINKINIT_STATE) ||
      fault == "valid_driven_in_sbinit" &&
          real_io_status_ltState == SBINIT_STATE ||
      fault == "valid_on_too_early" &&
          local_request == SidebandMsgMbInitRepairValInitReq ||
      fault == "valid_left_on" && local_request inside {
          SidebandMsgMbInitRepairValResultReq, SidebandMsgMbInitRepairValDoneReq} ||
      fault == "valid_driven_in_txselfcal" && is_training &&
          local_request == SidebandMsgMbTrainTxSelfCalDoneReq;

  // Clock Receivers are enabled during the burst, or only after the
  // remote's pattern for them has ended
  localparam int unsigned CLOCK_ON_LATE = 1000;
  int unsigned clock_on_for;
  always @(posedge clock)
    clock_on_for <= real_io_analog_phy_lanes_mbRxClkEn ? clock_on_for + 1 : 0;
  wire is_in_repairclk = real_io_status_ltState == MBINIT_STATE &&
                         real_io_analog_phy_lanes_mbRxTrackEn;
  assign io_analog_phy_lanes_mbRxClkEn = real_io_analog_phy_lanes_mbRxClkEn &&
      !(fault == "receiver_of_clock_late" && clock_on_for < CLOCK_ON_LATE) &&
      !(fault == "receiver_of_clock_off" && is_in_repairclk);
  assign io_analog_phy_lanes_mbRxTrackEn =
      real_io_analog_phy_lanes_mbRxTrackEn &&
      !(fault == "receiver_of_track_off" && is_in_repairclk);
  assign io_analog_phy_lanes_mbRxValidEn =
      real_io_analog_phy_lanes_mbRxValidEn &&
      !(fault == "receiver_late" && late_for > 0);

  // For one cycle directly after the request, where no rate is requested
  wire requests_rate = fault == "rate_changed_at_end" && has_end_been_requested &&
                       clocks_since_request == 1;
  assign io_analog_phy_freqSel =
      fault == "rate_stuck" ? '0 :
      requests_rate ? real_io_analog_phy_freqSel ^ 4'h1 :
                      real_io_analog_phy_freqSel;
  assign io_analog_phy_freqReq = real_io_analog_phy_freqReq || requests_rate;

  // ---- RDI -----------------------------------------------------------------

  localparam logic [3:0] StatusActive = 4'b0001;
  localparam logic [3:0] StatusReset = 4'b0000;
  localparam logic [3:0] StatusLinkReset = 4'b1001;
  localparam logic [3:0] StatusDisabled = 4'b1100;
  localparam logic [3:0] StatusLinkError = 4'b1010;
  localparam logic [3:0] RequestNop = 4'b0000;
  localparam logic [3:0] RequestL1 = 4'b0100;
  localparam logic [3:0] RequestL2 = 4'b1000;
  localparam logic [3:0] RequestLinkReset = 4'b1001;
  localparam logic [3:0] RequestActive = 4'b0001;
  localparam logic [3:0] RequestDisabled = 4'b1100;
  localparam logic [3:0] RequestRetrain = 4'b1011;
  localparam logic [3:0] StatusRetrain = 4'b1011;
  localparam int unsigned STRUCK_CONFIG_PHASE = 5;
  localparam int unsigned TRAINERROR_CLOCKS = 20;

  logic [3:0] last_status = '0;
  int unsigned words_up;
  int unsigned config_phases_up;
  int unsigned credits_up;
  int unsigned words_down;
  int unsigned trainerror_for;
  bit is_losing_config;
  wire is_struck_word_up = real_io_rdi_plValid && words_up == STRUCK_WORD;

  // `pl_trdy` isn't reliable here, because the design may deassert it once
  // `lp_valid` is low. The local Adapter still samples the word as accepted
  wire is_struck_word_down = fault == "sent_word_lost" && is_active &&
                             io_rdi_lpValid && io_rdi_lpIrdy &&
                             words_down == STRUCK_WORD;

  always @(posedge io_rdi_rxLclk)
    if (real_io_rdi_plValid) words_up <= words_up + 1;

  always @(posedge io_rdi_txLclk)
    if (io_rdi_lpValid && io_rdi_lpIrdy && io_rdi_plTrdy)
      words_down <= words_down + 1;

  always @(posedge clock) begin
    last_status <= real_io_rdi_plStateSts;
    if (!real_io_rdi_plTrainError) trainerror_for <= 0;
    else trainerror_for <= trainerror_for + 1;
  end

  // Packet on the configuration bus has no gaps, but the next one may follow
  // immediately, so more than one may be lost
  always @(posedge clock) begin
    if (real_io_rdi_plCfgVld) config_phases_up <= config_phases_up + 1;
    if (real_io_rdi_plCfgCrd) credits_up <= credits_up + 1;
    is_losing_config <= real_io_rdi_plCfgVld &&
                        (is_losing_config || config_phases_up == 0);
  end

  // PHY refuses a request of the local Adapter. The refusal has four
  // phases, and the second one has the credit and the parity bit
  localparam logic [4:0] OPCODE_COMPLETION_64 = 5'b11001;
  localparam int unsigned CREDIT_IN_PHASE = 29;
  localparam int unsigned PARITY_IN_PHASE = 30;
  int unsigned phases_left_up;
  bit was_refusal;

  // Packet of the remote before a broken header, after wrong data, or first
  // on the next link doesn't reach the local Adapter
  bit is_header_near;
  bit has_corrupted_data;
  bit reset_pending_for_next_link;
  bit is_next_link;
  initial forever begin
    automatic uvm_event near =
        uvm_event_pool::get_global("broken_header_is_near");
    near.wait_ptrigger();
    is_header_near = 1;
    @(real_io_status_ltState);
    is_header_near = 0;
  end
  initial forever begin
    automatic uvm_event broken = uvm_event_pool::get_global("header_is_broken");
    broken.wait_ptrigger();
    is_header_near = 0;
    reset_pending_for_next_link = 1;
    #1ps;
  end
  initial forever begin
    automatic uvm_event broken = uvm_event_pool::get_global("data_is_broken");
    broken.wait_ptrigger();
    is_header_near = 0;
    has_corrupted_data = 1;
    #1ps;
  end
  bit was_active_lost;
  wire is_active_lost = phases_left_up != 0 ? was_active_lost :
      real_io_rdi_plCfgVld &&
      (fault == "lost_ahead_of_break" && is_header_near ||
       fault == "lost_behind_wrong_data" && has_corrupted_data &&
           real_io_status_ltState != TRAINERROR_STATE_CODE ||
       fault == "first_of_next_link_lost" && reset_pending_for_next_link && is_next_link);
  always @(posedge clock) begin
    was_active_lost <= is_active_lost && phases_left_up != 1;
    if (real_io_status_ltState == RESET_STATE_CODE) begin
      has_corrupted_data <= 0;
      is_next_link <= reset_pending_for_next_link;
    end
    if (is_active_lost && phases_left_up == 0) begin
      note_strike();
      if (is_next_link) begin
        reset_pending_for_next_link <= 0;
        is_next_link <= 0;
      end
    end
  end

  // Completion of the remote doesn't reach the local Adapter, either once
  // with the link up or always in TRAINERROR, so that none overtakes a lost one
  bit was_lost_completion;
  bit has_lost_completion;
  wire is_lost_completion = phases_left_up != 0 ? was_lost_completion :
      real_io_rdi_plCfgVld &&
      real_io_rdi_plCfg[4:0] inside {5'b10000, 5'b10001, 5'b11001} &&
      (fault == "completion_lost" && is_active && !has_lost_completion ||
       fault == "completion_lost_in_end" &&
           real_io_status_ltState == TRAINERROR_STATE_CODE);
  always @(posedge clock) begin
    was_lost_completion <= is_lost_completion && phases_left_up != 1;
    if (is_lost_completion && phases_left_up == 0) begin
      has_lost_completion <= 1;
      note_strike();
    end
  end
  wire is_refusal = phases_left_up != 0 ? was_refusal :
      real_io_status_ltState inside {RESET_STATE_CODE, SBINIT_STATE} &&
      real_io_rdi_plCfg[4:0] == OPCODE_COMPLETION_64;
  always @(posedge clock)
    if (reset) phases_left_up <= 0;
    else if (real_io_rdi_plCfgVld) begin
      was_refusal <= is_refusal;
      phases_left_up <= phases_left_up != 0 ? phases_left_up - 1 :
                        carries_data(real_io_rdi_plCfg[4:0]) ? 3 : 1;
    end

  // The lower half of the request arrives first
  bit answers_fabric;
  always @(posedge clock)
    if (real_io_rdi_plCfgVld && phases_left_up == 2)
      answers_fabric <= is_dms_request(sideband_opcode_e'(
          real_io_rdi_plCfg[$bits(sideband_opcode_e)-1:0]));

  // Packets to the local Adapter that the design must never send
  localparam int unsigned CONFIG_BITS = verif_cfg_pkg::NC;
  bit [CONFIG_BITS-1:0] leaked_phases[$];

  // One request of the local Adapter waits until the next one has overtaken it,
  // or for a time that no link exceeds
  localparam int unsigned HELD_CLOCKS = 2000;

  // In the other case it waits for longer than the delay of the output path,
  // while the wire is idle
  localparam int unsigned SHORT_HOLD_CLOCKS = 100;

  // Requests of a link end with it, so a missing one has no effect there
  wire is_link_up = real_io_status_ltState == ACTIVE_STATE &&
                    real_io_rdi_plStateSts == StatusActive;
  bit [31:0] phases_down[$];
  bit [31:0] held_back[$];
  bit [31:0] overtaking[$];
  bit [31:0] passed_on[$];
  bit [31:0] swapped_phase;
  bit swapped_valid;
  int unsigned held_for;

  // Delay is visible once a request has waited beside an idle wire for longer
  // than the rule for its gap allows
  realtime held_from;
  realtime wire_idle_from;
  localparam realtime LONGEST_GAP =
      logical_phy_test_pkg::forwarding_checker::REQUEST_WAY_OUT;
  function automatic bit is_hold_visible();
    return $realtime - held_from > LONGEST_GAP &&
           $realtime - wire_idle_from > LONGEST_GAP;
  endfunction

  // The two requests of the only swap of a link. It is visible only if both
  // leave, and with the link up as soon as the younger one does
  bit [PACKET_BITS-1:0] overtaken_header;
  bit [PACKET_BITS-1:0] overtaking_header;
  bit has_overtaken;

  // PHY returns the credit of a message that it lost
  bit was_in_sbinit;
  int unsigned credits_owed;
  wire is_first_after_sbinit =
      was_in_sbinit && real_io_status_ltState != SBINIT_STATE;

  // Request for the local PHY never reaches the wire
  function automatic bit leaves_die(ref bit [31:0] phases[$]);
    sideband_header_u head;
    head.bits = {phases[1], phases[0]};
    return head.request.destination[2];
  endfunction

  function automatic bit is_link_message(ref bit [31:0] phases[$]);
    return phases[0][4:0] == SidebandOpcodeMessageWithoutData;
  endfunction

  always @(posedge is_link_up) begin
    overtaken_header = 0;
    overtaking_header = 0;
    has_overtaken = 0;
  end

  always @(posedge clock) begin
    if (credits_owed != 0 && !real_io_rdi_plCfgCrd) credits_owed--;
    if (io_rdi_lpCfgVld) begin
      phases_down.push_back(io_rdi_lpCfg);
      if (phases_down.size() == 4 ||
          phases_down.size() == 2 && !carries_data(phases_down[0][4:0])) begin
        if (fault == "config_parity_ignored") begin
          restore_parity(phases_down);
          passed_on = {passed_on, phases_down};
        end else if (sends_to_other_die) begin
          send_to_other_die(phases_down);
          passed_on = {passed_on, phases_down};
        end else if (fault == "reserved_bits_judged") begin
          if (has_reserved_bits(phases_down)) note_strike();
          else passed_on = {passed_on, phases_down};
        end else if (fault == "message_lost_after_sbinit") begin
          if (is_first_after_sbinit && is_link_message(phases_down)) begin
            credits_owed++;
            note_strike();
          end else passed_on = {passed_on, phases_down};
        end else if (fault == "refused_with_link") begin
          if (!refuses(phases_down)) passed_on = {passed_on, phases_down};
        end else if (fault == "access_overtaken_at_end" && !has_struck &&
                     is_link_up && is_register_request(phases_down[0][4:0]) &&
                     leaves_die(phases_down)) begin
          if (held_back.size() == 0) held_back = phases_down;
          else overtaking = {overtaking, phases_down};
        end else if (!is_register_request(phases_down[0][4:0]) || has_struck ||
                     fault == "access_overtaken_at_end" ||
                     fault == "request_held_back" && !leaves_die(phases_down))
          passed_on = {passed_on, phases_down};
        else if (fault == "access_overtaken" && overtaken_header != 0)
          passed_on = {passed_on, phases_down};
        else if (held_back.size() == 0) begin
          held_back = phases_down;
          held_from = $realtime;
        end

        // The next requests wait behind the delayed one, because one that
        // released it could end the delay before it is visible
        else if (fault == "request_held_back")
          held_back = {held_back, phases_down};
        else begin
          passed_on = {passed_on, phases_down, held_back};
          note_swap(held_back, phases_down);
          held_back.delete();
        end
        phases_down.delete();
      end
    end
    held_for <= held_back.size() == 0 ||
                fault == "request_held_back" &&
                real_io_analog_sidebandLink_out_fwClockD0 ? 0 : held_for + 1;
    if (fault == "access_overtaken_at_end" && !is_link_up &&
        held_back.size() != 0) begin
      // Retrain keeps the link, so the order stays there
      if (overtaking.size() != 0 && real_io_rdi_plStateSts inside
              {StatusLinkError, StatusLinkReset, StatusDisabled}) begin
        note_swap(held_back, overtaking);
        passed_on = {passed_on, overtaking, held_back};
      end else passed_on = {passed_on, held_back, overtaking};
      overtaking.delete();
      held_back.delete();
    end else if (fault == "request_held_back") begin
      if (held_back.size() != 0 && (!is_link_up || is_hold_visible() &&
              (real_io_analog_sidebandLink_out_fwClockD0 ||
               held_for >= SHORT_HOLD_CLOCKS))) begin
        if (is_link_up) note_strike();
        passed_on = {passed_on, held_back};
        held_back.delete();
      end
    end else if (held_for >= HELD_CLOCKS) begin
      passed_on = {passed_on, held_back, overtaking};
      held_back.delete();
      overtaking.delete();
    end
    if (real_io_analog_sidebandLink_out_fwClockD0) wire_idle_from = $realtime;
    was_in_sbinit <= real_io_status_ltState == SBINIT_STATE;
    swapped_valid <= passed_on.size() != 0;
    if (passed_on.size() != 0) swapped_phase <= passed_on.pop_front();
  end

  function automatic void note_swap(ref bit [31:0] older[$],
                                    ref bit [31:0] younger[$]);
    overtaken_header = {older[1], older[0]};
    overtaking_header = {younger[1], younger[0]};
    has_overtaken = 0;
  endfunction

  // Before any injected change of the header
  function automatic void judge_swap(bit [JUDGED_BITS-1:0] top);
    if (top == overtaking_header[JUDGED_BITS-1:0] && top != 0) begin
      has_overtaken = 1;
      if (fault == "access_overtaken" && is_link_up) note_strike();
    end
    if (has_overtaken &&
        top == overtaken_header[JUDGED_BITS-1:0]) note_strike();
  endfunction

  // Design doesn't detect that a packet of the local Adapter is broken
  function automatic void restore_parity(ref bit [31:0] phases[$]);
    sideband_header_u head;
    bit [PACKET_BITS-1:0] sent;
    bit [PACKET_BITS-1:0] data;
    head.bits = {phases[1], phases[0]};
    sent = head.bits;
    if (phases.size() == 4) data = {phases[3], phases[2]};
    head.message.data_parity = ^data;
    head.message.control_parity = ^head.bits[CONTROL_PARITY_BIT-1:0];
    if (head.bits == sent) return;
    phases[1] = head.bits[PACKET_BITS-1:32];
    note_strike();
  endfunction

  // Request for the local PHY is sent to the remote, where it has the same
  // meaning
  bit [PACKET_BITS-1:0] sent_to_other_die[$];
  function automatic void send_to_other_die(ref bit [31:0] phases[$]);
    sideband_header_u head;
    head.bits = {phases[1], phases[0]};
    if (!is_register_request(head.request.opcode) ||
        fault == "fabric_request_sent" && !is_dms_request(head.request.opcode) ||
        head.request.destination[2]) return;
    head.request.destination[2] = 1;
    head.request.control_parity ^= 1;
    phases[1] = head.bits[PACKET_BITS-1:32];
    sent_to_other_die.push_back(head.bits);
  endfunction

  // Some are never sent, because the link is down
  function automatic void set_local_phy_name(ref sideband_header_u head);
    foreach (sent_to_other_die[i]) begin
      if (sent_to_other_die[i] != head.bits) continue;
      sent_to_other_die.delete(i);
      head.request.destination[2] = 0;
      note_strike();
      return;
    end
  endfunction

  // Design drops a request of the local Adapter because of bits that it has
  // to ignore
  function automatic bit has_reserved_bits(bit [31:0] phases[$]);
    sideband_header_u head;
    head.bits = {phases[1], phases[0]};
    return is_register_request(head.request.opcode) &&
        {head.request.reserved_high, head.request.reserved_middle,
         head.request.reserved_low} != 0;
  endfunction

  // Design refuses a request with the link up and doesn't forward it
  function automatic bit refuses(bit [31:0] phases[$]);
    sideband_header_u head;
    sideband_header_u answer;
    head.bits = {phases[1], phases[0]};
    if (has_struck || !is_active || !is_register_request(head.request.opcode) ||
        !head.request.destination[2]) return 0;
    answer = '0;
    answer.completion.opcode = OPCODE_COMPLETION_64;
    answer.completion.status = 3'b001;
    answer.completion.tag = head.request.tag;
    answer.completion.byte_enable = head.request.byte_enable;
    answer.completion.source = head.request.destination;
    answer.completion.destination = head.request.source;
    answer.completion.credit_return = 1;
    answer.completion.data_parity = ^head.bits;
    answer.completion.control_parity = ^answer.bits[CONTROL_PARITY_BIT-1:0];
    leaked_phases = {answer.bits[31:0], answer.bits[PACKET_BITS-1:32],
                     head.bits[31:0], head.bits[PACKET_BITS-1:32]};
    note_strike();
    return 1;
  endfunction

  wire holds_config = fault == "access_overtaken" ||
                      fault == "access_overtaken_at_end" ||
                      fault == "request_held_back" ||
                      fault == "config_parity_ignored" || sends_to_other_die ||
                      fault == "refused_with_link" ||
                      fault == "message_lost_after_sbinit" ||
                      fault == "reserved_bits_judged";
  wire [31:0] given_io_rdi_lpCfg =
      holds_config ? swapped_phase : io_rdi_lpCfg;
  wire given_io_rdi_lpCfgVld = holds_config ? swapped_valid : io_rdi_lpCfgVld;

  // Header without its data is forwarded with the first word of the next
  // training as its data, as if the design had waited for the data since then
  localparam realtime LONGEST_BIT = 2ns;
  localparam realtime SHORTEST_SILENCE = 1us;

  // Sideband input is delayed by the length of an opcode, and a word with
  // an undefined opcode is removed. Four other faults drop a packet because of
  // later header bits, and delay the sideband input accordingly
  localparam int unsigned OPCODE_BITS = 5;
  localparam int unsigned CODE_BITS = 40;
  localparam int unsigned ROUTE_END_BIT = 59;

  // During the transition from Reset to LinkReset the status shows Disabled for
  // a few cycles. RDI allows the transition from Reset, so the local Adapter's
  // request determines the correct state first
  localparam int unsigned OTHER_CLOCKS = 8;
  int unsigned clocks_in_linkreset;
  bit comes_from_reset;
  wire is_in_linkreset = real_io_rdi_plStateSts == StatusLinkReset;
  wire shows_other_exit = is_in_linkreset && !has_been_up &&
                          clocks_in_linkreset < OTHER_CLOCKS &&
                          (clocks_in_linkreset != 0 ||
                           last_status == StatusReset) &&
                          (clocks_in_linkreset == 0 || comes_from_reset);
  always @(posedge clock) begin
    clocks_in_linkreset <= is_in_linkreset ? clocks_in_linkreset + 1 : 0;
    if (clocks_in_linkreset == 0)
      comes_from_reset <= last_status == StatusReset;
    if (fault == "other_exit_first" && shows_other_exit) note_strike();
  end

  // Remote's Adapter requests LinkReset or Disabled in LINKINIT, and RDI
  // shows LinkError or Active instead, or stays in Reset. Alternatively it
  // shows Retrain for a few cycles during the transition
  bit shows_error_for_down;
  int unsigned clocks_down;
  bit is_down_from_reset;
  wire is_down_now = real_io_rdi_plStateSts inside {StatusLinkReset,
                                                    StatusDisabled};
  wire shows_retrain = fault == "retrain_ahead_of_down" && !has_been_up &&
      is_down_now && io_rdi_lpStateReq != real_io_rdi_plStateSts &&
      clocks_down < OTHER_CLOCKS &&
      (clocks_down == 0 ? last_status == StatusReset : is_down_from_reset);
  always @(posedge clock) begin
    clocks_down <= is_down_now ? clocks_down + 1 : 0;
    if (clocks_down == 0) is_down_from_reset <= last_status == StatusReset;
    if (shows_retrain && clocks_down == 0) note_strike();
  end

  // RDI shows Active so late that the remote's next request crosses it. After
  // that transition it may continue to Retrain without a request
  localparam int unsigned CROSSING_CLOCKS = 2000;
  localparam int unsigned STEP_CLOCKS = 4;
  int unsigned clocks_held;
  int unsigned clocks_through;
  wire shows_active_late = fault == "active_crosses_down" ||
                           fault == "retrain_behind_crossing";
  wire holds_active = shows_active_late &&
      real_io_rdi_plStateSts == StatusActive &&
      (clocks_held == 0 ? last_status == StatusReset :
                          clocks_held < CROSSING_CLOCKS);

  // Exit from that state has no stall, which an exit from Active requires
  bit hid_stall;
  wire hides_stall = fault == "active_crosses_down" &&
      (clocks_held != 0 || hid_stall && real_io_rdi_plStallReq);
  wire completes = is_down_now &&
      (clocks_through == 0 ? clocks_held != 0 :
       clocks_through < (fault == "retrain_behind_crossing" ? 2 : 1) *
                        STEP_CLOCKS);
  always @(posedge clock) begin
    clocks_held <= holds_active ? clocks_held + 1 : 0;
    hid_stall <= hides_stall;
    clocks_through <= completes ? clocks_through + 1 : 0;
    if (completes && clocks_through == 0) note_strike();
  end
  wire is_link_down_requested = !has_been_up &&
      real_io_rdi_plStateSts inside {StatusLinkReset, StatusDisabled} &&
      io_rdi_lpStateReq != real_io_rdi_plStateSts;
  wire swaps_down = (fault == "down_shown_as_linkerror" ||
                     fault == "down_shown_as_active" ||
                     fault == "down_shown_as_reset") &&
                    (is_link_down_requested && last_status == StatusReset ||
                     shows_error_for_down &&
                     real_io_rdi_plStateSts == last_status);
  always @(posedge clock) begin
    shows_error_for_down <= swaps_down;
    if (swaps_down && !shows_error_for_down) note_strike();
  end
  wire drops_early_down_message = fault == "down_lost_in_reset";
  wire drops_down_message = drops_early_down_message ||
                    fault == "down_lost_in_retrain";
  wire drops_route = fault == "reserved_route_lost";
  wire drops_opcode = fault == "opcode_dropped";
  wire drops_invalid_route = fault == "bad_route_dropped";
  wire drops_stall = fault == "stall_not_heard";
  wire drops_packets = drops_down_message || drops_route || drops_opcode ||
                       drops_invalid_route || drops_stall;
  wire [31:0] bits_until_drop = drops_down_message ? CODE_BITS :
                                drops_opcode ? OPCODE_BITS : ROUTE_END_BIT;
  realtime time_until_drop;
  assign time_until_drop = bits_until_drop * 1.25ns;
  bit late_clock;
  bit late_data;
  bit drops_word;
  always @(io_analog_sidebandLink_in_fwClock)
    late_clock <= #(time_until_drop) io_analog_sidebandLink_in_fwClock;
  always @(io_analog_sidebandLink_in_bits)
    late_data <= #(time_until_drop) io_analog_sidebandLink_in_bits;

  bit [PACKET_BITS-1:0] word_in;
  bit [PACKET_BITS-1:0] header_in;

  // Copies of class values for the `always_comb` that changes a bit at the
  // input, because a change in a class doesn't trigger it. They are updated
  // with `word_in`
  sideband_msg_e message_in;
  sideband_msg_e message_with_data_in;
  sideband_msg_e header_message_in;
  bit has_zero_info_in;
  bit fails_valid_only;
  bit [PACKET_BITS-1:0] wrong_bits;
  logical_phy_test_pkg::early_done_data_test::done_data_kind_e wrong_kind;
  function automatic void read_classes();
    sideband_message_table messages = sideband_message_table::get();
    sideband_header_u head;
    head.bits = header_in;
    header_message_in = messages.decode(1, head.message.code,
                                        head.message.subcode);
    head.bits = word_in;
    message_in = messages.decode(0, head.message.code, head.message.subcode);
    message_with_data_in = messages.decode(1, head.message.code,
                                           head.message.subcode);
    has_zero_info_in = remote_agent_pkg::has_zero_info(message_in);
    fails_valid_only = mainband_pkg::counted_errors::fails_valid_only;
    wrong_bits = logical_phy_test_pkg::early_done_data_test::wrong_bits;
    wrong_kind = logical_phy_test_pkg::early_done_data_test::wrong_kind;
  endfunction

  int unsigned bits_in;
  bit awaits_data_in;
  realtime last_bit_at;
  realtime header_at;
  bit is_leaking;
  bit [CONFIG_BITS-1:0] leaked_phase;

  // A bit of this header was corrected, so its parity needs a correction as
  // well
  bit parity_update_pending;
  int unsigned parity_bits_corrected;

  // Remote requested an exit from Active
  bit has_exit_request;
  localparam int unsigned FIRST_INFO_BIT = 40;
  localparam int unsigned LAST_INFO_BIT = 55;

  always @(negedge io_analog_sidebandLink_in_fwClock)
    if (fault == "lone_header_kept" || fault == "last_valid_lost" ||
        fault == "valid_burst_lost" ||
        fault == "message_after_end" || fault == "start_too_early" ||
        fault == "end_answer_lost_late" || fault == "data_parity_set_in" ||
        fault == "good_end_lost" ||
        fault == "parity_not_checked" || fault == "bad_header_accepted" ||
        fault == "route_not_checked" || fault == "odd_data_taken" ||
        fault == "data_of_nobody_taken" || fault == "true_answer_reported" ||
        fault == "true_answer_not_taken" || fault == "true_request_ignored" ||
        fault == "mbinit_asked_in_sbinit" || fault == "done_answered_in_mbinit" ||
        fault == "route_forwarded" || fault == "answer_info_ignored" ||
        fault == "state_request_for_nobody" || fault == "linkerror_for_nobody" ||
        fault == "pattern_ends_early" || fault == "pattern_stretch_short" ||
        fault == "end_timeout_halved" || fault == "end_timeout_doubled" ||
        fault == "error_counted_too_many" || fault == "request_shown_as_fault" ||
        fault == "driven_after_answer" || fault == "four_lanes_without_x8" ||
        fault == "four_lanes_in_repair" || fault == "good_message_logged" ||
        fault == "end_in_place_logged" || fault == "good_exit_logged" ||
        fault == "active_before_remote_agrees" ||
        fault == "active_before_own_answer" || fault == "answer_not_awaited" ||
        fault == "counts_old_active" ||
        fault == "fast_remote_is_slow" || fault == "clock_result_ignored" ||
        fault == "valid_result_ignored" || fault == "link_valid_ignored" ||
        fault == "active_info_ignored" || fault == "old_packet_kept" ||
        fault == "linkerror_ends_on_call" || fault == "call_ends_active" ||
        fault == "active_answer_counted_early" || fault == "stall_gives_no_time" ||
        fault == "stray_stall_gives_time" || fault == "opcode_dropped" ||
        fault == "pattern_is_an_error" || fault == "active_waits_for_last" ||
        fault == "undefined_taken" || fault == "width_code_taken" ||
        fault == "start_on_one_pattern" || fault == "start_over_packet" ||
        fault == "start_on_old_pattern" ||
        fault == "fabric_header_is_bad" || fault == "reversal_result_ignored" ||
        fault == "end_of_sbinit_from_nobody" ||
        fault == "broken_request_runs_clock" || drops_down_message || drops_route ||
        drops_invalid_route || drops_stall || depends_on_width)
      take_bit_in(io_analog_sidebandLink_in_bits);

  function automatic bit is_dropped();
    sideband_header_u head;
    head.bits = word_in;
    if (head.message.opcode inside {5'b10101, 5'b01010}) return 0;
    if (drops_opcode) return !is_supported_opcode(head.message.opcode);
    if (drops_route)
      return is_register_request(head.request.opcode) &&
             head.request.destination[1:0] == 2'b10;
    if (drops_invalid_route)
      return is_active && !is_register_request(head.request.opcode) &&
             (!head.request.destination[2] || head.request.source[2] ||
              head.request.source == 0);
    if (drops_stall)
      return head.message.opcode == SidebandOpcodeMessageWithoutData &&
             head.message.info == MESSAGE_STALL &&
             sideband_message_table::get().decode(
                 0, head.message.code, head.message.subcode) inside {
                     SidebandMsgLinkMgmtRdiRspRetrain, SidebandMsgLinkMgmtRdiRspLinkReset,
                     SidebandMsgLinkMgmtRdiRspDisable};
    if (drops_early_down_message && real_io_rdi_plStateSts != StatusReset ||
        !drops_early_down_message &&
        !(real_io_rdi_plStateSts == StatusRetrain &&
          real_io_status_ltState inside {PHYRETRAIN_STATE, MBTRAIN_STATE} &&
          local_request != SidebandMsgMbTrainLinkSpeedStartReq)) return 0;
    return head.message.opcode == SidebandOpcodeMessageWithoutData &&
           sideband_message_table::get().decode(
               0, head.message.code, head.message.subcode) inside {
                   SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable};
  endfunction

  function automatic void take_bit_in(bit value);
    if ($realtime - last_bit_at > LONGEST_BIT) bits_in = 0;
    last_bit_at = $realtime;
    if (bits_in == 0) begin
      parity_update_pending = 0;
      parity_bits_corrected = 0;
    end else if (corrects_parity_bit(value)) begin
      parity_update_pending ^= fault != "fabric_header_is_bad";
      parity_bits_corrected++;
      if (fault == "reversal_result_ignored" ? parity_bits_corrected == LANES :
          !ignores_early_data() || !awaits_data_in)
        note_strike();
    end
    word_in[bits_in] = value;
    read_classes();
    bits_in++;
    if (drops_packets && bits_in == bits_until_drop) begin
      // Data of a request is dropped with its header
      if (!awaits_data_in) drops_word = is_dropped();
      else if (drops_opcode) drops_word = 0;
      if (drops_word) note_strike();
    end
    if (bits_in < PACKET_BITS) return;
    bits_in = 0;
    if (awaits_data_in) begin
      awaits_data_in = 0;
      note_pattern(header_in, word_in);
      note_module(header_in, word_in);
      if (spoils_early_data()) has_early_data = 1;
      note_count(header_in, 1);
      if (fault == "lone_header_kept" &&
          $realtime - header_at > SHORTEST_SILENCE && is_clock_pattern(word_in))
        leaked_phases = {header_in[CONFIG_BITS-1:0],
                         header_in[PACKET_BITS-1:CONFIG_BITS],
                         word_in[CONFIG_BITS-1:0],
                         word_in[PACKET_BITS-1:CONFIG_BITS]};
    end else begin
      header_in = word_in;
      read_classes();
      if (is_clock_pattern(word_in)) has_received_pattern = 1;
      if (is_clock_pattern(word_in)) patterns_received++;
      note_start_word(is_clock_pattern(word_in));
      header_at = $realtime;
      awaits_data_in = !is_clock_pattern(word_in) && carries_data(word_in[4:0]);
      note_end_answer(word_in);
      note_exit_request(word_in);
      note_local_answer(word_in);
      note_stale_packet(word_in);
      note_good_message(word_in);
      if (fault == "true_request_ignored" && has_early_data &&
          is_done_message_in() && !awaits_data_in) has_true_request = 1;
      if (spoils_true_answer()) begin
        note_strike();
        has_early_data = 0;
      end
      note_corrupted_request(word_in);
      if (!awaits_data_in) note_count(word_in, 0);
      if (fault == "route_forwarded" && has_undefined_source(word_in))
        leaked_phases = {word_in[CONFIG_BITS-1:0],
                         word_in[PACKET_BITS-1:CONFIG_BITS]};
    end
  endfunction

  // Patterns that the design received in this RESET with RDI in Reset, and
  // those from before
  int unsigned new_patterns;
  int unsigned stale_patterns;
  bit has_packet_between;
  function automatic void note_start_word(bit is_pattern);
    if (real_io_status_ltState != RESET_STATE_CODE) return;
    if (!is_pattern) has_packet_between |= new_patterns == 1;
    else if (real_io_rdi_plStateSts == StatusReset) new_patterns++;
    else stale_patterns++;
  endfunction
  always @(posedge clock) if (real_io_status_ltState != RESET_STATE_CODE) begin
    new_patterns = 0;
    stale_patterns = 0;
    has_packet_between = 0;
  end
  wire starts_too_early = real_io_status_ltState == RESET_STATE_CODE &&
      real_io_rdi_plStateSts == StatusReset &&
      (fault == "start_on_one_pattern" && new_patterns == 1 ||
       fault == "start_over_packet" && new_patterns == 2 && has_packet_between ||
       fault == "start_on_old_pattern" && new_patterns == 1 &&
           stale_patterns != 0);
  always @(posedge starts_too_early) note_strike();

  // Message of the remote without data has its error removed at the input,
  // and the parity at its end is adjusted. Messages of a training are exchanged
  // between the PHYs
  localparam int unsigned SOURCE_BIT = 29;
  localparam int unsigned DESTINATION_BIT = 56;
  localparam int unsigned ROUTE_BITS = 3;
  localparam bit [7:0] SBINIT_ANSWER = 8'h9A;
  localparam bit [2:0] OWN_PHY = 3'b010;

  // Position in the results of a test
  localparam int unsigned VALID_PASS_BIT = FIRST_INFO_BIT + 5;

  // Design doesn't accept the data of an early write as a message, because
  // two of its bits change, which keeps every parity correct. The injected
  // error follows after that, and only that error counts as a strike:
  // - The design reports wrong parity for the valid {SBINIT done resp}
  // - Design doesn't accept the valid response, because two other bits of
  //   it change
  // - Design never responds to the valid {SBINIT done req}
  // - Design responds to that request again in MBINIT
  // - Design sends a request of MBINIT instead of its response in SBINIT
  function automatic bit ignores_early_data();
    return fault == "true_answer_reported" || fault == "true_answer_not_taken" ||
           fault == "true_request_ignored" || fault == "mbinit_asked_in_sbinit" ||
           fault == "done_answered_in_mbinit";
  endfunction
  function automatic bit is_done_message_in();
    return ignores_early_data() && real_io_status_ltState == SBINIT_STATE &&
           message_in == (fault == "true_request_ignored" ||
                          fault == "done_answered_in_mbinit" ?
                              SidebandMsgSbInitDoneReq :
                              SidebandMsgSbInitDoneResp);
  endfunction
  function automatic bit spoils_early_data();
    return is_done_message_in() &&
           is_register_request(header_in[OPCODE_BITS-1:0]) &&
           wrong_kind inside {
               logical_phy_test_pkg::early_done_data_test::DoneDataExact,
               logical_phy_test_pkg::early_done_data_test::DoneDataReservedBitSet,
               logical_phy_test_pkg::early_done_data_test::DoneDataOtherSource};
  endfunction
  function automatic bit spoils_true_answer();
    return (fault == "true_answer_reported" || fault == "true_answer_not_taken") &&
           is_done_message_in() && has_early_data && !awaits_data_in &&
           word_in[OPCODE_BITS-1:0] == SidebandOpcodeMessageWithoutData;
  endfunction

  function automatic bit corrects_parity_bit(bit value);
    sideband_header_u head;
    head.bits = word_in;

    // All Lanes but one pass in the wrong order, so the design never reverses
    // them. A reserved bit keeps the parity correct
    if (fault == "reversal_result_ignored")
      return awaits_data_in &&
             (!value && bits_in inside {[1:LANES-1]} ||
              bits_in == LANES && parity_update_pending) &&
             header_message_in == SidebandMsgMbInitReversalMbResultResp;
    if (ignores_early_data())
      return awaits_data_in ?
          bits_in inside {FIRST_INFO_BIT, FIRST_INFO_BIT + 1} &&
              spoils_early_data() :
          spoils_true_answer() &&
              (fault == "true_answer_reported" ? bits_in == CONTROL_PARITY_BIT :
               bits_in inside {FIRST_INFO_BIT, FIRST_INFO_BIT + 1});

    // Design accepts the data of a write as a message although one bit is
    // wrong
    if (awaits_data_in)
      return (fault == "odd_data_taken" &&
              wrong_kind == logical_phy_test_pkg::early_done_data_test::
                                DoneDataWrongBit ||
              fault == "data_of_nobody_taken" &&
              wrong_kind == logical_phy_test_pkg::early_done_data_test::
                                DoneDataReservedSource) &&
             is_register_request(header_in[OPCODE_BITS-1:0]) &&
             wrong_bits[bits_in];
    if (fault == "fabric_header_is_bad")
      return bits_in == CONTROL_PARITY_BIT &&
             is_dms_request(word_in[OPCODE_BITS-1:0]);
    if (fault == "pattern_is_an_error")
      return bits_in == FIRST_INFO_BIT &&
             real_io_status_ltState == TRAINERROR_STATE_CODE &&
             word_in[FIRST_INFO_BIT-1:0] ==
                 {(FIRST_INFO_BIT / 2){2'b01}};

    // If the Lanes failed too, Valid alone has no effect. The aggregate bit
    // precedes the one for Valid and may include it or not
    if (fault == "link_valid_ignored")
      return !value && bits_in inside {VALID_PASS_BIT - 1, VALID_PASS_BIT} &&
             fails_valid_only &&
             local_request == SidebandMsgMbTrainLinkSpeedStartReq &&
             message_with_data_in == SidebandMsgTxInitDToCResultsResp;
    if (word_in[4:0] != SidebandOpcodeMessageWithoutData) return 0;
    if (fault == "clock_result_ignored" || fault == "valid_result_ignored")
      return !value && ignores_result();
    if (fault == "undefined_taken")
      return value && bits_in inside {[FIRST_INFO_BIT:LAST_INFO_BIT]} &&
             has_zero_info_in;

    // Undefined code becomes the code for eight Lanes or for all Lanes. 100b
    // is left out, because it would become 000b, which also ends the training
    if (fault == "width_code_taken")
      return value && bits_in == FIRST_INFO_BIT + 2 &&
             (is_x8_link() ? word_in[FIRST_INFO_BIT +: 2] == 2'b11 :
                             word_in[FIRST_INFO_BIT +: 2] != 0) &&
             remote_agent_pkg::names_width(message_in);
    if (fault == "active_info_ignored")
      return value && bits_in inside {[FIRST_INFO_BIT:LAST_INFO_BIT]} &&
             message_in == SidebandMsgLinkMgmtRdiRspActive;
    if (fault == "route_not_checked" && head.message.code[7] ||
        fault == "end_of_sbinit_from_nobody" &&
        head.message.code == SBINIT_ANSWER &&
        real_io_status_ltState == SBINIT_STATE) begin
      if (bits_in inside {[SOURCE_BIT:SOURCE_BIT+ROUTE_BITS-1]})
        return value != OWN_PHY[bits_in-SOURCE_BIT];
      if (bits_in inside {[DESTINATION_BIT:DESTINATION_BIT+ROUTE_BITS-1]})
        return value != REMOTE_PHY[bits_in-DESTINATION_BIT];
    end
    if (fault == "state_request_for_nobody" || fault == "linkerror_for_nobody")
      return bits_in inside {[DESTINATION_BIT:DESTINATION_BIT+ROUTE_BITS-1]} &&
             value != REMOTE_PHY[bits_in-DESTINATION_BIT] &&
             is_request_of_fault();
    return fault == "answer_info_ignored" && value &&
           bits_in inside {[FIRST_INFO_BIT:LAST_INFO_BIT]} &&
           message_in inside {
                   SidebandMsgLinkMgmtRdiRspRetrain, SidebandMsgLinkMgmtRdiRspLinkReset,
                   SidebandMsgLinkMgmtRdiRspDisable};
  endfunction

  // Three bits for the clock Lanes and Track, and one for Valid
  function automatic bit ignores_result();
    return fault == "clock_result_ignored" ?
        message_in == SidebandMsgMbInitRepairClkResultResp &&
            bits_in inside {[FIRST_INFO_BIT:FIRST_INFO_BIT+2]} :
        message_in == SidebandMsgMbInitRepairValResultResp &&
            bits_in == FIRST_INFO_BIT;
  endfunction

  // One of these with a wrong destination is accepted as if it were correct
  function automatic bit is_request_of_fault();
    if (fault == "linkerror_for_nobody")
      return message_in == SidebandMsgLinkMgmtRdiReqLinkError;
    return message_in inside {SidebandMsgLinkMgmtRdiReqRetrain,
                              SidebandMsgLinkMgmtRdiReqLinkReset,
                              SidebandMsgLinkMgmtRdiReqDisable};
  endfunction

  function automatic bit has_undefined_source(bit [PACKET_BITS-1:0] top);
    return top[4:0] == SidebandOpcodeMessageWithoutData && top[SOURCE_BIT+2];
  endfunction

  function automatic void note_local_answer(bit [PACKET_BITS-1:0] top);
    sideband_header_u head;
    head.bits = top;
    has_local_response_sent = local_request == SidebandMsgMbTrainTxSelfCalDoneReq &&
        (has_local_response_sent || !is_clock_pattern(top) && !carries_data(top[4:0]) &&
         sideband_message_table::get().decode(0, head.message.code,
             head.message.subcode) == SidebandMsgMbTrainTxSelfCalDoneResp);
  endfunction

  // Request of the remote that arrived when the link was ending is forwarded
  // in the next link
  bit [PACKET_BITS-1:0] stale_packet;
  function automatic void note_stale_packet(bit [PACKET_BITS-1:0] top);
    if (is_active && !carries_data(top[4:0]) && is_register_request(top[4:0]))
      stale_packet = top;
  endfunction

  function automatic void note_exit_request(bit [PACKET_BITS-1:0] top);
    sideband_header_u head;
    head.bits = top;
    has_exit_request |= !is_clock_pattern(top) &&
        sideband_message_table::get().decode(0, head.message.code,
            head.message.subcode) inside {
                SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
                SidebandMsgLinkMgmtRdiReqDisable};
  endfunction

  function automatic void note_end_answer(bit [PACKET_BITS-1:0] top);
    sideband_header_u head;
    head.bits = top;
    if (is_clock_pattern(top) || carries_data(top[4:0])) return;
    if (sideband_message_table::get().decode(0, head.message.code,
            head.message.subcode) == SidebandMsgTrainErrorEntryResp) begin
      has_end_answer = 1;
      is_end_answered = has_end_been_requested;
    end
  endfunction

  // Pattern from the remote loses the last frame of Valid in its last whole
  // word. The test may not allow that many errors
  localparam int unsigned VALID_UI_LOST = 4;
  localparam int unsigned FRAME_UI = 8;

  int unsigned long_pattern_ui;
  int unsigned pattern_ui_seen;
  bit [WORD_UI-1:0] previous_valid;
  int unsigned pattern_ui_next;

  // Whether the test of Valid already had a burst, and lost the next one
  int unsigned long_burst_ui;
  bit has_seen_burst;
  bit has_lost_burst;

  function automatic void note_pattern(bit [PACKET_BITS-1:0] top,
                                       bit [PACKET_BITS-1:0] data);
    sideband_header_u head;
    bit is_burst_mode = data[10];
    int unsigned burst_ui = data[26:11];
    head.bits = top;
    if (!(sideband_message_table::get().decode(1, head.message.code,
                                               head.message.subcode) inside {
        SidebandMsgStartTxInitDToCPointTestReq,
        SidebandMsgStartTxInitDToCEyeSweepReq})) return;

    // Before MBTRAIN a sequence of good UI is sufficient, regardless of the
    // position of a loss
    long_pattern_ui = is_training && !is_burst_mode &&
                      burst_ui > WORD_UI &&
                      head.message.info < VALID_UI_LOST ? burst_ui : 0;
    pattern_ui_seen = 0;
    has_seen_burst = 0;
    has_lost_burst = 0;
    long_burst_ui = is_burst_mode && burst_ui > WORD_UI ? burst_ui : 0;
  endfunction

  always_comb begin
    automatic int unsigned whole_ui = long_pattern_ui / WORD_UI * WORD_UI;
    previous_valid = '1;
    pattern_ui_next = pattern_ui_seen;
    if (io_analog_mainband_rx_valid && long_pattern_ui != 0)
      for (int ui = 0; ui < WORD_UI; ui++) begin
        if (pattern_ui_next == 0 && !io_analog_mainband_rx_bits_valid[ui])
          continue;
        if (pattern_ui_next >= whole_ui - FRAME_UI &&
            pattern_ui_next < whole_ui) previous_valid[ui] = 0;
        pattern_ui_next++;
      end
  end

  // First word after the noise on Valid isn't counted. It is a word with a
  // complete iteration of the pattern after one without
  bit had_iteration;
  wire has_iteration = finds_iteration(io_analog_mainband_rx_bits_valid);
  wire drops_first_word = fault == "first_valid_word_lost" && repairs_valid &&
                          io_analog_mainband_rx_valid && has_iteration &&
                          !had_iteration;
  always @(posedge io_clkRst_rxDivClk)
    if (!repairs_valid) had_iteration <= 0;
    else if (io_analog_mainband_rx_valid) begin
      had_iteration <= has_iteration;
      if (drops_first_word) note_strike();
    end

  // Design's own half of the state may be complete before the remote's
  // pattern. A word is irregular if one of its UI matches neither the pattern
  // nor the idle level
  wire is_in_repairval = local_request inside {
      SidebandMsgMbInitRepairValInitReq, SidebandMsgMbInitRepairValResultReq,
      SidebandMsgMbInitRepairValDoneReq};
  bit had_pattern;
  always @(posedge io_clkRst_rxDivClk)
    if (!is_in_repairval) begin
      had_pattern <= 0;
      was_high_after_burst <= 0;
    end else if (io_analog_mainband_rx_valid) begin
      had_pattern <= had_pattern || has_iteration;
      if (had_pattern && is_undefined_kind(io_analog_mainband_rx_bits_valid))
        was_high_after_burst <= 1;
    end

  // Pattern repeats after each frame until its end
  function automatic bit is_undefined_kind(input bit [WORD_UI-1:0] valid);
    for (int ui = 0; ui < WORD_UI - FRAME_UI; ui++)
      if (!valid[ui] && valid[ui+FRAME_UI]) return 1;
    return 0;
  endfunction

  function automatic bit finds_iteration(input bit [WORD_UI-1:0] valid);
    for (int ui = 0; ui <= WORD_UI - FRAME_UI; ui++)
      if (valid[ui+:FRAME_UI] == FRAME_UI'('h0F)) return 1;
    return 0;
  endfunction

  // Design never detects the second burst of a test of Valid. That burst
  // starts after so many low UI that no error can hide it
  localparam int unsigned LONG_LOW_UI = 16;
  wire trains_valid = real_io_status_currentState inside {
      training_types_pkg::StateMbTrainValVref,
      training_types_pkg::StateMbTrainValTrainCenter,
      training_types_pkg::StateMbTrainValTrainVref};
  int unsigned low_ui_seen, low_ui_next;
  int unsigned lost_ui_left, lost_ui_next;
  bit [WORD_UI-1:0] valid_but_burst;
  always_comb begin
    valid_but_burst = '1;
    low_ui_next = low_ui_seen;
    lost_ui_next = lost_ui_left;
    if (io_analog_mainband_rx_valid)
      for (int ui = 0; ui < WORD_UI; ui++) begin
        automatic bit is_high = io_analog_mainband_rx_bits_valid[ui];
        if (fault == "valid_burst_lost" && trains_valid && is_high &&
            long_burst_ui != 0 && has_seen_burst && !has_lost_burst &&
            lost_ui_next == 0 && low_ui_next >= LONG_LOW_UI)
          lost_ui_next = long_burst_ui;
        low_ui_next = is_high ? 0 : low_ui_next + 1;
        if (lost_ui_next == 0) continue;
        valid_but_burst[ui] = 0;
        lost_ui_next--;
      end
  end
  always @(posedge io_clkRst_rxDivClk) begin
    low_ui_seen <= low_ui_next;
    lost_ui_left <= lost_ui_next;
    if (io_analog_mainband_rx_valid && trains_valid &&
        io_analog_mainband_rx_bits_valid != 0) has_seen_burst <= 1;
    if (lost_ui_next != 0) has_lost_burst <= 1;
    if (lost_ui_left != 0 && lost_ui_next == 0) note_strike();
  end

  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_valid =
      io_analog_mainband_rx_bits_valid &
      (fault == "last_valid_lost" ? previous_valid : '1) &
      (drops_first_word ? '0 : '1) & valid_but_burst;

  always @(posedge io_clkRst_rxDivClk) begin
    pattern_ui_seen <= pattern_ui_next;
    if (fault == "last_valid_lost") judge_loss();
  end

  // Only the counted UI are changed, so the loss is visible wherever the
  // pattern ends
  function automatic void judge_loss();
    if (given_io_analog_mainband_rx_bits_valid !=
        io_analog_mainband_rx_bits_valid) note_strike();
  endfunction

  // First word with a complete ID after one without isn't counted in
  // REPAIRMB, separately on each Lane. A Lane with many IDs tolerates that, so
  // only a Lane with 16 is affected
  bit repairs_lanes;
  wire [WORD_UI-1:0] id_data[LANES];
  wire [LANES-1:0] has_id;
  bit [LANES-1:0] had_id;
  wire [LANES-1:0] drops_lane_id =
      fault == "first_lane_id_word_lost" && repairs_lanes &&
      io_analog_mainband_rx_valid ? has_id & ~had_id : '0;
  always @(local_request)
    if (local_request == SidebandMsgMbInitRepairMbStartReq) repairs_lanes = 1;
    else if (local_request inside {SidebandMsgMbTrainValVrefStartReq, SidebandMsgSbInitDoneReq,
                                 SidebandMsgTrainErrorEntryReq}) repairs_lanes = 0;
  always @(posedge io_clkRst_rxDivClk)
    if (!repairs_lanes) had_id <= '0;
    else if (io_analog_mainband_rx_valid) had_id <= has_id;
  always @(posedge io_clkRst_rxDivClk)
    if (fault == "first_lane_id_word_lost" && repairs_lanes &&
        io_analog_mainband_rx_valid) count_ids();

  // Longer than the duration of an ID at 4 GT/s
  localparam realtime NEXT_ID_TIME = 40ns;
  localparam int ENOUGH_IDS = 16;
  bit [WORD_UI/2-1:0] last_ui[LANES];
  int unsigned ui_since_id[LANES];
  int unsigned ids_in_a_row[LANES];
  event has_enough_ids;

  function automatic void count_ids();
    for (int lane = 0; lane < LANES; lane++)
      for (int ui = 0; ui < WORD_UI; ui++) begin
        last_ui[lane] = {id_data[lane][ui], last_ui[lane][WORD_UI/2-1:1]};
        ui_since_id[lane]++;
        if (last_ui[lane] != {4'b1010, 8'(lane), 4'b1010}) continue;
        ids_in_a_row[lane] = ui_since_id[lane] == WORD_UI / 2 ?
                             ids_in_a_row[lane] + 1 : 1;
        ui_since_id[lane] = 0;
        if (ids_in_a_row[lane] == ENOUGH_IDS) -> has_enough_ids;
      end
  endfunction

  always @(has_enough_ids) begin
    #NEXT_ID_TIME;
    foreach (ids_in_a_row[lane])
      if (ids_in_a_row[lane] == ENOUGH_IDS) begin
        note_strike();
        ids_in_a_row[lane] = 0;
      end
  end

  localparam int unsigned LANE_ID_UI = 16;
  function automatic bit finds_id(input bit [WORD_UI-1:0] data,
                                  input int unsigned lane);
    for (int ui = 0; ui + LANE_ID_UI <= WORD_UI; ui++)
      if (LANE_ID_UI'(data >> ui) == {4'b1010, 8'(lane), 4'b1010}) return 1;
    return 0;
  endfunction

  assign id_data[0] = io_analog_mainband_rx_bits_data_0;
  assign id_data[1] = io_analog_mainband_rx_bits_data_1;
  assign id_data[2] = io_analog_mainband_rx_bits_data_2;
  assign id_data[3] = io_analog_mainband_rx_bits_data_3;
  assign id_data[4] = io_analog_mainband_rx_bits_data_4;
  assign id_data[5] = io_analog_mainband_rx_bits_data_5;
  assign id_data[6] = io_analog_mainband_rx_bits_data_6;
  assign id_data[7] = io_analog_mainband_rx_bits_data_7;
`ifndef MODULE_X8
  assign id_data[8] = io_analog_mainband_rx_bits_data_8;
  assign id_data[9] = io_analog_mainband_rx_bits_data_9;
  assign id_data[10] = io_analog_mainband_rx_bits_data_10;
  assign id_data[11] = io_analog_mainband_rx_bits_data_11;
  assign id_data[12] = io_analog_mainband_rx_bits_data_12;
  assign id_data[13] = io_analog_mainband_rx_bits_data_13;
  assign id_data[14] = io_analog_mainband_rx_bits_data_14;
  assign id_data[15] = io_analog_mainband_rx_bits_data_15;
`endif
  for (genvar lane = 0; lane < LANES; lane++)
    assign has_id[lane] = finds_id(id_data[lane], lane);

  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_0 =
      io_analog_mainband_rx_bits_data_0 & {WORD_UI{!drops_lane_id[0]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_1 =
      io_analog_mainband_rx_bits_data_1 & {WORD_UI{!drops_lane_id[1]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_2 =
      io_analog_mainband_rx_bits_data_2 & {WORD_UI{!drops_lane_id[2]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_4 =
      io_analog_mainband_rx_bits_data_4 & {WORD_UI{!drops_lane_id[4]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_5 =
      io_analog_mainband_rx_bits_data_5 & {WORD_UI{!drops_lane_id[5]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_6 =
      io_analog_mainband_rx_bits_data_6 & {WORD_UI{!drops_lane_id[6]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_7 =
      io_analog_mainband_rx_bits_data_7 & {WORD_UI{!drops_lane_id[7]}};
`ifndef MODULE_X8
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_8 =
      io_analog_mainband_rx_bits_data_8 & {WORD_UI{!drops_lane_id[8]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_9 =
      io_analog_mainband_rx_bits_data_9 & {WORD_UI{!drops_lane_id[9]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_10 =
      io_analog_mainband_rx_bits_data_10 & {WORD_UI{!drops_lane_id[10]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_11 =
      io_analog_mainband_rx_bits_data_11 & {WORD_UI{!drops_lane_id[11]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_12 =
      io_analog_mainband_rx_bits_data_12 & {WORD_UI{!drops_lane_id[12]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_13 =
      io_analog_mainband_rx_bits_data_13 & {WORD_UI{!drops_lane_id[13]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_14 =
      io_analog_mainband_rx_bits_data_14 & {WORD_UI{!drops_lane_id[14]}};
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_15 =
      io_analog_mainband_rx_bits_data_15 & {WORD_UI{!drops_lane_id[15]}};
`endif

  // Inverts one UI of a counted pattern at the design's input. With a threshold
  // of 0 each error is visible, so those tests aren't changed, and in a test of
  // Valid the data Lanes aren't relevant
  bit has_threshold;
  bit is_valid_step;
  bit is_counting;
  int unsigned words_counted;
  bit has_extra_error;
  localparam int unsigned ERROR_LANE = 3;

  // Frame of the inverted UI starts at most one frame length before it. The
  // errors are planned before the pattern, so its place is all that changes
  localparam int unsigned STRUCK_UI = WORD_UI / 4;
  int unsigned frames_counted;
  bit was_valid_high;
  bit [WORD_UI-1:0] last_starts;
  wire [WORD_UI-1:0] frame_starts = io_analog_mainband_rx_bits_valid &
      ~{io_analog_mainband_rx_bits_valid[WORD_UI-2:0], was_valid_high};
  wire [2*WORD_UI-1:0] recent_starts = {frame_starts, last_starts};
  wire [31:0] struck_frame =
      frames_counted + $countones(frame_starts[STRUCK_UI:0]) - 1;
  wire counts_too_many = fault == "error_counted_too_many" && is_counting &&
      io_analog_mainband_rx_valid && !has_extra_error &&
      words_counted >= STRUCK_PATTERN_WORD &&
      recent_starts[WORD_UI+STRUCK_UI-:mainband_pkg::GROUP_UI] != 0 &&
      mainband_pkg::counted_errors::is_frame_clean(
          ERROR_LANE, struck_frame * mainband_pkg::GROUP_UI);
  wire [WORD_UI-1:0] given_io_analog_mainband_rx_bits_data_3 =
      (io_analog_mainband_rx_bits_data_3 & {WORD_UI{!drops_lane_id[3]}}) ^
      (WORD_UI'(counts_too_many) << STRUCK_UI);

  always @(posedge io_clkRst_rxDivClk) begin
    if (is_counting && io_analog_mainband_rx_valid &&
        io_analog_mainband_rx_bits_valid != 0)
      words_counted <= words_counted + 1;
    if (counts_too_many) has_extra_error <= 1;
    if (io_analog_mainband_rx_valid) begin
      frames_counted <= frames_counted + $countones(frame_starts);
      was_valid_high <= io_analog_mainband_rx_bits_valid[WORD_UI-1];
      last_starts <= frame_starts;
    end
  end

  // First message of a step that the design has to accept
  bit has_good_message;

  // Remote's request to leave LINKSPEED after it announced an error, which
  // the design has to accept
  bit has_remote_error;
  bit has_good_exit;

  // Remote's end request for its own test, directly after the response to
  // the design's count
  bit has_count_answer;
  bit has_good_end;

  // Remote's messages in LINKINIT, and that a test is about to apply a
  // Domain Reset, before a message could be complete
  bit has_active_request;
  bit has_active_answer;
  bit is_reset_near;
  bit shows_active;

  // Design accepts no message after the second test, and waits for twice
  // the time limit of a state
  bit stops_after_second;
  initial forever begin
    automatic uvm_event second =
        uvm_event_pool::get_global("second_test_comes");
    second.wait_trigger();
    if (fault == "second_test_hangs") begin
      stops_after_second = 1;
      note_strike();
      wait (real_io_status_ltState == TRAINERROR_STATE_CODE);
      stops_after_second = 0;
    end
  end

  // Software is about to end a recalibration, and the design ends it too early
  bit is_finish_early;
  wire given_io_ctrl_rxRecalCtrl_finish =
      io_ctrl_rxRecalCtrl_finish || is_finish_early;

  initial forever begin
    automatic uvm_event near = uvm_event_pool::get_global("finish_is_near");
    near.wait_trigger();
    @(posedge clock);
    is_finish_early <= fault == "recalibration_ends_early";
    if (fault == "recalibration_ends_early") note_strike();
    @(posedge clock);
    is_finish_early <= 0;
  end

  initial forever begin
    automatic uvm_event near = uvm_event_pool::get_global("reset_is_near");
    near.wait_trigger();
    is_reset_near = 1;
    @(posedge reset);
    is_reset_near = 0;
  end

  // One of the two responses is missing in that case
  always @(posedge clock) begin
    if (reset) begin
      shows_active <= 0;
      has_active_request = 0;
      has_active_answer = 0;
    end else if (is_reset_near && real_io_status_ltState == LINKINIT_STATE &&
                 (fault == "active_before_remote_agrees" &&
                      has_active_request && !has_active_answer ||
                  fault == "active_before_own_answer" &&
                      has_active_answer && !has_active_request))
      shows_active <= 1;
    if (real_io_status_ltState == MBTRAIN_STATE) begin
      has_active_request = 0;
      has_active_answer = 0;
    end
  end

  // Response of the remote from before a LinkError counts for the next link
  bit has_stale_answer;
  bit counts_stale_answer;
  always @(posedge clock) begin
    automatic bit counts = fault == "counts_old_active" &&
        real_io_status_ltState == LINKINIT_STATE &&
        (counts_stale_answer || has_stale_answer && has_active_request &&
                              is_answer_out && !has_active_answer);
    counts_stale_answer <= counts;
    if (counts && !counts_stale_answer) note_strike();
    if (is_active || reset) has_stale_answer = 0;
  end

  // Design's response to the remote's request for Active counts as sent as
  // soon as it is ready to be sent. If it is already sent or in transmission by
  // then, there is no error
  bit comes_before_answer;
  always @(posedge clock) begin
    if (real_io_status_ltState != LINKINIT_STATE) is_answer_out = 0;
    comes_before_answer <= fault == "active_answer_counted_early" &&
        real_io_status_ltState == LINKINIT_STATE && has_active_request &&
        has_active_answer && io_rdi_lpStateReq == StatusActive &&
        (comes_before_answer || !is_answer_out && bits_seen == 0);
  end
  wire is_active_too_early = comes_before_answer &&
                             real_io_status_ltState == LINKINIT_STATE;

  // Last Stall on RDI, and the elapsed time of the step at that point
  bit has_stall;
  int unsigned clocks_at_stall;

  function automatic void note_corrupted_request(bit [PACKET_BITS-1:0] top);
    sideband_header_u head;
    head.bits = top;
    if (!is_active || !(^top[CONTROL_PARITY_BIT:0])) return;
    has_corrupted_request |= sideband_message_table::get().decode(
        0, head.message.code, head.message.subcode) inside {
            SidebandMsgMbTrainRxClkCalStartReq, SidebandMsgRecalTrackPatternInitReq};
  endfunction

  function automatic void note_good_message(bit [PACKET_BITS-1:0] top);
    sideband_header_u head;
    sideband_msg_e message;
    head.bits = top;
    if (is_clock_pattern(top)) return;
    message = sideband_message_table::get().decode(0, head.message.code,
                                                   head.message.subcode);
    has_good_message |= message == SidebandMsgMbTrainDataVrefStartReq;
    has_remote_error |= message == SidebandMsgMbTrainLinkSpeedErrorReq;
    has_good_exit |= has_remote_error &&
        message inside {SidebandMsgMbTrainLinkSpeedExitToRepairReq,
                        SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq};
    has_active_request |= message == SidebandMsgLinkMgmtRdiReqActive;
    if (message == SidebandMsgLinkMgmtRdiReqActive) active_requests++;
    if (message inside {SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspRetrain,
                        SidebandMsgLinkMgmtRdiRspLinkReset, SidebandMsgLinkMgmtRdiRspDisable} &&
        head.message.info == MESSAGE_STALL) begin
      has_stall = 1;
      clocks_at_stall = clocks_in_step;
      return;
    end
    has_active_answer |= message == SidebandMsgLinkMgmtRdiRspActive;
    has_stale_answer |= message == SidebandMsgLinkMgmtRdiRspActive &&
                      real_io_rdi_plStateSts == StatusLinkError;
    if (message == SidebandMsgRxInitDToCTxCountDoneResp) has_count_answer = 1;
    if (message != SidebandMsgEndRxInitDToCPointTestReq) return;
    has_good_end |= has_count_answer;
    has_count_answer = 0;
  endfunction

  localparam int unsigned X8_BIT = 13;

  function automatic void note_module(bit [PACKET_BITS-1:0] top,
                                      bit [PACKET_BITS-1:0] data);
    sideband_header_u head;
    head.bits = top;
    if (sideband_message_table::get().decode(1, head.message.code,
            head.message.subcode) == SidebandMsgMbInitParamConfigurationReq) begin
      is_remote_x8 = data[X8_BIT];
      remote_rate = data[RATE_BITS-1:0];
    end
  endfunction

  function automatic void note_count(bit [PACKET_BITS-1:0] top,
                                     bit is_with_data);
    sideband_header_u head;
    head.bits = top;
    if (is_clock_pattern(top)) begin
      is_counting = 0;
      return;
    end
    case (sideband_message_table::get().decode(is_with_data, head.message.code,
                                               head.message.subcode))
      SidebandMsgStartTxInitDToCPointTestReq, SidebandMsgStartTxInitDToCEyeSweepReq:
        has_threshold = head.message.info != 0;

      // Remote is ready to send the pattern for a test of the design
      SidebandMsgStartRxInitDToCPointTestResp, SidebandMsgStartRxInitDToCEyeSweepResp:
        has_threshold = io_ctrl_maxErrorThresholdPerLane != 0;

      // No clock edge after the last pattern can clear the count
      SidebandMsgLfsrClearErrorReq: begin
        words_counted = 0;
        frames_counted = 0;
        has_extra_error = 0;
        is_counting = has_threshold && is_training && !is_valid_step;
      end
      SidebandMsgMbTrainValVrefStartReq, SidebandMsgMbTrainValTrainCenterStartReq,
      SidebandMsgMbTrainValTrainVrefStartReq: is_valid_step = 1;
      SidebandMsgMbTrainValVrefEndReq, SidebandMsgMbTrainValTrainCenterDoneReq,
      SidebandMsgMbTrainValTrainVrefDoneReq: is_valid_step = 0;
      default: is_counting = 0;
    endcase
  endfunction

  bit was_in_linkinit;

  // Bus is idle at that time, as the link is about to train
  always @(posedge clock) begin
    is_leaking <= leaked_phases.size() > 0;
    if (leaked_phases.size() > 0) leaked_phase <= leaked_phases.pop_front();
    was_in_linkinit <= real_io_status_ltState == LINKINIT_STATE;
    if (fault == "old_packet_kept" && was_in_linkinit && is_active &&
        stale_packet != 0) begin
      leaked_phases = {stale_packet[CONFIG_BITS-1:0],
                       stale_packet[PACKET_BITS-1:CONFIG_BITS]};
      note_strike();
    end
  end

  // Local Adapter ended a training, or the remote had incompatible
  // parameters. RDI reports no other error while the design is still in MBINIT
  bit hides_local_error;
  bit was_mismatched;
  wire hides_mismatch_error = was_mismatched || real_io_rdi_plTrainError &&
      real_io_status_ltState == MBINIT_STATE && !io_rdi_lpLinkError;
  always @(posedge clock) begin
    was_mismatched <= !reset && hides_mismatch_error && real_io_rdi_plTrainError;
    if (reset || real_io_status_ltState == RESET_STATE_CODE)
      hides_local_error <= 0;
    else if (io_rdi_lpLinkError &&
             real_io_status_ltState inside {SBINIT_STATE, MBINIT_STATE,
                                            MBTRAIN_STATE})
      hides_local_error <= 1;
  end

  // RDI shows the Retrain with the error, long before a message can be
  // complete. The error isn't defined while its clock is stopped
  bit had_framing_error;
  always @(posedge io_clkRst_rxDivClk)
    had_framing_error <= !reset && fault == "retrain_before_request" &&
                         (real_io_rdi_plError || had_framing_error &&
                          real_io_rdi_plStateSts == StatusActive);

  // Design's timeout for the local Adapter expires after half the time
  int unsigned clock_open_for;
  int unsigned stall_open_for;
  wire is_abandoned_early = fault == "adapter_time_halved" && !reset &&
      (clock_open_for == io_ctrl_timers_handshakeTimeout >> 1 ||
       stall_open_for == io_ctrl_timers_handshakeTimeout >> 1);

  // Design stops waiting for `lp_stallack` after a few clocks without a
  // report
  localparam int unsigned STALL_CLOCKS = 16;
  wire hides_early_end = fault == "stall_ends_link_unreported" && !reset &&
                         stall_open_for != 0;
  always @(posedge clock)
    if (hides_early_end && real_io_status_sideband_sbErrorEvent) note_strike();

  // The remote requests a Retrain, and the local side requests the stall only
  // after the limit of that request
  localparam logic [3:0] REQUEST_CODE_ACTIVE = 4'b0001;
  bit has_suppressed_stall;
  int unsigned stall_suppressed_for;
  wire suppresses_stall = fault == "retrain_stall_late" && !reset &&
      real_io_rdi_plStallReq && !has_suppressed_stall &&
      real_io_status_ltState == ACTIVE_STATE && !io_rdi_lpLinkError &&
      io_rdi_lpStateReq == REQUEST_CODE_ACTIVE;
  always @(posedge clock) begin
    stall_suppressed_for <= suppresses_stall ? stall_suppressed_for + 1 : 0;
    if (suppresses_stall) note_strike();
    if (stall_suppressed_for >
        io_ctrl_timers_handshakeTimeout + CLOCKS_BEFORE_LIMIT)
      has_suppressed_stall <= 1;
  end

  // Link is shown as up while the local Adapter hasn't acknowledged
  // pl_clk_req
  wire has_link_without_clock = fault == "link_without_clock" && !reset &&
      clock_open_for >= io_ctrl_timers_handshakeTimeout >> 1;

  always @(posedge clock) begin
    clock_open_for <= !reset && real_io_rdi_plClkReq != io_rdi_lpClkAck ?
                      clock_open_for + 1 : 0;
    stall_open_for <=
        !reset && real_io_rdi_plStallReq != io_rdi_lpStallAck ?
        stall_open_for + 1 : 0;
    if (is_abandoned_early) note_strike();
    if (has_link_without_clock) note_strike();
  end

  int unsigned clocks_active;
  always @(posedge clock)
    clocks_active <= is_active && !reset ? clocks_active + 1 : 0;

  localparam int unsigned OLD_LINK_CLOCKS = 200;
  wire is_link_stale = clocks_active > OLD_LINK_CLOCKS;

  // Design waits until its responses to all requests for Active are sent
  wire waits_for_last = fault == "active_waits_for_last" &&
                        real_io_rdi_plStateSts == StatusActive &&
                        !shows_real_active && active_answers < active_requests;
  reg [3:0] status_before;
  always @(posedge clock) begin
    if (!waits_for_last) status_before <= real_io_rdi_plStateSts;
    shows_real_active <= real_io_rdi_plStateSts == StatusActive &&
                         (shows_real_active || !waits_for_last);
    if (real_io_status_ltState == MBTRAIN_STATE) begin
      active_requests = 0;
      active_answers = 0;
    end
    if (waits_for_last) note_strike();
  end

  // Local Adapter requested the current state of RDI, and may request an
  // exit from it now
  bit is_local_exit;
  always @(posedge clock)
    is_local_exit <= real_io_rdi_plStateSts inside {StatusLinkReset,
                                                  StatusDisabled} &&
        (is_local_exit || io_rdi_lpStateReq == real_io_rdi_plStateSts);

  // Pattern of the remote moves the design out of LinkError
  bit has_call_in_linkerror;
  bit has_corrupted_end;
  always @(posedge clock) begin
    has_call_in_linkerror <= real_io_rdi_plStateSts == StatusLinkError &&
        clocks_in_linkerror > LATE_IN_LINKERROR && patterns_received != 0;
    has_corrupted_end <= real_io_rdi_plStateSts == StatusLinkError &&
        (has_corrupted_end || real_io_status_sideband_sbParityErrSeen);
  end

  // Fault is inside the design, because no pin shows which message waits.
  // The response is usually still in time, so only a late one is a strike
  bit has_word_before_start;
  initial begin
    #1ps;
    if (fault == "training_words_unheld") force real_design.ltsmMaySend = 1;
  end
  always @(posedge clock) begin
    if (logical_phy_test_pkg::refusal_watch::request_time == 0) has_word_before_start <= 0;
    else if (real_design._rdiController_io_pmAnswerOpen &&
             real_design._ltsm_io_sbLaneIo_tx_valid &&
             real_design._sidebandTxArbiter_io_in_0_ready) has_word_before_start <= 1;
    if (fault == "training_words_unheld" && has_word_before_start &&
        logical_phy_test_pkg::refusal_watch::request_time != 0 &&
        $realtime - logical_phy_test_pkg::refusal_watch::request_time > 2us)
      note_strike();
  end

  initial begin
    #1ps;
    if (fault == "crowd_not_seen")
      force real_design.mainbandRx.patternReader.io_mbRxStartCrowded = 0;
  end

`ifdef SEPARATE_READER_CLOCK

  // In a burst of data after a long stop of the clock, a request reaches the
  // read side of the crossing for one edge, or it reaches the reader directly,
  // as without the gate between the two
  localparam realtime LONG_STOP = 100ns;
  localparam int unsigned EDGES_LATE_MOST = 2;
  realtime last_receive_edge;
  int edges_to_request = -1;
  bit has_unexpected_request;
  wire unexpected_messages_before_gate = fault == "stray_request_at_gate";
  wire unexpected_messages_after_gate = fault == "stray_request_at_reader";
  always @(posedge io_clkRst_rxDivClk)
    if (unexpected_messages_before_gate || unexpected_messages_after_gate) begin
      #1ps;
      if (has_unexpected_request) begin
        release real_design.mainbandRx.patternCross.io_engine_req_valid;
        release real_design.mainbandRx.patternReader.io_interfaceIo_req_valid;
        release real_design.mainbandRx.patternReader
            .io_interfaceIo_req_bits_patternType;
        has_unexpected_request = 0;
      end
      if (real_io_rdi_plStateSts == StatusActive &&
          $realtime - last_receive_edge > LONG_STOP)
        edges_to_request = $urandom_range(EDGES_LATE_MOST);
      last_receive_edge = $realtime;
      if (edges_to_request == 0) begin
        // Selects the LFSR pattern, as only that one restarts the descrambler
        force real_design.mainbandRx.patternReader
            .io_interfaceIo_req_bits_patternType = 2'd3;
        if (unexpected_messages_before_gate)
          force real_design.mainbandRx.patternCross.io_engine_req_valid = 1;
        else
          force real_design.mainbandRx.patternReader.io_interfaceIo_req_valid = 1;
        has_unexpected_request = 1;
        note_strike();
      end
      if (edges_to_request >= 0) edges_to_request--;
    end
`endif

  // Design detects the Retrain request of its Adapter only after the third
  // refusal of a remote that repeats its request
  bit is_consecutive_request;
  int unsigned refusals_queued_before;
  wire hides_retrain = fault == "retrain_held_back" && is_consecutive_request &&
                       io_rdi_lpStateReq == RequestRetrain &&
                       refusals_queued_before <= 2;
  always @(posedge clock) begin
    is_consecutive_request <=
        logical_phy_test_pkg::refusal_watch::is_consecutive_request;
    refusals_queued_before <= logical_phy_test_pkg::refusal_watch::refusals_queued_before;
    if (fault == "retrain_held_back" && hides_retrain && refusals_queued_before == 2)
      note_strike();
  end

  // Width of the first Active stays on the pins, regardless of a REPAIR
  wire keeps_width = real_io_rdi_plStateSts inside {StatusActive,
                                                    StatusRetrain};
  reg [2:0] previous_width;
  always @(posedge clock) begin
    if (!keeps_width) previous_width <= real_io_rdi_plLnkCfg;
    if (fault == "width_report_kept" && keeps_width &&
        previous_width != real_io_rdi_plLnkCfg) note_strike();
  end

  // RDI returns to Reset while the old training is still in TRAINERROR, or it
  // goes down in a training that continues, or a training starts while RDI
  // still shows that state
  wire is_really_down = real_io_rdi_plStateSts inside {StatusLinkReset,
                                                       StatusDisabled};
  bit ended_down_early;
  wire ends_down_early = fault == "down_over_in_trainerror" && is_really_down &&
      (ended_down_early || real_io_status_ltState == TRAINERROR_STATE_CODE);
  bit has_invented_down;
  wire invents_down = fault == "down_without_end" && !has_invented_down &&
                      real_io_status_ltState == MBINIT_STATE &&
                      real_io_rdi_plStateSts == StatusReset;
  bit is_shown_down;
  always @(posedge clock) begin
    ended_down_early <= ends_down_early;
    if (fault == "down_without_end" &&
        real_io_status_ltState == MBTRAIN_STATE) has_invented_down <= 1;
    is_shown_down <= fault == "trains_while_down" && !reset &&
        (is_shown_down || is_really_down) &&
        !(real_io_status_ltState inside {MBINIT_STATE, MBTRAIN_STATE});
  end

  always_comb begin
    io_rdi_plSpeedmode = real_io_rdi_plSpeedmode;
    io_rdi_plMaxSpeedmode = real_io_rdi_plMaxSpeedmode;
    io_rdi_plLnkCfg = real_io_rdi_plLnkCfg;
    io_rdi_plStateSts = real_io_rdi_plStateSts;
    io_rdi_plData = real_io_rdi_plData;
    io_rdi_plCfg = real_io_rdi_plCfg;
    io_rdi_plPhyInRecenter = real_io_rdi_plPhyInRecenter;
    if (fault == "training_report_lost" && real_io_status_ltState == MBINIT_STATE)
      io_rdi_plPhyInRecenter = 0;
    if (fault == "training_report_stuck" &&
        real_io_rdi_plStateSts == StatusActive) io_rdi_plPhyInRecenter = 1;
    if (fault == "speed_report_wrong") io_rdi_plSpeedmode[0] ^= 1;
    if (fault == "maximum_speed_wrong")
      io_rdi_plMaxSpeedmode = real_io_status_ltState inside {[3:6]};
    if (fault == "width_report_wrong") io_rdi_plLnkCfg ^= 3'b011;
    if (fault == "speed_report_drifts" && is_link_stale) io_rdi_plSpeedmode[0] ^= 1;
    if (fault == "width_report_drifts" && is_link_stale) io_rdi_plLnkCfg ^= 3'b011;
    if (fault == "width_report_kept" && keeps_width) io_rdi_plLnkCfg = previous_width;
    if (fault == "remote_exit_hidden" && real_io_rdi_plStateSts inside {
            StatusLinkReset, StatusDisabled} &&
        io_rdi_lpStateReq != real_io_rdi_plStateSts && !is_local_exit ||
        fault == "linkerror_ends_on_call" && has_call_in_linkerror ||
        fault == "broken_end_hidden" && has_corrupted_end)
      io_rdi_plStateSts = StatusReset;
    if (waits_for_last) io_rdi_plStateSts = status_before;
    if (fault == "other_exit_first" && shows_other_exit)
      io_rdi_plStateSts = StatusDisabled;
    if (swaps_down)
      io_rdi_plStateSts = fault == "down_shown_as_active" ? StatusActive :
                          fault == "down_shown_as_reset" ? StatusReset :
                                                         StatusLinkError;
    if (ends_down_early) io_rdi_plStateSts = StatusReset;
    if (invents_down || is_shown_down) io_rdi_plStateSts = StatusLinkReset;
    if (shows_retrain) io_rdi_plStateSts = StatusRetrain;
    if (holds_active) io_rdi_plStateSts = StatusReset;
    if (completes)
      io_rdi_plStateSts = clocks_through < STEP_CLOCKS ? StatusActive :
                                                         StatusRetrain;
    if (fault == "status_by_reset" && last_status == StatusActive &&
        real_io_rdi_plStateSts == StatusRetrain)
      io_rdi_plStateSts = StatusReset;
    if (fault == "retrain_before_request" && had_framing_error &&
        real_io_rdi_plStateSts == StatusActive)
      io_rdi_plStateSts = StatusRetrain;
    if (shows_active || has_link_without_clock || is_active_too_early ||
        counts_stale_answer)
      io_rdi_plStateSts = StatusActive;
    if (fault == "own_error_hidden" && (hides_local_error || io_rdi_lpLinkError &&
        real_io_status_ltState inside {SBINIT_STATE, MBINIT_STATE,
                                       MBTRAIN_STATE}) &&
        real_io_rdi_plStateSts == StatusLinkError)
      io_rdi_plStateSts = StatusReset;
    if (fault == "received_bit_flipped" && is_struck_word_up)
      io_rdi_plData[STRUCK_LANE] ^= 1;
    if (fault == "config_bit_flipped" && real_io_rdi_plCfgVld &&
        config_phases_up == STRUCK_CONFIG_PHASE)
      io_rdi_plCfg[STRUCK_LANE] ^= 1;
    if (fault == "refusal_without_credit" && real_io_rdi_plCfgVld &&
        is_refusal && phases_left_up == 3) begin
      io_rdi_plCfg[CREDIT_IN_PHASE] ^= 1;
      io_rdi_plCfg[PARITY_IN_PHASE] ^= 1;
    end

    // Returned request isn't the one for the management fabric. Two bits
    // change, so that the parity stays correct
    if (fault == "fabric_answer_wrong" && real_io_rdi_plCfgVld && is_refusal &&
        phases_left_up == 1 && answers_fabric) io_rdi_plCfg[1:0] ^= 2'b11;
    if (is_leaking) io_rdi_plCfg = leaked_phase;
  end

  // Corrupted word is delivered as correct, and the error is reported two
  // cycles later. The design may drop a correct word together with the
  // corrupted one, and in that case the first of the two is affected
  bit last_error;
  bit older_error;
  always @(posedge io_rdi_rxLclk) begin
    last_error <= real_io_rdi_plError;
    older_error <= last_error;
  end
  wire sends_corrupted_word = fault == "broken_word_sent" &&
      (real_io_rdi_plError || last_error) && !older_error;
  assign io_rdi_plError =
      real_io_rdi_plError && fault != "framing_error_hidden" &&
          !sends_corrupted_word ||
      fault == "broken_word_sent" && older_error ||
      fault == "error_without_cause" && is_struck_word_up;

  // First word after a stop that was longer than the time limit of a state
  int unsigned clocks_without_word;
  always @(posedge clock)
    clocks_without_word = is_active ? clocks_without_word + 1 : 0;
  always @(posedge io_rdi_rxLclk)
    if (real_io_rdi_plValid) clocks_without_word = 0;
  wire is_word_after_stop =
      fault == "word_after_long_stop_lost" && real_io_rdi_plValid &&
      clocks_without_word > io_ctrl_trainerCtrl_timeoutCycles;
  assign io_rdi_plValid = sends_corrupted_word || real_io_rdi_plValid &&
                          !(fault == "received_word_lost" && is_struck_word_up) &&
                          !is_word_after_stop;

  // Accepted word isn't visible to the design
  wire hides_ready = fault == "linkerror_not_drained" &&
                     real_io_rdi_plStateSts == StatusLinkError &&
                     real_io_rdi_plStallReq && !io_rdi_lpStallAck &&
                     io_rdi_lpValid && io_rdi_lpIrdy || waits_for_last;

  // lp_irdy isn't ignored in Reset
  wire is_ready_in_reset = fault == "ready_in_reset" && io_rdi_lpIrdy &&
                           !reset && has_been_reset &&
                           real_io_rdi_plStateSts == StatusReset;
  always @(posedge is_word_after_stop or posedge is_ready_in_reset)
    note_strike();
  assign io_rdi_plTrdy = real_io_rdi_plTrdy && !hides_ready && !holds_active ||
                         is_struck_word_down || is_ready_in_reset ||
                         fault == "ready_too_early";

  // Training fails because of the PHY after the Adapter requested Disabled
  // and withdrew the request. No handshake edge of the Adapter is pending for
  // long
  localparam logic [3:0] DISABLED_REQUEST = 4'b1100;
  localparam int unsigned EDGE_IS_LATE = 1000;
  bit was_exit_requested;
  bit hides_after_request;
  int unsigned edge_open_for;
  always @(posedge clock) begin
    edge_open_for <= real_io_rdi_plClkReq == io_rdi_lpClkAck &&
        real_io_rdi_plStallReq == io_rdi_lpStallAck ? 0 : edge_open_for + 1;
    if (reset || real_io_status_ltState inside {RESET_STATE_CODE, ACTIVE_STATE})
    begin
      was_exit_requested <= 0;
      if (real_io_rdi_plStateSts == 0) hides_after_request <= 0;
    end else if (io_rdi_lpStateReq == DISABLED_REQUEST) was_exit_requested <= 1;
    if (was_exit_requested && io_rdi_lpStateReq != DISABLED_REQUEST &&
        !io_rdi_lpLinkError && edge_open_for < EDGE_IS_LATE &&
        real_io_rdi_plStateSts == 0 && !reset &&
        real_io_status_ltState != RESET_STATE_CODE) hides_after_request <= 1;
    if (edge_open_for >= EDGE_IS_LATE) hides_after_request <= 0;
    if (fault == "trainerror_lost_after_request" && hides_after_request &&
        real_io_rdi_plTrainError) note_strike();
  end
  assign io_rdi_plTrainError = real_io_rdi_plTrainError &&
      !(fault == "unfit_error_hidden" && hides_mismatch_error) &&
      !(fault == "trainerror_falls" && trainerror_for >= TRAINERROR_CLOCKS) &&
      !(fault == "trainerror_lost_after_request" && hides_after_request) &&
      fault != "trainerror_lost";
  assign io_rdi_plCfgVld = is_leaking || real_io_rdi_plCfgVld &&
      !(fault == "config_lost" && (config_phases_up == 0 || is_losing_config)) &&
      !(fault == "refusal_lost" && is_refusal) && !is_lost_completion &&
      !is_active_lost;
  assign io_rdi_plCfgCrd = real_io_rdi_plCfgCrd &&
                           !(fault == "credit_lost" && credits_up == 0) ||
                           credits_owed != 0;

  // Design receives an acknowledgment that the Adapter never sent, or it
  // starts a stall once the link is back in Reset
  bit has_needless_stall;
  bit had_needless_stall;

  // Stall request of one clock without an acknowledge, soon after a short
  // reset
  localparam realtime SHORT_RESET = SHORT_RESET_CLOCKS * 1.25ns;
  localparam int unsigned CLOCKS_TO_LONE_STALL = 6;
  bit has_stall_only;
  realtime reset_rose_at;
  always @(posedge reset) reset_rose_at = $realtime;
  always @(negedge reset)
    if (fault == "stall_behind_short_reset" &&
        $realtime - reset_rose_at < SHORT_RESET) begin
      repeat (CLOCKS_TO_LONE_STALL) @(posedge io_rdi_txLclk);
      note_strike();
      has_stall_only = 1;
      @(posedge io_rdi_txLclk) has_stall_only = 0;
    end

  assign io_rdi_plStallReq =
      real_io_rdi_plStallReq && fault != "stall_skipped" && !hides_stall &&
          !suppresses_stall ||
      has_needless_stall || has_stall_only;

  localparam int unsigned CLOCKS_TO_STALL = 4;
  int unsigned clocks_on_reset;
  bit was_out_of_reset;

  always @(posedge io_rdi_txLclk) begin
    if (real_io_rdi_plStateSts != StatusReset) was_out_of_reset <= 1;
    clocks_on_reset <= real_io_rdi_plStateSts == StatusReset ?
                       clocks_on_reset + 1 : 0;
    if (has_needless_stall) has_needless_stall <= !io_rdi_lpStallAck;

    // During the transition to Reset this could still be a stall of LinkError
    else if (fault == "stall_in_reset" && !had_needless_stall &&
             was_out_of_reset && clocks_on_reset == CLOCKS_TO_STALL &&
             !real_io_rdi_plStallReq) begin
      has_needless_stall <= 1;
      had_needless_stall <= 1;
    end
  end

  // Design keeps waiting for the end of an acknowledgment that has already
  // ended, so it never leaves LinkError
  bit keeps_acknowledge;

  always @(posedge io_rdi_txLclk)
    if (fault == "linkerror_kept" && io_rdi_lpStallAck &&
        real_io_rdi_plStateSts == StatusLinkError) keeps_acknowledge <= 1;

  // First reset isn't suppressed
  bit has_left_reset;

  always @(posedge clock)
    if (real_io_status_ltState != RESET_STATE_CODE) has_left_reset <= 1;

  wire given_reset = reset && !(fault == "reset_lost" && has_left_reset);

  wire given_io_rdi_lpStallAck =
      fault == "stall_skipped" || hides_stall ? real_io_rdi_plStallReq :
                               io_rdi_lpStallAck || keeps_acknowledge;
  assign io_rdi_plClkReq = real_io_rdi_plClkReq &&
                           fault != "clock_request_skipped";
  wire given_io_rdi_lpClkAck =
      fault == "clock_request_skipped" ? real_io_rdi_plClkReq : io_rdi_lpClkAck;
  wire given_io_rdi_lpValid = io_rdi_lpValid &&
      !is_struck_word_down && !hides_ready;

  // Design ignores software's setting for a Lane, or the remote's pattern
  // as long as no other trigger has started a training. LinkError ends
  // immediately, or software can't end it
  wire given_io_ctrl_remoteLinkErrorLogged =
      io_ctrl_remoteLinkErrorLogged && fault != "error_log_ignored" ||
      fault == "error_log_stuck";
  wire [7:0] given_io_ctrl_trainerCtrl_ourEdges_left =
      reports_stale_edges ? software_before[7:0] :
      drops_edges ? '0 : swaps_edges ? io_ctrl_trainerCtrl_ourEdges_right :
      io_ctrl_trainerCtrl_ourEdges_left;
  wire [7:0] given_io_ctrl_trainerCtrl_ourEdges_right =
      reports_stale_edges ? software_before[15:8] :
      drops_edges ? '0 : swaps_edges ? io_ctrl_trainerCtrl_ourEdges_left :
      io_ctrl_trainerCtrl_ourEdges_right;
  wire [7:0] given_io_hwTuner_ourEdges_left =
      reports_stale_edges ? tuner_before[7:0] :
      drops_edges ? '0 : swaps_edges ? io_hwTuner_ourEdges_right :
      io_hwTuner_ourEdges_left;
  wire [7:0] given_io_hwTuner_ourEdges_right =
      reports_stale_edges ? tuner_before[15:8] :
      drops_edges ? '0 : swaps_edges ? io_hwTuner_ourEdges_left :
      io_hwTuner_ourEdges_right;
  always @(posedge clock)
    if (fault == "error_log_ignored" && io_ctrl_remoteLinkErrorLogged ||
        fault == "error_log_stuck" && !io_ctrl_remoteLinkErrorLogged &&
        real_io_rdi_plStateSts == StatusLinkError) note_strike();

  wire given_io_ctrl_runtimeRequestForRepair =
      io_ctrl_runtimeRequestForRepair && fault != "repair_ignored" ||
      fault == "injected_in_other_module" && io_ctrl_injectStuckAt;

  // Injection applies without the Start of software, or for any module that
  // software names
  wire given_io_ctrl_injectStuckAt =
      io_ctrl_injectStuckAt && fault != "injection_ignored";
  wire given_io_ctrl_runtimeLinkCtrlBusyBit =
      io_ctrl_runtimeLinkCtrlBusyBit ||
      fault == "injected_without_start" && io_ctrl_injectStuckAt &&
          real_io_status_ltState inside {PHYRETRAIN_STATE, MBTRAIN_STATE};

  // Selects the neighboring Lane in place of the requested one
  wire [6:0] given_io_ctrl_runtimeLaneRepairId =
      fault == "injected_lane_wrong" && io_ctrl_injectStuckAt ?
      io_ctrl_runtimeLaneRepairId ^ 7'd1 : io_ctrl_runtimeLaneRepairId;

  // RDI doesn't follow the local Adapter in states without data
  wire is_error_silent = real_io_rdi_plStateSts inside {StatusReset, StatusLinkReset,
                                                 StatusDisabled};

  // Design doesn't start on a request without a previous link, or it keeps
  // a request that the local Adapter has withdrawn
  bit has_been_active;
  bit is_request_held;
  wire is_first_request = fault == "first_request_ignored" && !has_been_active &&
                          !io_ctrl_swStartLinkTraining &&
                          real_io_status_ltState == RESET_STATE_CODE &&
                          io_rdi_lpStateReq == RequestActive;
  wire keeps_request = fault == "withdrawn_request_kept" && is_request_held &&
                       real_io_rdi_plStateSts == StatusReset &&
                       io_rdi_lpStateReq == RequestNop;

  // Another trigger may start the training regardless, and the fault then has
  // no effect. So the strike counts once most of the time for the start has
  // passed
  localparam int unsigned CLOCKS_TO_START = 300;
  int unsigned clocks_ignored;
  int unsigned reset_clocks_over;
  always @(posedge clock) begin
    clocks_ignored <= is_first_request ? clocks_ignored + 1 : 0;
    reset_clocks_over <=
        !reset && real_io_status_ltState == RESET_STATE_CODE ?
        reset_clocks_over + 1 : 0;
    if (clocks_ignored > CLOCKS_TO_START &&
        reset_clocks_over > io_ctrl_timers_resetMin + CLOCKS_TO_START)
      note_strike();
  end
  always @(posedge clock) begin
    has_been_active <= !reset && (has_been_active || is_active);
    is_request_held <= real_io_status_ltState != RESET_STATE_CODE && !reset &&
                       (is_request_held || io_rdi_lpStateReq == RequestActive);
  end

  // Design loses a request that arrived in TRAINERROR, or accepts a Start
  // of software from before RDI returned to Reset as a new one
  bit is_request_lost;
  wire drops_request = fault == "request_lost_in_trainerror" &&
      io_rdi_lpStateReq == RequestActive &&
      (is_request_lost ||
       real_io_status_ltState == TRAINERROR_STATE_CODE &&
       real_io_rdi_plStateSts == StatusReset && last_status == StatusReset);
  bit has_stale_start;
  wire repeats_start = has_stale_start &&
                       real_io_rdi_plStateSts == StatusReset &&
                       real_io_status_ltState == RESET_STATE_CODE;
  always @(posedge clock) begin
    is_request_lost <= drops_request;
    if (drops_request && !is_request_lost) note_strike();
    if (reset || real_io_status_ltState == SBINIT_STATE) has_stale_start <= 0;
    else if (fault == "old_start_counts" && io_ctrl_swStartLinkTraining &&
             real_io_rdi_plStateSts inside {StatusLinkReset, StatusDisabled,
                                            StatusLinkError})
      has_stale_start <= 1;
    if (repeats_start && !io_ctrl_swStartLinkTraining) note_strike();
  end

  wire requests_exit = real_io_rdi_plStateSts == StatusReset &&
      real_io_status_ltState == LINKINIT_STATE &&
      io_rdi_lpStateReq inside {RequestLinkReset, RequestDisabled};
  wire drops_exit = fault == "own_exit_lost" && requests_exit;

  // If both time limits are doubled, the strike counts once one of them has
  // expired
  wire outstays_limit = fault == "timeouts_doubled" && clocks_since_exit != 0 &&
                        clocks_in_step > io_ctrl_trainerCtrl_timeoutCycles;
  always @(posedge clock) if (outstays_limit) note_strike();
  always @(posedge clock)
    clocks_since_exit <= requests_exit ? clocks_since_exit + 1 : 0;
  always @(posedge clock) if (drops_exit) note_strike();

  wire [3:0] given_io_rdi_lpStateReq =
      is_first_request || drops_request || drops_exit ? RequestNop :
      hides_retrain ? RequestActive :
      keeps_request ? RequestActive :
      fault == "exits_swapped" && io_rdi_lpStateReq inside {
          RequestLinkReset, RequestDisabled} ?
          io_rdi_lpStateReq ^ RequestLinkReset ^ RequestDisabled :
      fault == "sleep_ends_link" && io_rdi_lpStateReq inside {
          RequestL1, RequestL2} ? RequestLinkReset :
      fault == "disabled_ignored" && is_error_silent &&
      io_rdi_lpStateReq == RequestDisabled ? RequestNop : io_rdi_lpStateReq;

  // Design ends a training that has no error, or that could continue with
  // fewer Lanes or a lower rate, once per run
  bit abandons_training;
  bit has_abandoned;
  always @(posedge clock)
    if (abandons_training) abandons_training <= is_training;
    else if (!has_abandoned && is_training &&
             (fault == "training_given_up" ||
              fault == "given_up_with_lanes_left" &&
                  (local_request == SidebandMsgMbTrainLinkSpeedExitToRepairReq ||
                   local_request == SidebandMsgMbTrainRepairInitReq &&
                       repairs_after_retrain) ||
              fault == "given_up_with_speed_left" &&
                  real_io_status_freqSel != 0 && local_request ==
                  SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq)) begin
      abandons_training <= 1;
      has_abandoned <= 1;
    end

  // LinkError has to wait until the previous request has reached its state
  wire is_request_open = io_rdi_lpStateReq != RequestNop &&
                         real_io_rdi_plStateSts != io_rdi_lpStateReq &&
                         real_io_rdi_plStateSts != StatusLinkError;

  // After a second {SBINIT done req} of the remote
  bit has_done_copy;
  always @(posedge clock) begin
    has_done_copy <= logical_phy_test_pkg::done_copy_checker::has_copy;
    if ((fault == "done_copy_ends_link" || fault == "done_copy_sets_parity") &&
        !has_done_copy && logical_phy_test_pkg::done_copy_checker::has_copy)
      note_strike();
  end

  always @(posedge clock)
    if (fault == "undue_ends_link" && clocks_since_message_not_due == 1) note_strike();

  // RDI reports a failed training although another attempt remains. The
  // design's request for Active hadn't reached its time limit, there was no
  // such request, or the link wasn't up yet
  localparam int unsigned TOLD_AT = 4;
  localparam int unsigned TOLD_UNTIL = 100;
  int unsigned clocks_since_active;
  int unsigned clocks_since_failure;
  int unsigned failed_in_row;
  logic [3:0] failed_in;
  always @(posedge clock) begin
    if (reset || real_io_status_ltState == SBINIT_STATE) has_requested_active = 0;
    clocks_since_active <= has_requested_active ? clocks_since_active + 1 : 0;

    // Design may be in TRAINERROR for only one cycle
    if (reset || real_io_status_ltState == SBINIT_STATE)
      clocks_since_failure <= 0;
    else if (is_in_trainerror || clocks_since_failure != 0)
      clocks_since_failure <= clocks_since_failure + 1;
    if (is_in_trainerror && clocks_since_failure == 0)
      failed_in <= last_training_state;
    if (reset || is_active || real_io_rdi_plStateSts == StatusLinkError)
      failed_in_row <= 0;
    else if (clocks_since_failure == 1) failed_in_row <= failed_in_row + 1;
  end
  wire reports_failure = clocks_since_failure inside {[TOLD_AT:TOLD_UNTIL]} &&
      failed_in_row inside {[1:io_ctrl_retryTrainingAmt]} &&
      real_io_rdi_plStateSts == StatusReset &&
      (fault == "failed_mbtrain_told" && failed_in == MBTRAIN_STATE ||
       failed_in == LINKINIT_STATE &&
           (fault == "failed_linkinit_told" && !has_requested_active ||
            fault == "active_request_cut" && clocks_since_active >=
                io_ctrl_timers_handshakeTimeout / 10 * 9 &&
                clocks_since_active < io_ctrl_timers_handshakeTimeout));

  // Wait for a response to the design's adjustment request has just timed
  // out
  bit had_adjustment_timeout;
  always @(posedge clock)
    had_adjustment_timeout <= real_io_ctrl_rxRecalStatus_timedOut;

  wire given_io_rdi_lpLinkError =
      fault == "adjustment_ends_link" && is_active &&
          real_io_ctrl_rxRecalStatus_timedOut && !had_adjustment_timeout ||
      reports_failure ||
      fault == "done_copy_ends_link" && has_done_copy && !is_active ||
      fault == "undue_ends_link" && clocks_since_message_not_due inside {[1:4]} ||
      abandons_training || is_active &&
          (fault == "call_ends_active" && patterns_received != 0 &&
               real_io_rdi_plStateSts == StatusActive ||
           fault == "adapter_route_ends_link" &&
               real_io_status_sideband_sbInvalidRouteUpperSeen ||
           fault == "stray_ends_link" &&
               real_io_status_sideband_sbUnhandledCurrentLayerMsgSeen) ||
      io_rdi_lpLinkError && !(fault == "linkerror_ignored" && is_error_silent) &&
          !(fault == "linkerror_waits" && is_request_open) ||
      fault == "active_times_out" &&
          clocks_active > io_ctrl_trainerCtrl_timeoutCycles;

  // Start that stays high in RESET is never detected there
  localparam int unsigned START_IS_HELD = 3;
  int unsigned start_clocks;
  wire drops_start = fault == "held_start_lost" &&
                     real_io_status_ltState == RESET_STATE_CODE;
  always @(posedge clock) begin
    if (reset || !drops_start || !io_ctrl_swStartLinkTraining ||
        real_io_rdi_plStateSts != StatusReset) start_clocks <= 0;
    else if (start_clocks < START_IS_HELD) start_clocks <= start_clocks + 1;
    if (start_clocks == START_IS_HELD - 1) note_strike();
  end

  // Start of a training still counts after that training
  bit has_start_begun;
  bit is_start_left;
  always @(posedge clock) begin
    if (reset || real_io_status_ltState == SBINIT_STATE)
      is_start_left <= 0;
    else if ((fault == "used_start_counts" || fault == "used_start_restarts" &&
              real_io_status_ltState == TRAINERROR_STATE_CODE) &&
             has_start_begun && !io_ctrl_swStartLinkTraining) begin
      is_start_left <= 1;
      note_strike();
    end
    if (reset || !io_ctrl_swStartLinkTraining) has_start_begun <= 0;
    else if (real_io_status_ltState == SBINIT_STATE) has_start_begun <= 1;
  end

  wire given_io_ctrl_swStartLinkTraining =
      repeats_start || starts_too_early || is_start_left ||
      io_ctrl_swStartLinkTraining && !drops_start &&
      !(fault == "start_ignored_in_retrain" &&
        real_io_rdi_plStateSts == StatusRetrain);

  wire given_io_ctrl_changeInRuntimeLinkCtrlRegsDetected =
      io_ctrl_changeInRuntimeLinkCtrlRegsDetected && fault != "change_ignored";

  // PHY is never requested to sample the clock Lanes with its own clock,
  // but the design receives the acknowledge
  assign io_analog_phy_rxClkFromTxQReq =
      real_io_analog_phy_rxClkFromTxQReq && fault != "clock_switch_lost";
  wire given_io_analog_phy_rxClkFromTxQAck =
      fault == "clock_switch_lost" ? real_io_analog_phy_rxClkFromTxQReq :
                                   io_analog_phy_rxClkFromTxQAck;

  wire [LANES-1:0] given_io_ctrl_rxCompareLaneMask =
      fault == "mask_ignored" ? '0 : io_ctrl_rxCompareLaneMask;

  // Setting applies from the end of RXCLKCAL
  bit has_calibrated;
  always @(posedge io_clkRst_txDivClk)
    if (real_io_status_ltState inside {RESET_STATE_CODE, SBINIT_STATE})
      has_calibrated <= 0;
    else if (local_request == SidebandMsgMbTrainRxClkCalDoneReq) has_calibrated <= 1;
  wire is_cut_postamble =
      has_calibrated && (is_training || is_active) && sent_valid == 0 &&
      idle_words < 32'(io_ctrl_remoteRxPostambleWords) &&
      sent_clock_p != running_clock;

  // Programmed word counts of the PHY have no effect. This matters if more
  // words are in transmission than the design assumes
  localparam bit [3:0] WORDS_OF_ANOTHER_PHY = 2;

  bit [3:0] first_held_word_count;
  wire [3:0] given_io_ctrl_txWordsInPhy =
      fault == "sent_words_ignored" ? WORDS_OF_ANOTHER_PHY : io_ctrl_txWordsInPhy;
  wire [3:0] given_io_ctrl_rxWordsInPhy =
      fault == "kept_words_ignored" ? WORDS_OF_ANOTHER_PHY :
      fault == "more_words_borne" ? '1 :
      fault == "kept_count_stuck" ? first_held_word_count : io_ctrl_rxWordsInPhy;
  always @(posedge clock)
    if (first_held_word_count == 0) first_held_word_count <= io_ctrl_rxWordsInPhy;
  always @(posedge clock)
    if (fault == "kept_words_ignored" &&
            mainband_pkg::counted_errors::words_missing >
                32'(WORDS_OF_ANOTHER_PHY) ||
        fault == "more_words_borne" &&
            mainband_pkg::counted_errors::is_above_threshold_in_words) note_strike();

  // Only the end of the pattern of Valid is judged, and only a frame that is
  // still on its way to the wire is cut off
  always @(negedge real_io_analog_phy_lanes_mbTxValidEn)
    if (fault == "sent_words_ignored" && !reset &&
        local_request == SidebandMsgMbInitRepairValInitReq &&
        $realtime < phy_model_pkg::phy_transmitter::valid_leaves_until)
      note_strike();

  // Software's settings of the forwarded clock have no effect
  wire [4:0] given_io_ctrl_remoteRxPostambleWords =
      fault == "postamble_setting_ignored" ? '0 : io_ctrl_remoteRxPostambleWords;
  wire given_io_ctrl_txClkParkLow =
      io_ctrl_txClkParkLow && fault != "low_park_ignored";

  localparam int unsigned TIMER_BITS = 24;

  // Step ends at a watermark that is half of the value that software wrote
  wire [TIMER_BITS-1:0] given_io_ctrl_trainerCtrl_finishWatermark =
      fault == "watermark_halved" ? io_ctrl_trainerCtrl_finishWatermark >> 1 :
      fault == "watermark_early" ? '1 : io_ctrl_trainerCtrl_finishWatermark;
  assign io_hwTuner_residencyLeft =
      fault == "time_left_stuck" ? io_ctrl_trainerCtrl_timeoutCycles :
                                 real_io_hwTuner_residencyLeft;

  wire given_io_ctrl_trainerCtrl_swJobsEn =
      io_ctrl_trainerCtrl_swJobsEn && fault != "software_not_picked";

  // Hardware tunes the link, but software's command to end the training is
  // accepted
  wire given_io_hwTuner_fail =
      io_hwTuner_fail || fault == "fail_of_other_taken" &&
                         real_io_hwTuner_active && io_ctrl_trainerCtrl_fail;
  wire given_io_ctrl_trainerCtrl_fail =
      io_ctrl_trainerCtrl_fail && fault != "software_fail_ignored" ||
      io_ctrl_trainerCtrl_abort && fault == "abort_fails_training";

  // Design retries once less or once more than the register allows
  localparam int unsigned RETRY_BITS = 10;
  wire [RETRY_BITS-1:0] given_io_ctrl_retryTrainingAmt =
      fault == "retry_missing" && io_ctrl_retryTrainingAmt != 0 ?
          io_ctrl_retryTrainingAmt - 1'b1 :
      fault == "retry_count_narrow" ?
          io_ctrl_retryTrainingAmt & RETRY_BITS'(3) :
      fault == "retry_too_many" ? io_ctrl_retryTrainingAmt + 1'b1 :
                                io_ctrl_retryTrainingAmt;

  // Without an active job or one in the register, an abort has the effect of a
  // finish
  wire has_job_to_drop = real_io_ctrl_trainerStatus_jobBusy ||
                         io_ctrl_trainerCtrl_job_valid;

  // Without a job, a lost abort has an effect only if no other event ends the
  // step. Software may send a finish for the remote's sweep directly after it.
  // The time is slightly less than the longest end that `software_step_checker`
  // allows
  localparam realtime STEP_HELD = 4.5us;
  bit owes_step_end;
  realtime held_since;
  logic [4:0] step_of_abort;
  always @(posedge clock) begin
    if (io_ctrl_trainerCtrl_abort && fault == "abort_ignored" &&
        !has_job_to_drop && real_io_ctrl_trainerStatus_waitingForJob) begin
      owes_step_end = 1;
      step_of_abort = real_io_status_currentState;
    end

    // While the remote's sweep waits, a finish applies to that sweep and not to
    // the design's step
    if (io_ctrl_trainerCtrl_finish &&
            !real_io_ctrl_trainerStatus_sweepWaiting || reset ||
        real_io_status_currentState != step_of_abort) owes_step_end = 0;
    if (!owes_step_end || !real_io_ctrl_trainerStatus_waitingForJob ||
        real_io_ctrl_trainerStatus_sweepWaiting ||
        real_io_ctrl_trainerStatus_phaseReq_valid) held_since = $realtime;
  end
  bit is_step_held;
  always @(posedge clock)
    is_step_held <= owes_step_end && $realtime - held_since > STEP_HELD;
  wire given_io_ctrl_trainerCtrl_abort =
      io_ctrl_trainerCtrl_abort && fault != "abort_ignored" &&
      fault != "abort_is_finish";
  wire given_io_ctrl_trainerCtrl_finish =
      io_ctrl_trainerCtrl_finish ||
      io_ctrl_trainerCtrl_abort && fault == "abort_is_finish" ||
      real_io_ctrl_trainerStatus_jobTaken && fault == "step_ends_with_job";
  wire given_io_ctrl_trainerCtrl_job_bits_testKind =
      io_ctrl_trainerCtrl_job_bits_testKind ^ (fault == "job_kind_flipped");
  wire given_io_hwTuner_job_bits_testKind =
      io_hwTuner_job_bits_testKind ^ (fault == "job_kind_flipped");
  wire [1:0] given_io_ctrl_trainerCtrl_job_bits_clockPhase =
      fault == "job_phase_ignored" ? 2'b00 :
                                   io_ctrl_trainerCtrl_job_bits_clockPhase;
  wire is_deaf = fault == "pattern_ignored_in_reset" &&
                 real_io_status_ltState == RESET_STATE_CODE ||
                 stops_after_second;

  wire given_io_analog_sidebandLink_in_fwClock =
      drops_packets ? late_clock && !drops_word :
      io_analog_sidebandLink_in_fwClock && !is_deaf;

  // Design receives a late request of the remote with wrong parity, so it
  // sends no response. All bits that identify the message have arrived at that
  // time. In the other fault wrong parity is corrected, as if the design never
  // checked it. The changed bit is held past the design's sampling edge
  localparam realtime HOLD = 100ps;
  bit spoils_request;
  bit is_bit_spoiled;
  always @(spoils_request) is_bit_spoiled <= #(HOLD) spoils_request;
  wire is_late = clocks_in_trainerror > LATE_IN_LINKERROR;
  always_comb begin
    case (bits_in)
      CONTROL_PARITY_BIT:
        spoils_request = fault == "end_answer_lost_late" && is_late ||
                         fault == "good_end_lost" && has_corrupted_end &&
                         io_analog_sidebandLink_in_bits ==
                             ^word_in[CONTROL_PARITY_BIT-1:0] ||
                         fault == "parity_not_checked" &&
                         io_analog_sidebandLink_in_bits !=
                             ^word_in[CONTROL_PARITY_BIT-1:0];
      PACKET_BITS - 1:
        spoils_request = fault == "data_parity_set_in" && is_late ||
                         fault == "parity_not_checked" &&
                         io_analog_sidebandLink_in_bits;
      default: spoils_request = 0;
    endcase
    spoils_request &= !awaits_data_in &&
                      message_in == SidebandMsgTrainErrorEntryReq;
    spoils_request |= fault == "bad_header_accepted" && !awaits_data_in &&
                      bits_in == CONTROL_PARITY_BIT &&
                      io_analog_sidebandLink_in_bits !=
                          ^word_in[CONTROL_PARITY_BIT-1:0];
    spoils_request |= corrects_parity_bit(io_analog_sidebandLink_in_bits) ||
                      bits_in == CONTROL_PARITY_BIT && parity_update_pending;
  end
  wire given_io_analog_sidebandLink_in_bits =
      drops_packets ? late_data :
      io_analog_sidebandLink_in_bits ^ is_bit_spoiled;

  // ---- Timers --------------------------------------------------------------

  // Time starts when a request waits for the wire and not at its last bit
  localparam int unsigned REQUEST_CLOCKS = 64;

  // Disabled limit is treated as a short one
  localparam logic [TIMER_BITS-1:0] SHORT_LIMIT = 'h4000;

  // Wait ends when the limit is reached, so the strike counts slightly
  // earlier
  localparam int unsigned SHORT_LIMIT_NEAR = 32'(SHORT_LIMIT) - 8;

  // One eighth too short, which only a response close to the limit shows
  function automatic logic [TIMER_BITS-1:0] shortened(
      logic [TIMER_BITS-1:0] limit);
    return limit - (limit >> 3);
  endfunction

  // Duration of the design's current runtime recalibration
  int unsigned recalibration_clocks;

  always @(posedge clock)
    recalibration_clocks <=
        real_io_ctrl_rxRecalStatus_busy ? recalibration_clocks + 1 : 0;

  // Duration of the local Adapter's wait for an exit without a response
  int unsigned exit_clocks;
  always @(posedge clock)
    exit_clocks <= real_io_rdi_plStateSts == StatusActive &&
                   io_rdi_lpStateReq inside {RequestLinkReset, StatusRetrain,
                                             RequestDisabled} ?
                   exit_clocks + 1 : 0;

  // Values of the timers when the first training started
  logic [TIMER_BITS-1:0] first_state_limit, first_handshake_limit;
  logic [TIMER_BITS-1:0] first_reset_time, first_linkerror_time;
  always @(posedge clock)
    if (reset) begin
      first_state_limit <= io_ctrl_trainerCtrl_timeoutCycles;
      first_handshake_limit <= io_ctrl_timers_handshakeTimeout;
      first_reset_time <= io_ctrl_timers_resetMin;
      first_linkerror_time <= io_ctrl_timers_linkErrorMin;
    end

  // Timers with a limited width
  localparam logic [TIMER_BITS-1:0] NARROW_TIMER = 'hFFFF;

  wire [TIMER_BITS-1:0] given_io_ctrl_timers_handshakeTimeout =
      fault == "no_limit_is_short" && io_ctrl_timers_handshakeTimeout == 0 ?
          SHORT_LIMIT :
      fault == "wait_counted_from_queue" ?
          io_ctrl_timers_handshakeTimeout - REQUEST_CLOCKS :
      fault == "timers_keep_first_value" ? first_handshake_limit :
      fault == "timers_swapped" ? io_ctrl_trainerCtrl_timeoutCycles :
      fault == "timers_narrow" ? io_ctrl_timers_handshakeTimeout & NARROW_TIMER :
      fault == "exit_timeout_never" ? '0 :
      fault == "exit_timeout_early" ?
          shortened(io_ctrl_timers_handshakeTimeout) :
      fault == "end_timeout_doubled" || fault == "timeouts_doubled" ?
          io_ctrl_timers_handshakeTimeout << 1 :

      // Same timer limits each wait for a message of a training
      fault == "end_timeout_halved" && has_end_been_requested ||
              fault == "adapter_time_halved" ?
          io_ctrl_timers_handshakeTimeout >> 1 :
      fault == "recalibration_wait_long" ? io_ctrl_timers_handshakeTimeout << 1 :
      fault == "retrain_stall_late" ? io_ctrl_timers_handshakeTimeout << 2 :
      fault == "stall_ends_link_unreported" && stall_open_for != 0 ?
          TIMER_BITS'(STALL_CLOCKS) :
      fault == "recalibration_wait_short" ?
          shortened(io_ctrl_timers_handshakeTimeout) :
                                    io_ctrl_timers_handshakeTimeout;
  wire is_in_linkinit = real_io_status_ltState == LINKINIT_STATE;
  wire [TIMER_BITS-1:0] given_io_ctrl_trainerCtrl_timeoutCycles =
      fault == "state_timeout_never" ? '0 :

      // Design restarts its own timer. So this counter continues with the
      // remainder only, or it continues where a new time must not start
      fault == "stall_gives_no_time" && has_stall ?
          io_ctrl_trainerCtrl_timeoutCycles - clocks_at_stall :
      fault == "stray_stall_gives_time" && has_stall ?
          io_ctrl_trainerCtrl_timeoutCycles + clocks_at_stall :
      fault == "linkinit_time_doubled" && is_in_linkinit ?
          io_ctrl_trainerCtrl_timeoutCycles << 1 :
      fault == "linkinit_time_halved" && is_in_linkinit ?
          io_ctrl_trainerCtrl_timeoutCycles >> 1 :
      fault == "timers_keep_first_value" ? first_state_limit :
      fault == "timers_swapped" ? io_ctrl_timers_handshakeTimeout :
      fault == "timers_narrow" ?
          io_ctrl_trainerCtrl_timeoutCycles & NARROW_TIMER :
      fault == "state_timeout_doubled" || fault == "timeouts_doubled" ||
      extends_state || stops_after_second ?
          io_ctrl_trainerCtrl_timeoutCycles << 1 :
      fault == "state_timeout_halved" ? io_ctrl_trainerCtrl_timeoutCycles >> 1 :
      fault == "state_timeout_early" ?
          shortened(io_ctrl_trainerCtrl_timeoutCycles) :
                                      io_ctrl_trainerCtrl_timeoutCycles;

  // Failed training that the design should retry, because RDI is still in
  // Reset in the RESET after it. A trigger comes from the local side or is the
  // remote's pattern
  localparam logic [3:0] RESET_STATUS = 4'b0000;
  localparam logic [3:0] REQUEST_FOR_ACTIVE = 4'b0001;
  bit is_retry_due;
  bit has_trigger;
  logic last_active_request;
  always @(posedge clock) begin
    if (reset || real_io_rdi_plStateSts != RESET_STATUS || is_active)
      is_retry_due <= 0;
    else if (real_io_status_ltState == TRAINERROR_STATE_CODE)
      is_retry_due <= io_ctrl_retryTrainingAmt != 0 &&
                      !(last_training_state inside {RESET_STATE_CODE,
                                                    ACTIVE_STATE});
    else if (real_io_status_ltState != RESET_STATE_CODE) is_retry_due <= 0;
    last_active_request <= io_rdi_lpStateReq == REQUEST_FOR_ACTIVE;
    if (real_io_status_ltState != RESET_STATE_CODE) has_trigger <= 0;
    else if (io_ctrl_swStartLinkTraining ||
             io_analog_sidebandLink_in_fwClock === 1 ||
             io_rdi_lpStateReq == REQUEST_FOR_ACTIVE && !last_active_request)
      has_trigger <= 1;
  end

  // Link was closed intentionally, and the design is in the following RESET
  bit was_closed;
  always @(posedge clock)
    if (real_io_rdi_plStateSts inside {StatusLinkReset, StatusDisabled})
      was_closed <= 1;
    else if (reset || real_io_status_ltState == SBINIT_STATE) was_closed <= 0;

  wire [TIMER_BITS-1:0] given_io_ctrl_timers_resetMin =
      fault == "timers_keep_first_value" ? first_reset_time :
      fault == "timers_narrow" ? io_ctrl_timers_resetMin & NARROW_TIMER :
      fault == "reset_short_after_close" && was_closed &&
          real_io_status_ltState == RESET_STATE_CODE ? TIMER_BITS'(1) :
      fault == "reset_short" ? TIMER_BITS'(1) :
      fault == "retry_too_soon" && is_retry_due ? TIMER_BITS'(1) :
      fault == "retry_never" && is_retry_due ||
      fault == "retry_waits_for_trigger" && is_retry_due && !has_trigger ? '1 :
                             io_ctrl_timers_resetMin;
  wire [TIMER_BITS-1:0] given_io_ctrl_timers_linkErrorMin =
      fault == "linkerror_short" ? TIMER_BITS'(1) :
      fault == "timers_keep_first_value" ? first_linkerror_time :
      fault == "timers_narrow" ? io_ctrl_timers_linkErrorMin & NARROW_TIMER :
                               io_ctrl_timers_linkErrorMin;

  // A shorter or longer time counts once the design has waited that long,
  // because no difference is visible before
  logic [3:0] last_state = '0;
  logic [4:0] last_step = '0;

  // In the first clock of a new state the count still belongs to the previous
  // state
  wire has_time_limit = real_io_status_ltState == last_state &&
      real_io_status_currentState == last_step &&
      !(real_io_status_ltState inside {
          RESET_STATE_CODE, ACTIVE_STATE, TRAINERROR_STATE_CODE});

  always @(posedge clock) begin
    last_state <= real_io_status_ltState;
    last_step <= real_io_status_currentState;
    if (real_io_status_ltState != last_state ||
        real_io_status_currentState != last_step) begin
      clocks_in_step <= 0;
      has_stall = 0;
    end
    else clocks_in_step <= clocks_in_step + 1;
    if (has_end_been_requested) clocks_since_request <= clocks_since_request + 1;
    else clocks_since_request <= 0;
    if (real_io_status_ltState inside {RESET_STATE_CODE, TRAINERROR_STATE_CODE})
      has_end_been_requested <= 0;
    else if (is_end_request) has_end_been_requested <= 1;
    if (!has_end_been_requested) is_end_answered = 0;
    if (real_io_status_ltState == SBINIT_STATE) has_end_answer = 0;
    if (real_io_status_ltState inside {TRAINERROR_STATE_CODE, ACTIVE_STATE} &&
        fault != "linkerror_ends_on_call" && fault != "call_ends_active" ||
        real_io_status_ltState == LINKINIT_STATE)
      patterns_received = 0;
  end

  // Design is in RESET with one of its own packets on the wire
  localparam int unsigned QUIET_CLOCKS = 8;
  bit cuts_into_packet;
  always @(posedge clock)
    if (!is_in_trainerror) cuts_into_packet <= 0;
    else if (fault == "reset_cuts_packet" && !cuts_into_packet &&
             clocks_without_message >= QUIET_CLOCKS &&
             real_io_analog_sidebandLink_out_fwClockD0) begin
      cuts_into_packet <= 1;
      note_strike();
    end

  // Training continues although the local Adapter closes the link
  wire is_linkinit_made_up = fault == "linkinit_while_down" &&
      real_io_status_ltState == TRAINERROR_STATE_CODE &&
      last_training_state == MBTRAIN_STATE &&
      io_rdi_lpStateReq inside {RequestLinkReset, RequestDisabled};
  assign io_status_ltState = cuts_into_packet ? RESET_STATE_CODE :
      trains_without_width ? MBTRAIN_STATE :
      is_linkinit_made_up ? LINKINIT_STATE : real_io_status_ltState;

  // Presence rises in the middle of RESET, without a training
  localparam int unsigned CLOCKS_TO_PRESENCE = 64;
  assign io_rdi_plInbandPres =
      (real_io_rdi_plInbandPres ||
       fault == "presence_while_down" &&
           clocks_in_linkerror > LATE_IN_LINKERROR ||
       fault == "presence_in_reset" && clocks_in_step > CLOCKS_TO_PRESENCE &&
           real_io_status_ltState == RESET_STATE_CODE) &&
      fault != "presence_lost";

  // Low after LinkError instead of at the next Active, always high, or high for
  // one clock of a good link
  localparam int unsigned CLOCK_OF_DROP = 200;
  int unsigned clocks_linked;
  always @(posedge clock)
    clocks_linked <= !reset && real_io_status_ltState == ACTIVE_STATE ?
                     clocks_linked + 1 : 0;
  assign io_rxDrop =
      real_io_rxDrop && !(fault == "receive_drop_ends_in_reset" &&
                          real_io_rdi_plStateSts == StatusReset) ||
      fault == "receive_drop_stays_in_active" ||
      fault == "receive_drop_without_cause" && clocks_linked == CLOCK_OF_DROP;

  // Status bits of packets that the design drops
  assign io_status_sideband_sbInvalidRouteLowerSeen =
      real_io_status_sideband_sbInvalidRouteLowerSeen &&
          fault != "route_hidden" ||
      fault == "route_shown_for_parity" &&
          real_io_status_sideband_sbParityErrSeen;
  assign io_status_sideband_sbInvalidRouteUpperSeen =
      real_io_status_sideband_sbInvalidRouteUpperSeen &&
          fault != "adapter_route_hidden";

  // Bit rises one cycle after the end of SBINIT, without a broken packet
  bit left_sbinit;
  bit reports_parity_error;
  always @(posedge clock)
    if (reset) begin
      left_sbinit <= 0;
      reports_parity_error <= 0;
    end else begin
      left_sbinit <= real_io_status_ltState == SBINIT_STATE;
      if (fault == "parity_told_behind_sbinit" && left_sbinit &&
          real_io_status_ltState == MBINIT_STATE && !reports_parity_error) begin
        reports_parity_error <= 1;
        note_strike();
      end
    end
  assign io_status_sideband_sbParityErrSeen = reports_parity_error ||
      fault == "done_copy_sets_parity" && has_done_copy ||
      real_io_status_sideband_sbParityErrSeen && fault != "parity_bit_hidden" ||
      fault == "parity_shown_for_route" &&
          real_io_status_sideband_sbInvalidRouteLowerSeen;

  // Second fault of a link is reported like the first one
  bit had_event;
  bit was_event;
  wire repeats_report_of_message_not_due = fault == "undue_reported_twice" && was_event &&
                             clocks_since_message_not_due != 0;
  always @(posedge repeats_report_of_message_not_due) note_strike();
  always @(posedge clock) begin
    was_event <= real_io_status_sideband_sbErrorEvent && !reset;
    if (reset) had_event <= 0;
    else if (was_event) had_event <= 1;
  end

  // Remote has been silent for so long that none of its messages can be a
  // reason
  localparam int unsigned CLOCKS_OF_SILENCE = 1800;
  int unsigned clocks_silent;
  bit has_added_event;
  always @(posedge clock)
    if (reset || io_analog_sidebandLink_in_fwClock) clocks_silent <= 0;
    else clocks_silent <= clocks_silent + 1;
  wire logs_good_message =
      fault == "good_message_logged" && has_good_message ||
      fault == "end_in_place_logged" && has_good_end ||
      fault == "good_exit_logged" && has_good_exit;

  // Word of the remote that stopped before its 64 UI were complete
  localparam int unsigned UI_OF_A_WORD = 64;
  localparam int unsigned CLOCKS_TO_STOP = 4;
  localparam int unsigned CLOCKS_TO_LOG = 16;
  int unsigned bits_come, bits_come_before, clocks_stopped;
  int unsigned word_start;
  bit is_like_pattern;
  wire is_word_cut = clocks_stopped > CLOCKS_TO_STOP &&
                     (bits_come - word_start) % UI_OF_A_WORD != 0;
  always @(negedge io_analog_sidebandLink_in_fwClock) begin
    if (is_word_cut) word_start = bits_come;
    if ((bits_come - word_start) % UI_OF_A_WORD == 0) is_like_pattern = 1;
    is_like_pattern &= io_analog_sidebandLink_in_bits ===
                       ((bits_come - word_start) % 2 == 0);
    bits_come++;
  end
  always @(posedge clock) begin
    bits_come_before <= bits_come;
    clocks_stopped <= clocks_stopped + 1;
    if (reset || bits_come != bits_come_before) clocks_stopped <= 0;
  end
  wire logs_pattern = fault == "pattern_piece_logged" && is_word_cut &&
                      is_like_pattern && clocks_stopped == CLOCKS_TO_LOG &&
                      real_io_status_ltState == ACTIVE_STATE;
  wire hides_cut = fault == "cut_word_hidden" && is_word_cut;

  // Unexpected message was reported and is reported again one clock later
  bit logs_unexpected_message_twice;
  always @(posedge clock)
    logs_unexpected_message_twice <= fault == "second_stray_logged" &&
        remote_agent_pkg::message_spoiler::is_after_unexpected_message &&
        real_io_status_sideband_sbErrorEvent;
  wire adds_event = !has_added_event && (logs_good_message || logs_pattern ||
      logs_unexpected_message_twice ||
      fault == "fatal_without_reason" && has_been_up &&
          clocks_silent == CLOCKS_OF_SILENCE);
  always @(posedge clock) if (adds_event) has_added_event <= 1;

  assign io_status_sideband_sbPacketLostSeen =
      real_io_status_sideband_sbPacketLostSeen ||
      fault == "cut_packet_made_up" && has_been_up;
  assign io_status_sideband_sbRxPriorityQueuesFullSeen =
      real_io_status_sideband_sbRxPriorityQueuesFullSeen ||
      fault == "full_queue_made_up" && has_been_up;

  // Request that the remote may send at any time is reported as unexpected
  assign io_status_sideband_sbUnhandledCurrentLayerMsgSeen =
      real_io_status_sideband_sbUnhandledCurrentLayerMsgSeen ||
      fault == "request_shown_as_fault" && has_exit_request || logs_good_message;

  // End of a recalibration without a response, and a wait for an adjustment
  // that may time out
  wire is_recalibrating = is_active && real_io_ctrl_rxRecalStatus_busy;
  logic hides_error = 0;
  always @(posedge clock)
    hides_error <= real_io_status_fatalTrainingError &&
                   (hides_error || is_recalibrating);
  assign io_status_fatalTrainingError =
      real_io_status_fatalTrainingError &&
          !(fault == "recalibration_end_unlogged" &&
            (hides_error || is_recalibrating)) ||
      fault == "adjustment_is_an_error" && is_active &&
          real_io_ctrl_rxRecalStatus_timedOut;

  // Recalibration that waited for a long time is reported as a timeout, with
  // or without a limit
  bit was_long;
  always @(posedge clock)
    if (real_io_ctrl_rxRecalStatus_busy && recalibration_clocks == 0)
      was_long <= 0;
    else if (io_ctrl_timers_handshakeTimeout == 0 &&
             recalibration_clocks > SHORT_LIMIT) begin
      was_long <= 1;
      if (fault == "long_wait_shown_as_timeout") note_strike();
    end
  assign io_ctrl_rxRecalStatus_timedOut =
      real_io_ctrl_rxRecalStatus_timedOut ||
      fault == "long_wait_shown_as_timeout" && was_long;
  assign io_status_fatalIsTimeout =
      real_io_status_fatalIsTimeout ^
      (fault == "failure_cause_wrong" && real_io_status_fatalTrainingError);
  assign io_status_sideband_sbErrorEvent =
      real_io_status_sideband_sbErrorEvent && fault != "fatal_packet_hidden" &&
          !(fault == "second_fault_hidden" && had_event) && !hides_cut &&
          !hides_early_end ||
      fault == "fault_shows_twice" && was_event || adds_event ||
      repeats_report_of_message_not_due ||
      fault == "fatal_for_adapter_route" &&
          real_io_status_sideband_sbInvalidRouteUpperSeen;

  wire [2:0] given_io_ctrl_phyInitControl =
      fault == "pause_ignored" ? 3'b000 :
      fault == "pause_elsewhere" && io_ctrl_phyInitControl != 0 ?
      3'b011 ^ io_ctrl_phyInitControl : io_ctrl_phyInitControl;
  wire [2:0] given_io_ctrl_targetWidthCode =
      fault == "target_width_ignored" ? 3'b011 : io_ctrl_targetWidthCode;
  wire given_io_ctrl_resumeTrainingPending =
      io_ctrl_resumeTrainingPending && fault != "resume_ignored" ||
      fault == "pause_ends_alone" && real_io_ctrl_trainingPaused;

  // Pause continues longer than allowed after the remote's request, or the
  // state times out shortly after it
  localparam int unsigned CLOCKS_KEPT = 3000;
  localparam int unsigned CLOCKS_TO_TIMEOUT = 100;
  int unsigned clocks_since_pause;
  bit was_paused;
  bit was_resumed;
  bit has_paused;
  always @(posedge clock) begin
    was_paused <= real_io_ctrl_trainingPaused && !reset;
    was_resumed <= io_ctrl_resumeTrainingPending;
    if (reset) has_paused <= 0;
    else if (was_paused && !real_io_ctrl_trainingPaused) begin
      has_paused <= !was_resumed;
      clocks_since_pause <= 0;
    end else clocks_since_pause <= clocks_since_pause + 1;
  end

  // Either rule may report it, depending on whether the remote or software has
  // to end the pause. In five seeds `remote_ends_pause` has to report at least
  // once
  wire keeps_pause = fault == "pause_kept_for_long" &&
                     (was_paused && !was_resumed ||
                      has_paused && clocks_since_pause < CLOCKS_KEPT);
  wire ends_time_early = fault == "pause_counts_as_time" && has_paused &&
                         clocks_since_pause == CLOCKS_TO_TIMEOUT;
  assign io_ctrl_trainingPaused = real_io_ctrl_trainingPaused || keeps_pause;

  // Retrain that timed out clears software's request a second time, after
  // software could write the next one
  localparam int unsigned SECOND_END_CLOCKS = 40;
  int unsigned clocks_since_end;
  always @(posedge clock)
    if (reset) clocks_since_end <= 0;
    else if (real_io_status_trainingTimedout)
      clocks_since_end <= 1;
    else if (clocks_since_end inside {[1:SECOND_END_CLOCKS]})
      clocks_since_end <= clocks_since_end + 1;

  // Second fault ends the repair before its Retrain has started
  wire ends_test_again = fault == "runtime_test_ended_twice" &&
                             clocks_since_end == SECOND_END_CLOCKS ||
                         fault == "repair_ends_in_training" &&
                             io_ctrl_runtimeLinkCtrlBusyBit &&
                             real_io_status_ltState == LINKINIT_STATE;
  assign io_status_clearRuntimeLinkCtrlBusyBit =
      real_io_status_clearRuntimeLinkCtrlBusyBit || ends_test_again;

  assign io_status_trainingTimedout =
      real_io_status_trainingTimedout || ends_time_early;

  // Only a point test of the local Receiver reports a relevant phase to the
  // remote, some time after the design accepted the job. The phase is in the
  // data
  logic [1:0] phase_taken;
  always @(posedge clock)
    if (real_io_ctrl_trainerStatus_jobTaken)
      phase_taken <= io_ctrl_trainerCtrl_job_bits_clockPhase;
  wire names_phase = is_named(header, SidebandMsgStartRxInitDToCPointTestReq) &&
                     awaits_data && phase_taken != 0;

  function automatic bit is_named(bit [PACKET_BITS-1:0] top,
                                  sideband_msg_e wanted);
    sideband_header_u head;
    head.bits = top;
    return sideband_message_table::get().decode(1, head.message.code,
               head.message.subcode) == wanted;
  endfunction

  // Checker may sample these in the same time step, so no clock edge, delay
  // or additional wire may precede the strike
  always @(posedge (fault == "cut_packet_made_up" && has_been_up &&
                    !real_io_status_sideband_sbPacketLostSeen)) note_strike();
  always @(posedge (fault == "full_queue_made_up" && has_been_up &&
                    !real_io_status_sideband_sbRxPriorityQueuesFullSeen))
    note_strike();
  always @(posedge ends_down_early) note_strike();
  always @(posedge is_linkinit_made_up) note_strike();
  always @(posedge (fault == "pause_counts_as_time" && has_paused &&
                    clocks_since_pause == CLOCKS_TO_TIMEOUT)) note_strike();

  // Remaining time is a status, so a wrong limit is visible as soon as a
  // state begins. If the test expects another rule, a state has to last for
  // that time
  bit is_time_left_judged;
  initial begin
    string rules;
    if ($value$plusargs("expect=%s", rules))
      is_time_left_judged = uvm_is_match("*time_remaining*", rules);
  end

  always @(posedge io_analog_sidebandLink_in_fwClock)
    if (is_deaf) note_strike();

  // Some faults change an input, or they occur where no output shows it
  // directly
  always @(posedge clock)
    if (!has_struck &&
        (is_struck_word_down ||
         fault == "stray_stall_gives_time" && has_stall &&
             clocks_in_step >= io_ctrl_trainerCtrl_timeoutCycles ||

         // Design has the wrong limit from the time of the Stall
         fault == "stall_gives_no_time" && has_stall && clocks_at_stall != 0 ||

         (fault == "state_timeout_never" || fault == "state_timeout_doubled") &&
             has_time_limit &&
             (is_time_left_judged || !has_end_been_requested &&
              clocks_in_step >= io_ctrl_trainerCtrl_timeoutCycles) ||
         fault == "width_choice_stuck" && !real_io_status_widthIsAsked &&
             real_io_status_ltState == SBINIT_STATE ||
         fault == "no_limit_is_short" && io_ctrl_timers_handshakeTimeout == 0 &&
             (clock_open_for > SHORT_LIMIT_NEAR ||
              stall_open_for > SHORT_LIMIT_NEAR ||
              exit_clocks > SHORT_LIMIT_NEAR ||
              recalibration_clocks > SHORT_LIMIT_NEAR ||
              has_end_been_requested && !has_end_answer &&
                  clocks_since_request > SHORT_LIMIT_NEAR) ||
         fault == "wait_counted_from_queue" &&
             (exit_clocks > io_ctrl_timers_handshakeTimeout >> 1 ||
              recalibration_clocks > io_ctrl_timers_handshakeTimeout >> 1 ||
              has_end_been_requested && !has_end_answer && clocks_since_request >
                  io_ctrl_timers_handshakeTimeout >> 1) ||
         real_io_status_ltState != io_status_ltState ||
         fault == "linkinit_time_halved" && is_in_linkinit &&
             clocks_in_step >= io_ctrl_trainerCtrl_timeoutCycles >> 1 ||
         fault == "linkinit_time_doubled" && is_in_linkinit &&
             clocks_in_step >= io_ctrl_trainerCtrl_timeoutCycles ||
         fault == "state_timeout_halved" && has_time_limit && !has_end_been_requested &&
             clocks_in_step >= io_ctrl_trainerCtrl_timeoutCycles >> 1 ||
         fault == "state_timeout_early" && has_time_limit && !has_end_been_requested &&
             clocks_in_step >= shortened(io_ctrl_trainerCtrl_timeoutCycles) ||
         fault == "recalibration_wait_short" && recalibration_clocks >=
             shortened(io_ctrl_timers_handshakeTimeout) ||
         fault == "recalibration_wait_long" &&
             recalibration_clocks >= io_ctrl_timers_handshakeTimeout ||
         (fault == "exit_timeout_never" || fault == "exit_timeout_early") &&
             exit_clocks > io_ctrl_timers_handshakeTimeout >> 1 ||
         fault == "end_timeout_halved" && waits_for_end &&
             clocks_since_request + SEND_CLOCKS >=
             io_ctrl_timers_handshakeTimeout >> 1 ||
         fault == "end_timeout_doubled" && waits_for_end &&
             clocks_since_request >= io_ctrl_timers_handshakeTimeout ||
         given_reset != reset ||
         given_io_ctrl_runtimeRequestForRepair !=
             io_ctrl_runtimeRequestForRepair ||
         given_io_ctrl_injectStuckAt != io_ctrl_injectStuckAt &&
             io_ctrl_runtimeLinkCtrlBusyBit ||
         given_io_ctrl_runtimeLinkCtrlBusyBit !=
             io_ctrl_runtimeLinkCtrlBusyBit ||
         given_io_ctrl_runtimeLaneRepairId != io_ctrl_runtimeLaneRepairId &&
             io_ctrl_runtimeLinkCtrlBusyBit ||
         spoils_request && !corrects_parity_bit(io_analog_sidebandLink_in_bits) &&
             !parity_update_pending ||
         given_io_rdi_lpStateReq != io_rdi_lpStateReq && !is_first_request ||
         given_io_rdi_lpLinkError != io_rdi_lpLinkError ||
         given_io_ctrl_swStartLinkTraining != io_ctrl_swStartLinkTraining ||
         has_extra_error &&
             (mainband_pkg::counted_errors::is_each_lane_full ||
              mainband_pkg::counted_errors::is_full_on_lane(ERROR_LANE) ||
              mainband_pkg::counted_errors::full_sum_lanes[ERROR_LANE]) ||
         fault == "mask_ignored" &&
             (mainband_pkg::counted_errors::is_masked_lane_above_threshold ||
              mainband_pkg::counted_errors::is_masked_lane_constant) ||
         given_io_ctrl_trainerCtrl_swJobsEn != io_ctrl_trainerCtrl_swJobsEn ||
         given_io_ctrl_trainerCtrl_fail != io_ctrl_trainerCtrl_fail ||
         given_io_hwTuner_fail != io_hwTuner_fail ||
         given_io_ctrl_trainerCtrl_abort != io_ctrl_trainerCtrl_abort &&
             has_job_to_drop ||
         is_step_held ||
         real_io_status_ltState == TRAINERROR_STATE_CODE &&
             given_io_ctrl_retryTrainingAmt != io_ctrl_retryTrainingAmt ||
         given_io_ctrl_trainerCtrl_finish != io_ctrl_trainerCtrl_finish &&
             fault != "abort_is_finish" ||
         fault == "linkerror_kept" && keeps_acknowledge ||
         fault == "job_phase_ignored" && names_phase ||
         (fault == "pause_ignored" || fault == "pause_elsewhere") &&
             io_ctrl_phyInitControl != 0 &&
             local_request inside {SidebandMsgMbInitParamConfigurationReq,
                                 SidebandMsgMbTrainValVrefStartReq} ||
         (fault == "pause_ends_alone" || fault == "pause_elsewhere") &&
             real_io_ctrl_trainingPaused ||
         fault == "resume_ignored" && io_ctrl_resumeTrainingPending ||
         fault == "job_kind_flipped" && is_training &&
             (real_io_ctrl_trainerStatus_jobTaken ||
              real_io_hwTuner_job_ready && io_hwTuner_job_valid) ||
         fault == "postamble_setting_ignored" && is_cut_postamble ||
         fault == "low_park_ignored" && io_ctrl_txClkParkLow && is_active &&
             is_parked_word && sent_clock_p != 0 ||
         io_ctrl_trainerCtrl_autoFinishEn &&
             given_io_ctrl_trainerCtrl_finishWatermark !=
                 io_ctrl_trainerCtrl_finishWatermark ||
         (fault == "timers_keep_first_value" || fault == "timers_swapped" ||
          fault == "timers_narrow") &&
             (given_io_ctrl_timers_handshakeTimeout !=
                  io_ctrl_timers_handshakeTimeout ||
              given_io_ctrl_trainerCtrl_timeoutCycles !=
                  io_ctrl_trainerCtrl_timeoutCycles) ||
         given_io_ctrl_timers_resetMin != io_ctrl_timers_resetMin ||
         given_io_ctrl_timers_linkErrorMin != io_ctrl_timers_linkErrorMin))
      note_strike();

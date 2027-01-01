// Injects one fault that the check under test has to report. Compiled in only
// for the fault runs. The faults act on the wires between the dies, the ports
// of die A, its change of rate and the path from the far die's registers to the
// mailbox, or replace software with a version that contains a mistake. They
// never change a checker.
`timescale 1ps/100fs

// Outputs of die A's Adapter for its stalls
`define FAULT_A_ADAPTER \
  tb.dut_a.u_die.ucie.controller.ucieDigital_d2dAdapter

module fault_injector;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import link_agent_pkg::*;
  import fdi_agent_pkg::*;
  import ucie_reg_pkg::*;
  import ucie_env_pkg::*;
  import ucie_seq_pkg::*;
  `include "misplaced_phase_line.svh"
  `include "known_sender_packet.svh"

  `define FAULT_FAR_TARGET(SIGNAL) \
    tb.dut_b.u_die.ucie.controller.ucieDigital_d2dAdapter.\
io_regs_sidebandRegTarget_``SIGNAL

  `define FAULT_A_DIE tb.dut_a.u_die.ucie

  // For faults in the rate change of die A
  `define FAULT_A_LTSM \
    tb.dut_a.u_die.ucie.controller.ucieDigital_logicalPhy.ltsm
  `define FAULT_A_RATE `FAULT_A_LTSM.rateRequester
  `define FAULT_A_PORT tb.dut_a.u_die.ucie.u_phy_port.pins
  `define FAULT_B_PORT tb.dut_b.u_die.ucie.u_phy_port.pins
  `define FAULT_A_CONTROLLER tb.dut_a.u_die.ucie.controller
  `define FAULT_B_CONTROLLER tb.dut_b.u_die.ucie.controller
  `define FAULT_A_WORDS tb.dut_a.u_die.ucie.u_words.pins

  // L1 and L2 on RDI, and the start of a point test and an eye sweep
  localparam logic [15:0] PM_REQUESTS [2] = '{16'h0104, 16'h0108};
  localparam logic [15:0] TEST_STARTS [2] = '{16'h8507, 16'h850A};

  // Every fault that counts UI is used in a run at 4 GT/s
  localparam realtime UI      = 250ps;
  localparam int      WORD_UI = 32;

  // Shorter than the shortest gap that the link monitor counts as a park
  localparam realtime HIGH_LOOK = 1.25 * UI;

  // Longer than the low phase of the clock after a high park
  localparam realtime LOW_LOOK  = 10 * UI;
  localparam realtime LOOK_STEP = UI / 16;

  // Receiver treats the clock as stopped after this time
  localparam realtime LONG_REST = 120ns;

  // About five points of a sweep in which ten make one UI
  localparam realtime NARROW_EYE       = 20us;
  localparam real     WIDE_APERTURE_PS = 6.0;
  localparam int      SB_BIT           = 10;
  localparam realtime SB_IDLE          = 5ns;

  // Number of answers of one kind to corrupt, slightly more than the software
  // reads before its timeout
  localparam int BUSY_READS   = 66000;
  localparam int CODE_READS   = 33000;
  localparam int RESULT_READS = 4200;
  localparam int CODE_TOP     = 143;

  // Number of reads of the recalibration status, enough for one recalibration
  // from start to end
  localparam int STATUS_READS = 200;

  // Number of reads of the start bit around the first start after a link
  localparam int START_READS  = 8;

  // At least the number of such reads in the run
  localparam int BW_READS     = 1000000;

  // Clock counts as idle once this many UI had no edge
  localparam int      REST_UI        = 5;
  localparam int      COUNTED_BURSTS = 50;
  localparam realtime TRACK_IS_ON    = 300ns;
  localparam realtime NO_TRACK       = 20us;

  // From the end of a header into its data, and to the end of the data
  localparam realtime HALF_DATA    = 80ns;
  localparam realtime REST_OF_DATA = 50ns;
  localparam realtime SB_OUTAGE    = 5us;

  // Longer than the wait of a message in the queue, and shorter than a retrain
  localparam realtime IN_RETRAIN  = 1us;

  // Long enough for several accesses of the remote
  localparam realtime FAR_TIME    = 5us;

  // More reads than software makes of the word before it writes it
  localparam int ALL_READS = 1000;
  localparam int OWN_READS = 64;

  // Settings of the test of broken trainings, in cycles, and two wrong
  // times
  localparam int STATE_CYCLES = 16000;
  localparam int LONG_CYCLES  = 64000;
  localparam int BRIEF_CYCLES = 4000;

  // Setting of the test of the wait for ACTIVE, in cycles
  localparam int SHORT_TIMEOUT = 4000;

  // Number of requests that the testbench still has to send when an answer is
  // lost
  localparam int LOST_BEHIND = 8;
  localparam string SPEED_DONE = "MBTRAIN.LINKSPEED done resp";

  localparam logic [15:0] IDLE_REQUEST = 16'hB504;
  localparam logic [15:0] IDLE_DONE    = 16'hBA04;

  // Longer than the wait of an answer in the sideband queue
  localparam realtime LATE_ANSWER = 2us;

  // Header follows the last packet after at least this time, and its data
  // sooner
  localparam realtime BEHIND_DATA    = 100ns;
  localparam realtime REST_OF_HEADER = 80ns;

  // Time for both dies to leave Active and for the checkers to finish
  localparam realtime SETTLE = 5us;

  string                 fault = "none";
  ucie_virtual_sequencer vsequencer;
  realtime               t_clock;
  realtime               t_valid;

  localparam int READS_FLIPPED = 32;

  // Number of groups of 8 UI, which are eight words
  localparam int GROUPS_FLIPPED = 32;

  // Long enough for each side to sample the stall
  localparam int STALL_CYCLES = 20;
  localparam int WORDS_BETWEEN = 2;

  // Forced value of a port, which has to remain valid after the task has
  // ended
  uvm_reg_data_t         held_data;

  // Wider than any source ID of the bus, whose width isn't available here
  logic [31:0] held_source;
  logic        held_clock;
  logic [3:0]  held_state;
  logic [4:0]  held_pins;

  // Die A's clock or Track, on the wire or at the point where the checker
  // observes the PHY taking it
  typedef enum int {CalPlaceClockWire, CalPlaceTrackWire, CalPlaceClockWord,
      CalPlaceTrackWord} cal_place_e;
  logic [31:0] held_word;

  always @(tb.a_link.tx_clk_p) t_clock = $realtime;
  always @(posedge tb.a_link.tx_valid) t_valid = $realtime;

  initial begin
    void'($value$plusargs("FAULT=%s", fault));
    if ($test$plusargs("no_fault")) fault = "none";
    while (vsequencer == null) begin
      #(1ns);
      void'($cast(vsequencer,
                  uvm_root::get().find("uvm_test_top.env.vsequencer")));
    end
    plant();
  end

  // "end" faults are injected only once the test is over, to show that all
  // checkers are enabled again
  task automatic plant();
    if ($test$plusargs("AT_THE_END")) wait (vsequencer.last_words);
    case (fault)
      "switch_left":     switch_left();
      "end_all_wrong":   end_all_wrong();
      "end_down":        end_down();
      "end_disturbed":   end_disturbed();
      "header_cut":      header_cut();
      "runs_on_behind_cut": runs_on_behind_cut();
      "lets_go_behind_cut": lets_go_behind_cut();
      "none":            ;
      "message_changes": message_changes();
      "message_extra":   message_extra();
      "message_waits":   message_waits();
      "lane_breaks":     lane_breaks();
      "field_lies":      field_lies();
      "pins_show":       pins_show();
      "enable_pulses":   enable_pulses();
      "request_given_up": request_given_up();
      "asks_twice":      asks_twice();
      "words_slowed":    words_slowed();
      "sideband_moves":  sideband_moves();
      "sideband_dead":   sideband_dead();
      "message_swapped": message_swapped();
      "registers_wait":  registers_wait();
      "words_stop":      words_stop();
      "words_refused":   words_refused();
      "traffic_never_resumes": traffic_never_resumes();
      "extra_lost":      extra_lost();
      "message_lost":    message_lost();
      "sideband_late":   sideband_late();
      "write_changes":   write_changes();
      "state_hidden":    state_hidden();
      "one_phase":       one_phase();
      "move_too_long":   move_too_long();
      "track_inverted":  track_inverted();
      "late_failure_untold": late_failure_untold();
      "found_in_pattern": found_in_pattern();
      "pmnak_on_fdi":    fdi_shows(FdiStatePmnak);
      "l1_on_fdi":       fdi_shows(FdiStateL1);
      "rate_req_dropped": rate_request_breaks(0);
      "rate_req_too_soon": rate_request_breaks(1);
      "word_unknown":    word_unknown();
      "word_from_nowhere": word_from_nowhere();
      "answer_from_nowhere": answer_from_nowhere();
      "track_dead":      track_dead();
      "repeat_changed":  repeat_changed();
      "stretch_left_out": stretch_left_out();
      "clock_stops":     clock_stops();
      "clock_stops_in_training": clock_stops_in_training();
      "clock_stops_again": clock_stops_again();
      "stops_too_late":   stops_too_late();
      "stage_in_tx":      stage_in_tx();
      "rdi_too_early":    rdi_too_early();
      "rdi_alone":        rdi_alone();
      "message_unheard":  message_unheard();
      "message_once":     message_once();
      "stage_in_rx":      stage_in_rx();
      "stops_too_long":   stops_too_long();
      "clock_starts_late": clock_starts_late();
      "clock_wakes_late": clock_wakes_late();
      "rests_high":      rests_high();
      "n_rests_low":     n_rests_low();
      "rests_high_at_end": rests_high_at_end();
      "cal_clock_late":  cal_late(CalPlaceClockWire);
      "cal_track_late":  cal_late(CalPlaceTrackWire);
      "cal_clock_goes_on": cal_goes_on(CalPlaceClockWire);
      "cal_track_goes_on": cal_goes_on(CalPlaceTrackWire);
      "cal_clock_late_in":  cal_late(CalPlaceClockWord);
      "cal_track_late_in":  cal_late(CalPlaceTrackWord);
      "cal_clock_goes_on_in": cal_goes_on(CalPlaceClockWord);
      "cal_track_goes_on_in": cal_goes_on(CalPlaceTrackWord);
      "clock_in_reset":  clock_in_reset();
      "long_lead_in":    long_lead_in();
      "short_postamble": short_postamble();
      "gappy_short_postamble": gappy_short_postamble();
      "n_not_opposite":  n_not_opposite();
      "low_park_twice":  low_park_twice();
      "part_group_park": part_group_park(1'b0);
      "part_group_high": part_group_park(1'b1);
      "never_gated":     never_gated();
      "track_in_test":   track_in_test();
      "data_in_valid_test": data_in_valid_test();
      "sb_bit_flipped":  sb_bit(1'b0);
      "sb_bit_unknown":  sb_bit(1'b1);
      "valid_let_go":    valid_let_go();
      "lets_go_unanswered": lets_go_unanswered();
      "valid_in_selfcal": valid_in_selfcal();
      "clock_pulse_cut": clock_pulse_cut();
      "valid_dead":      valid_dead();
      "valid_dead_in_sweep": valid_dead_in(LtsmStateDataTrainCenter1);
      "valid_dead_in_vref": valid_dead_in(LtsmStateValVref);
      "valid_dead_at_speed": valid_dead_in(LtsmStateLinkSpeed);
      "never_a_link":    forever valid_dead_in(LtsmStateLinkSpeed);
      "narrow_eye":      narrow_eye();
      "wide_aperture":   wide_aperture();
      "valid_not_cut":   valid_not_cut();
      "data_bit_flipped": data_bit_flipped();
      "answers_swapped": answers_swapped();
      "read_bit_flipped": read_bit_flipped();
      "answer_denied":   answer_denied();
      "answer_twice":    answer_twice();
      "source_reused":   source_reused();
      "request_twice":   request_twice();
      "memory_stuck":    memory_stuck();
      "answer_held":     answer_held();
      "request_held":    request_held();
      "last_answer_lost": last_answer_lost();
      "words_never_end": words_never_end();
      "read_refused":    register_refused(1'b1);
      "write_refused":   register_refused(1'b0);
      "track_wrong":     track_wrong();
      "track_never_starts": track_never_starts();
      "data_cut":        data_cut();
      "track_never_stops": track_never_stops();
      "clock_stops_in_recal": clock_stops_in_recal();
      "done_request_lost": done_request_lost();
      "recal_enabled":   recal_enabled();
      "recal_start_lost": recal_start_lost();
      "recal_timed_out": recal_timed_out();
      "adjust_unanswered": adjust_unanswered();
      "change_lost":     change_lost();
      "clock_misplaced": clock_misplaced();
      "clock_busy":      clock_busy();
      "pll_moves":       pll_moves();
      "result_missing":  result_missing();
      "retrain_ignored": retrain_ignored();
      "driven_early":    driven_early();
      "track_after_recal": track_after_recal();
      "pm_answer_lost":  pm_answer_lost();
      "pm_granted":      pm_granted();
      "rdi_pm_granted":  rdi_pm_granted();
      "rdi_wish_late":   rdi_wish_late();
      "second_request":  second_request();
      "late_job_runs":   late_job_runs();
      "eye_told_wrong":  eye_told_wrong();
      "sweep_over_early": sweep_over_early();
      "remote_error_lost": remote_error_lost();
      "target_tied_off": target_tied_off();
      "refusal_hidden":  refusal_hidden();
      "refusal_turned":  refusal_turned();
      "far_read_wrong":  far_read_wrong();
      "bw_change_told":  bw_changed_wrong(1);
      "bw_change_lost":  bw_changed_wrong(0);
      "far_word_changed": far_word_changed();
      "completion_bit_flipped": completion_bit_flipped();
      "header_log_wrong":
        spoil_reads("header_log1_hi", 1, 64'h1, '0, 0);
      "sideband_fault_shown":
        spoil_reads("sb_fault_route_adapter", 1, 64'h20, '0, 0);
      "start_bit_lost":  start_bit_lost();
      "raw_format_lost": raw_format_lost();
      "present_when_down": present_when_down();
      "present_too_soon": present_too_soon();
      "phase_asked_for": phase_asked_for();
      "remote_is_own":   remote_is_own();
      "poison_lost":     poison_lost();
      "sender_known":    sender_known();
      "answer_lost":     answer_lost();
      "clock_noise_in_check": word_noise(CalPlaceClockWord, LtsmStateRepairClk, 1);
      "clock_noise_behind":   word_noise(CalPlaceClockWord, LtsmStateRepairClk, 0);
      "track_noise_in_check": word_noise(CalPlaceTrackWord, LtsmStateRepairClk, 1);
      "track_noise_behind":   word_noise(CalPlaceTrackWord, LtsmStateRepairClk, 0);
      "stall_in_reset":  stall_in_reset();
      "down_too_early":  down_too_early();
      "offer_taken":     offer_taken();
      "late_error_lost": late_error_lost();
      "abort_lost":      control_lost("train_ctrl_abort");
      "give_up_lost":    control_lost("train_ctrl_fail");
      "old_result":      old_result();
      "param_answer_wrong": param_answer_wrong();
      "reserved_counts": reserved_counts();
      "offer_not_logged":
        spoil_reads("uncorr_err_status", ALL_READS, '0, 64'h20, 0);
      "stall_in_retrain": stall_in_retrain();
      "own_word_wrong":
        spoil_reads("ts2_idle_count_m0", OWN_READS, 64'h1, '0, 0);
      "message_out_of_turn": message_out_of_turn();
      "active_in_retrain": active_in_retrain();
      "wait_too_long":   wait_too_long();
      "retrain_survives": retrain_survives();
      "word_bit_flipped": word_bit_flipped();
      "word_dropped":    word_dropped();
      "pause_spoils_word": pause_spoils_word();
      "lanes_misnamed":  lanes_misnamed();
      "unused_lane_on":  unused_lane_on();
      "lane_map_wrong":
        spoil_reads("current_lane_map_lo_m0", 1, '0, 64'h1, 0);
      "tx_map_shown":    tx_map_shown();
      "map_not_kept":    map_not_kept();
      "map_widened":     map_widened();
      "trains_too_long": wrong_state_time(LONG_CYCLES);
      "gives_up_early":  wrong_state_time(BRIEF_CYCLES);
      "rate_early":      rate_early();
      "rate_moved":      rate_moved();
      "switch_ignored":  switch_ignored();
      "stays_fast":      stays_fast();
      "switch_dropped":  switch_dropped();
      "no_request":      no_request();
      "group_lost":      group_lost();
      "rdi_error_lost", "fdi_error_lost", "word_behind_error",
      "error_in_retrain", "error_unanswered", "error_on_both",
      "retrain_unstalled", "word_behind_lost",
      "error_in_active", "gate_opens_in_change", "reset_comes_late",
      "frame_stays_good": data_error(fault);
      "internal_error_hidden": internal_error_hidden();
      "waits_too_short": waits_too_short();
      "burst_lost":      burst_lost();
      "clock_rests_late": clock_rests_late();
      "burst_spoiled":   burst_spoiled();
      "round_spoiled": round_spoiled();
      "round_own_wrong": round_own_wrong();
      "round_unanswered": round_unanswered();
      "own_bit_wrong":   own_bit_wrong();
      "pattern_wrong":   pattern_wrong();
      "word_kept_back":  word_at_engine(1'b0);
      "lone_word_lost":  lone_word_lost();
      "fdi_word_lost":   fdi_word_lost();
      "drop_alone":      drop_alone();
      "loss_spread":     loss_spread();
      "word_spoiled_in_try": word_spoiled_in_try();
      "taken_word_lost": taken_word_lost();
      "stall_cuts_words": stall_cuts_words();
      "first_word_lost": first_word_lost();
      "word_repeated":   word_at_engine(1'b1);
      "groups_missing":  groups_missing();
      "bits_missing":    bits_missing();
      "clock_stops_soon": clock_stops_soon();
      "rounds_lost":     rounds_lost();
      "mine_lanes_down": mine_lanes_down();
      "mine_lanes_free": mine_lanes_free();
      "mine_data_high":  mine_data_high();
      "mine_val_short":  mine_short(LtsmStateRepairVal, 64);
      "mine_rev_short":  mine_short(LtsmStateReversalMb, 64);
      "mine_clk_short":  mine_clk_short();
      "mine_sb_gap":     mine_sb_gap();
      "mine_short_reset":
        mine_time("handshake_timeout_cycles", "reset_min_cycles", 1);
      "mine_short_error":
        mine_time("link_error_min_cycles", "link_error_min_cycles", 1);
      "mine_no_timeout": mine_no_timeout();
      "mine_no_answer":  mine_no_answer();
      "mine_frame_low":  mine_frame(1);
      "mine_frame_high": mine_frame(5);
      "mine_lane_lost":  begin tb.a_link.broken = 16'h8000; note(); end
      "mine_parity_active": mine_parity();
      "mine_long_post":
        mine_time("remote_rx_terminated", "remote_rx_postamble_words", 6);
      "valid_stays_on":  valid_stays_on();
      "clock_runs_on":   clock_runs_on();
      "init_cycle_lost": init_cycle_lost();
      "init_rest_high":  init_rest_high();
      "init_frame_short": init_frame_short();
      "init_clock_stops": init_clock_stops();
      "lane_number_wrong": lane_number_wrong();
      "repair_lets_go":  repair_lets_go();
      "repair_stays_on": repair_stays_on();
      "width_set_late":  width_set_late();
      "width_set_wrong": width_set_wrong();
      "sb_bit_late":     sb_bit_late();
      "sb_rests_high":   sb_rests_high();
      "width_code_wrong": width_code_wrong();
      "mine_high_linkinit": mine_high_in(LtsmStateLinkInit);
      "mine_track_high": mine_track_high();
      "pattern_pauses":  pattern_pauses();
      "found_too_late":  found_too_late();
      "moves_after_end": moves_after_end();
      "answer_unasked":  answer_unasked();
      "early_answer_wrong": early_answer_wrong();
      "early_answer_never": early_answer_never();
      "answer_to_broken":   answer_to_bad(1);
      "answer_to_misrouted": answer_to_bad(0);
      "first_message_early": first_message_early();
      "summary_wrong":   summary_wrong();

      // Die trains once where software set one more try, or its training
      // runs far longer than the setting
      "try_lost":      spoil_write(tries_address(), '0, '1, 1);
      "tries_go_on":   spoil_write(tries_address(), 'h3FF, '0, '0);
      "phy_flag_wrong": begin
        wait_link_error();
        spoil_reads("err_log1_state_nm3_m0", 1, 64'h800, '0, 0);
      end
      default: `uvm_fatal("planted_fault", {"no fault is called ", fault})
    endcase
  endtask

  function automatic void note();
    run_outcome::fault_is_in = 1;
    `uvm_info("fault_injected", {fault, " struck"}, UVM_LOW)
  endfunction

  // Helpers that wait for the time of a fault

  task automatic wait_requests(int count);
    repeat (count)
      @(posedge tb.a_clocks.clk_chip iff
        tb.a_req.a_valid === 1'b1 && tb.a_req.a_ready === 1'b1);
  endtask

  // Returns early in the next park of die A's clock at this level. For a high
  // park it returns before the link monitor counts it as one.
  task automatic wait_park(logic level);
    realtime look = level ? HIGH_LOOK : LOW_LOOK;
    @(tb.a_link.tx_clk_p);
    while ($realtime < t_clock + look || tb.a_link.tx_clk_p !== level)
      #(LOOK_STEP);
  endtask

  // Ahead of its first reset a die may show any state, as its registers start
  // at random. A fault that accepted such a state would be injected while no
  // check is active.
  function automatic bit rdi_shows(int die, logic [3:0] state);
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[die];
    return phy_log_vif.reset === 1'b0 && phy_log_vif.rdi_state === state;
  endfunction

  // Wait statement isn't sensitive to signals inside a function
  task automatic wait_link_error();
    while (!rdi_shows(0, FdiStateLinkError) && !rdi_shows(1, FdiStateLinkError))
      #(1ns);
  endtask

  function automatic bit phy_shows(int die, ltsm_state_e state);
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[die];
    return phy_log_vif.reset === 1'b0 && phy_log_vif.ltsm_state === state;
  endfunction

  task automatic wait_state(ltsm_state_e state);
    while (vsequencer.cfg.log[0].state() != state) #(1ns);
  endtask

  // Returns halfway through a cycle in which the port shows an answer
  task automatic wait_answer();
    @(negedge tb.a_clocks.clk_chip iff tb.a_req.d_valid === 1'b1);
  endtask

  task automatic next_cycle();
    @(posedge tb.a_clocks.clk_chip);
    #(1ps);
  endtask

  // Returns when one die sends its pattern after a first link, and the other
  // one has been silent for the given time. The log has no message for this
  // case.
  localparam realtime SB_SILENT = 5us;
  realtime sb_edge [2];
  always @(posedge tb.a_link.tx_sb_clk) sb_edge[0] = $realtime;
  always @(posedge tb.b_link.tx_sb_clk) sb_edge[1] = $realtime;

  task automatic wait_for_lone(realtime silent, output int lone);
    do begin
      #(100ns);
      lone = sb_edge[1] > sb_edge[0];
    end while (vsequencer.cfg.log[0].visits(LtsmStateActive) == 0 ||
               $realtime - sb_edge[lone] > SB_SILENT ||
               $realtime - sb_edge[1 - lone] < silent);
  endtask

  `include "general_faults.svh"
  `include "data_error_faults.svh"

  // Faults of pins that the general faults don't cover

  // Die A shows a state on FDI, in a link without a PM request
  task automatic fdi_shows(fdi_state_e state);
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[0];
    wait_state(LtsmStateActive);
    #(FAR_TIME);
    @(negedge phy_log_vif.clock);
    held_state = state;
    force `FAULT_A_ADAPTER.io_fdi_plStateSts = held_state;
    note();
    repeat (STALL_CYCLES) @(negedge phy_log_vif.clock);
    release `FAULT_A_ADAPTER.io_fdi_plStateSts;
  endtask

  // Die A withdraws its request for a rate before the PHY has answered it, or
  // requests again while the last answer is still high
  task automatic rate_request_breaks(bit behind_answer);
    if (behind_answer) @(posedge `FAULT_A_PORT.rate_ack);
    else begin
      // One clock edge has to sample the request before it falls
      @(posedge `FAULT_A_PORT.rate_req);
      @(posedge `FAULT_A_PORT.clock);
    end
    @(negedge `FAULT_A_PORT.clock);
    if (!behind_answer && `FAULT_A_PORT.rate_ack === 1'b1)
      `uvm_error("planted_fault", "the PHY answers too soon for this fault")
    force `FAULT_A_CONTROLLER.io_phyFacingIo_phy_freqReq = 1'b0;
    note();
    @(negedge `FAULT_A_PORT.clock);
    release `FAULT_A_CONTROLLER.io_phyFacingIo_phy_freqReq;
    if (behind_answer) begin
      force `FAULT_A_CONTROLLER.io_phyFacingIo_phy_freqReq = 1'b1;
      @(negedge `FAULT_A_PORT.clock);
      release `FAULT_A_CONTROLLER.io_phyFacingIo_phy_freqReq;
    end
  endtask

  // One word that die A delivers has an unknown bit
  task automatic word_unknown();
    @(negedge `FAULT_A_WORDS.rx_clock iff
      `FAULT_A_WORDS.driving && `FAULT_A_WORDS.rx_valid === 1'b1);
    force `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandRx_bits_data[0] = 1'bx;
    note();
    @(negedge `FAULT_A_WORDS.rx_clock);
    release `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandRx_bits_data[0];
  endtask

  // Die A delivers a word that was never sent
  task automatic word_from_nowhere();
    @(negedge `FAULT_A_WORDS.rx_clock iff
      `FAULT_A_WORDS.driving && `FAULT_A_WORDS.rx_valid !== 1'b1);
    force `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandRx_valid = 1'b1;
    note();
    @(negedge `FAULT_A_WORDS.rx_clock);
    release `FAULT_A_CONTROLLER.io_chipFacingIo_mainbandRx_valid;
  endtask

  // Die A receives an answer to its first request before the remote's memory
  // has answered
  task automatic answer_from_nowhere();
    wait_requests(1);
    held_source = tb.a_req.a_source;
    @(negedge tb.a_clocks.clk_chip);
    force tb.dut_a.u_die.req_0_d_bits_source = held_source;
    force tb.dut_a.u_die.req_0_d_valid  = 1'b1;
    note();
    @(negedge tb.a_clocks.clk_chip);
    release tb.dut_a.u_die.req_0_d_valid;
    release tb.dut_a.u_die.req_0_d_bits_source;
  endtask

  // Track arrives at the remote with the wrong level throughout a recalibration
  task automatic track_dead();
    wait_state(LtsmStateActive);
    force tb.a_link.rx_track = ~tb.a_link.tx_track;
    note();
    @(posedge tb.a_link.tx_track);
    #(FAR_TIME);
    release tb.a_link.rx_track;
  endtask

  // Die without a remote skips one whole stretch of its pattern
  task automatic stretch_left_out();
    localparam realtime ALONE   = 300us;
    localparam realtime STRETCH = 1050us;
    int                 lone;
    wait_for_lone(ALONE, lone);
    while ($realtime - sb_edge[lone] < SB_SILENT) #(100ns);
    if (lone == 0) force tb.a_link.rx_sb_clk = 1'b0;
    else force tb.b_link.rx_sb_clk = 1'b0;
    note();
    @(sb_edge[lone]);
    #(STRETCH);
    release tb.a_link.rx_sb_clk;
    release tb.b_link.rx_sb_clk;
  endtask

  // Faults of the forwarded clock from die A

  task automatic clock_stops();
    wait_requests(WORD_UI);

    // Both ends are in a low phase, so that the stop creates no short pulse
    @(negedge tb.a_link.rx_clk_p);
    force tb.a_link.rx_clk_p = 1'b0;
    note();
    #((WORD_UI + 1) / 2.0 * UI);
    release tb.a_link.rx_clk_p;
  endtask

  // Clock stops between two changes of the phase, where no stop is allowed
  task automatic clock_stops_in_training();
    train_log log = vsequencer.cfg.log[0];
    wait_state(LtsmStateDataTrainCenter1);
    #(3us);
    while (log.clock_moved_at($realtime)) #(1ns);
    force tb.a_link.rx_clk_p = 1'b0;
    note();
    #(WORD_UI / 2 * UI);
    release tb.a_link.rx_clk_p;
  endtask

  // Clock stops again directly after the stop for a phase write, while
  // software still polls for the end of the phase change
  task automatic clock_stops_again();
    localparam realtime STOPPED = 40ns;
    train_log log = vsequencer.cfg.log[0];
    wait_state(LtsmStateDataTrainCenter1);
    while (!log.clock_moved_at($realtime) || $realtime - t_clock < STOPPED)
      #(1ns);
    @(tb.a_link.tx_clk_p);
    #(WORD_UI * UI);
    force tb.a_link.rx_clk_p = 1'b0;
    note();
    #(WORD_UI / 2 * UI);
    release tb.a_link.rx_clk_p;
  endtask

  // Clock continues where a phase write stops it, and stops three chip
  // clocks after the latest time that the check allows. It restarts before that
  // stop becomes a long one.
  task automatic stops_too_late();
    localparam realtime BACK_BY = 125ns;
    localparam int      LATE    = 3;
    phase_write_log     log     = vsequencer.m_clk_checker[0].phase_writes;
    uvm_reg_addr_t  target =
      vsequencer.regs[0].word("clkPhaseSel").get_address();
    realtime        wrote;
    wait_state(LtsmStateDataTrainCenter1);
    @(posedge tb.a_clocks.clk_chip iff
      tb.a_reg.a_valid === 1'b1 && tb.a_reg.a_ready === 1'b1 &&
      tb.a_reg.a_opcode === 0 && tb.a_reg.a_address === target);
    wrote = $realtime;
    while ($realtime - t_clock < 1.1 * UI) #(10ps);
    held_clock = tb.a_link.tx_clk_p;
    force tb.a_link.tx_clk_p = held_clock;
    force tb.a_link.tx_clk_n = ~held_clock;
    while ($realtime < wrote + log.latest_stop() + LATE * log.chip_clock())
    begin
      held_clock = ~held_clock;
      #(UI);
    end
    note();
    #(wrote + BACK_BY - $realtime);
    release tb.a_link.tx_clk_p;
    release tb.a_link.tx_clk_n;
  endtask

  // RDI of die A shows Active as soon as the die is in LINKINIT, before it has
  // sent its answer
  task automatic rdi_too_early();
    localparam logic [15:0] ANSWER      = 16'h0201;
    virtual phy_log_if      phy_log_vif = vsequencer.cfg.phy_log_vif[0];
    logic [63:0]            care        = sb_packet::message_bits();
    logic [63:0]            match       = sb_packet::match_message(sb_packet::OP_MSG,
                                                        ANSWER);
    wait_state(LtsmStateLinkSpeed);
    while (phy_log_vif.ltsm_state != 5'(LtsmStateLinkInit)) next_cycle();
    force `FAULT_A_DIE.controller.ucieDigital_logicalPhy.io_rdi_plStateSts =
      FdiStateActive;
    note();
    do @(tb.a_link.tx_packets);
    while ((tb.a_link.tx_header & care) != (match & care));
    release `FAULT_A_DIE.controller.ucieDigital_logicalPhy.io_rdi_plStateSts;
  endtask

  // Answer of die B for Active is lost, and RDI of die A shows Active once
  // its own answer is sent
  task automatic rdi_alone();
    localparam logic [15:0] ANSWER = 16'h0201;
    localparam int          CLOCKS = 100;
    logic [63:0]            care   = sb_packet::message_bits();
    logic [63:0]            match  = sb_packet::match_message(sb_packet::OP_MSG, ANSWER);
    wait_state(LtsmStateLinkSpeed);
    tb.b_link.drop_packets(match, care);
    do @(tb.a_link.tx_packets);
    while ((tb.a_link.tx_header & care) != (match & care));
    repeat (2) next_cycle();
    force `FAULT_A_DIE.controller.ucieDigital_logicalPhy.io_rdi_plStateSts =
      FdiStateActive;
    note();
    repeat (CLOCKS) next_cycle();
    release `FAULT_A_DIE.controller.ucieDigital_logicalPhy.io_rdi_plStateSts;
  endtask

  // Testbench holds back the SBINIT Out of Reset messages of both dies, so
  // both repeat them. Die A then doesn't accept the first ones of die B.
  task automatic message_unheard();
    localparam int UNHEARD = 4;
    hold_out_of_reset();
    force tb.dut_a.u_die.io_phy_sbRxClk = 1'b0;
    note();
    tb.b_link.release_packets();
    repeat (UNHEARD) begin
      repeat (64) @(negedge tb.b_link.rx_sb_clk);
      #(5ns);
    end
    release tb.dut_a.u_die.io_phy_sbRxClk;
    tb.a_link.release_packets();
  endtask

  // Die A sends its message once and then stays silent, long before it receives
  // the other one
  task automatic message_once();
    hold_out_of_reset();
    #(20ns);
    while (tb.a_link.tx_sb_clk !== 1'b0) #(1ns);
    force tb.a_link.tx_sb_clk = 1'b0;
    note();
    #(1us);
    tb.b_link.release_packets();
    #(1us);
    release tb.a_link.tx_sb_clk;
    tb.a_link.release_packets();
  endtask

  task automatic hold_out_of_reset();
    logic [63:0] care  = sb_packet::message_bits();
    logic [63:0] match = sb_packet::match_message(sb_packet::OP_MSG, 16'h9100);
    tb.a_link.hold_packets(match, care);
    tb.b_link.hold_packets(match, care);
    wait (tb.a_link.sb_stopped && tb.b_link.sb_stopped);
  endtask

  // One additional register in the path of a word, between die A's controller
  // and its PHY, from the end of the training on
  logic [31:0] added_data [UCIE_LANES];
  logic [31:0] added_valid;
  logic [31:0] added_clkp;
  logic [31:0] added_clkn;

  `define FAULT_EACH_LANE(DO) \
    `DO(0)  `DO(1)  `DO(2)  `DO(3)  `DO(4)  `DO(5)  `DO(6)  `DO(7) \
    `DO(8)  `DO(9)  `DO(10) `DO(11) `DO(12) `DO(13) `DO(14) `DO(15)
  `define FAULT_KEEP_TX(I) added_data[I] <= \
    `FAULT_A_DIE.controller.io_phyFacingIo_mainbandLink_tx_bits_data_``I;
  `define FAULT_KEEP_RX(I) added_data[I] <= `FAULT_A_DIE.phy.io_rx_data_``I;
  `define FAULT_LATE_TX(I) force `FAULT_A_DIE.phy.io_tx_data_``I = added_data[I];
  `define FAULT_LATE_RX(I) \
    force `FAULT_A_DIE.controller.io_phyFacingIo_mainbandLink_rx_bits_data_``I = \
      added_data[I];

  task automatic stage_in_tx();
    fork
      forever begin
        @(posedge `FAULT_A_DIE.phy.io_clkRst_txDivClk);
        `FAULT_EACH_LANE(FAULT_KEEP_TX)
        added_valid <=
          `FAULT_A_DIE.controller.io_phyFacingIo_mainbandLink_tx_bits_valid;
        added_clkp <=
          `FAULT_A_DIE.controller.io_phyFacingIo_mainbandLink_tx_bits_clkP;
        added_clkn <=
          `FAULT_A_DIE.controller.io_phyFacingIo_mainbandLink_tx_bits_clkN;
      end
    join_none
    wait_state(LtsmStateLinkInit);
    `FAULT_EACH_LANE(FAULT_LATE_TX)
    force `FAULT_A_DIE.phy.io_tx_valid = added_valid;
    force `FAULT_A_DIE.phy.io_tx_clkp  = added_clkp;
    force `FAULT_A_DIE.phy.io_tx_clkn  = added_clkn;
    note();
  endtask

  task automatic stage_in_rx();
    fork
      forever begin
        @(posedge `FAULT_A_DIE.phy.io_clkRst_rxDivClk);
        `FAULT_EACH_LANE(FAULT_KEEP_RX)
        added_valid <= `FAULT_A_DIE.phy.io_rx_valid;
      end
    join_none
    wait_state(LtsmStateLinkInit);
    `FAULT_EACH_LANE(FAULT_LATE_RX)
    force `FAULT_A_DIE.controller.io_phyFacingIo_mainbandLink_rx_bits_valid =
      added_valid;
    note();
  endtask

  // Clock restarts one chip clock after the latest time that the check
  // allows
  task automatic stops_too_long();
    localparam realtime STOPPED = 3ns;
    phase_write_log     log     = vsequencer.m_clk_checker[0].phase_writes;
    realtime            last_edge_at;
    wait_state(LtsmStateDataTrainCenter1);
    while ($realtime - t_clock < STOPPED) #(1ns);
    last_edge_at = t_clock;
    held_clock   = tb.a_link.tx_clk_p;
    force tb.a_link.tx_clk_p = held_clock;
    force tb.a_link.tx_clk_n = ~held_clock;
    note();
    #(last_edge_at + log.longest_stop() + log.chip_clock() - $realtime);
    release tb.a_link.tx_clk_p;
    release tb.a_link.tx_clk_n;
  endtask

  // Clock is high between two patterns of the training, until some messages
  // have passed
  task automatic rests_high();
    wait_state(LtsmStateValVref);
    wait_park(1'b0);
    force tb.a_link.rx_clk_p = 1'b1;
    force tb.a_link.rx_clk_n = 1'b0;
    note();
    #(2us);
    release tb.a_link.rx_clk_p;
    release tb.a_link.rx_clk_n;
  endtask

  task automatic n_rests_low();
    wait_state(LtsmStateValVref);
    wait_park(1'b0);
    force tb.a_link.rx_clk_n = 1'b0;
    note();
    #(2us);
    release tb.a_link.rx_clk_n;
  endtask

  // Clock is high after the training, until the die has requested Active in
  // LINKINIT
  task automatic rests_high_at_end();
    train_log log = vsequencer.cfg.log[0];
    realtime  since;
    wait_state(LtsmStateLinkSpeed);
    since = $realtime;
    while (!log.sent_since(SPEED_DONE, since) ||
           !log.arrived_since(SPEED_DONE, since)) #(1ns);
    force tb.a_link.rx_clk_p = 1'b1;
    force tb.a_link.rx_clk_n = 1'b0;
    note();
    while (!log.sent_since("LinkMgmt.RDI.Req.Active", since)) #(1ns);
    release tb.a_link.rx_clk_p;
    release tb.a_link.rx_clk_n;
  endtask

  task automatic hold_cal(cal_place_e place);
    case (place)
      CalPlaceClockWire: force tb.a_link.rx_clk_p = held_word[0];
      CalPlaceTrackWire: force tb.a_link.rx_track = held_word[0];
      CalPlaceClockWord:
        force tb.dut_a.u_die.ucie.u_phy_words.clk_word = held_word;
      CalPlaceTrackWord:
        force tb.dut_a.u_die.ucie.u_phy_words.track_word = held_word;
      default: ;
    endcase
    note();
  endtask

  // Die A's PHY delivers noise in place of the received clock or Track words,
  // either in one state only or in all other states. The noise in the other
  // states shows whether a sample too close to an edge can matter there.
  task automatic word_noise(
    cal_place_e place, ltsm_state_e state, bit inside_it
  );
    train_log log = vsequencer.cfg.log[0];
    bit       is_enabled;
    forever begin
      @(posedge tb.dut_a.u_die.ucie.phy.io_clkRst_rxDivClk);
      if (log.visits(LtsmStateParam) == 0) continue;
      if ((log.state() == state) == inside_it) begin
        held_word = $urandom;
        if (!is_enabled && place == CalPlaceClockWord)
          force tb.dut_a.u_die.ucie.phy.io_rx_clkp = held_word;
        if (!is_enabled && place == CalPlaceTrackWord)
          force tb.dut_a.u_die.ucie.phy.io_rx_track = held_word;
        if (!is_enabled) note();
        is_enabled = 1;
      end else if (is_enabled) begin
        if (place == CalPlaceClockWord) release tb.dut_a.u_die.ucie.phy.io_rx_clkp;
        else release tb.dut_a.u_die.ucie.phy.io_rx_track;
        is_enabled = 0;
      end
    end
  endtask

  task automatic release_cal(cal_place_e place);
    case (place)
      CalPlaceClockWire: release tb.a_link.rx_clk_p;
      CalPlaceTrackWire: release tb.a_link.rx_track;
      CalPlaceClockWord: release tb.dut_a.u_die.ucie.u_phy_words.clk_word;
      CalPlaceTrackWord: release tb.dut_a.u_die.ucie.u_phy_words.track_word;
      default: ;
    endcase
  endtask

  // Clock or Track starts only after the answer to the start request
  task automatic cal_late(cal_place_e place);
    train_log log = vsequencer.cfg.log[0];
    while (!log.arrived_since("MBTRAIN.RXCLKCAL start req", 0)) #(1ns);
    held_word = '0;
    hold_cal(place);
    while (!log.sent_since("MBTRAIN.RXCLKCAL start resp", 0)) #(1ns);
    release_cal(place);
  endtask

  // Clock or Track continues until the answer to the end request has been
  // sent
  task automatic cal_goes_on(cal_place_e place);
    train_log log     = vsequencer.cfg.log[0];
    bit       on_wire = place inside {CalPlaceClockWire, CalPlaceTrackWire};
    while (!log.arrived_since("MBTRAIN.RXCLKCAL done req", 0)) #(1ns);
    held_word = 32'haaaa_aaaa;

    // On a wire the edges continue in the same rhythm. After the last one the
    // wire is low or stays high for a whole UI.
    if (on_wire) begin
      @(tb.a_link.rx_clk_p);
      held_word[0] = tb.a_link.rx_clk_p;
    end
    hold_cal(place);
    while (!log.sent_since("MBTRAIN.RXCLKCAL done resp", 0)) begin
      #(UI);
      if (on_wire) held_word = ~held_word;
    end
    if (on_wire) #(UI);
    release_cal(place);
  endtask

  task automatic clock_starts_late();
    wait_requests(1);
    wait_park(1'b0);
    @(tb.a_link.tx_clk_p);
    force tb.a_link.rx_clk_p = 1'b0;
    note();
    #(1.5 * UI);
    release tb.a_link.rx_clk_p;
  endtask

  // Receiver of die B misses the first LOSES edges of its clock after each
  // idle time, with IN_DEBUG only in the tests that software set for debug.
  // With COUNTS the counter at its pins has to report the same number each
  // time. An odd number inverts the clock's level, so that no edge is added.
  task automatic clock_wakes_late();
    virtual first_ui_if first_ui_vif = vsequencer.cfg.first_ui_vif[1];
    int unsigned        loses        = 2;
    int unsigned        bursts       = 0;
    int unsigned        wrong        = 0;
    bit                 in_debug     = $test$plusargs("IN_DEBUG") != 0;
    void'($value$plusargs("LOSES=%d", loses));
    wait_for_moment();
    forever begin
      int unsigned counted;
      wait_rest(in_debug);
      if (!tb.a_link.stop_clk) continue;
      if (!run_outcome::fault_is_in) note();
      counted = first_ui_vif.all_rests;
      repeat (loses - 1) @(tb.a_link.tx_clk_p);
      #(UI / 2);
      tb.a_link.flip_clk ^= loses[0];
      tb.a_link.stop_clk = 0;
      #(2 * UI);
      if (!$test$plusargs("COUNTS")) continue;
      bursts++;
      if (first_ui_vif.all_rests != counted + 1 || first_ui_vif.last_lost != loses) wrong++;
      if (bursts == COUNTED_BURSTS && wrong == 0)
        `uvm_error("loss_counted", $sformatf(
          "the watch reported the %0d lost UI of each of %0d bursts", loses,
          bursts))
      if (bursts == COUNTED_BURSTS && wrong > 0)
        `uvm_error("loss_miscounted", $sformatf(
          "the watch missed the %0d lost UI in %0d of %0d bursts", loses, wrong,
          bursts))
    end
  endtask

  // Returns at the first edge of the clock after an idle time. The clock is
  // held for the receiver until then if the fault applies to the next burst.
  task automatic wait_rest(bit in_debug);
    realtime last_edge = $realtime;
    bit      has_arrived;
    while (!has_arrived) begin
      fork begin
        fork
          begin
            @(tb.a_link.tx_clk_p);
            has_arrived = $realtime - last_edge > REST_UI * UI;
            last_edge   = $realtime;
          end
          forever begin
            #(UI);
            tb.a_link.stop_clk = $realtime - last_edge > REST_UI * UI &&
              (!in_debug || vsequencer.cfg.debug_test[0].runs);
          end
        join_any
        disable fork;
      end join
    end
  endtask

  task automatic clock_in_reset();
    #(5us);
    note();
    repeat (2) begin
      tb.a_link.rx_clk_p = 1'b1;
      #(UI);
      tb.a_link.rx_clk_p = 1'b0;
      #(UI);
    end
  endtask

  task automatic long_lead_in();
    wait_requests(1);
    repeat (2) wait_park(1'b1);
    #(4 * UI);
    tb.a_link.rx_clk_p = 1'b0;
    tb.a_link.rx_clk_n = 1'b1;
    note();
  endtask

  // Drops the last three clock periods before a low park, which leaves the
  // final level unchanged
  task automatic short_postamble();
    wait_requests(1);
    repeat (2) wait_park(1'b1);
    @(posedge tb.a_link.tx_valid);
    while ($realtime - t_valid < 18 * UI) #(UI / 4);
    held_clock = tb.a_link.rx_clk_p;
    force tb.a_link.rx_clk_p = held_clock;
    note();
    #(WORD_UI * UI);
    release tb.a_link.rx_clk_p;
  endtask

  // One burst of die A contains a pause of Valid during which its clock runs.
  // After the last word the postamble is shorter than software's setting. A
  // check that counts the pause as the postamble misses the error.
  task automatic gappy_short_postamble();
    realtime gap;
    wait_requests(1);

    // Pause has to be longer than the missing part at the end
    do begin
      @(posedge tb.a_link.tx_valid);
      gap = $realtime - t_valid;
    end while (gap < 5 * WORD_UI * UI || $realtime - t_clock > 2 * UI);

    // Burst ends with the first word that no other word follows for a while
    do begin
      @(negedge tb.a_link.tx_valid);
      #(5.5 * WORD_UI * UI);
    end while (tb.a_link.tx_valid !== 1'b0 ||
               $realtime - t_valid < 5.5 * WORD_UI * UI);
    held_clock = tb.a_link.rx_clk_p;
    force tb.a_link.rx_clk_p = held_clock;
    note();

    // Waits until the clock is parked at the same level
    while ($realtime - t_clock < 4 * UI ||
           tb.a_link.tx_clk_p !== held_clock)
      #(LOOK_STEP);
    release tb.a_link.rx_clk_p;
  endtask

  task automatic n_not_opposite();
    wait_requests(1);
    repeat (2) wait_park(1'b0);
    tb.a_link.rx_clk_n = 1'b0;
    note();
  endtask

  task automatic low_park_twice();
    wait_requests(1);
    repeat (2) wait_park(1'b1);
    tb.a_link.rx_clk_p = 1'b0;
    tb.a_link.rx_clk_n = 1'b1;
    note();
  endtask

  // From here on all traffic of die A arrives half a group later. The shift is
  // repeated in the next parks, as the lengths of long parks aren't checked
  task automatic part_group_park(bit level);
    wait_requests(1);
    wait_park(level);
    for (int i = 0; i < 8; i++) begin
      wait_park(level);
      tb.a_to_b.delay_ps = tb.a_to_b.delay_ps + 4 * UI / 1ps;
      if (i == 0) note();
    end
  endtask

  // Three of the rounds that die A sends after it has detected die B's pattern
  // don't reach the wires
  task automatic rounds_lost();
    localparam realtime ROUND = 96 * sb_monitor::BIT_TIME;
    realtime last_edge;
    @(posedge tb.b_link.rx_sb_clk);
    repeat (2 * sb_monitor::PACKET_BITS) @(posedge tb.b_link.rx_sb_clk);

    // Waits for the gap between two rounds, so that no round is cut
    do begin
      last_edge = $realtime;
      @(posedge tb.a_link.tx_sb_clk);
    end while ($realtime - last_edge < SB_IDLE);
    repeat (sb_monitor::PACKET_BITS) @(negedge tb.a_link.tx_sb_clk);
    force tb.a_link.rx_sb_clk = 1'b0;
    note();
    #(3 * ROUND);
    release tb.a_link.rx_sb_clk;
  endtask

  // Die A answers a TRAINERROR request that was never sent, within its first
  // rounds
  task automatic answer_unasked();
    sb_packet packet = handshake(16'hEA00);
    tb.a_link.relay_packets();
    @(posedge tb.a_link.rx_sb_clk);
    wait_first_pattern();
    note();
    tb.a_link.sb_extra.push_back(packet.raw());
  endtask

  // Die A answers a request with a wrong parity bit, or a request for its
  // Adapter. The answer begins once the whole request has arrived.
  task automatic answer_to_bad(bit broken);
    sb_packet request = handshake(16'hE500);
    if (broken) request.header[sb_packet::CP_BIT] ^= 1;
    else begin
      request.header[sb_packet::DESTINATION_BIT +: 3] = 3'b101;
      request.fix_parity();
    end
    tb.a_link.relay_packets();
    tb.b_link.relay_packets();
    @(posedge tb.a_link.rx_sb_clk);
    tb.b_link.sb_extra.push_back(request.raw());
    note();
    wait (tb.b_link.sb_extra.size() == 0);

    // Gap of 32 bits precedes the packet
    #((sb_monitor::PACKET_BITS + 40) * sb_monitor::BIT_TIME);

    // Answer is only judged during a pattern of its own die
    wait_first_pattern();
    tb.a_link.sb_extra.push_back(handshake(16'hEA00).raw());
  endtask

  // Die A ends its pattern while die B is still silent
  task automatic first_message_early();
    force tb.b_link.tx_sb_clk = 1'b0;
    wait_first_pattern();
    tb.a_link.sb_extra.push_back(handshake(16'h9100).raw());
    tb.a_link.relay_packets();
    note();
  endtask

  // Message from one PHY to the other
  function automatic sb_packet handshake(logic [15:0] code);
    handshake = new("handshake");
    handshake.header = sb_packet::vendor_message(code, '0, 3'b110);
    handshake.header[sb_packet::SOURCE_BIT +: 3] = 3'b010;
    handshake.fix_parity();
  endfunction

  // Remote gives up while die A sends its pattern, and die A sends another
  // message in place of the answer
  task automatic early_answer_wrong();
    sb_packet packet = handshake(16'hE500);
    sb_packet answer = handshake(16'hEA00);
    sb_edit_t edit   = '0;

    // Code itself is flipped, so only the opcode ahead of it distinguishes
    // the answer from the pattern
    edit.match = 64'(sb_packet::OP_MSG);
    edit.care  = 64'h1f;
    edit.flip  = answer.header ^ packet.header;
    @(posedge tb.a_link.rx_sb_clk);
    tb.a_link.edit_packet(edit);
    tb.b_link.relay_packets();
    repeat (sb_monitor::PACKET_BITS + 1) @(posedge tb.a_link.rx_sb_clk);
    tb.b_link.sb_extra.push_back(packet.raw());
    while (tb.a_link.sb_edits_made == 0) #(1ns);
    note();
  endtask

  // Remote gives up while die A sends its pattern, and die A sends nothing
  // afterwards. An answer is only required once the die has sent a round of its
  // own.
  task automatic early_answer_never();
    sb_packet packet = handshake(16'hE500);
    @(posedge tb.a_link.rx_sb_clk);
    tb.b_link.relay_packets();
    repeat (sb_monitor::PACKET_BITS + 1) @(posedge tb.a_link.rx_sb_clk);
    tb.b_link.sb_extra.push_back(packet.raw());
    while (tb.b_link.sb_extra.size() > 0) #(1ns);

    // Request is still in the channel, and an answer can't be sent before
    // its last bit has arrived
    @(posedge tb.b_link.rx_sb_clk);
    force tb.a_link.tx_sb_clk  = 1'b0;
    force tb.a_link.tx_sb_data = 1'b0;
    note();
  endtask

  // Sideband clock has one pulse after the end of a training, during the
  // last low time
  task automatic moves_after_end();
    localparam realtime REST  = 50us;
    localparam realtime PULSE = 1ns;
    wait_link_error();
    #(REST);
    note();
    force tb.a_link.tx_sb_clk = 1'b1;
    force tb.b_link.tx_sb_clk = 1'b1;
    #(PULSE);
    release tb.a_link.tx_sb_clk;
    release tb.b_link.tx_sb_clk;
  endtask

  // Die that detects the pattern in its low time stays low for much longer
  // than allowed
  task automatic found_too_late();
    localparam realtime ALONE = 300us;
    localparam realtime LATER = 2us;
    int lone;
    wait_for_lone(ALONE, lone);
    while ($realtime - sb_edge[lone] < SB_SILENT) #(100ns);

    // Remote sends next. The wire isn't changed, but the die doesn't
    // receive the signal.
    if (lone == 0) begin
      @(posedge tb.b_link.tx_sb_clk);
      force tb.dut_a.u_die.io_phy_sbRxClk = 1'b0;
    end else begin
      @(posedge tb.a_link.tx_sb_clk);
      force tb.dut_b.u_die.io_phy_sbRxClk = 1'b0;
    end
    note();
    #(LATER);
    release tb.dut_a.u_die.io_phy_sbRxClk;
    release tb.dut_b.u_die.io_phy_sbRxClk;
  endtask

  // No bit of the remote arrives until the die sends its pattern again
  task automatic found_in_pattern();
    localparam realtime ALONE = 300us;
    localparam realtime LATER = 1100us;
    int lone;
    wait_for_lone(ALONE, lone);
    while ($realtime - sb_edge[lone] < SB_SILENT) #(100ns);
    if (lone == 0) force tb.b_link.rx_sb_clk = 1'b0;
    else force tb.a_link.rx_sb_clk = 1'b0;
    note();
    #(LATER);
    release tb.a_link.rx_sb_clk;
    release tb.b_link.rx_sb_clk;
  endtask

  // Pattern of a die without a remote pauses for much less than 1 ms
  task automatic pattern_pauses();
    localparam realtime ALONE = 200us;
    localparam realtime PAUSE = 50us;
    int lone;
    wait_for_lone(ALONE, lone);
    force tb.a_link.rx_sb_clk = 1'b0;
    force tb.b_link.rx_sb_clk = 1'b0;
    note();
    #(PAUSE);
    release tb.a_link.rx_sb_clk;
    release tb.b_link.rx_sb_clk;
  endtask

  // Answers to the tests at speed report the correct Lanes, but the bit
  // that summarizes all of them is wrong
  task automatic summary_wrong();
    localparam logic [15:0] RESULTS      = 16'h8a03;
    localparam int          TOGETHER_BIT = sb_packet::INFO_BIT + 4;
    sb_edit_t               edit         = '0;
    wait_state(LtsmStateLinkInit);
    edit.match                   = sb_packet::match_message(sb_packet::OP_MSG_DATA, RESULTS);
    edit.care                    = sb_packet::message_bits();
    edit.flip[TOGETHER_BIT]      = 1;
    edit.flip[sb_packet::CP_BIT] = 1;
    wait_state(LtsmStateLinkSpeed);
    tb.a_link.edit_packet(edit);
    tb.b_link.edit_packet(edit);
    note();
  endtask

  // Die A's software requests a clock that never stops
  task automatic never_gated();
    ucie_reg_word word = vsequencer.regs[0].word("phy_cap_rsvd_2_0");
    spoil_write(word.get_address(), word.insert('0, "rx_clk_mode_sel", 1),
                '0, '0);
  endtask

  // Track carries a pattern in a test of the data Lanes

  task automatic track_in_test();
    wait_state(LtsmStateDataTrainCenter1);
    force tb.a_link.tx_track = 1'b1;
    note();
    #(1us);
    release tb.a_link.tx_track;
  endtask

  // Faults of the runtime recalibration. Die A sends Track for die B's receiver
  // in all of these except for the lost request, where the roles are swapped.

  // Returns well after the pattern has to be present. A Lane that goes to high
  // impedance is also an edge, but not the first one of the pattern.
  task automatic wait_track();
    wait_state(LtsmStateActive);
    @(posedge tb.a_link.rx_track iff tb.a_link.rx_track === 1'b1);
    #(TRACK_IS_ON);
  endtask

  task automatic track_wrong();
    wait_track();
    force tb.a_link.tx_track = 1'b0;
    note();
    #(WORD_UI * UI);
    release tb.a_link.tx_track;
  endtask

  // Track stays low until long after the longest recalibration of the test
  task automatic track_never_starts();
    wait_state(LtsmStateActive);
    @(posedge tb.a_link.tx_track iff tb.a_link.tx_track === 1'b1);
    force tb.a_link.tx_track = 1'b0;
    note();
    #(NO_TRACK);
    release tb.a_link.tx_track;
  endtask

  // Half of a message's data is lost without a reset at that time
  task automatic data_cut();
    link_agent_pkg::sb_edit_t none = '0;
    none.match = sb_packet::match_message(sb_packet::OP_MSG_DATA, 16'hA500);
    none.care  = sb_packet::message_bits();
    wait_state(LtsmStateSbinit);
    tb.a_link.edit_packet(none);
    @(tb.a_link.sb_edits_made);
    #(HALF_DATA);
    tb.a_link.sb_dead = 1;
    note();
    #(REST_OF_DATA);
    tb.a_link.sb_dead = 0;
  endtask

  task automatic track_never_stops();
    realtime t_edge;
    wait_track();
    do begin
      t_edge = $realtime;
      #(TRACK_IS_ON);
    end while (tb.a_link.track_last_wrong < t_edge);
    #(TRACK_IS_ON);
    force tb.a_link.tx_track = 1'b0;
    #(UI);
    force tb.a_link.tx_track = 1'b1;
    note();
    #(UI);
    release tb.a_link.tx_track;
  endtask

  // Pulse of Track in ACTIVE where no recalibration follows, only a retrain
  task automatic track_after_recal();
    wait_requests(WORD_UI);
    force tb.a_link.tx_track = 1'b1;
    note();
    #(UI);
    release tb.a_link.tx_track;
  endtask

  task automatic clock_stops_in_recal();
    wait_track();
    force tb.a_link.rx_clk_p = 1'b0;
    note();
    #(WORD_UI / 2 * UI);
    release tb.a_link.rx_clk_p;
  endtask

  // Die A's sideband is lost while its receiver ends a recalibration
  task automatic done_request_lost();
    wait_state(LtsmStateActive);
    @(posedge tb.b_link.rx_track iff tb.b_link.rx_track === 1'b1);
    #(TRACK_IS_ON);
    force tb.a_link.rx_sb_clk  = 1'b0;
    force tb.a_link.rx_sb_data = 1'b0;
    note();
    #(SB_OUTAGE);
    release tb.a_link.rx_sb_clk;
    release tb.a_link.rx_sb_data;
  endtask

  // Write that starts a recalibration without the enable also sets the
  // enable
  task automatic recal_enabled();
    ucie_reg_word  word   = vsequencer.regs[0].word("train_sw_jobs_en");
    uvm_reg_data_t start  = word.insert('0, "recal_rx_start", 1);
    uvm_reg_data_t enable = word.insert('0, "recal_rx_enable", 1);
    spoil_write(word.get_address(), enable, '0, start);
  endtask

  task automatic recal_start_lost();
    ucie_reg_word  word  = vsequencer.regs[0].word("train_sw_jobs_en");
    uvm_reg_data_t start = word.insert('0, "recal_rx_start", 1);
    spoil_write(word.get_address(), '0, start,
                word.insert(start, "recal_rx_enable", 1));
  endtask

  task automatic recal_timed_out();
    ucie_reg_word word = vsequencer.regs[0].word("recal_rx_busy");
    wait_state(LtsmStateActive);
    spoil_reads("recal_rx_busy", STATUS_READS,
                word.insert('0, "recal_rx_timed_out", 1), '0, 0);
  endtask

  task automatic adjust_unanswered();
    ucie_reg_word word = vsequencer.regs[0].word("recal_rx_busy");
    wait_state(LtsmStateActive);
    spoil_reads("recal_rx_busy", STATUS_READS, '0,
                word.insert('0, "recal_rx_adjust_status", 2'b11), 0);
  endtask

  task automatic data_in_valid_test();
    wait_state(LtsmStateValTrainCenter);
    force tb.a_link.rx_data = 16'h0008;
    note();
    while (vsequencer.cfg.log[0].state() == LtsmStateValTrainCenter) #(1ns);
    release tb.a_link.rx_data;
  endtask

  // Valid is driven from the start of the run up to MBINIT.REPAIRCLK, where it
  // has to be off before its first use
  task automatic driven_early();
    force tb.a_link.tx_valid = 1'b0;
    note();
    wait_state(LtsmStateRepairClk);
    release tb.a_link.tx_valid;
  endtask

  // Valid is off for as long as the transition between two states of the
  // controller takes
  task automatic valid_let_go();
    wait_state(LtsmStateDataTrainCenter1);
    force tb.a_link.tx_valid = 1'bz;
    note();
    #(1.25ns);
    release tb.a_link.tx_valid;
  endtask

  // Die never receives the answer to its request in a retrain, so it has to
  // stay in its state with its Lanes driven. The other die has received its
  // answer and continues.
  task automatic lets_go_unanswered();
    while (!tb.a_link.sb_lose && !tb.b_link.sb_lose ||
           vsequencer.cfg.log[0].state() != LtsmStatePhyRetrain) #(1ns);
    #(1us);
    if (tb.a_link.sb_lose) force tb.b_link.tx_valid = 1'bz;
    else force tb.a_link.tx_valid = 1'bz;
    note();
    #(1us);
    release tb.a_link.tx_valid;
    release tb.b_link.tx_valid;
  endtask

  task automatic valid_in_selfcal();
    wait_state(LtsmStateSpeedIdle);
    force tb.a_link.tx_valid = 1'b0;
    note();
    wait_state(LtsmStateRxClkCal);
    release tb.a_link.tx_valid;
  endtask

  // High half of one clock period lasts a fifth of a UI
  task automatic clock_pulse_cut();
    train_log log = vsequencer.cfg.log[0];
    wait_state(LtsmStateDataTrainCenter1);
    #(3us);
    while (log.clock_moved_at($realtime)) #(1ns);
    @(posedge tb.a_link.rx_clk_p);
    #(UI / 5);
    tb.a_link.rx_clk_p = 1'b0;
    note();
  endtask

  task automatic valid_dead();
    force tb.a_link.rx_valid = 1'b0;
    note();
  endtask

  task automatic valid_dead_in(ltsm_state_e state);
    wait_state(state);
    force tb.a_link.rx_valid = 1'b0;
    note();
    while (vsequencer.cfg.log[0].state() == state) #(1ns);
    release tb.a_link.rx_valid;
  endtask

  // Only the first few points of the clock phase sweep pass
  task automatic narrow_eye();
    wait_state(LtsmStateDataTrainCenter1);
    #(NARROW_EYE);
    force tb.a_link.rx_valid = 1'b0;
    note();
    wait_state(LtsmStateDataTrainVref);
    release tb.a_link.rx_valid;
  endtask

  // Receiver of die B also makes wrong decisions slightly farther from an
  // edge of Valid than its model specifies. No UI is lost there and no sample
  // is on an edge.
  task automatic wide_aperture();
    virtual first_ui_if first_ui_vif = vsequencer.cfg.first_ui_vif[1];
    wait_for_moment();
    first_ui_vif.spoil_ps = WIDE_APERTURE_PS;
    wait (first_ui_vif.spoiled > 0);
    note();
  endtask

  // For a test that cuts Valid itself and expects no link
  task automatic valid_not_cut();
    force tb.a_link.cut_valid = 1'b0;
    note();
  endtask

  // One UI is wrong on eight Lanes, where a word has one bit of each data byte.
  // Each request takes one word, and only the bytes that a write enables are
  // compared. The link is idle ahead of the first request.
  task automatic data_bit_flipped();
    int ahead = 0;
    wait_requests(1);
    while (tb.a_req.a_opcode === tl_agent_pkg::TlAOpcodeGet || tb.a_req.a_mask === '0) begin
      ahead++;
      wait_requests(1);
    end
    flip_data_bits(ahead);
  endtask

  // A few words and a read are wrong, one after the other. A single word could
  // be wrong only in bytes that its mask excludes.
  task automatic end_all_wrong();
    wait_requests(1);
    for (int i = 0; i < GROUPS_FLIPPED; i++) begin
      flip_data_bits();
      if (i == 0) tell_checks("word");
    end
    spoil_far_read();
    tell_checks("read");
  endtask

  // Fault proves a check only if that check was enabled when the fault
  // occurred
  function automatic void tell_checks(string action);
    string disabled_checks = vsequencer.m_end_checker.left_on();
    `uvm_info("fault_in", $sformatf("a wrong %s, checks that are off:%s", action,
      disabled_checks == "" ? " none" : disabled_checks), UVM_LOW)
  endfunction

  // Returns once every word and register access of the last step of a run is
  // judged, while the run stays open
  task automatic wait_last_judged(uvm_phase main);
    int unsigned reads [NUM_DIES];
    main.raise_objection(vsequencer, "an injected fault is active");
    foreach (reads[i]) reads[i] = vsequencer.m_end_checker.m_reg_checker[i].judged;
    for (int i = 0; i < NUM_DIES; i++)
      while (vsequencer.m_end_checker.m_reg_checker[i].judged <
             reads[i] + ucie_link_vseq::LAST_READS) #(1ns);
  endtask

  // Link goes down after all other checks of the run
  task automatic end_down();
    uvm_phase         main = uvm_domain::get_uvm_domain().find_by_name("main");
    ucie_protocol_seq seq  = ucie_protocol_seq::type_id::create("seq");
    wait_last_judged(main);
    seq.wanted = LinkDownReset;
    seq.cfg    = vsequencer.cfg;
    seq.log    = vsequencer.cfg.log[0];
    seq.regs   = vsequencer.regs[0];
    seq.start(vsequencer.register_sequencer[0]);
    note();
    while (vsequencer.m_end_checker.links_active()) #(1ns);
    #(SETTLE);
    main.drop_objection(vsequencer, "an injected fault is active");
  endtask

  // Wires are active after the last word, and no later traffic proves that
  // the link still works
  task automatic end_disturbed();
    uvm_phase main = uvm_domain::get_uvm_domain().find_by_name("main");
    wait_last_judged(main);
    tb.a_link.skip_track = 1;
    note();
    #(1ns);
    tb.a_link.skip_track = 0;
    #(1ns);
    main.drop_objection(vsequencer, "an injected fault is active");
  endtask

  // Sideband clock of die A stops within a header
  task automatic header_cut();
    realtime t_edge;
    wait_state(LtsmStateDataTrainCenter1);
    do begin
      t_edge = $realtime;
      @(posedge tb.a_link.rx_sb_clk);
    end while ($realtime - t_edge < BEHIND_DATA);
    repeat (SB_BIT) @(posedge tb.a_link.rx_sb_clk);
    @(negedge tb.a_link.rx_sb_clk);
    force tb.a_link.rx_sb_clk = 1'b0;
    note();
    @(posedge tb.a_link.tx_sb_clk);
    #(REST_OF_HEADER);
    release tb.a_link.rx_sb_clk;
  endtask

  // Reset cuts a recalibration of die B short. In the next link the clock of
  // die A continues once where it has to park.
  task automatic runs_on_behind_cut();
    train_log log [NUM_DIES] = vsequencer.cfg.log;
    realtime  asked;
    do begin
      wait_state(LtsmStateActive);
      asked = $realtime;
      while (!log[1].sent_since(recal_checker::INIT_REQ, asked)) #(1ns);
      @(posedge vsequencer.cfg.phy_log_vif[0].reset or
        posedge vsequencer.cfg.phy_log_vif[1].reset);
    end while (log[0].sent_since(recal_checker::DONE_RESP, asked));
    while (log[0].state() == LtsmStateActive) #(1ns);
    wait_state(LtsmStateActive);
    wait_requests(1);
    wait_park(1'b0);
    note();
    repeat (4 * WORD_UI) begin
      tb.a_link.rx_clk_p = ~tb.a_link.rx_clk_p;
      tb.a_link.rx_clk_n = ~tb.a_link.rx_clk_p;
      #(UI);
    end
  endtask

  // Die B never receives a request and therefore never answers it, and the
  // training ends after only one of the two answers that allow the transmitters
  // to turn off. In the next training those of die A turn off long before its
  // own answer.
  task automatic lets_go_behind_cut();
    logic [63:0] care = sb_packet::message_bits();
    wait_state(LtsmStateActive);
    tb.a_link.drop_packets(
      sb_packet::match_message(sb_packet::OP_MSG, IDLE_REQUEST), care);
    while (tb.a_link.sb_dropped == 0) #(1ns);
    tb.a_link.sb_drop = 0;
    wait_state(LtsmStateSbinit);
    tb.a_link.hold_packets(
      sb_packet::match_message(sb_packet::OP_MSG, IDLE_DONE), care);
    while (!tb.a_link.sb_stopped) #(1ns);
    note();
    #(LATE_ANSWER);
    tb.a_link.release_packets();
  endtask

  // Test that never enables a checker again
  task automatic switch_left();
    vsequencer.m_down_checker[1].link_error_ok = 1;
    note();
  endtask

  // Faults of whole words, which don't pass the request port

  task automatic word_bit_flipped();
    wait (tb.dut_a.u_die.ucie.u_words.pins.driving);
    flip_data_bits();
  endtask

  // One UI of a word is wrong on all Lanes after each long idle time of the
  // clock, as if the remote had restarted its descrambler there
  task automatic pause_spoils_word();
    wait_state(LtsmStateActive);
    for (int i = 0; i < GROUPS_FLIPPED; ) begin
      realtime edge_at = $realtime;
      @(tb.a_link.tx_clk_p);
      if ($realtime - edge_at < LONG_REST) continue;
      @(posedge tb.a_link.tx_valid);
      #(UI / 16) tb.a_link.noise = '1;
      if (i == 0) note();
      #(UI) tb.a_link.noise = '0;
      i++;
    end
  endtask

  task automatic word_dropped();
    wait (tb.dut_a.u_die.ucie.u_words.pins.driving);

    // Directly after an edge the pins show the word that the next edge samples
    do begin
      @(posedge tb.dut_b.u_die.ucie.u_words.pins.rx_clock);
      #(UI);
    end while (tb.dut_b.u_die.ucie.u_words.pins.rx_valid !== 1'b1);
    force tb.dut_b.u_die.ucie.controller.io_chipFacingIo_mainbandRx_valid =
      1'b0;
    note();
    @(posedge tb.dut_b.u_die.ucie.u_words.pins.rx_clock);
    #(UI);
    release
      tb.dut_b.u_die.ucie.controller.io_chipFacingIo_mainbandRx_valid;
  endtask

  // Faults of the Lanes in use

  // A set of 8 Lanes is reported as the other one
  task automatic lanes_misnamed();
    sb_edit_t edit = '0;
    wait (tb.a_link.broken != 0 || tb.b_link.broken != 0);
    edit.flip[sb_packet::INFO_BIT +: 2] = '1;
    edit.match = sb_packet::match_message(sb_packet::OP_MSG, 16'hA514);
    edit.care  = sb_packet::message_bits();
    tb.a_link.edit_packet(edit);
    note();
  endtask

  task automatic unused_lane_on();
    wait (vsequencer.cfg.narrow[0] || vsequencer.cfg.narrow[1]);
    wait_state(LtsmStateParam);
    wait_state(LtsmStateActive);
    force tb.a_link.tx_data[UCIE_LANES-1] = 1'b0;
    note();
  endtask

  // Die A uses another state timeout than the setting of software
  task automatic wrong_state_time(int cycles);
    ucie_reg_word  word  = vsequencer.regs[0].word("train_edges_left");
    uvm_reg_data_t asked = word.insert('0, "train_timeout_cycles",
                                       STATE_CYCLES);
    spoil_write(word.get_address(),
                word.insert('0, "train_timeout_cycles", cycles), asked, asked);
  endtask

  task automatic flip_data_bits(int words_ahead = 0);
    repeat (words_ahead * WORD_UI / GROUP_UI) @(posedge tb.a_link.tx_valid);
    @(posedge tb.a_link.tx_valid);
    #(3 * UI);
    force tb.a_link.rx_data = tb.a_link.tx_data ^ 16'h01FE;
    note();
    #(UI);
    release tb.a_link.rx_data;
    tb.a_link.rx_data = tb.a_link.tx_data;
  endtask

  // One bit in the middle of a sideband message
  task automatic sb_bit(bit unknown);
    realtime t_edge;
    wait_state(LtsmStateDataTrainCenter1);
    do begin
      t_edge = $realtime;
      @(posedge tb.a_link.rx_sb_clk);
    end while ($realtime - t_edge < SB_IDLE);
    repeat (SB_BIT) @(posedge tb.a_link.rx_sb_clk);
    if (unknown) force tb.a_link.rx_sb_data = 1'bx;
    else force tb.a_link.rx_sb_data = ~tb.a_link.tx_sb_data;
    note();
    @(posedge tb.a_link.rx_sb_clk);
    release tb.a_link.rx_sb_data;
    tb.a_link.rx_sb_data = tb.a_link.tx_sb_data;
  endtask

  // Faults of power management

  task automatic wait_pm_request();
    wait_state(LtsmStateActive);
    while (!vsequencer.m_pm_checker[1].is_asked()) #(1ns);
  endtask

  // All messages of die B are lost for a while, including its answer
  task automatic pm_answer_lost();
    wait_pm_request();
    wait_packet_end(1);
    force tb.b_link.rx_sb_clk = 1'b0;
    note();
    #(SB_OUTAGE);
    wait_packet_end(1);
    release tb.b_link.rx_sb_clk;
  endtask

  // Software reads another left edge than the one that the remote reported
  task automatic eye_told_wrong();
    ucie_reg_word word = vsequencer.regs[0].word("param_partner_tx_vswing");
    wait_state(LtsmStateValVref);
    spoil_reads("param_partner_tx_vswing", 1,
                word.insert('0, "partner_eye_left", 8'h55), '0, 0);
  endtask

  // Software never reads the bit for a fatal error reported by the remote's
  // Adapter
  task automatic remote_error_lost();
    // More reads than the test makes on this die
    localparam int READS = 100;
    wait_state(LtsmStateActive);
    spoil_reads("uncorr_err_status", READS, '0, 1 << 3, 0);
  endtask

  // Software reads its sweep as finished while it still runs
  task automatic sweep_over_early();
    ucie_reg_word  word = vsequencer.regs[0].word("train_ctrl_finish");
    uvm_reg_data_t busy = word.insert('0, "train_sts_job_busy", 1);
    uvm_reg_addr_t address;
    wait_state(LtsmStateValVref);
    do begin
      @(negedge tb.a_clocks.clk_chip);
      if (tb.a_reg.a_valid === 1'b1) address = tb.a_reg.a_address;
    end while (tb.a_reg.d_valid !== 1'b1 ||
               address != word.get_address() ||
               (tb.a_reg.d_data & busy) === 0);
    next_cycle();
    spoil_reads("train_ctrl_finish", 1, '0, busy, 0);
  endtask

  // Die A requests L2 directly after L1, before the answer
  task automatic second_request();
    wait_state(LtsmStateActive);
    tb.a_link.relay_packets();
    foreach (PM_REQUESTS[i]) begin
      sb_packet packet = new("second");
      packet.header = sb_packet::vendor_message(PM_REQUESTS[i], '0, 3'b110);
      packet.header[sb_packet::SOURCE_BIT +: 3] = 3'b010;
      packet.fix_parity();
      tb.a_link.sb_extra.push_back(packet.raw());
    end
    note();
  endtask

  // Die A's PHY starts the test of a job that software wrote after its abort.
  // The kind of test isn't fixed, so the start messages of both kinds are sent.
  task automatic late_job_runs();
    ucie_reg_word  ctrl  = vsequencer.regs[0].word("train_ctrl_finish");
    uvm_reg_addr_t control = ctrl.get_address();
    uvm_reg_data_t abort = ctrl.insert('0, "train_ctrl_abort", 1);
    @(negedge tb.a_clocks.clk_chip iff
      tb.a_reg.a_valid === 1'b1 && tb.a_reg.a_opcode === 0 &&
      tb.a_reg.a_address === control &&
      (tb.a_reg.a_data & abort) !== 0);
    tb.a_link.relay_packets();
    foreach (TEST_STARTS[i]) begin
      sb_packet packet = new("start");
      packet.header = sb_packet::vendor_message(TEST_STARTS[i], '0, 3'b110);
      packet.header[sb_packet::SOURCE_BIT +: 3] = 3'b010;
      packet.header[4:0] = sb_packet::OP_MSG_DATA;
      packet.data = '0;
      packet.fix_parity();
      tb.a_link.sb_extra.push_back(packet.raw());
    end
    note();
  endtask

  // Die A's refusal on RDI is changed to the answer that accepts L1
  task automatic rdi_pm_granted();
    sb_edit_t edit = '0;
    edit.flip  = 64'h6 << 32;
    edit.match = (64'h2 << 14) | sb_packet::OP_MSG;
    edit.care  = (64'h1 << 32) | (64'hff << 14) | 64'h1f;
    tb.a_link.edit_packet(edit);
    note();
  endtask

  // All requests of an Adapter to its PHY are delayed until the remote has
  // received the answer to its request for power management
  task automatic rdi_wish_late();
    fork
      forever begin
        while (!vsequencer.m_rdi_pm_checker[0].is_asked()) #(1ns);
        force `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.io_rdi_lpStateReq = 4'h1;
        if (!run_outcome::fault_is_in) note();
        while (vsequencer.m_rdi_pm_checker[0].is_asked()) #(1ns);
        release `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.io_rdi_lpStateReq;
      end
      forever begin
        while (!vsequencer.m_rdi_pm_checker[1].is_asked()) #(1ns);
        force `FAULT_B_CONTROLLER.ucieDigital_logicalPhy.io_rdi_lpStateReq = 4'h1;
        while (vsequencer.m_rdi_pm_checker[1].is_asked()) #(1ns);
        release `FAULT_B_CONTROLLER.ucieDigital_logicalPhy.io_rdi_lpStateReq;
      end
    join
  endtask

  // First request of MBTRAIN starts the search for Valid's reference. It is
  // changed to the request that ends the search for the data's reference, which
  // die B doesn't expect.
  task automatic message_out_of_turn();
    sb_edit_t edit = '0;
    edit.flip  = 64'h3 << 32;
    edit.match = (64'hB5 << 14) | sb_packet::OP_MSG;
    edit.care  = (64'hff << 14) | 64'h1f;
    tb.a_link.edit_packet(edit);
    note();
  endtask

  // Request for Active from the Adapter of die A appears in the middle of a
  // retrain
  task automatic active_in_retrain();
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[0];
    sb_packet          packet      = new("active");
    packet.header = sb_packet::vendor_message(16'h0301, '0, 3'b101);
    packet.fix_parity();
    wait_state(LtsmStateActive);
    tb.a_link.relay_packets();
    @(posedge phy_log_vif.clock iff phy_log_vif.rdi_state === FdiStateRetrain);
    #(IN_RETRAIN);
    tb.a_link.sb_extra.push_back(packet.raw());
    note();
  endtask

  // PMNAK is changed to the answer that grants L1
  task automatic pm_granted();
    sb_edit_t edit = '0;
    wait_pm_request();
    edit.flip  = 64'h6 << 32;
    edit.match = (64'h04 << 14) | sb_packet::OP_MSG;
    edit.care  = (64'hff << 14) | 64'h1f;
    tb.b_link.edit_packet(edit);
    note();
  endtask

  // Faults of die B's registers behind the mailbox

  task automatic target_tied_off();
    force `FAULT_FAR_TARGET(req_ready)  = 1'b0;
    force `FAULT_FAR_TARGET(resp_valid) = 1'b0;
    note();
  endtask

  task automatic refusal_hidden();
    force `FAULT_FAR_TARGET(resp_bits_unsupported) = 1'b0;
    note();
  endtask

  // Refusal of a reserved locator arrives as a success with correct parity
  task automatic refusal_turned();
    int unsigned made;
    wait_state(LtsmStateActive);
    do begin
      made = tb.a_link.sb_edits_made;
      wait (tb.a_link.sb_edits_made != made);
    end while (tb.a_link.sb_edit.flip[sb_packet::LOCATOR_BIT +: 4] == 0);
    note();
    flip_answer_bit(sb_packet::STATUS_BIT + 1);
    flip_answer_bit(sb_packet::CP_BIT - sb_packet::STATUS_BIT - 1);
  endtask

  // Flips the bit that follows this many bits from die B's sideband
  task automatic flip_answer_bit(int bits);
    repeat (bits) @(posedge tb.b_link.rx_sb_clk);
    held_clock = ~tb.b_link.tx_sb_data;
    force tb.b_link.rx_sb_data = held_clock;
    @(posedge tb.b_link.rx_sb_clk);
    release tb.b_link.rx_sb_data;
    tb.b_link.rx_sb_data = tb.b_link.tx_sb_data;
  endtask

  // Remote reads another value than the register holds
  task automatic far_read_wrong();
    wait_state(LtsmStateActive);
    spoil_far_read();
  endtask

  task automatic spoil_far_read();
    // Signal is high for one cycle of the sideband's clock, which edges of
    // the chip clock can miss
    @(posedge `FAULT_FAR_TARGET(resp_valid));
    #(1ps);
    held_data = ~`FAULT_FAR_TARGET(resp_bits_rdata);
    force `FAULT_FAR_TARGET(resp_bits_rdata) = held_data;
    note();
    fork begin
      #(FAR_TIME);
      release `FAULT_FAR_TARGET(resp_bits_rdata);
    end join_none
  endtask

  task automatic far_word_changed();
    uvm_status_e status;
    wait_state(LtsmStateActive);
    while (vsequencer.m_reg_checker[0].refused == 0) #(1ns);
    vsequencer.regs[1].word("ts1_data_pattern_m0").write(status, 64'h1);
    note();
  endtask

  task automatic completion_bit_flipped();
    sb_edit_t edit = '0;
    wait_state(LtsmStateActive);
    edit.flip  = 64'd1 << sb_packet::CP_BIT;
    edit.match = sb_packet::OP_CPL;
    edit.care  = 64'h1f;
    tb.b_link.edit_packet(edit);
    note();
  endtask

  // Faults of the traffic at die A's request port and die B's memory port

  task automatic answers_swapped();
    wait_requests(WORD_UI);
    do wait_answer(); while (tb.a_req.d_source !== 0);
    force tb.dut_a.u_die.req_0_d_bits_source = 1;
    note();
    next_cycle();
    release tb.dut_a.u_die.req_0_d_bits_source;
    do wait_answer(); while (tb.a_req.d_source !== 1);
    force tb.dut_a.u_die.req_0_d_bits_source = 0;
    next_cycle();
    release tb.dut_a.u_die.req_0_d_bits_source;
  endtask

  task automatic read_bit_flipped();
    wait_requests(WORD_UI);

    // Only a read of an address that was written before can be judged
    repeat (READS_FLIPPED) begin
      do wait_answer(); while (tb.a_req.d_opcode !== 1);
      held_data = ~tb.a_req.d_data;
      force tb.dut_a.u_die.req_0_d_bits_data = held_data;
      if (!run_outcome::fault_is_in) note();
      next_cycle();
      release tb.dut_a.u_die.req_0_d_bits_data;
    end
  endtask

  task automatic answer_denied();
    wait_requests(WORD_UI);
    wait_answer();
    force tb.dut_a.u_die.req_0_d_bits_denied = 1'b1;
    note();
    next_cycle();
    release tb.dut_a.u_die.req_0_d_bits_denied;
  endtask

  task automatic answer_twice();
    wait_answer();
    held_source = tb.a_req.d_source;
    next_cycle();
    force tb.dut_a.u_die.req_0_d_bits_source = held_source;
    force tb.dut_a.u_die.req_0_d_valid  = 1'b1;
    note();
    next_cycle();
    release tb.dut_a.u_die.req_0_d_valid;
    release tb.dut_a.u_die.req_0_d_bits_source;
  endtask

  // Request is sent with the source ID of the previous one
  task automatic source_reused();
    wait_requests(WORD_UI);
    held_source = tb.a_req.a_source;
    @(negedge tb.a_clocks.clk_chip iff
      tb.a_req.a_valid === 1'b1 && tb.a_req.a_source !== held_source);
    force tb.a_req.a_source = held_source;
    note();
    wait_requests(1);
    #(1ps);
    release tb.a_req.a_source;
  endtask

  task automatic request_twice();
    @(posedge tb.b_clocks.clk_chip iff
      tb.b_mem.a_valid === 1'b1 && tb.b_mem.a_ready === 1'b1);
    force tb.dut_b.u_die.mem_0_a_valid = 1'b1;
    note();
    @(posedge tb.b_clocks.clk_chip iff tb.b_mem.a_ready === 1'b1);
    #(1ps);
    release tb.dut_b.u_die.mem_0_a_valid;
  endtask

  // Die B never accepts the answers of its memory
  task automatic answer_held();
    wait_state(LtsmStateActive);
    force tb.b_mem.d_ready = 1'b0;
    note();
  endtask

  // Die A never accepts a request
  task automatic request_held();
    wait_state(LtsmStateActive);
    force tb.a_req.a_ready = 1'b0;
    note();
  endtask

  task automatic wait_blocked();
    while (vsequencer.m_flow_checker[0].too_long == 0 &&
           vsequencer.m_flow_checker[1].too_long == 0) #(1ns);
  endtask

  // No answer reaches die A after the second end of a link. This blocks the
  // traffic, with answers under way that die B has given.
  task automatic last_answer_lost();
    while (vsequencer.cfg.log[0].visits(LtsmStateActive) < 3) #(1ns);
    force tb.dut_a.u_die.req_0_d_valid = 1'b0;
    note();
  endtask

  // Engine of die A repeatedly sends a word once traffic is blocked
  task automatic words_never_end();
    wait_blocked();
    note();
    forever begin
      @(negedge tb.a_clocks.clk_chip);
      force `FAULT_A_WORDS.engine_gives = 1'b1;
      @(negedge tb.a_clocks.clk_chip);
      release `FAULT_A_WORDS.engine_gives;
      #(500ns);
    end
  endtask

  task automatic memory_stuck();
    wait_requests(2);
    force tb.b_mem.a_ready = 1'b0;
    note();
  endtask

  // Faults of die A's register port, where software reads one word at a time

  task automatic register_refused(bit read);
    #(5us);
    @(negedge tb.a_clocks.clk_chip iff
      tb.a_reg.d_valid === 1'b1 && tb.a_reg.d_opcode === 3'(read));
    force tb.dut_a.u_die.reg_0_d_bits_denied = 1'b1;
    note();
    next_cycle();
    release tb.dut_a.u_die.reg_0_d_bits_denied;
  endtask

  task automatic clock_busy();
    spoil_reads("clkCfgBusy", BUSY_READS, 64'h1, '0, 0);
  endtask

  task automatic pll_moves();
    spoil_reads("pll8CodeInt", CODE_READS, '0, '0, 1);
  endtask

  task automatic result_missing();
    ucie_reg_word word = vsequencer.regs[0].word("train_result_pass_vec");
    spoil_reads("train_result_pass_vec", RESULT_READS, '0,
                word.insert('0, "train_result_valid", 1), 0);
  endtask

  task automatic retrain_ignored();
    ucie_reg_word  word = vsequencer.regs[0].word("raw_format_enable");
    uvm_reg_data_t ask  = word.insert('0, "retrain_link", 1);
    spoil_write(word.get_address(), '0, ask, ask);
  endtask

  // Register keeps its value, so no second retrain is requested
  task automatic change_lost();
    ucie_reg_word  word = vsequencer.regs[0].word("rlt_ctrl_1_0");
    uvm_reg_data_t lane = word.insert('0, "module0_lane_repair_id", 1);
    spoil_write(word.get_address(), '0, lane, lane);
  endtask

  task automatic clock_misplaced();
    phase_line::type_id::set_type_override(misplaced_phase_line::get_type());
    note();
  endtask

  // Die A allows its remote twice the time of software's setting
  task automatic wait_too_long();
    ucie_reg_word  word  = vsequencer.regs[0].word("link_error_min_cycles");
    uvm_reg_data_t asked = word.insert('0, "adapter_timeout_cycles",
                                       SHORT_TIMEOUT);
    spoil_write(word.get_address(),
                word.insert('0, "adapter_timeout_cycles", 2 * SHORT_TIMEOUT),
                asked, asked);
  endtask

  // Die A accepts the lock of the old rate as the lock of the new one
  task automatic rate_early();
    wait (`FAULT_A_PORT.rate_req && `FAULT_A_PORT.rate != Rate4);
    note();
    force `FAULT_A_RATE.io_taken = 1'b1;
    @(negedge `FAULT_A_PORT.rate_req);
    release `FAULT_A_RATE.io_taken;
  endtask

  // Die A changes its request while the PHY still switches to the first rate
  task automatic rate_moved();
    wait (`FAULT_A_PORT.rate_req && `FAULT_A_PORT.rate != Rate4);
    #(10ns);
    if (!`FAULT_A_PORT.rate_req) return;
    note();
    force `FAULT_A_RATE.io_rate = Rate8;
    #(20ns);
    release `FAULT_A_RATE.io_rate;
  endtask

  // Die A ignores that its receiver still uses the local clock
  task automatic switch_ignored();
    note();
    @(negedge `FAULT_A_PORT.switch_req);
    force `FAULT_A_LTSM.rxClkReturned = 1'b1;
  endtask

  // Die A withdraws its request before the PHY has switched the clock
  task automatic switch_dropped();
    @(posedge `FAULT_A_PORT.switch_req);
    note();
    #(5ns);
    force `FAULT_A_LTSM.rxClkFromTxQReq = 1'b0;
    #(1us);
    release `FAULT_A_LTSM.rxClkFromTxQReq;
  endtask

  // After a reset at the high rate die B never requests the lowest rate from
  // its PHY
  task automatic no_request();
    wait (`FAULT_B_PORT.rate == Rate32);
    @(posedge `FAULT_B_PORT.reset);
    note();
    force `FAULT_B_PORT.rate_req = 1'b0;
  endtask

  // One group of the pattern in a test is lost on the wire
  task automatic group_lost();
    wait_state(LtsmStateValTrainCenter);
    wait_state(LtsmStateDataTrainCenter1);
    @(posedge tb.a_link.tx_valid);
    note();
    @(negedge tb.a_link.tx_valid);
    tb.a_link.cut_valid = 1'b1;
    @(posedge tb.a_link.tx_valid);
    @(negedge tb.a_link.tx_valid);
    tb.a_link.cut_valid = 1'b0;
  endtask

  // Returns once Valid from die A has been low for longer than within a burst
  task automatic wait_valid_rest();
    realtime low = 0;
    while (low < 10 * UI) begin
      #(UI / 2);
      low = tb.a_link.tx_valid === 1'b1 ? 0 : low + UI / 2;
    end
  endtask

  // One whole burst of a pattern in bursts is lost on the wire
  task automatic burst_lost();
    wait_state(LtsmStateDataTrainCenter1);
    @(posedge tb.a_link.tx_valid);
    wait_valid_rest();
    tb.a_link.cut_valid = 1'b1;
    note();
    @(posedge tb.a_link.tx_valid);
    wait_valid_rest();
    tb.a_link.cut_valid = 1'b0;
  endtask

  // Clock after the pattern of a test runs for one group too many. The
  // first additional edge occurs before the link monitor counts the gap as a
  // park.
  task automatic clock_rests_late();
    realtime last_edge;
    wait_state(LtsmStateDataTrainCenter1);
    @(posedge tb.a_link.tx_valid);
    @(posedge tb.a_link.rx_valid);
    last_edge = $realtime;
    fork : edges
      forever @(tb.a_link.rx_clk_p) last_edge = $realtime;
      while ($realtime < last_edge + HIGH_LOOK) #(LOOK_STEP);
    join_any
    disable edges;
    note();
    repeat (GROUP_UI / 2) begin
      force tb.a_link.rx_clk_p = 1'b1;
      force tb.a_link.rx_clk_n = 1'b0;
      #(UI);
      force tb.a_link.rx_clk_p = 1'b0;
      force tb.a_link.rx_clk_n = 1'b1;
      #(UI);
    end
    release tb.a_link.rx_clk_p;
    release tb.a_link.rx_clk_n;
  endtask

  task automatic burst_spoiled();
    @(tb.a_link.patterns_asked);
    note();
    @(posedge tb.a_link.tx_valid);
    #(3 * UI);
    force tb.a_link.noise = 1;
    #(4 * UI);
    release tb.a_link.noise;
  endtask

  // Lane 0 is wrong in a round of a sweep that the testbench intends to send
  // without an error
  task automatic round_spoiled();
    @(tb.a_link.patterns_asked);
    note();
    #(500 * UI);
    force tb.a_link.noise = 1;
    #(4 * UI);
    release tb.a_link.noise;
  endtask

  // Same fault in the round that the die itself sends, before the rounds of
  // the testbench
  task automatic round_own_wrong();
    @(posedge tb.a_link.sb_stop);
    @(posedge tb.a_link.tx_valid);
    note();
    #(500 * UI);
    force tb.a_link.noise = 1;
    #(4 * UI);
    release tb.a_link.noise;
    tb.a_link.noise = '0;
  endtask

  // Far die never receives the request for the results of such a round
  task automatic round_unanswered();
    int unsigned sent;
    @(tb.a_link.patterns_asked);
    sent = tb.a_link.patterns_sent;
    wait (tb.a_link.patterns_sent != sent);
    note();
    force tb.a_link.rx_sb_data = 1'b0;
    #(25us);
    release tb.a_link.rx_sb_data;
  endtask

  // Pattern that the die itself sends has a wrong bit, which the remote
  // never receives
  task automatic own_bit_wrong();
    @(tb.a_link.patterns_asked);
    note();
    @(posedge tb.a_link.tx_valid);
    force tb.a_link.tx_data[0] = 1'b0;
    #(50ns);
    release tb.a_link.tx_data[0];
  endtask

  // One Lane of an ordinary test carries other bits than those of the spec
  task automatic pattern_wrong();
    wait_state(LtsmStateValTrainCenter);
    wait_state(LtsmStateDataTrainCenter1);
    @(posedge tb.a_link.tx_valid);
    note();
    force tb.a_link.tx_data[5] = 1'b0;
    @(negedge tb.a_link.tx_valid);
    release tb.a_link.tx_data[5];
  endtask

  // Stream engine of die B misses one word of the second link, or receives
  // it for one clock too many
  task automatic word_at_engine(bit again);
    wait_state(LtsmStateActive);
    wait_state(LtsmStateDataTrainCenter1);
    wait_state(LtsmStateActive);
    @(posedge `FAULT_B_ENGINE.io_rx_valid);
    if (again) @(posedge `FAULT_B_ENGINE.clock);
    note();
    #(1ps);
    if (again) force `FAULT_B_ENGINE.io_rx_valid = 1'b1;
    else force `FAULT_B_ENGINE.io_rx_valid = 1'b0;
    @(posedge `FAULT_B_ENGINE.clock);
    #(1ps);
    release `FAULT_B_ENGINE.io_rx_valid;
  endtask

  // Last word of die A in a try that ends a link is lost. This word returns
  // the credits for the answer, and no later word can show the loss.
  task automatic lone_word_lost();
    wait_first_try();
    lose_next_word();
    note();
  endtask

  // Die B's receive queue receives the signal to drop its words long before the
  // link ends
  task automatic drop_alone();
    wait_first_try();
    force `FAULT_B_CONTROLLER.io_chipFacingIo_rxDrop = 1'b1;
    note();
    #(100ns);
    release `FAULT_B_CONTROLLER.io_chipFacingIo_rxDrop;
  endtask

  // Word that the PHY of die B has delivered never reaches FDI. It is the
  // first one of the first try, whose link ends much later. A word at the end
  // of a link may be lost, so its loss wouldn't be an error.
  task automatic fdi_word_lost();
    virtual word_if word_vif = vsequencer.m_word_agent[1].word_vif;
    wait_try_starts();
    @(negedge word_vif.rx_clock iff word_vif.rdi_gives === 1'b1);
    force `FAULT_B_CONTROLLER.ucieDigital_d2dAdapter.io_fdi_plValid = 1'b0;
    @(posedge word_vif.rx_clock);
    #(1ps);
    release `FAULT_B_CONTROLLER.ucieDigital_d2dAdapter.io_fdi_plValid;
    note();
  endtask

  // Word that the PHY of die B delivers in the last clocks before software
  // resets die B never reaches FDI. The test places the credits of die A at the
  // end of the link, so one of its tries has a word there.
  task automatic taken_word_lost();
    virtual word_if word_vif = vsequencer.m_word_agent[1].word_vif;
    uvm_reg_addr_t  reset = vsequencer.regs[1].word("ucieControllerRst")
                                              .get_address();
    bit             wrong_lanes;
    wait_first_try();
    while (!wrong_lanes) begin
      @(posedge tb.b_clocks.clk_chip iff
        tb.b_reg.a_valid === 1'b1 && tb.b_reg.a_address === reset &&
        tb.b_reg.a_opcode === 0 && word_vif.rx_reset === 1'b0);
      fork begin
        fork
          begin
            @(negedge word_vif.rx_clock iff word_vif.rdi_gives === 1'b1);
            force `FAULT_B_CONTROLLER.ucieDigital_d2dAdapter.io_fdi_plValid = 1'b0;
            @(posedge word_vif.rx_clock);
            wrong_lanes = word_vif.rx_reset === 1'b0;
            #(1ps);
          end
          @(posedge word_vif.rx_reset);
        join_any
        disable fork;
      end join
      release `FAULT_B_CONTROLLER.ucieDigital_d2dAdapter.io_fdi_plValid;
    end
    note();
  endtask

  // Die A's Adapter accepts no word on the link that follows a link down
  task automatic traffic_never_resumes();
    wait_state(LtsmStateActive);
    while (vsequencer.cfg.log[0].state() == LtsmStateActive) #(1ns);
    wait_state(LtsmStateActive);
    force `FAULT_A_CONTROLLER.ucieDigital_d2dAdapter.io_fdi_plTrdy = 1'b0;
    note();
  endtask

  // Once die B has answered LinkReset or Disabled, a stall of its RDI closes
  // its receive side ahead of the end of ACTIVE, while words of die A are in
  // flight
  task automatic stall_cuts_words();
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[1];
    train_log          log         = vsequencer.cfg.log[1];
    realtime           since;
    forever begin
      wait_state(LtsmStateActive);
      since = $realtime;
      while (!log.sent_since("LinkMgmt.Adapter0.Rsp.LinkReset", since) &&
             !log.sent_since("LinkMgmt.Adapter0.Rsp.Disable", since) &&
             phy_log_vif.rdi_state === FdiStateActive) #(1ns);
      while (phy_log_vif.stall_req !== 1'b1 && phy_log_vif.rdi_state === FdiStateActive) #(1ns);
      force `FAULT_B_CONTROLLER.ucieDigital_d2dAdapter.io_fdi_plValid = 1'b0;
      if (!run_outcome::fault_is_in) note();
      while (phy_log_vif.rdi_state === FdiStateActive) #(1ns);
      release `FAULT_B_CONTROLLER.ucieDigital_d2dAdapter.io_fdi_plValid;
      while (log.state() == LtsmStateActive) #(1ns);
    end
  endtask

  // Two words are lost, and some words between them arrive
  task automatic loss_spread();
    wait_first_try();
    lose_next_word();
    repeat (WORDS_BETWEEN) @(posedge `FAULT_B_ENGINE.io_rx_valid);
    lose_next_word();
    note();
  endtask

  // First word of a try reaches FDI of die B, with one UI of it wrong
  task automatic word_spoiled_in_try();
    wait_try_starts();
    flip_data_bits();
  endtask

  // Returns in the first try of a test that ends the link in each try
  task automatic wait_first_try();
    wait_try_starts();
    while (vsequencer.m_word_agent[0].word_vif.got_at.size() == 0) #(1ns);
  endtask

  // Test clears the recorded times directly before each try
  task automatic wait_try_starts();
    virtual word_if word_vif = vsequencer.m_word_agent[0].word_vif;
    wait_state(LtsmStateActive);
    while (word_vif.given_at.size() == 0) #(1ns);
    while (word_vif.given_at.size() > 0) #(1ns);
  endtask

  task automatic lose_next_word();
    @(posedge `FAULT_B_ENGINE.io_rx_valid);
    #(1ps);
    force `FAULT_B_ENGINE.io_rx_valid = 1'b0;
    @(posedge `FAULT_B_ENGINE.clock);
    #(1ps);
    release `FAULT_B_ENGINE.io_rx_valid;
  endtask

  // First word after the second training never reaches die B's engine
  task automatic first_word_lost();
    wait_state(LtsmStateActive);
    while (vsequencer.cfg.log[0].state() == LtsmStateActive) #(1ns);
    wait_state(LtsmStateActive);
    @(posedge `FAULT_B_ENGINE.io_rx_valid);
    note();
    #(1ps);
    force `FAULT_B_ENGINE.io_rx_valid = 1'b0;
    @(posedge `FAULT_B_ENGINE.clock);
    #(1ps);
    release `FAULT_B_ENGINE.io_rx_valid;
  endtask

  // During a training that has to be given up, every pattern of the tests
  // started by die A is wrong in the same way, so a pattern that is cut is
  // among them. The first task removes the second group, the next one makes a
  // Lane dead, and the last one removes the clock after the pattern. The other
  // trainings stay correct, as otherwise no link would come up for the next
  // try.
  function automatic bit own_test_in_vain();
    return vsequencer.cfg.debug_test[0].runs &&
           vsequencer.m_down_checker[0].link_error_ok;
  endfunction

  task automatic wait_own_test();
    while (!own_test_in_vain()) #(1ns);
    if (!run_outcome::fault_is_in) note();
  endtask

  task automatic groups_missing();
    wait_state(LtsmStateActive);
    forever begin
      wait_own_test();
      @(negedge tb.a_link.tx_valid);
      if (!own_test_in_vain()) continue;
      tb.a_link.cut_valid = 1'b1;
      fork : group
        begin
          @(posedge tb.a_link.tx_valid);
          @(negedge tb.a_link.tx_valid);
        end
        #(WORD_UI * UI);
      join_any
      disable group;
      tb.a_link.cut_valid = 1'b0;
      wait_valid_rest();
    end
  endtask

  task automatic bits_missing();
    wait_state(LtsmStateActive);
    forever begin
      wait_own_test();
      force tb.a_link.tx_data[5] = 1'b0;
      while (own_test_in_vain()) #(1ns);
      release tb.a_link.tx_data[5];
    end
  endtask

  task automatic clock_stops_soon();
    wait_state(LtsmStateActive);
    forever begin
      wait_own_test();
      @(negedge tb.a_link.rx_valid);
      #(GROUP_UI * UI);
      if (tb.a_link.rx_valid !== 1'b0 ||
          !own_test_in_vain()) continue;
      force tb.a_link.rx_clk_p = 1'b0;
      force tb.a_link.rx_clk_n = 1'b0;
      fork : rest
        @(posedge tb.a_link.rx_valid);
        #(WORD_UI * UI);
      join_any
      disable rest;
      release tb.a_link.rx_clk_p;
      release tb.a_link.rx_clk_n;
    end
  endtask

  // Die A gives up at the high rate and never requests the lowest one again
  task automatic stays_fast();
    forever begin
      wait (`FAULT_A_PORT.rate == Rate32 && `FAULT_A_PORT.rate_req);
      @(negedge `FAULT_A_PORT.rate_req);
      if (!run_outcome::fault_is_in) note();
      force `FAULT_A_RATE.io_set_valid = 1'b0;
      @(posedge `FAULT_A_PORT.reset);
      release `FAULT_A_RATE.io_set_valid;
    end
  endtask

  // Die B retrains the new link after its controller was reset, as if the
  // request from before had survived
  task automatic retrain_survives();
    ucie_retrain_seq redo  = ucie_retrain_seq::type_id::create("redo");
    uvm_reg_addr_t   reset = vsequencer.regs[1].word("ucieControllerRst")
                                               .get_address();

    // Every run also resets the controllers before its first training
    wait_state(LtsmStateActive);
    @(posedge tb.b_clocks.clk_chip iff
      tb.b_reg.a_valid === 1'b1 && tb.b_reg.a_address === reset &&
      tb.b_reg.a_opcode === 0);
    while (vsequencer.cfg.log[1].state() != LtsmStateSbinit) #(1ns);
    while (vsequencer.cfg.log[1].state() != LtsmStateActive) #(1ns);
    redo.cfg  = vsequencer.cfg;
    redo.regs = vsequencer.regs[1];
    redo.log  = vsequencer.cfg.log[1];
    redo.ask  = 1;
    note();
    redo.start(vsequencer.register_sequencer[1]);
  endtask

  // The PHY requests LinkReset although no Adapter has agreed to it
  task automatic down_too_early();
    sb_packet packet = new("down");
    packet.header = sb_packet::vendor_message(16'h0109, '0, 3'b110);
    packet.header[sb_packet::SOURCE_BIT +: 3] = 3'b010;
    packet.fix_parity();
    wait_state(LtsmStateActive);
    tb.a_link.relay_packets();
    #(IN_RETRAIN);
    tb.a_link.sb_extra.push_back(packet.raw());
    note();
  endtask

  // Die A's Protocol Layer requests LinkError and FDI doesn't follow
  task automatic late_error_lost();
    ucie_reg_word  word  = vsequencer.regs[0].word("proto_link_reset");
    uvm_reg_data_t error = word.insert('0, "proto_link_error", 1);
    spoil_write(word.get_address(), '0, error, error);
  endtask

  // Write to the control of the training has no effect
  task automatic control_lost(string field);
    ucie_reg_word  word = vsequencer.regs[0].word("train_ctrl_finish");
    uvm_reg_data_t bits = word.insert('0, field, 1);
    spoil_write(word.get_address(), '0, bits, bits);
  endtask

  // Queue shows a local result without a job. The first read after an abort
  // that finds the queue empty ends that step, and the next read occurs before
  // any new job.
  task automatic old_result();
    ucie_reg_word  ctrl  = vsequencer.regs[0].word("train_ctrl_finish");
    ucie_reg_word  word  = vsequencer.regs[0].word("train_result_pass_vec");
    uvm_reg_addr_t control = ctrl.get_address();
    uvm_reg_data_t abort = ctrl.insert('0, "train_ctrl_abort", 1);
    uvm_reg_data_t set   = word.insert('0, "train_result_valid", 1);
    uvm_reg_data_t clear = word.insert('0, "train_result_is_remote", 1);
    uvm_reg_addr_t address;
    @(negedge tb.a_clocks.clk_chip iff
      tb.a_reg.a_valid === 1'b1 && tb.a_reg.a_opcode === 0 &&
      tb.a_reg.a_address === control &&
      (tb.a_reg.a_data & abort) !== 0);
    do begin
      @(negedge tb.a_clocks.clk_chip);
      if (tb.a_reg.a_valid === 1'b1) address = tb.a_reg.a_address;
    end while (tb.a_reg.d_valid !== 1'b1 ||
               address != word.get_address() ||
               (tb.a_reg.d_data & set) !== 0);
    next_cycle();
    spoil_reads("train_result_pass_vec", 1, set, clear, 0);
  endtask

  // Answer to the remote's parameters contains another rate
  task automatic param_answer_wrong();
    link_agent_pkg::sb_edit_t edit = '0;
    edit.match                   = sb_packet::match_message(sb_packet::OP_MSG_DATA, 16'hAA00);
    edit.care                    = sb_packet::message_bits();
    edit.data_flip               = 64'h1;
    edit.flip[sb_packet::DP_BIT] = 1'b1;
    wait_state(LtsmStateSbinit);
    tb.a_link.edit_packet(edit);
    note();
  endtask

  // A set reserved bit makes a die drop the message
  task automatic reserved_counts();
    forever begin
      @(tb.a_link.sb_edits_asked);
      if (tb.a_link.sb_edit.flip != 0)
        tb.a_link.sb_edit.flip[sb_packet::CP_BIT] ^= 1'b1;
      note();
    end
  endtask

  // Dies use stored capabilities and ignore the ones that are advertised
  task automatic offer_taken();
    forever begin
      @(tb.a_link.sb_edits_asked or tb.b_link.sb_edits_asked);
      tb.a_link.sb_edit.flip      = '0;
      tb.a_link.sb_edit.data_flip = '0;
      tb.b_link.sb_edit.flip      = '0;
      tb.b_link.sb_edit.data_flip = '0;
      note();
    end
  endtask

  // FDI stalls in a state without traffic
  task automatic stall_in_reset();
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[0];
    wait_state(LtsmStateParam);
    @(negedge phy_log_vif.clock);
    force `FAULT_A_ADAPTER.io_fdi_plStallReq = 1'b1;
    note();
    repeat (STALL_CYCLES) @(negedge phy_log_vif.clock);
    release `FAULT_A_ADAPTER.io_fdi_plStallReq;
  endtask

  // RDI starts a stall only when it is about to return to Active
  task automatic stall_in_retrain();
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[0];
    @(posedge phy_log_vif.clock iff rdi_shows(0, FdiStateRetrain));
    #(IN_RETRAIN);
    @(negedge phy_log_vif.clock);
    force `FAULT_A_ADAPTER.io_rdi_plStallReq = 1'b1;
    note();
    repeat (STALL_CYCLES) @(negedge phy_log_vif.clock);
    release `FAULT_A_ADAPTER.io_rdi_plStallReq;
  endtask

  // Faults of pl_inband_pres. On FDI it stays high into LinkReset, and on RDI
  // it rises for a new link while the old one is still going down.
  task automatic present_when_down();
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[0];
    @(posedge phy_log_vif.clock iff
      `FAULT_A_ADAPTER.io_fdi_plStateSts === FdiStateLinkReset);
    @(negedge phy_log_vif.clock);
    force `FAULT_A_ADAPTER.io_fdi_plInbandPres = 1'b1;
    note();
    repeat (STALL_CYCLES) @(negedge phy_log_vif.clock);
    release `FAULT_A_ADAPTER.io_fdi_plInbandPres;
  endtask

  task automatic present_too_soon();
    virtual phy_log_if phy_log_vif = vsequencer.cfg.phy_log_vif[0];
    @(posedge phy_log_vif.clock iff rdi_shows(0, FdiStateLinkReset) &&
      `FAULT_A_ADAPTER.io_rdi_plInbandPres === 1'b0);
    @(negedge phy_log_vif.clock);
    force `FAULT_A_ADAPTER.io_rdi_plInbandPres = 1'b1;
    note();
    repeat (STALL_CYCLES) @(negedge phy_log_vif.clock);
    release `FAULT_A_ADAPTER.io_rdi_plInbandPres;
  endtask

  // Request contains the second clock phase together with 4 GT/s
  task automatic phase_asked_for();
    link_agent_pkg::sb_edit_t edit = '0;
    edit.match                   = sb_packet::match_message(sb_packet::OP_MSG_DATA, 16'hA500);
    edit.care                    = sb_packet::message_bits();
    edit.data_flip               = 64'h400;
    edit.flip[sb_packet::DP_BIT] = 1'b1;
    wait_state(LtsmStateSbinit);
    tb.a_link.edit_packet(edit);
    note();
  endtask

  // Far die handles a request of its remote as one of its own software
  task automatic remote_is_own();
    force `FAULT_FAR_TARGET(req_bits_remote) = 1'b0;
    note();
  endtask

  // Poison bit never reaches the requester
  task automatic poison_lost();
    forever begin
      @(tb.b_link.sb_edits_asked);
      if (tb.b_link.sb_edit.flip[sb_packet::EP_BIT] &&
          tb.b_link.sb_edit.data_flip == 0) begin
        tb.b_link.sb_edit.flip = '0;
        note();
      end
    end
  endtask

  task automatic answer_lost();
    wait (tb.a_link.sb_extra.size() > LOST_BEHIND);
    tb.b_link.drop_packets(64'(sb_packet::OP_CPL_64), 64'h1f);
    note();
    wait (tb.b_link.sb_dropped > 0);
    tb.b_link.release_packets();
  endtask

  // One answer to a repeated read has another value
  task automatic repeat_changed();
    sb_edit_t edit = '0;
    edit.match                   = 64'(sb_packet::OP_CPL_64);
    edit.care                    = 64'h1f;
    edit.data_flip[0]            = 1;
    edit.flip[sb_packet::DP_BIT] = 1;
    edit.flip[sb_packet::CP_BIT] = 1;
    wait (tb.a_link.sb_extra.size() > LOST_BEHIND);
    tb.b_link.edit_packet(edit);
    note();
  endtask

  // RDI of the die for which the testbench requests Active stays in Reset, until
  // the test withdraws the request
  task automatic late_failure_untold();
    virtual phy_log_if phy_log_vif [NUM_DIES] = vsequencer.cfg.phy_log_vif;
    while (!phy_log_vif[0].asking && !phy_log_vif[1].asking) #(1ns);
    if (phy_log_vif[0].asking) begin
      force `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.io_rdi_plStateSts = '0;
    end else begin
      force `FAULT_B_CONTROLLER.ucieDigital_logicalPhy.io_rdi_plStateSts = '0;
    end
    note();
    while (phy_log_vif[0].asking || phy_log_vif[1].asking) #(1ns);
    release `FAULT_A_CONTROLLER.ucieDigital_logicalPhy.io_rdi_plStateSts;
    release `FAULT_B_CONTROLLER.ucieDigital_logicalPhy.io_rdi_plStateSts;
  endtask

  task automatic sender_known();
    sb_packet::type_id::set_type_override(known_sender_packet::get_type());
    note();
  endtask

  // One field of the write that starts the training is lost
  task automatic raw_format_lost();
    ucie_reg_word word = vsequencer.regs[0].word("raw_format_enable");
    spoil_write(word.get_address(), '0,
                word.insert('0, "raw_format_enable", 1),
                word.insert('0, "start_link_training", 1));
  endtask

  // Bit reads 0 from the first link on, so later starts appear to be
  // ignored
  task automatic start_bit_lost();
    ucie_reg_word word = vsequencer.regs[0].word("raw_format_enable");
    wait_state(LtsmStateActive);
    spoil_reads("raw_format_enable", START_READS, '0,
                word.insert('0, "start_link_training", 1), 0);
  endtask

  // Die A reports a link change by hardware that didn't occur, or hides one
  // that did
  task automatic bw_changed_wrong(bit status_reported);
    uvm_reg_data_t bits = vsequencer.regs[0].word("raw_format_enable").insert(
      '0, "hw_auton_bw_changed", 1);
    wait_state(LtsmStateActive);
    spoil_reads("raw_format_enable", BW_READS, status_reported ? bits : '0,
                status_reported ? '0 : bits, 0);
  endtask

  // Once the two directions use different Lanes, the register shows the map of
  // the transmitter
  task automatic tx_map_shown();
    train_log      log = vsequencer.cfg.log[0];
    uvm_reg_data_t lane_map_value;
    while (log.kept_rx_lanes == 0 || log.kept_rx_lanes == log.tx_lanes() ||
           log.state() != LtsmStateActive) #(1ns);
    lane_map_value = log.tx_lanes();
    spoil_reads("current_lane_map_lo_m0", 1, lane_map_value, ~lane_map_value, 0);
  endtask

  // Failed training clears the map
  task automatic map_not_kept();
    while (vsequencer.cfg.log[0].kept_rx_lanes == 0) #(1ns);

    // Next read of the map occurs once the die has given up. Its log can
    // still be in REPAIR then, as no message shows that the training with a
    // silent remote was given up.
    wait_state(LtsmStateRepair);
    spoil_reads("current_lane_map_lo_m0", 1, '0, '1, 0);
  endtask

  // As above if die A receives on half of the Lanes. The map then shows all
  // Lanes after a failed retrain
  task automatic map_widened();
    while (vsequencer.cfg.log[0].state() != LtsmStatePhyRetrain ||
           vsequencer.cfg.log[0].kept_rx_lanes inside {0, 'hFFFF}) #(1ns);
    spoil_reads("current_lane_map_lo_m0", 1, 'hFFFF, '0, 0);
  endtask

  task automatic spoil_reads(
    string name, int count, uvm_reg_data_t set, uvm_reg_data_t clear,
    bit random
  );
    uvm_reg_addr_t target = vsequencer.regs[0].word(name).get_address();
    uvm_reg_addr_t address;
    while (count > 0) begin
      @(negedge tb.a_clocks.clk_chip);
      if (tb.a_reg.a_valid === 1'b1) address = tb.a_reg.a_address;
      if (tb.a_reg.d_valid !== 1'b1 || address != target) continue;
      held_data = random ? $urandom_range(CODE_TOP) :
                           (tb.a_reg.d_data | set) & ~clear;
      force tb.dut_a.u_die.reg_0_d_bits_data = held_data;
      if (!run_outcome::fault_is_in) note();
      next_cycle();
      release tb.dut_a.u_die.reg_0_d_bits_data;
      count--;
    end
  endtask

  function automatic uvm_reg_addr_t tries_address();
    return vsequencer.regs[0].word("ucieRetryTrainingAmt").get_address();
  endfunction

  task automatic spoil_write(
    uvm_reg_addr_t target, uvm_reg_data_t set, uvm_reg_data_t clear,
    uvm_reg_data_t wanted
  );
    @(negedge tb.a_clocks.clk_chip iff
      tb.a_reg.a_valid === 1'b1 && tb.a_reg.a_address === target &&
      tb.a_reg.a_opcode === 0 &&
      (tb.a_reg.a_data & wanted) === wanted);
    held_data = (tb.a_reg.a_data & ~clear) | set;
    force tb.a_reg.a_data = held_data;
    note();
    @(posedge tb.a_clocks.clk_chip iff tb.a_reg.a_ready === 1'b1);
    #(1ps);
    release tb.a_reg.a_data;
  endtask

  // Transmitters turn on as soon as the link is down and stay on until the
  // first message of the next training
  task automatic mine_lanes_down();
    int unsigned earlier;
    wait_state(LtsmStateActive);
    while (vsequencer.cfg.phy_log_vif[0].ltsm_state !== LtsmStateTrainError) #(1ns);
    earlier = vsequencer.cfg.log[0].visits(LtsmStateSbinit);
    force tb.a_link.tx_data  = 16'h0;
    force tb.a_link.tx_valid = 1'b0;
    force tb.a_link.tx_track = 1'b0;
    note();
    `uvm_info("fault_moment", "data, Valid and Track driven from TRAINERROR", UVM_LOW)
    while (vsequencer.cfg.phy_log_vif[0].ltsm_state === LtsmStateTrainError) #(1ns);
    `uvm_info("fault_moment", $sformatf("the die is in state 0x%0h, still driven",
      vsequencer.cfg.phy_log_vif[0].ltsm_state), UVM_LOW)
    @(posedge tb.a_link.tx_sb_clk);
    release tb.a_link.tx_data;
    release tb.a_link.tx_valid;
    release tb.a_link.tx_track;
    `uvm_info("fault_moment", "released in SBINIT", UVM_LOW)
  endtask

  // 15 of the 16 data Lanes float briefly within a test
  task automatic mine_lanes_free();
    wait_state(LtsmStateDataTrainCenter1);
    force tb.a_link.tx_data[15:1] = 15'hzzzz;
    note();
    #(1.25ns);
    release tb.a_link.tx_data[15:1];
  endtask

  // Lane that stays in use turns off briefly during a repair. Lane 0 can be
  // in the half that is dropped, so one Lane of each half turns off.
  task automatic repair_lets_go();
    wait_state(LtsmStateRepair);
    #(200ns);
    force tb.a_link.tx_data[0]              = 1'bz;
    force tb.a_link.tx_data[UCIE_LANES - 1] = 1'bz;
    note();
    #(1.25ns);
    release tb.a_link.tx_data[0];
    release tb.a_link.tx_data[UCIE_LANES - 1];
  endtask

  // Lanes that the repair drops are still driven after it
  task automatic repair_stays_on();
    wait_state(LtsmStateRepair);
    force tb.a_link.tx_data = '0;
    note();
    while (vsequencer.cfg.log[0].state() == LtsmStateRepair) #(1ns);
    #(100ns);
    release tb.a_link.tx_data;
  endtask

  // Returns once die A drops some of its Lanes in the state. A pass without a
  // bad Lane is skipped, and so is the end of the state itself.
  task automatic wait_narrowed(output realtime since);
    ltsm_state_e state;
    bit          narrowed;
    while (!narrowed) begin
      wait_for_moment();
      since = $realtime;
      state = vsequencer.cfg.log[0].state();
      while (!narrowed && vsequencer.cfg.log[0].state() == state) begin
        #(100ps);
        narrowed = !(tb.a_link.released[UCIE_LANES-1:0] inside {'0, '1});
      end
    end
  endtask

  // Lanes that die A drops stay on until its answer has been sent. AT_STATE
  // selects the state.
  task automatic width_set_late();
    realtime since;
    wait_narrowed(since);
    force tb.a_link.tx_data = '0;
    note();
    while (!degrade_answered(since)) #(1ns);
    #(20ns);
    release tb.a_link.tx_data;
  endtask

  // The other half turns off as well, but only until the answer has been sent
  task automatic width_set_wrong();
    realtime since;
    wait_narrowed(since);
    force tb.a_link.tx_data = 'z;
    note();
    while (!degrade_answered(since)) #(1ns);
    release tb.a_link.tx_data;
  endtask

  function automatic bit degrade_answered(realtime since);
    return
      vsequencer.cfg.log[0].sent_since("MBINIT.REPAIRMB apply degrade resp",
                                       since) ||
      vsequencer.cfg.log[0].sent_since("MBTRAIN.REPAIR Apply degrade resp",
                                       since);
  endfunction

  task automatic mine_data_high();
    wait_state(LtsmStateRepairVal);
    force tb.a_link.tx_data = 16'hffff;
    note();
    while (vsequencer.cfg.log[0].state() == LtsmStateRepairVal) #(1ns);
    release tb.a_link.tx_data;
  endtask

  // Ends the pattern after this many groups of 8 UI
  task automatic mine_short(ltsm_state_e state, int groups);
    int seen;
    wait_state(state);
    repeat (groups) @(posedge tb.a_link.tx_valid);
    @(negedge tb.a_link.tx_valid);
    #(3 * UI + UI / 2);
    force tb.a_link.tx_valid = 1'b0;
    force tb.a_link.tx_data  = 16'h0;
    force tb.a_link.tx_clk_p = 1'b0;
    force tb.a_link.tx_clk_n = 1'b1;
    note();
    #(8 * 256 * UI + 64 * UI);
    release tb.a_link.tx_valid;
    release tb.a_link.tx_data;
    release tb.a_link.tx_clk_p;
    release tb.a_link.tx_clk_n;
  endtask

  task automatic mine_clk_short();
    wait_state(LtsmStateRepairClk);
    repeat (16 * 32) @(posedge tb.a_link.tx_clk_p);
    @(negedge tb.a_link.tx_clk_p);
    #(UI / 4);
    force tb.a_link.tx_clk_p = 1'b0;
    force tb.a_link.tx_clk_n = 1'b1;
    force tb.a_link.tx_track = 1'b0;
    note();
    #(48 * 100 * UI);
    release tb.a_link.tx_clk_p;
    release tb.a_link.tx_clk_n;
    release tb.a_link.tx_track;
  endtask

  // Every packet of both dies is followed by a gap of only 8 bits
  task automatic mine_sb_gap();
    wait_state(LtsmStateParam);
    tb.a_link.sb_gap_bits = 8;
    tb.b_link.sb_gap_bits = 8;
    tb.a_link.relay_packets();
    tb.b_link.relay_packets();
    note();
  endtask

  task automatic mine_time(string name, string field, int cycles);
    ucie_reg_word  word = vsequencer.regs[0].word(name);
    uvm_reg_data_t all  = word.field_mask(field);
    spoil_write(word.get_address(), word.insert('0, field, cycles), all, '0);
    `uvm_info("fault_moment", {field, " written short"}, UVM_LOW)
  endtask

  // Die A waits far too long for a missing answer, as the testbench writes a
  // shorter timeout and the die receives the largest value of the field
  task automatic mine_no_timeout();
    ucie_reg_word  word  = vsequencer.regs[0].word("handshake_timeout_cycles");
    uvm_reg_data_t all   = word.field_mask("handshake_timeout_cycles");
    uvm_reg_data_t asked = word.insert('0, "handshake_timeout_cycles",
                                       STATE_CYCLES);
    spoil_write(word.get_address(),
                word.insert('0, "handshake_timeout_cycles", 32'h00ff_ffff), all,
                asked);
  endtask

  task automatic mine_high_in(ltsm_state_e state);
    while (!phy_shows(0, state)) #(1ns);
    force tb.a_link.tx_data = 16'hffff;
    note();
    while (vsequencer.cfg.phy_log_vif[0].ltsm_state === state) #(1ns);
    release tb.a_link.tx_data;
    `uvm_info("fault_moment", "data high for the whole state", UVM_LOW)
  endtask

  task automatic mine_track_high();
    wait_state(LtsmStateReversalMb);
    force tb.a_link.tx_track = 1'b1;
    note();
    while (vsequencer.cfg.log[0].state() inside {LtsmStateReversalMb, LtsmStateRepairMb})
      #(1ns);
    release tb.a_link.tx_track;
  endtask

  task automatic mine_watch();
    fork
      for (int i = 0; i < 2; i++) begin
        automatic int die = i;
        fork
          forever begin
            logic [3:0] previous_state = vsequencer.cfg.phy_log_vif[die].rdi_state;
            @(vsequencer.cfg.phy_log_vif[die].rdi_state);
            `uvm_info("fault_moment", $sformatf(
              "RDI of die %0d from 0x%0h to 0x%0h", die, previous_state,
              vsequencer.cfg.phy_log_vif[die].rdi_state), UVM_LOW)
          end
        join_none
      end
      begin
        #(30us);
        `uvm_info("fault_moment", $sformatf("30 us later RDI is 0x%0h and 0x%0h",
          vsequencer.cfg.phy_log_vif[0].rdi_state,
          vsequencer.cfg.phy_log_vif[1].rdi_state), UVM_LOW)
      end
    join_none
  endtask

  task automatic mine_frame(int ui);
    wait_requests(WORD_UI);
    mine_watch();
    @(posedge tb.a_link.tx_valid);
    #((ui - 1) * UI + UI / 10);
    tb.a_link.noise_valid = 1;
    note();
    #(UI);
    tb.a_link.noise_valid = 0;
  endtask

  task automatic mine_parity();
    wait_requests(WORD_UI);
    mine_watch();
    sb_bit(1'b0);
  endtask

  // Status register reports no internal error
  task automatic internal_error_hidden();
    wait_state(LtsmStateActive);
    spoil_reads("uncorr_err_status", ALL_READS, 0, 64'h4, 0);
  endtask

  // Answer timeout of die A is half of the setting
  task automatic waits_too_short();
    ucie_reg_word  word  = vsequencer.regs[0].word("handshake_timeout_cycles");
    uvm_reg_data_t asked = word.insert('0, "handshake_timeout_cycles",
                                       STATE_CYCLES);
    spoil_write(word.get_address(),
                word.insert('0, "handshake_timeout_cycles", STATE_CYCLES / 2),
                word.field_mask("handshake_timeout_cycles"), asked);
  endtask

  // Neither die receives the answer to a request to enter TRAINERROR
  task automatic mine_no_answer();
    wait_state(LtsmStateParam);
    tb.a_link.drop_packets(
      sb_packet::match_message(sb_packet::OP_MSG, 16'hEA00),
      sb_packet::message_bits());
    tb.b_link.drop_packets(
      sb_packet::match_message(sb_packet::OP_MSG, 16'hEA00),
      sb_packet::message_bits());
    note();
    forever begin
      @(tb.a_link.sb_dropped or tb.b_link.sb_dropped);
      `uvm_info("fault_moment", $sformatf("answers lost so far %0d and %0d",
        tb.a_link.sb_dropped, tb.b_link.sb_dropped), UVM_LOW)
    end
  endtask

  // Register shows 8 Lanes for a link of 16
  task automatic width_code_wrong();
    ucie_reg_word word = vsequencer.regs[0].word("raw_format_enable");

    // Earlier polls would use up the reads
    wait_state(LtsmStateLinkInit);
    spoil_reads("raw_format_enable", ALL_READS,
                word.insert('0, "link_width_enabled", 1),
                word.insert('0, "link_width_enabled", 2), 0);
  endtask

  // Valid is held low instead of being turned off once its check is complete
  task automatic valid_stays_on();
    wait_state(LtsmStateRepairVal);
    repeat (128) @(posedge tb.a_link.tx_valid iff
      tb.a_link.tx_valid === 1'b1);
    @(negedge tb.a_link.tx_valid);
    force tb.a_link.tx_valid = 1'b0;
    note();
    while (vsequencer.cfg.phy_log_vif[0].ltsm_state === LtsmStateRepairVal) #(1ns);
    release tb.a_link.tx_valid;
  endtask

  // Clock continues during the change of rate
  task automatic clock_runs_on();
    logic level = 1'b0;
    while (!phy_shows(0, LtsmStateSpeedIdle)) #(1ns);
    note();
    while (vsequencer.cfg.phy_log_vif[0].ltsm_state === LtsmStateSpeedIdle) begin
      level = !level;
      if (level) force tb.a_link.tx_clk_p = 1'b1;
      else force tb.a_link.tx_clk_p = 1'b0;
      #(UI);
    end
    release tb.a_link.tx_clk_p;
  endtask

  // Last cycle of the clock is missing in one iteration of its pattern
  task automatic init_cycle_lost();
    wait_state(LtsmStateRepairClk);
    repeat (16 * 40 + 15) @(posedge tb.a_link.tx_clk_p iff
      tb.a_link.tx_clk_p === 1'b1);
    @(negedge tb.a_link.tx_clk_p);
    #(UI / 4);
    force tb.a_link.tx_clk_p = 1'b0;
    note();
    #(2 * UI);
    release tb.a_link.tx_clk_p;
  endtask

  // Track is high in the idle time of one iteration
  task automatic init_rest_high();
    wait_state(LtsmStateRepairClk);
    repeat (16 * 40) @(posedge tb.a_link.tx_track iff
      tb.a_link.tx_track === 1'b1);
    #(UI / 4);
    force tb.a_link.tx_track = 1'b1;
    note();
    #(4 * UI);
    release tb.a_link.tx_track;
  endtask

  task automatic init_frame_short();
    wait_state(LtsmStateRepairVal);
    repeat (40) @(posedge tb.a_link.tx_valid iff
      tb.a_link.tx_valid === 1'b1);
    #(3 * UI);
    force tb.a_link.tx_valid = 1'b0;
    note();
    #(2 * UI);
    release tb.a_link.tx_valid;
  endtask

  // Valid continues for 64 UI without a clock
  task automatic init_clock_stops();
    wait_state(LtsmStateRepairVal);
    repeat (40) @(posedge tb.a_link.tx_valid iff
      tb.a_link.tx_valid === 1'b1);
    @(negedge tb.a_link.tx_clk_p);
    #(UI / 4);
    force tb.a_link.tx_clk_p = 1'b0;
    note();
    #(64 * UI);
    release tb.a_link.tx_clk_p;
  endtask

  // One UI is wrong on one Lane, which its receiver has to tolerate
  task automatic lane_number_wrong();
    logic level;
    wait_state(LtsmStateReversalMb);
    repeat (40) @(posedge tb.a_link.tx_valid iff
      tb.a_link.tx_valid === 1'b1);
    #(UI / 10);
    level = tb.a_link.tx_data[3];
    if (level) force tb.a_link.tx_data[3] = 1'b0;
    else force tb.a_link.tx_data[3] = 1'b1;
    note();
    #(UI);
    release tb.a_link.tx_data[3];
  endtask

  // One edge in the middle of a packet is a quarter of a bit late
  task automatic sb_bit_late();
    realtime t_edge;
    wait_state(LtsmStateDataTrainCenter1);
    do begin
      t_edge = $realtime;
      @(posedge tb.a_link.rx_sb_clk);
    end while ($realtime - t_edge < SB_IDLE);
    repeat (SB_BIT) @(negedge tb.a_link.rx_sb_clk);
    force tb.a_link.rx_sb_clk = 1'b0;
    note();
    #(0.75 * 1.25ns);
    force tb.a_link.rx_sb_clk = 1'b1;

    // Released ahead of the falling edge, as a released signal keeps its level
    // until the next change
    #(0.2 * 1.25ns);
    release tb.a_link.rx_sb_clk;
  endtask

  // Data is high for ten bits between two packets
  task automatic sb_rests_high();
    wait_state(LtsmStateDataTrainCenter1);
    @(posedge tb.a_link.rx_sb_clk);
    repeat (63) @(negedge tb.a_link.rx_sb_clk);
    #(5 * 1.25ns);
    force tb.a_link.rx_sb_data = 1'b1;
    note();
    #(10 * 1.25ns);
    release tb.a_link.rx_sb_data;
  endtask
endmodule

bind tb fault_injector u_faults ();

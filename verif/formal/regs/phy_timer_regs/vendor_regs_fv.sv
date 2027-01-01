// Checks the offset, access type, reset value, stickiness and port of each
// field of the PHY vendor block, and that no other bit reads or changes.
// Offsets are from the block's base, 3000h. rst is the reset of the block's
// domain. Which chip resets reach it, and what the remote may write, is checked
// elsewhere (verif/README.md).

module vendor_regs_fv #(
  // Start values that differ between builds, taken from the wrapper's own
  parameter logic [7:0] RX_TERM_START = 8'h00,
  parameter logic [7:0] REMOTE_RX_TERM_START = 8'h00,
  parameter logic PART_TERMINATED_START = 1'b0,
  parameter logic [1:0] PART_RX_CLOCK_MODE_START = 2'b00,
  parameter logic [15:0] VENDOR_ID_START = 16'd0,
  parameter logic [3:0] TX_WORDS_START = 4'd0,
  parameter logic [3:0] RX_WORDS_START = 4'd0
) (
  input logic clk,
  input logic rst,
  input logic link_rst,
  input logic req_valid,
  input logic req_ready,
  input logic req_read,
  input logic [9:0] req_index,
  input logic [31:0] req_data,
  input logic [3:0] req_mask,
  input logic rsp_valid,
  input logic rsp_ready,
  input logic [31:0] rsp_data,

  // Inputs from the hardware
  input logic trainer_jobTaken,
  input logic trainer_jobBusy,
  input logic trainer_swActive,
  input logic trainer_waitingForJob,
  input logic trainer_sweepWaiting,
  input logic trainer_phaseReq_valid,
  input logic [1:0] trainer_phaseReq_bits,
  input logic trainer_txHold,
  input logic trainer_rxHold,
  input logic trainer_refused,
  input logic trainer_overflow,
  input logic trainer_calPending,
  input logic [3:0] trainer_fifoLevel,
  input logic [4:0] trainer_substate,
  input logic [23:0] trainer_residencyLeft,
  input logic trainer_remoteEdges_valid,
  input logic [7:0] trainer_remoteEdges_bits_left,
  input logic [7:0] trainer_remoteEdges_bits_right,
  input logic trainer_remoteSwing_valid,
  input logic [4:0] trainer_remoteSwing_bits,
  input logic trainer_result_valid,
  input logic [19:0] trainer_result_bits_passVec,
  input logic trainer_result_bits_aggregatePass,
  input logic [3:0] trainer_result_bits_seq,
  input logic trainer_result_bits_isRemote,
  input logic rxRecal_busy,
  input logic rxRecal_tracking,
  input logic rxRecal_adjustPending,
  input logic [1:0] rxRecal_lastStatus,
  input logic rxRecal_timedOut,
  input logic sidebandFaults_routeFromAdapter,
  input logic sidebandFaults_routeFromPhy,
  input logic sidebandFaults_routeFromRemote,
  input logic sidebandFaults_unhandledMessage,
  input logic sidebandFaults_rxQueueFull,
  input logic sidebandFaults_parity,
  input logic sidebandFaults_packetLost,

  // Outputs of the block
  input logic toPhy_remoteRxTerminated,
  input logic [4:0] toPhy_remoteRxPostambleWords,
  input logic toPhy_txClkParkLow,
  input logic [15:0] vendor_id,
  input logic [3:0] toPhy_txWordsInPhy,
  input logic [3:0] toPhy_rxWordsInPhy,
  input logic [7:0] toPhy_rxTermAtRate,
  input logic [7:0] toPhy_remoteRxTermAtRate,
  input logic toPhy_trainer_swJobsEn,
  input logic toPhy_trainer_autoFinishEn,
  input logic toPhy_trainer_hwFullRate,
  input logic toPhy_tsOverrideEnable,
  input logic [23:0] toPhy_trainer_finishWatermark,
  input logic trainingIrq,
  input logic toPhy_rxRecal_enable,
  input logic [8:0] toPhy_rxRecal_adjust_bits,
  input logic toPhy_rxRecal_adjust_valid,
  input logic toPhy_rxRecal_start,
  input logic toPhy_rxRecal_finish,
  input logic toPhy_trainer_job_valid,
  input logic toPhy_trainer_job_bits_testKind,
  input logic [1:0] toPhy_trainer_job_bits_clockPhase,
  input logic [4:0] toPhy_trainer_job_bits_substate,
  input logic toPhy_trainer_finish,
  input logic toPhy_trainer_abort,
  input logic toPhy_trainer_fifoPop,
  input logic toPhy_trainer_repeat,
  input logic toPhy_trainer_fail,
  input logic toPhy_trainer_phaseDone,
  input logic toPhy_trainer_swCalDone,
  input logic [7:0] toPhy_trainer_ourEdges_left,
  input logic [7:0] toPhy_trainer_ourEdges_right,
  input logic [23:0] toPhy_trainer_timeoutCycles,
  input logic [23:0] toPhy_timers_handshakeTimeout,
  input logic [23:0] toPhy_timers_resetMin,
  input logic [23:0] toPhy_timers_linkErrorMin,
  input logic [23:0] toPhy_adapterTimeout,
  input logic partCapability_terminatedLink,
  input logic partCapability_txEqSupport,
  input logic [4:0] partCapability_txVswingCode,
  input logic [1:0] partCapability_rxClockMode,
  input logic [1:0] partCapability_rxClockPhase,
  input logic partCapability_tarrSupport
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Maximum cycles for a command to reach its port, for a hardware value to
  // show in a read, and for a flag to set or clear
  localparam int MAX_UPDATE_CYCLES = 4;

  wire req_accepted = req_valid && req_ready;
  wire write_accepted = req_accepted && !req_read;
  wire read_answered = req_accepted && req_read && rsp_valid;

  // ------------------------------------------------------------------------
  // Table of the fields that software writes
  localparam int FIELD_COUNT = 32;
  localparam int IRQ_ENABLE_FIELD = 7, JOB_PHASE_FIELD = 14,
      VENDOR_ID_FIELD = 31;
  typedef struct packed {
    logic [9:0] byte_offset;      // byte offset in the block
    logic [4:0] lsb;
    logic [5:0] width;
    logic [31:0] reset_value;
    logic sticky;         // RWS, so a link reset keeps it
  } field_t;
  localparam field_t FIELDS [FIELD_COUNT] = '{
    // 3038h LINK_INTEGRATION
    '{10'h038,  0,  1, 1, 1},              //  0 remote_rx_terminated
    '{10'h038,  1,  5, 0, 1},              //  1 remote_rx_postamble_words
    '{10'h038,  6,  1, 0, 1},              //  2 tx_clk_park_low

    // 303Ch LINK_TERMINATION
    '{10'h03C,  0,  8, 32'(RX_TERM_START), 1},          //  3 rx_term_at_rate
    '{10'h03C,  8,  8, 32'(REMOTE_RX_TERM_START), 1},   //  4 remote_rx_term

    // 3040h TRAIN_MODE
    '{10'h040,  0,  1, 0, 1},              //  5 train_sw_jobs_en
    '{10'h040,  1,  1, 0, 1},              //  6 train_auto_finish_en
    '{10'h040,  2,  1, 0, 1},              //  7 train_irq_en
    '{10'h040,  3,  1, 0, 1},              //  8 train_hw_full_rate
    '{10'h040,  4,  1, 0, 1},              //  9 train_ts_override_en
    '{10'h040,  8, 24, 0, 1},              // 10 train_finish_watermark

    // 3044h RECAL_CTRL
    '{10'h044,  0,  1, 0, 0},              // 11 recal_rx_enable
    '{10'h044, 16,  9, 0, 0},              // 12 recal_rx_adjust_value

    // 304Ch TRAIN_JOB
    '{10'h04C,  0,  1, 0, 0},              // 13 train_job_test_kind
    '{10'h04C,  1,  2, 0, 0},              // 14 train_job_clock_phase
    '{10'h04C,  3,  5, 0, 0},              // 15 train_job_substate

    // 3068h TRAIN_EDGES
    '{10'h068,  0,  8, 0, 1},              // 16 train_edges_left
    '{10'h068,  8,  8, 0, 1},              // 17 train_edges_right

    // 306Ch TRAIN_TIMING
    '{10'h06C,  8, 24, 6_400_000, 1},      // 18 train_timeout_cycles

    // 3080h to 308Ch, the timers
    '{10'h080,  0, 24, 6_400_000, 1},      // 19 handshake_timeout_cycles
    '{10'h084,  0, 24, 3_200_000, 1},      // 20 reset_min_cycles
    '{10'h088,  0, 24, 12_800_000, 1},     // 21 link_error_min_cycles
    '{10'h08C,  0, 24, 6_400_000, 1},      // 22 adapter_timeout_cycles

    // 3098h PART_CAPABILITY
    '{10'h098,  3,  1, 32'(PART_TERMINATED_START), 1},  // 23 part_terminated
    '{10'h098,  4,  1, 1, 1},              // 24 part_txeq_support
    '{10'h098,  5,  5, 1, 1},              // 25 part_tx_vswing
    '{10'h098, 11,  2, 32'(PART_RX_CLOCK_MODE_START), 1}, // 26 rx_clock_mode
    '{10'h098, 13,  2, 0, 1},              // 27 part_rx_clock_phase
    '{10'h098, 17,  1, 0, 1},              // 28 part_tarr_support

    // 30A0h PHY_WORDS
    '{10'h0A0,  0,  4, 32'(TX_WORDS_START), 1},         // 29 tx_words_in_phy
    '{10'h0A0,  8,  4, 32'(RX_WORDS_START), 1},         // 30 rx_words_in_phy

    // 30B0h VENDOR_ID
    '{10'h0B0,  0, 16, 32'(VENDOR_ID_START), 1}         // 31 chip_vendor_id
  };

  function automatic logic [31:0] ones_mask(input int width);
    return width >= 32 ? '1 : (32'd1 << width) - 32'd1;
  endfunction

  // Bytes that a field occupies
  function automatic logic [3:0] bytes_of(input int lsb, input int width);
    logic [3:0] b;
    b = '0;
    for (int i = lsb; i < lsb + width; i++) b[i / 8] = 1'b1;
    return b;
  endfunction

  // Value of each field at the wrapper's ports
  logic [31:0] port_values[FIELD_COUNT];
  logic [31:0] expected_values[FIELD_COUNT];
  always_comb begin
    port_values[0] = 32'(toPhy_remoteRxTerminated);
    port_values[1] = 32'(toPhy_remoteRxPostambleWords);
    port_values[2] = 32'(toPhy_txClkParkLow);
    port_values[3] = 32'(toPhy_rxTermAtRate);
    port_values[4] = 32'(toPhy_remoteRxTermAtRate);
    port_values[5] = 32'(toPhy_trainer_swJobsEn);
    port_values[6] = 32'(toPhy_trainer_autoFinishEn);

    // It has no port of its own, and the two irq rules check its effect
    port_values[IRQ_ENABLE_FIELD] = '0;
    port_values[8] = 32'(toPhy_trainer_hwFullRate);
    port_values[9] = 32'(toPhy_tsOverrideEnable);
    port_values[10] = 32'(toPhy_trainer_finishWatermark);
    port_values[11] = 32'(toPhy_rxRecal_enable);
    port_values[12] = 32'(toPhy_rxRecal_adjust_bits);
    port_values[13] = 32'(toPhy_trainer_job_bits_testKind);
    port_values[14] = 32'(toPhy_trainer_job_bits_clockPhase);
    port_values[15] = 32'(toPhy_trainer_job_bits_substate);
    port_values[16] = 32'(toPhy_trainer_ourEdges_left);
    port_values[17] = 32'(toPhy_trainer_ourEdges_right);
    port_values[18] = 32'(toPhy_trainer_timeoutCycles);
    port_values[19] = 32'(toPhy_timers_handshakeTimeout);
    port_values[20] = 32'(toPhy_timers_resetMin);
    port_values[21] = 32'(toPhy_timers_linkErrorMin);
    port_values[22] = 32'(toPhy_adapterTimeout);
    port_values[23] = 32'(partCapability_terminatedLink);
    port_values[24] = 32'(partCapability_txEqSupport);
    port_values[25] = 32'(partCapability_txVswingCode);
    port_values[26] = 32'(partCapability_rxClockMode);
    port_values[27] = 32'(partCapability_rxClockPhase);
    port_values[28] = 32'(partCapability_tarrSupport);
    port_values[29] = 32'(toPhy_txWordsInPhy);
    port_values[30] = 32'(toPhy_rxWordsInPhy);
    port_values[VENDOR_ID_FIELD] = 32'(vendor_id);
  end

  // Field changes only if all its bytes are enabled, as the register map
  // merges partial writes into whole words (timer_registers_fv). A link reset
  // holds fields that are not sticky at their reset values.
  for (genvar f = 0; f < FIELD_COUNT; f++) begin : g_field
    localparam logic [31:0] FIELD_MASK = ones_mask(FIELDS[f].width);
    wire field_addressed = req_index == 10'(FIELDS[f].byte_offset >> 2);
    wire [3:0] needed_bytes = bytes_of(FIELDS[f].lsb, FIELDS[f].width);
    wire held_in_reset = link_rst && !FIELDS[f].sticky;
    always_ff @(posedge clk) begin
      if (rst || held_in_reset) expected_values[f] <= FIELDS[f].reset_value;
      else if (write_accepted && field_addressed &&
          (req_mask & needed_bytes) == needed_bytes) begin
        expected_values[f] <= (req_data >> FIELDS[f].lsb) & FIELD_MASK;
      end
    end

    assert_vendor_reg_field_reads_last_write: assert property (
        read_answered && field_addressed |->
            ((rsp_data >> FIELDS[f].lsb) & FIELD_MASK) == expected_values[f] ||
          (held_in_reset &&
              ((rsp_data >> FIELDS[f].lsb) & FIELD_MASK) ==
              FIELDS[f].reset_value)
    );

    if (f != IRQ_ENABLE_FIELD) begin : g_port
      // Code 3 of the clock phase means Center, at the port or where the job is
      // read
      assert_vendor_reg_field_drives_port: assert property (
          port_values[f] == expected_values[f] ||
              (held_in_reset && port_values[f] == FIELDS[f].reset_value) ||
          (f == JOB_PHASE_FIELD && expected_values[f] == 3 &&
              port_values[f] == 0)
      );
    end

    cover_vendor_reg_field_written: cover property (
        write_accepted && field_addressed &&
            (req_mask & needed_bytes) == needed_bytes &&
        ((req_data >> FIELDS[f].lsb) & FIELD_MASK) != FIELDS[f].reset_value ##1
        read_answered && field_addressed &&
            ((rsp_data >> FIELDS[f].lsb) & FIELD_MASK) != FIELDS[f].reset_value
    );
    if (FIELDS[f].sticky) begin : g_sticky
      cover_vendor_reg_sticky_field_kept: cover property (
          expected_values[f] != FIELDS[f].reset_value ##1 link_rst
              ##1 expected_values[f] != FIELDS[f].reset_value
      );
    end else begin : g_plain
      cover_vendor_reg_field_cleared_by_link_reset: cover property (
          expected_values[f] != FIELDS[f].reset_value ##1 link_rst
              ##1 expected_values[f] == FIELDS[f].reset_value
      );
    end
  end

  // ------------------------------------------------------------------------
  // Hardware status words. Each word as the inputs currently give it, and which
  // of its bits are currently meaningful.
  localparam int HW_WORD_COUNT = 9;
  localparam logic [HW_WORD_COUNT-1:0][9:0] HW_OFFSETS = {
    10'h090, 10'h07C, 10'h078, 10'h074, 10'h064, 10'h060, 10'h058, 10'h054,
    10'h048};
  localparam int HW_RECAL = 0, HW_TRAINER_STATUS = 1, HW_RESIDENCY = 2,
      HW_RESULT_LOW = 3,
    HW_RESULT_HIGH = 4, HW_CAL = 5, HW_PARAM = 6, HW_EYE = 7, HW_FAULT = 8;

  logic [31:0] hardware_words [HW_WORD_COUNT], meaningful_masks[HW_WORD_COUNT];
  always_comb begin
    hardware_words[HW_RECAL] = {26'd0, rxRecal_timedOut, rxRecal_lastStatus,
      rxRecal_adjustPending, rxRecal_tracking, rxRecal_busy};
    meaningful_masks[HW_RECAL] = '1;

    // Bits 3 and 4 are the sticky flags, checked further down
    hardware_words[HW_TRAINER_STATUS] = {10'd0, trainer_sweepWaiting,
        trainer_phaseReq_bits,
      trainer_phaseReq_valid, trainer_rxHold, trainer_txHold,
      trainer_swActive, trainer_substate, trainer_fifoLevel, 1'b0, 2'b00,
      1'b0, trainer_waitingForJob, trainer_jobBusy};
    meaningful_masks[HW_TRAINER_STATUS] = trainer_phaseReq_valid ?
        '1 : ~32'h0018_0000;
    hardware_words[HW_RESIDENCY] = {8'd0, trainer_residencyLeft};
    meaningful_masks[HW_RESIDENCY] = '1;
    hardware_words[HW_RESULT_LOW] = {trainer_result_bits_seq, 8'd0,
        trainer_result_bits_passVec};
    meaningful_masks[HW_RESULT_LOW] = trainer_result_valid ? '1 : 32'h0;
    hardware_words[HW_RESULT_HIGH] = {trainer_result_bits_seq, 11'd0,
        trainer_result_valid, 1'b0,
      trainer_result_bits_isRemote, trainer_result_bits_aggregatePass, 13'd0};
    meaningful_masks[HW_RESULT_HIGH] = trainer_result_valid ?
        '1 : 32'h0001_0000;
    hardware_words[HW_CAL] = {31'd0, trainer_calPending};
    meaningful_masks[HW_CAL] = '1;
    hardware_words[HW_PARAM] = {24'd0, trainer_remoteSwing_valid, 2'd0,
      trainer_remoteSwing_bits};
    meaningful_masks[HW_PARAM] = trainer_remoteSwing_valid ?
        '1 : ~32'h0000_001F;
    hardware_words[HW_EYE] = {15'd0, trainer_remoteEdges_valid,
      trainer_remoteEdges_bits_right, trainer_remoteEdges_bits_left};
    meaningful_masks[HW_EYE] = trainer_remoteEdges_valid ? '1 : ~32'h0000_FFFF;
    hardware_words[HW_FAULT] = {25'd0, sidebandFaults_packetLost,
        sidebandFaults_parity,
      sidebandFaults_rxQueueFull, sidebandFaults_unhandledMessage,
      sidebandFaults_routeFromRemote, sidebandFaults_routeFromPhy,
      sidebandFaults_routeFromAdapter};
    meaningful_masks[HW_FAULT] = '1;
  end

  logic [31:0] hardware_words_q [MAX_UPDATE_CYCLES][HW_WORD_COUNT],
      meaningful_masks_q [MAX_UPDATE_CYCLES][HW_WORD_COUNT];
  always_ff @(posedge clk) begin
    hardware_words_q[0] <= hardware_words;
    meaningful_masks_q[0] <= meaningful_masks;
    for (int k = 1; k < MAX_UPDATE_CYCLES; k++) begin
      hardware_words_q[k] <= hardware_words_q[k-1];
      meaningful_masks_q[k] <= meaningful_masks_q[k-1];
    end
  end

  // Read may show a value of the last cycles, if the bits were meaningful
  // throughout
  function automatic logic read_follows_hardware(
      input int i, input int lsb, input int width);
    logic [31:0] m;
    logic always_meaningful, value_matched;
    m = ones_mask(width) << lsb;
    always_meaningful = (meaningful_masks[i] & m) == m;
    value_matched = ((rsp_data ^ hardware_words[i]) & m) == 0;
    for (int k = 0; k < MAX_UPDATE_CYCLES; k++) begin
      always_meaningful &= (meaningful_masks_q[k][i] & m) == m;
      value_matched |= ((rsp_data ^ hardware_words_q[k][i]) & m) == 0;
    end
    return !always_meaningful || value_matched;
  endfunction

  // cycles since the reset
  logic [MAX_UPDATE_CYCLES-1:0] cycles_out_of_reset;
  always_ff @(posedge clk) begin
    if (rst) begin
      cycles_out_of_reset <= '0;
    end else begin
      cycles_out_of_reset <= {cycles_out_of_reset[MAX_UPDATE_CYCLES-2:0],
          1'b1};
    end
  end
  wire settled = &cycles_out_of_reset;

  wire recal_read = read_answered &&
      req_index == 10'(HW_OFFSETS[HW_RECAL] >> 2);
  wire trainer_status_read = read_answered &&
      req_index == 10'(HW_OFFSETS[HW_TRAINER_STATUS] >> 2);
  wire residency_read = read_answered &&
      req_index == 10'(HW_OFFSETS[HW_RESIDENCY] >> 2);
  wire result_low_read = read_answered &&
      req_index == 10'(HW_OFFSETS[HW_RESULT_LOW] >> 2);
  wire result_high_read = read_answered &&
      req_index == 10'(HW_OFFSETS[HW_RESULT_HIGH] >> 2);
  wire cal_pending_read = read_answered &&
      req_index == 10'(HW_OFFSETS[HW_CAL] >> 2);
  wire param_read = read_answered &&
      req_index == 10'(HW_OFFSETS[HW_PARAM] >> 2);
  wire eye_read = read_answered && req_index == 10'(HW_OFFSETS[HW_EYE] >> 2);
  wire fault_read = read_answered &&
      req_index == 10'(HW_OFFSETS[HW_FAULT] >> 2);

  // 3048h
  assert_vendor_reg_recal_busy: assert property (
      recal_read && settled |-> read_follows_hardware(HW_RECAL, 0, 1)
  );

  assert_vendor_reg_recal_tracking: assert property (
      recal_read && settled |-> read_follows_hardware(HW_RECAL, 1, 1)
  );

  assert_vendor_reg_recal_adjust_pending: assert property (
      recal_read && settled |-> read_follows_hardware(HW_RECAL, 2, 1)
  );

  assert_vendor_reg_recal_adjust_status: assert property (
      recal_read && settled |-> read_follows_hardware(HW_RECAL, 3, 2)
  );

  assert_vendor_reg_recal_timed_out: assert property (
      recal_read && settled |-> read_follows_hardware(HW_RECAL, 5, 1)
  );

  // 3054h
  assert_vendor_reg_status_job_busy: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 0, 1)
  );

  assert_vendor_reg_status_waiting_for_job: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 1, 1)
  );

  assert_vendor_reg_status_fifo_level: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 6, 4)
  );

  assert_vendor_reg_status_substate: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 10, 5)
  );

  assert_vendor_reg_status_software_active: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 15, 1)
  );

  assert_vendor_reg_status_tx_hold: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 16, 1)
  );

  assert_vendor_reg_status_rx_hold: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 17, 1)
  );

  assert_vendor_reg_status_phase_req: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 18, 1)
  );

  assert_vendor_reg_status_phase: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 19, 2)
  );

  assert_vendor_reg_status_sweep_waiting: assert property (
      trainer_status_read && settled |->
          read_follows_hardware(HW_TRAINER_STATUS, 21, 1)
  );

  // 3058h, 3074h
  assert_vendor_reg_residency: assert property (
      residency_read && settled |-> read_follows_hardware(HW_RESIDENCY, 0, 24)
  );

  assert_vendor_reg_cal_pending: assert property (
      cal_pending_read && settled |-> read_follows_hardware(HW_CAL, 0, 1)
  );

  // Number and payload of a result word belong together, so two reads with the
  // same number return the same result
  function automatic logic one_result(input int i, input logic [31:0] m);
    logic was_meaningful, value_matched;
    was_meaningful = trainer_result_valid;
    value_matched = ((rsp_data ^ hardware_words[i]) & m) == 0;
    for (int k = 0; k < MAX_UPDATE_CYCLES; k++) begin
      was_meaningful &= meaningful_masks_q[k][HW_RESULT_LOW] != 0;
      value_matched |= ((rsp_data ^ hardware_words_q[k][i]) & m) == 0;
    end
    return !was_meaningful || value_matched;
  endfunction

  assert_vendor_reg_result_low_word: assert property (
      result_low_read && settled |-> one_result(HW_RESULT_LOW, 32'hF00F_FFFF)
  );

  assert_vendor_reg_result_high_word: assert property (
      result_high_read && settled |-> one_result(HW_RESULT_HIGH, 32'hF001_6000)
  );

  assert_vendor_reg_result_valid: assert property (
      result_high_read && settled |->
          read_follows_hardware(HW_RESULT_HIGH, 16, 1)
  );

  // 3078h, 307Ch
  assert_vendor_reg_remote_swing_valid: assert property (
      param_read && settled |-> read_follows_hardware(HW_PARAM, 7, 1)
  );

  assert_vendor_reg_remote_swing_value: assert property (
      param_read && settled |-> read_follows_hardware(HW_PARAM, 0, 5)
  );

  assert_vendor_reg_remote_left_edge: assert property (
      eye_read && settled |-> read_follows_hardware(HW_EYE, 0, 8)
  );

  assert_vendor_reg_remote_right_edge: assert property (
      eye_read && settled |-> read_follows_hardware(HW_EYE, 8, 8)
  );

  assert_vendor_reg_remote_edges_valid: assert property (
      eye_read && settled |-> read_follows_hardware(HW_EYE, 16, 1)
  );

  // Sources of these flags are sticky
  for (genvar b = 0; b < 7; b++) begin : g_fault
    assert_vendor_reg_fault_flag_read: assert property (
        fault_read && settled |-> read_follows_hardware(HW_FAULT, b, 1)
    );

    cover_vendor_reg_fault_flag_set: cover property (
        fault_read && settled && rsp_data[b]
    );
  end

  cover_vendor_reg_all_recal_bits: cover property (
      recal_read && rsp_data[5:0] == 6'b111111
  );

  cover_vendor_reg_status_read: cover property (
      trainer_status_read && rsp_data[21] && rsp_data[18] &&
          rsp_data[20:19] == 2'd2 &&
      rsp_data[14:10] == 5'h11 && rsp_data[9:6] == 4'd8
  );

  cover_vendor_reg_residency: cover property (
      residency_read && rsp_data[23:0] == 24'h5A5A5A
  );

  cover_vendor_reg_cal_pending: cover property (
      cal_pending_read && rsp_data[0]
  );

  cover_vendor_reg_result: cover property (
      result_low_read && trainer_result_valid && rsp_data[31:28] == 4'hA ##[1:4]
      result_high_read && trainer_result_valid && rsp_data[16] &&
      rsp_data[31:28] == 4'hA
  );

  cover_vendor_reg_remote_swing_read: cover property (
      param_read && rsp_data[7:0] == 8'h9F
  );

  cover_vendor_reg_remote_edges_read: cover property (
      eye_read && rsp_data[16:0] == 17'h1_C33C
  );

  // ------------------------------------------------------------------------
  // The refused and overflow flags. The hardware's pulse sets them, software's
  // clear flags command clears them, a link reset doesn't, and a set takes
  // priority over a clear.
  wire clear_flags_written =
    write_accepted && req_index == 10'(10'h050 >> 2) && req_mask[0] &&
        req_data[3];
  logic [MAX_UPDATE_CYCLES-1:0] clear_flags_history;
  always_ff @(posedge clk) begin
    if (rst) begin
      clear_flags_history <= '0;
    end else begin
      clear_flags_history <= {clear_flags_history[MAX_UPDATE_CYCLES-2:0],
          clear_flags_written};
    end
  end
  wire [1:0] flag_event = {trainer_overflow, trainer_refused};

  for (genvar i = 0; i < 2; i++) begin : g_flag
    // flag_must_be_set means set by an event that no clear can still cancel.
    // flag_must_be_clear means cleared or never set, with no event since.
    logic flag_must_be_set, flag_must_be_clear;
    logic [MAX_UPDATE_CYCLES-1:0] must_be_set_history, must_be_clear_history,
        flag_event_history;
    always_ff @(posedge clk) begin
      if (rst) begin
        flag_must_be_set <= 1'b0;
        flag_must_be_clear <= 1'b1;
        must_be_set_history <= '0;
        must_be_clear_history <= '1;
        flag_event_history <= '0;
      end else begin
        if (clear_flags_written) flag_must_be_set <= 1'b0;
        else if (flag_event[i] && !(|clear_flags_history)) begin
          flag_must_be_set <= 1'b1;
        end
        if (flag_event[i]) flag_must_be_clear <= 1'b0;
        else if (clear_flags_written && !clear_flags_history[0]) begin
          flag_must_be_clear <= 1'b1;
        end
        must_be_set_history <= {must_be_set_history[MAX_UPDATE_CYCLES-2:0],
            flag_must_be_set && !clear_flags_written};
        must_be_clear_history <= {must_be_clear_history[MAX_UPDATE_CYCLES-2:0],
            flag_must_be_clear && !flag_event[i]};
        flag_event_history <= {flag_event_history[MAX_UPDATE_CYCLES-2:0],
            flag_event[i]};
      end
    end

    assert_vendor_reg_flag_held_until_cleared: assert property (
        trainer_status_read && flag_must_be_set && (&must_be_set_history) |->
            rsp_data[3 + i]
    );

    assert_vendor_reg_flag_low_after_clear: assert property (
        trainer_status_read && flag_must_be_clear && (&must_be_clear_history) &&
            !flag_event[i] |-> !rsp_data[3 + i]
    );

    // Second clear directly after the first one is a command too
    assert_vendor_reg_second_clear_taken: assert property (
        (clear_flags_written && clear_flags_history[0] && !flag_event[i])
            ##1 (!flag_event[i])[*MAX_UPDATE_CYCLES] ##0
        trainer_status_read |-> !rsp_data[3 + i]
    );

    // With an event in every cycle, each clear coincides with a set
    assert_vendor_reg_flag_set_beats_clear: assert property (
        trainer_status_read && flag_event[i] && (&flag_event_history) |->
            rsp_data[3 + i]
    );

    cover_vendor_reg_flag_cleared: cover property (
        trainer_status_read && rsp_data[3 + i] ##1 clear_flags_written ##[1:$]
        trainer_status_read && !rsp_data[3 + i]
    );

    cover_vendor_reg_flag_kept_over_link_reset: cover property (
        flag_must_be_set ##1 link_rst && !req_valid ##1 !link_rst && !req_valid
            ##1
        trainer_status_read && flag_must_be_set && (&must_be_set_history) &&
            rsp_data[3 + i]
    );

    cover_vendor_reg_flag_set_beats_clear: cover property (
        (flag_event[i] && clear_flags_written)
            ##1 flag_event[i][*MAX_UPDATE_CYCLES] ##0
        trainer_status_read && rsp_data[3 + i]
    );
  end

  // TRAIN_JOB's go reads 1 from the write until the hardware takes the job, and
  // a link reset drops it. A go during an offered job adds no second job, but a
  // go in the cycle in which the job is taken does.
  wire go_written =
    write_accepted && req_index == 10'(10'h04C >> 2) && req_mask[3] &&
        req_data[31];
  wire job_taken = trainer_jobTaken && toPhy_trainer_job_valid;

  assume_vendor_reg_job_taken_only_when_offered: assume property (
      trainer_jobTaken |-> toPhy_trainer_job_valid
  );

  logic job_pending, go_written_q;
  always_ff @(posedge clk) begin
    if (rst) go_written_q <= 1'b0;
    else go_written_q <= go_written;
  end
  always_ff @(posedge clk) begin
    if (rst || link_rst) job_pending <= 1'b0;
    else if (go_written) job_pending <= 1'b1;
    else if (job_taken) job_pending <= 1'b0;
  end

  assert_vendor_reg_go_during_offer_adds_no_job: assert property (
      disable iff (rst || link_rst)
      (go_written && toPhy_trainer_job_valid && !job_taken) ##1
      (!go_written && !job_taken)[*0:$] ##1 (!go_written && job_taken)
      |=> !toPhy_trainer_job_valid
  );

  assert_vendor_reg_go_as_job_taken_offers_new_job: assert property (
      disable iff (rst || link_rst)
      go_written && job_taken |=> toPhy_trainer_job_valid
  );

  cover_vendor_reg_go_during_offer_adds_no_job: cover property (
      (go_written && toPhy_trainer_job_valid && !job_taken) ##[1:4]
      (job_taken && !go_written) ##1 !toPhy_trainer_job_valid
  );

  cover_vendor_reg_go_as_job_taken_offers_new_job: cover property (
      (go_written && job_taken) ##1 toPhy_trainer_job_valid
  );

  assert_vendor_reg_second_go_keeps_job: assert property (
      disable iff (rst || link_rst)
      (go_written && go_written_q) ##1 (!job_taken)[*MAX_UPDATE_CYCLES] |->
          toPhy_trainer_job_valid
  );

  logic [MAX_UPDATE_CYCLES-1:0] job_pending_history, no_job_history;
  always_ff @(posedge clk) begin
    if (rst) begin
      job_pending_history <= '0;
      no_job_history <= '1;
    end else begin
      job_pending_history <= {job_pending_history[MAX_UPDATE_CYCLES-2:0],
          job_pending};
      no_job_history <= {no_job_history[MAX_UPDATE_CYCLES-2:0], !job_pending};
    end
  end
  wire job_must_be_offered = job_pending && (&job_pending_history);
  wire job_must_not_be_offered = !job_pending && (&no_job_history) && !link_rst;
  wire job_read = read_answered && req_index == 10'(10'h04C >> 2);

  assert_vendor_reg_job_offered_while_pending: assert property (
      disable iff (rst || link_rst)
      job_must_be_offered |-> toPhy_trainer_job_valid
  );

  assert_vendor_reg_no_job_without_go: assert property (
      job_must_not_be_offered |-> !toPhy_trainer_job_valid
  );

  assert_vendor_reg_go_reads_1_while_pending: assert property (
      disable iff (rst || link_rst)
      job_read && job_must_be_offered |-> rsp_data[31]
  );

  assert_vendor_reg_go_reads_0_without_job: assert property (
      job_read && job_must_not_be_offered |-> !rsp_data[31]
  );

  cover_vendor_reg_job_taken: cover property (
      go_written ##[1:8] job_taken ##[1:8]
      job_read && !rsp_data[31]
  );

  cover_vendor_reg_job_still_pending: cover property (
      go_written ##6 job_read && rsp_data[31]
  );

  cover_vendor_reg_job_dropped: cover property (
      job_pending ##1 link_rst[*MAX_UPDATE_CYCLES] ##1 !toPhy_trainer_job_valid
  );

  // Each write of 1 is exactly one command at its port in the next cycle, so
  // none survives a link reset. A tuner or recalibration may refuse some
  // commands, so a command is required only where the contract allows no
  // refusal.
  localparam int COMMAND_COUNT = 10;
  localparam int CMD_START = 0, CMD_ADJUST = 1, CMD_FINISH = 2,
      CMD_TRAIN_FINISH = 3,
    CMD_ABORT = 4, CMD_POP = 5, CMD_REPEAT = 6, CMD_FAIL = 7, CMD_PHASE = 8,
        CMD_CAL = 9;
  localparam logic [COMMAND_COUNT-1:0][9:0] CMD_OFFSETS = {
    10'h070, 10'h050, 10'h050, 10'h050, 10'h050, 10'h050, 10'h050, 10'h044,
    10'h044, 10'h044};
  localparam logic [COMMAND_COUNT-1:0][4:0] CMD_BITS = {
    5'd0, 5'd6, 5'd5, 5'd4, 5'd2, 5'd1, 5'd0, 5'd3, 5'd2, 5'd1};

  wire [COMMAND_COUNT-1:0] command_ports = {
    toPhy_trainer_swCalDone, toPhy_trainer_phaseDone, toPhy_trainer_fail,
    toPhy_trainer_repeat, toPhy_trainer_fifoPop, toPhy_trainer_abort,
    toPhy_trainer_finish, toPhy_rxRecal_finish, toPhy_rxRecal_adjust_valid,
    toPhy_rxRecal_start};

  // the port must not ignore it
  logic [COMMAND_COUNT-1:0] must_be_taken;
  always_comb begin
    // Start is taken with enable set and no recalibration running
    must_be_taken[CMD_START] = expected_values[11] == 1 && !rxRecal_busy;
    must_be_taken[CMD_ADJUST] = rxRecal_tracking && !rxRecal_adjustPending;
    must_be_taken[CMD_FINISH] = rxRecal_busy;
    for (int c = CMD_TRAIN_FINISH; c < COMMAND_COUNT; c++) begin
      must_be_taken[c] =
          trainer_swActive;
    end
  end

  for (genvar c = 0; c < COMMAND_COUNT; c++) begin : g_cmd
    wire command_written = write_accepted &&
        req_index == 10'(CMD_OFFSETS[c] >> 2) &&
      req_mask[CMD_BITS[c] / 8] && req_data[CMD_BITS[c]];
    logic command_written_q;
    logic [3:0] writes_unanswered;                    // writes not yet answered
    always_ff @(posedge clk) begin
      if (rst) begin
        command_written_q <= 1'b0;
        writes_unanswered <= '0;
      end else begin
        command_written_q <= command_written;
        if (command_written && !command_ports[c] && writes_unanswered != '1) begin
          writes_unanswered <= writes_unanswered + 4'd1;
        end else if (!command_written && command_ports[c] &&
            writes_unanswered != '0) begin
          writes_unanswered <= writes_unanswered - 4'd1;
        end
      end
    end

    assert_vendor_reg_command_only_after_write: assert property (
        command_ports[c] |-> command_written_q
    );

    assert_vendor_reg_one_command_per_write: assert property (
        command_ports[c] |-> command_written || writes_unanswered != '0
    );

    assert_vendor_reg_command_reaches_port: assert property (
        disable iff (rst || link_rst)
        command_written && !command_written_q && must_be_taken[c] |=>
            command_ports[c] || !must_be_taken[c]
    );

    // Two writes in a row are two commands
    assert_vendor_reg_second_command_reaches_port: assert property (
        disable iff (rst || link_rst)
        (command_written && must_be_taken[c])[*2] |->
            ##[0:MAX_UPDATE_CYCLES] command_ports[c]
            ##[1:MAX_UPDATE_CYCLES] (command_ports[c] || !must_be_taken[c])
    );

    cover_vendor_reg_command_given: cover property (
        command_written && must_be_taken[c] ##1 command_ports[c]
    );

    cover_vendor_reg_command_given_twice: cover property (
        command_ports[c] ##[1:8] command_ports[c]
    );

    cover_vendor_reg_commands_back_to_back: cover property (
        command_written[*2]
    );
  end

  // Adjust request carries the value software has written
  assert_vendor_reg_adjust_value_from_register: assert property (
      disable iff (rst || link_rst)
      toPhy_rxRecal_adjust_valid |->
          32'(toPhy_rxRecal_adjust_bits) == expected_values[12]
  );

  // TRAIN_CTRL, RECAL_CTRL's pulses and CAL_CTRL read 0
  assert_vendor_reg_train_ctrl_reads_0: assert property (
      read_answered && req_index == 10'(10'h050 >> 2) |-> rsp_data == 0
  );

  assert_vendor_reg_cal_ctrl_reads_0: assert property (
      read_answered && req_index == 10'(10'h070 >> 2) |-> rsp_data == 0
  );

  assert_vendor_reg_recal_pulses_read_0: assert property (
      read_answered && req_index == 10'(10'h044 >> 2) |-> rsp_data[3:1] == 0
  );

  // ------------------------------------------------------------------------
  // Training interrupt, high while enabled and a result is waiting
  wire any_result_waiting = trainer_result_valid || trainer_fifoLevel != 0;
  wire both_result_signs = trainer_result_valid && trainer_fifoLevel != 0;
  wire irq_must_be_high = expected_values[IRQ_ENABLE_FIELD] == 1 &&
      both_result_signs;
  wire irq_must_be_low = expected_values[IRQ_ENABLE_FIELD] == 0 ||
      !any_result_waiting;

  assert_vendor_reg_irq_raised_for_result: assert property (
      irq_must_be_high[*MAX_UPDATE_CYCLES+1] |-> trainingIrq
  );

  assert_vendor_reg_irq_low_without_result: assert property (
      irq_must_be_low[*MAX_UPDATE_CYCLES+1] |-> !trainingIrq
  );

  cover_vendor_reg_irq_raised_then_cleared: cover property (
      irq_must_be_high[*MAX_UPDATE_CYCLES+1] ##0 trainingIrq
          ##[1:8] !trainingIrq
  );

  // ------------------------------------------------------------------------
  // Header. Reserved bits and offsets with no register read 0, and so does
  // every other address.
  function automatic logic [31:0] defined_mask(input logic [9:0] word_idx);
    logic [31:0] m;
    m = '0;
    for (int f = 0; f < FIELD_COUNT; f++) begin
      if (word_idx == 10'(FIELDS[f].byte_offset >> 2)) begin
        m |= ones_mask(FIELDS[f].width) << FIELDS[f].lsb;
      end
    end
    case (10'(word_idx << 2))
      10'h000, 10'h008: m = '1;                        // header, below
      10'h004: m = '0;
      10'h048: m = 32'h0000_003F;
      10'h04C: m |= 32'h8000_0000;                     // go
      10'h054: m = 32'h003F_FFDB;
      10'h058: m = 32'h00FF_FFFF;
      10'h060: m = 32'hF00F_FFFF;
      10'h064: m = 32'hF001_6000;
      10'h074: m = 32'h0000_0001;
      10'h078: m = 32'h0000_009F;
      10'h07C: m = 32'h0001_FFFF;
      10'h090: m = 32'h0000_007F;
      default: ;
    endcase
    return m;
  endfunction

  assert_vendor_reg_vendor_id_header: assert property (
      read_answered && req_index == 0 |->
        rsp_data == {16'h0003, expected_values[VENDOR_ID_FIELD][15:0]}
  );

  assert_vendor_reg_version_reads_0: assert property (
      read_answered && req_index == 1 |-> rsp_data == 0
  );

  assert_vendor_reg_block_length: assert property (
      read_answered && req_index == 2 |-> rsp_data == 32'h1000
  );

  assert_vendor_reg_unused_bits_read_0: assert property (
      read_answered |-> (rsp_data & ~defined_mask(req_index)) == 0
  );

  cover_vendor_reg_header_read: cover property (
      read_answered && req_index == 0 && rsp_data[15:0] != VENDOR_ID_START
  );

  cover_vendor_reg_unmapped_write_reads_0: cover property (
      write_accepted && req_index == 10'h3FF && req_data == '1 ##1
        read_answered && req_index == 10'h3FF
  );

  assert_vendor_reg_request_answered: assert property (
      req_valid && rsp_ready |-> req_ready && rsp_valid
  );

endmodule

bind PhyTimerRegsView vendor_regs_fv #(
  .RX_TERM_START(8'(verif_cfg_pkg::RX_TERM_START)),
  .REMOTE_RX_TERM_START(8'(verif_cfg_pkg::REMOTE_RX_TERM_START)),
  .PART_TERMINATED_START(1'(verif_cfg_pkg::PART_TERMINATED_START)),
  .PART_RX_CLOCK_MODE_START(2'(verif_cfg_pkg::PART_RX_CLOCK_MODE_START)),
  .VENDOR_ID_START(16'(verif_cfg_pkg::VENDOR_ID_START)),
  .TX_WORDS_START(4'(verif_cfg_pkg::TX_WORDS_START)),
  .RX_WORDS_START(4'(verif_cfg_pkg::RX_WORDS_START))
) u_regs_fv (.*);

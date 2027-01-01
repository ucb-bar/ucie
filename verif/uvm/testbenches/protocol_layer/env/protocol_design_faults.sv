// Faults inside the design, one for each run. +error=NAME selects the
// fault, and a force applies it for the whole run. Each force contains the
// design's own expression with the fault added, so everything else is
// unchanged.
`define LAYER harness.dut.good_design.dut
`define REQUEST `LAYER.stateController.stateRequest
`define CONTROLLER `LAYER.stateController
`define CROSSING `LAYER.plErrorCrossing
`define RECEIVER `LAYER.sidebandChannel.fdiIntfNode.deserializer

module protocol_design_faults;
  timeunit 1ns;
  timeprecision 1ps;

  import layer_types_pkg::*;
  import protocol_fault_pkg::*;
  import protocol_user_types_pkg::*;

  localparam int unsigned HIGH_BIT = 300;

  string name;

  // Whether the fault has an effect now. This distinguishes a run that never
  // reached the fault from one whose checks missed it.
  logic matters = 0;

  // The same for a word up, which only counts at an edge of its own clock
  logic word_matters = 0;

  wire clock = `LAYER.clock;
  wire reset = `LAYER.reset;
`ifdef PROTOCOL_HAS_DATA_CLOCKS
  wire transmit_clock = `LAYER.io_clkRst_txDivClk_0;
  wire transmit_reset = `LAYER.io_clkRst_txDivRst_0;
  wire receive_clock = `LAYER.io_clkRst_rxDivClk_0;
  wire quiesced = `LAYER.quiescedSync;
`else
  wire transmit_clock = clock;
  wire transmit_reset = reset;
  wire receive_clock = clock;
  wire quiesced = `LAYER.quiescedTx;
`endif

  // ==========================================================================
  // Design signals without a fault
  // ==========================================================================
  wire [3:0] state = `LAYER.io_fdi_plStateSts_0;
  wire word_comes = `LAYER.io_fdi_plValid_0 && !`LAYER.io_fdi_plError_0;
  wire word_goes_up = word_comes && !`LAYER.rxShut;
  wire word_waits = `LAYER.io_mainbandTx_valid_0;
  wire is_offered = `LAYER.io_fdi_lpValid_0;
  wire is_taken = is_offered && `LAYER.io_fdi_plTrdy_0;
  wire is_blocked = `LAYER._stallBlock_io_out;
  wire may_send = `LAYER._stateController_io_txAllowed;
  wire usual_offer = word_waits && `LAYER._txAllowed_io_out &&
                     !(is_blocked && !`LAYER.presented);
  wire asks_active_in_retrain =
      `REQUEST.inRetrain && `REQUEST.desiredState == StatusActive;

  wire waits_for_way_down =
      `REQUEST.inDisabled && `REQUEST.io_ctrl_requestLinkReset_0 &&
          !`REQUEST.io_ctrl_requestDisable_0 ||
      `REQUEST.inLinkError && (`REQUEST.io_ctrl_requestLinkReset_0 ||
                               `REQUEST.io_ctrl_requestDisable_0);

  // ==========================================================================
  // Fault state
  // ==========================================================================
  // Words up
  logic after_bad_word;
  logic [WORD_BITS-1:0] held_word;
  logic has_held, is_swapped;
  wire swaps_now = has_held && word_goes_up && !is_swapped;
  always_ff @(posedge clock or posedge reset)
    if (reset) begin
      {after_bad_word, has_held, is_swapped} <= '0;
      held_word <= '0;
    end else begin
      after_bad_word <= `LAYER.io_fdi_plValid_0 && `LAYER.io_fdi_plError_0;
      if (`LAYER.rxShut) {has_held, is_swapped} <= '0;
      else if (swaps_now) is_swapped <= 1;
      else begin
        held_word <= `LAYER.io_fdi_plData_0;
        has_held <= word_goes_up;
        is_swapped <= 0;
      end
    end

  // Words down and the stall
  logic stays_presented, was_presented, quiet_too_early;
  always_ff @(posedge transmit_clock or posedge transmit_reset)
    if (transmit_reset)
      {stays_presented, was_presented, quiet_too_early} <= '0;
    else begin
      if (is_offered) stays_presented <= !`LAYER.io_fdi_plTrdy_0;
      was_presented <= is_offered && !`LAYER.io_fdi_plTrdy_0;
      quiet_too_early <= is_blocked;
    end

  logic follows_request, was_active, left_in_stall, left_once, left_once_seen;
  always_ff @(posedge clock or posedge reset)
    if (reset) {follows_request, was_active, left_in_stall, left_once} <= '0;
    else begin
      follows_request <= `LAYER.io_fdi_plStallReq_0;
      was_active <= state == StatusActive;
      if (state == StatusActive) left_in_stall <= 0;
      else if (was_active) begin
        left_in_stall <= `LAYER.lpStallAck;
        left_once <= !left_once;
      end
    end
  always_ff @(posedge transmit_clock or posedge transmit_reset)
    if (transmit_reset) left_once_seen <= 0;
    else left_once_seen <= left_once;
  wire offers_late = left_in_stall && left_once != left_once_seen &&
                     !`LAYER.lpStallAck && state != StatusActive && word_waits;

  // Reports and LinkError
  logic error_before, error_ever;
  logic fatal_but_disabled, tells_until_reset;
  logic [3:0] late_fatal;
  always_ff @(posedge clock or posedge reset)
    if (reset) begin
      {error_before, error_ever} <= '0;
      {fatal_but_disabled, tells_until_reset, late_fatal} <= '0;
    end else begin
      error_before <= `CONTROLLER.io_plErrorSeen_0;
      error_ever <= error_ever || `CONTROLLER.io_plErrorSeen_0;
      fatal_but_disabled <=
          `CONTROLLER.io_sidebandFatalEvent_0 && state != StatusDisabled;
      tells_until_reset <= !(state == StatusReset && tells_until_reset) &&
                           (`CONTROLLER.sidebandFatalReg || tells_until_reset);
      late_fatal <= {late_fatal[2:0], `CONTROLLER.io_sidebandFatalEvent_0};
    end

  // Packets on the config path. The phase count is kept across a gap.
  logic [3:0] phases_kept;
  always_ff @(posedge clock or posedge reset)
    if (reset) phases_kept <= '0;
    else if (`RECEIVER.io_in_valid_0)
      phases_kept <= phases_kept == `RECEIVER.lastBeat ? 0 : phases_kept + 1;
  wire resumes_packet = phases_kept != 0 && !`RECEIVER.inProgress &&
                        `RECEIVER.io_in_valid_0;

  // Registers that contain the header. Their number depends on the width of
  // the config bus.
  wire [63:0] header;
  if (verif_cfg_pkg::NC == 8) begin : gen_header
    assign header = {`RECEIVER.dataReg_7, `RECEIVER.dataReg_6,
                     `RECEIVER.dataReg_5, `RECEIVER.dataReg_4,
                     `RECEIVER.dataReg_3, `RECEIVER.dataReg_2,
                     `RECEIVER.dataReg_1, `RECEIVER.dataReg_0};
  end else if (verif_cfg_pkg::NC == 16) begin : gen_header
    assign header = {`RECEIVER.dataReg_3, `RECEIVER.dataReg_2,
                     `RECEIVER.dataReg_1, `RECEIVER.dataReg_0};
  end else begin : gen_header
    assign header = {`RECEIVER.dataReg_1, `RECEIVER.dataReg_0};
  end
  wire has_reserved_bit =
      `RECEIVER.headerIn && !`RECEIVER.io_headerError_0 &&
      |{header[13:6], header[28:27], header[60:59]};

  int unsigned clocks_kept;
  wire keeps_report = error_ever && !`CONTROLLER.io_plErrorSeen_0 &&
      !`CONTROLLER.io_fdi_plCError_0 && `CONTROLLER.io_ctrl_corrProtoReport_0;
  always_ff @(posedge clock or posedge reset)
    if (reset) clocks_kept <= 0;
    else clocks_kept <= keeps_report ? clocks_kept + 1 : 0;

  // Requests. A checker detects a gap only if the request and the state both
  // stay, and a missing Active only if the state lasts long enough.
  localparam int unsigned REACTION_CLOCKS = 5;
  logic drops_request, dropped_request;
  logic [3:0] state_before, wish_before;
  int unsigned clocks_unasked;
  wire has_gap = dropped_request && state == state_before &&
                 `REQUEST.desiredState == wish_before;
  always_ff @(posedge clock or posedge reset)
    if (reset) begin
      {dropped_request, state_before, wish_before} <= '0;
      clocks_unasked <= 0;
    end else begin
      dropped_request <= drops_request && !`REQUEST.forceNop &&
                         `REQUEST.reqReg == `REQUEST.desiredState;
      state_before <= state;
      wish_before <= `REQUEST.desiredState;
      if (!`REQUEST.inActive || `REQUEST.desiredState != StatusReset)
        clocks_unasked <= 0;
      else clocks_unasked <= clocks_unasked + 1;
    end
  initial drops_request = 0;

  // Checker detects the missing NOP only if the Retrain lasts long enough
  int unsigned clocks_without_nop;
  always_ff @(posedge clock or posedge reset)
    if (reset) clocks_without_nop <= 0;
    else if (asks_active_in_retrain && `REQUEST.reqReg != StatusReset)
      clocks_without_nop <= clocks_without_nop + 1;
    else clocks_without_nop <= 0;

  logic word_waited_before;
  wire word_waited = `REQUEST.statusStable ? word_waited_before : word_waits;
  always_ff @(posedge clock or posedge reset)
    if (reset) word_waited_before <= 0;
    else word_waited_before <= word_waited;

`ifdef PROTOCOL_HAS_DATA_CLOCKS

  // Corrupted words that are counted in the receive clock
  logic [1:0] events_before;
  always_ff @(posedge `CROSSING.io_srcClock_0 or
              posedge `CROSSING.io_srcReset_0)
    if (`CROSSING.io_srcReset_0) events_before <= '0;
    else events_before <= {events_before[0], `CROSSING.io_event_0};

  // One report may cover several earlier events, and the pins don't show which
  // event caused it. An event is therefore only lost if status_errUncorrectable
  // stays low after it, because then software isn't informed at all. A report
  // is only one too many if each recent event had a separate report.
  logic is_merged, merged_before, was_merged, has_lost;
  int unsigned clocks_lost, clocks_unshared;
  realtime merged_at, shown_at;
  wire usual_report = `CROSSING.seen != `CROSSING.reported &&
                      !`CROSSING.report_REG;
  always_ff @(posedge `CROSSING.io_srcClock_0 or
              posedge `CROSSING.io_srcReset_0)
    if (`CROSSING.io_srcReset_0) is_merged <= 0;
    else if (`CROSSING.io_event_0 && events_before == 2'b10) begin
      is_merged <= !is_merged;
      merged_at <= $realtime;
    end
  always_ff @(posedge clock or posedge reset)
    if (reset) begin
      {merged_before, was_merged, has_lost} <= '0;
      {clocks_lost, clocks_unshared} <= '0;
    end else begin
      merged_before <= is_merged;
      was_merged <= merged_before;
      if (`LAYER.io_status_errUncorrectable) shown_at <= $realtime;
      if (`LAYER.io_status_errUncorrectable) has_lost <= 0;
      else if (merged_before != was_merged) has_lost <= shown_at < merged_at;
      clocks_lost <= has_lost ? clocks_lost + 1 : 0;
      if (usual_report && $countones(`CROSSING.seen ^ `CROSSING.reported) > 1)
        clocks_unshared <= 0;
      else if (clocks_unshared <= quiet_clocks)
        clocks_unshared <= clocks_unshared + 1;
    end

  localparam logic [7:0] FIFTH = 8'h1F;
  logic reports_again;
  always_ff @(posedge clock or posedge reset)
    if (reset) reports_again <= 0;
    else
      reports_again <= `CROSSING.report && !reports_again &&
                       `CROSSING.seen == FIFTH ||
                       reports_again && `CROSSING.report_REG;
`endif

  // ==========================================================================
  // Faults
  // ==========================================================================
  initial begin
    if (!$value$plusargs("error=%s", name)) name = "";

    // Control run of a fault has no fault
    if ($test$plusargs("no_fault")) name = "";
    case (name)
      // Requests
      "asks_no_active_after_training": begin
        force `REQUEST.wantActive = `REQUEST.io_ctrl_requestActive_0 ||
            `REQUEST.inRetrain || `REQUEST.inActiveColumn;
        force matters = `REQUEST.inReset && `REQUEST.io_plInbandPres_0 &&
            !`REQUEST.io_ctrl_requestActive_0;
      end
      "waits_for_ignored_retrain": begin
        force `REQUEST.wantActive = `REQUEST.inRetrain ||
            `REQUEST.inActiveColumn || !`REQUEST.io_ctrl_requestRetrain_0 &&
            (`REQUEST.io_ctrl_requestActive_0 ||
             `REQUEST.inReset && `REQUEST.io_plInbandPres_0);
        force matters = `REQUEST.inReset && `REQUEST.io_plInbandPres_0 &&
            `REQUEST.io_ctrl_requestRetrain_0;
      end
      "waits_for_ignored_way_down": begin
        force `REQUEST.wantActive = !waits_for_way_down &&
            (`REQUEST.io_ctrl_requestActive_0 ||
             `REQUEST.inReset && `REQUEST.io_plInbandPres_0 ||
             `REQUEST.inRetrain || `REQUEST.inActiveColumn);
        force matters = waits_for_way_down &&
            `REQUEST.io_ctrl_requestActive_0;
      end
      "drops_active_in_active": begin
        force `REQUEST.wantActive = `REQUEST.io_ctrl_requestActive_0 ||
            `REQUEST.inReset && `REQUEST.io_plInbandPres_0 ||
            `REQUEST.inRetrain || `REQUEST.inPmNak;
        force matters = clocks_unasked > REACTION_CLOCKS;
      end
      "drops_active_in_pmnak": begin
        force `REQUEST.wantActive = !`REQUEST.inPmNak &&
            (`REQUEST.io_ctrl_requestActive_0 ||
             `REQUEST.inReset && `REQUEST.io_plInbandPres_0 ||
             `REQUEST.inRetrain || `REQUEST.inActive);

        // In Active the Adapter ignores NOP, so a refusal that ends within one
        // clock hides this fault
        force matters = `REQUEST.inPmNak &&
            `REQUEST.reqReg != RequestActive;
      end
      "drops_linkreset_in_retrain": begin
        force `REQUEST.requestedState = `REQUEST.forceNop ||
            `REQUEST.inRetrain && `REQUEST.reqReg == StatusLinkReset ?
            StatusReset : `REQUEST.desiredState;
        force drops_request = `REQUEST.inRetrain &&
            `REQUEST.reqReg == StatusLinkReset;
        force matters = has_gap;
      end
      "drops_active_on_way_up": begin
        force `REQUEST.requestedState = `REQUEST.forceNop ||
            (`REQUEST.inLinkReset || `REQUEST.inLinkError ||
             `REQUEST.inDisabled) && `REQUEST.reqReg == StatusActive ?
            StatusReset : `REQUEST.desiredState;
        force drops_request = (`REQUEST.inLinkReset || `REQUEST.inLinkError ||
            `REQUEST.inDisabled) && `REQUEST.reqReg == StatusActive;
        force matters = has_gap;
      end
      "retrains_in_any_format": begin
        force `REQUEST.retrainLegal = `REQUEST.inActiveColumn &&
            `REQUEST.io_negotiatedValid_0;
        force matters = `REQUEST.io_ctrl_requestRetrain_0 &&
            `REQUEST.retrainLegal &&
            `REQUEST.io_negotiatedFlitFormat_0 != FORMAT_RAW;
      end
      "shows_no_nop_in_retrain": begin
        force `REQUEST.needsNopFirst = `REQUEST.inReset;
        force matters = clocks_without_nop > quiet_clocks;
      end
      "shows_no_nop_while_word_waits": begin
        force `REQUEST.needsNopFirst = `REQUEST.inReset ||
            asks_active_in_retrain && !word_waited;
        force matters = word_waited && clocks_without_nop > quiet_clocks;
      end

      // Words up
      "swaps_words_up": begin
        force `LAYER.io_mainbandRx_valid_0 = has_held && !`LAYER.rxShut;
        force `LAYER.io_mainbandRx_bits_data_0 =
            swaps_now ? `LAYER.io_fdi_plData_0 : held_word;
        force matters = swaps_now;
      end
      "flips_bit_up_in_retrain": begin
        force `LAYER.io_mainbandRx_bits_data_0 = `LAYER.io_fdi_plData_0 ^
            (WORD_BITS'(state == StatusRetrain) << HIGH_BIT);
        force word_matters = word_goes_up && state == StatusRetrain;
      end
      "loses_word_after_bad_one": begin
        force `LAYER.io_mainbandRx_valid_0 = word_goes_up && !after_bad_word;
        force matters = word_goes_up && after_bad_word;
      end
      "loses_word_in_reset": begin
        force `LAYER.io_mainbandRx_valid_0 =
            word_goes_up && state != StatusReset;
        force word_matters = word_goes_up && state == StatusReset;
      end

      // Words down and the stall
      "flips_bit_down_in_stall": begin
        force `LAYER.io_fdi_lpData_0 = !`LAYER.outOfReset ? '0 :
            `LAYER.io_mainbandTx_bits_data_0 ^
            (WORD_BITS'(is_blocked && `LAYER.presented) << (WORD_BITS - 1));
        force matters = is_offered && is_blocked && `LAYER.presented;
      end
      "takes_words_while_down": begin
        force `LAYER.io_mainbandTx_ready_0 =
            is_taken || `LAYER.rxShut && word_waits;
        force matters = `LAYER.rxShut && word_waits && !is_taken;
      end
      "hides_taken_word": begin
        force `LAYER.io_mainbandTx_ready_0 = is_taken && may_send;
        force matters = is_taken && !may_send;
      end
      "keeps_word_presented": begin
        force `LAYER.presented = stays_presented;
        force matters = word_waits && `LAYER._txAllowed_io_out && is_blocked &&
            stays_presented && !was_presented;
      end

      // Reports
      "loses_nonfatal_bad_word": begin
        force `CROSSING.io_event_0 = `LAYER.io_fdi_plError_0 &&
            !`LAYER.io_fdi_plNfError_0;
        force matters = `LAYER.io_fdi_plError_0 && `LAYER.io_fdi_plNfError_0;
      end
      "loses_report_after_bad_word": begin
        force `CONTROLLER.io_status_errCorrectable_0 = !error_before &&
            (`CONTROLLER.io_plErrorSeen_0 || `CONTROLLER.io_fdi_plCError_0) &&
            `CONTROLLER.io_ctrl_corrProtoReport_0;
        force matters = error_before && `CONTROLLER.io_ctrl_corrProtoReport_0 &&
            (`CONTROLLER.io_plErrorSeen_0 || `CONTROLLER.io_fdi_plCError_0);
      end
      "keeps_correctable_report": begin
        force `CONTROLLER.io_status_errCorrectable_0 =
            (`CONTROLLER.io_plErrorSeen_0 || error_ever ||
             `CONTROLLER.io_fdi_plCError_0) &&
            `CONTROLLER.io_ctrl_corrProtoReport_0;
        force matters = clocks_kept > quiet_clocks;
      end

      // LinkError
      "forgets_bad_packet_in_disabled": begin
        force `CONTROLLER.sidebandFatalReg = fatal_but_disabled;
        force matters = `CONTROLLER.io_sidebandFatalEvent_0 &&
            state == StatusDisabled;
      end
      "tells_bad_packet_twice": begin
        force `CONTROLLER.sidebandLinkErrorReg = tells_until_reset;
        force `CONTROLLER.io_fdi_lpLinkError_0 =
            tells_until_reset && state != StatusLinkError ||
            `CONTROLLER.sidebandFatalReg || `CONTROLLER.requestLinkErrorReg;
        force matters = tells_until_reset && state == StatusReset;
      end
      "tells_bad_header_late": begin
        force `CONTROLLER.sidebandFatalReg = late_fatal[3];
        force matters = `CONTROLLER.io_sidebandFatalEvent_0 &&
            state != StatusLinkError;
      end
      "raises_link_error_twice": begin
        force `CONTROLLER.sidebandFatalReg = late_fatal[0] || late_fatal[2];
        force matters = late_fatal[2:0] == 3'b100;
      end
      "resumes_packet_after_gap": begin
        force `RECEIVER.beatCounter = phases_kept;
        force matters = resumes_packet && state != StatusLinkError;
      end
      "refuses_reserved_bits": begin
        force `RECEIVER.headerRefused = has_reserved_bit ||
            `RECEIVER.headerIn && !`RECEIVER.io_headerError_0 &&
            !(`RECEIVER.dataReg_0[4:0] inside {5'h10, 5'h11, 5'h19});
        force matters = has_reserved_bit && state != StatusLinkError;
      end
      "stores_no_format": begin
        force `CONTROLLER.negotiatedProtocolReg = 4'h7;
        force `CONTROLLER.negotiatedFlitFormatReg = 4'h1;

        // Stored values are kept in a reset, so a different format is
        // needed
        force matters = state == StatusReset &&
            `CONTROLLER.io_fdi_plInbandPres_0 &&
            `CONTROLLER.io_fdi_plProtocolVld_0 &&
            (`CONTROLLER.io_fdi_plProtocol_0 != 4'h7 ||
             `CONTROLLER.io_fdi_plProtocolFlitFmt_0 != 4'h1);
      end

`ifdef PROTOCOL_HAS_DATA_CLOCKS

      // Only in a design with separate data clocks
      "opens_receiver_by_one_clock": begin
        force `LAYER.rxShut = `LAYER.rxCloseSync;
        force matters = word_comes && `LAYER.rxCloseSync && !`LAYER.rxClose;
      end
      "blocks_again_for_last_stall": begin
        force `LAYER.stallBlock.io_desired_0 = `LAYER._stallBlock_io_cmd ?
            `LAYER.io_fdi_plStallReq_0 || `LAYER.teardownHold :
            `LAYER.io_fdi_plStallReq_0;
        force matters = `LAYER.lpStallAck && is_offered;
      end
      "ends_block_before_way_down": begin
        force `LAYER.stallBlock.io_desired_0 = `LAYER._stallBlock_io_cmd ?
            `LAYER.io_fdi_plStallReq_0 :
            `LAYER.io_fdi_plStallReq_0 && !quiesced;
        force matters = left_in_stall && `LAYER._txAllowed_io_out &&
            !is_blocked && word_waits;
      end
      "offers_after_exit_in_stall": begin
        force `LAYER.stallBlock.io_desired_0 = `LAYER._stallBlock_io_cmd ?
            `LAYER.io_fdi_plStallReq_0 :
            `LAYER.io_fdi_plStallReq_0 && !quiesced;
        force `LAYER.io_fdi_lpValid_0 = offers_late || usual_offer;
        force matters = offers_late;
      end
      "answers_stall_before_word_is_taken": begin
        force `LAYER.quiescedTx = quiet_too_early;
        force matters = `LAYER.lpStallAck && is_offered;
      end
      "answers_stall_by_request_alone": begin
        force `LAYER.lpStallAck = follows_request;
        force matters = follows_request && is_offered;
      end
      "merges_close_bad_words": begin
        force `CROSSING.flips_REG = |events_before;
        force matters = clocks_lost > quiet_clocks;
      end
      "counts_fifth_bad_word_twice": begin
        force `CROSSING.report = usual_report ||
            reports_again && !`CROSSING.report_REG;
        force matters = reports_again && !`CROSSING.report_REG &&
            !usual_report && `CROSSING.flips == `CROSSING.seen &&
            clocks_unshared > quiet_clocks;
      end
`endif

      // Fault of the testbench, which its test applies
      default: name = "";
    endcase
    is_in_design = name != "";
  end

  always @(posedge clock or posedge transmit_clock or posedge receive_clock)
    if (matters === 1) moments++;
  always @(posedge receive_clock) if (word_matters === 1) moments++;
endmodule

`undef LAYER
`undef REQUEST
`undef CONTROLLER
`undef CROSSING
`undef RECEIVER

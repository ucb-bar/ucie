// Design with one fault on its pins, selected by the test. The module has
// the ports of the design, so the harness can use either.
module faulty_protocol_layer
  import protocol_fault_pkg::*;
  import protocol_user_types_pkg::WORD_BITS;
  import verif_cfg_pkg::NC;
(
  input  logic clk,
  input  logic rst,
  input  logic chip_rst,
`ifdef PROTOCOL_HAS_DATA_CLOCKS
  input  logic tx_clk,
  input  logic rx_clk,
`endif
  output logic dom_rst,
  output logic tx_rst,
  output logic rx_rst,
  input  logic fdi_txLclk,
  input  logic fdi_rxLclk,
  output logic fdi_lpIrdy,
  output logic fdi_lpValid,
  output logic [WORD_BITS-1:0] fdi_lpData,
  output logic [7:0] fdi_lpStream,
  input  logic fdi_plTrdy,
  input  logic fdi_plValid,
  input  logic [WORD_BITS-1:0] fdi_plData,
  input  logic [7:0] fdi_plStream,
  output logic [3:0] fdi_lpStateReq,
  output logic fdi_lpLinkError,
  input  logic [3:0] fdi_plStateSts,
  input  logic fdi_plInbandPres,
  input  logic fdi_plRxActiveReq,
  output logic fdi_lpRxActiveSts,
  input  logic fdi_plError,
  input  logic fdi_plCError,
  input  logic fdi_plNfError,
  input  logic fdi_plTrainError,
  input  logic fdi_plPhyInRecenter,
  input  logic fdi_plPhyInL1,
  input  logic fdi_plPhyInL2,
  input  logic [3:0] fdi_plProtocol,
  input  logic [3:0] fdi_plProtocolFlitFmt,
  input  logic fdi_plProtocolVld,
  input  logic fdi_plStallReq,
  output logic fdi_lpStallAck,
  input  logic [2:0] fdi_plSpeedmode,
  input  logic fdi_plMaxSpeedmode,
  input  logic [2:0] fdi_plLnkCfg,
  input  logic fdi_plClkReq,
  output logic fdi_lpClkAck,
  output logic fdi_lpWakeReq,
  input  logic fdi_plWakeAck,
  input  logic [NC-1:0] fdi_plCfg,
  input  logic fdi_plCfgVld,
  input  logic fdi_plCfgCrd,
  output logic [NC-1:0] fdi_lpCfg,
  output logic fdi_lpCfgVld,
  output logic fdi_lpCfgCrd,
  input  logic ctrl_requestActive,
  input  logic ctrl_requestRetrain,
  input  logic ctrl_requestLinkReset,
  input  logic ctrl_requestDisable,
  input  logic ctrl_requestLinkError,
  input  logic ctrl_corrProtoReport,
  input  logic ctrl_nonFatalProtoReport,
  input  logic ctrl_fatalProtoReport,
  output logic [3:0] status_linkState,
  output logic status_negotiatedProtocolValid,
  output logic [3:0] status_negotiatedProtocol,
  output logic [3:0] status_negotiatedFlitFormat,
  output logic status_stalled,
  output logic status_phyInRecenter,
  output logic status_phyInL1,
  output logic status_phyInL2,
  output logic [2:0] status_speedmode,
  output logic status_maxSpeedmode,
  output logic [2:0] status_lnkCfg,
  output logic status_errCorrectable,
  output logic status_errUncorrectable,
  output logic status_fdiNonFatalError,
  output logic status_fdiFatalError,
  output logic mainbandTx_ready,
  input  logic mainbandTx_valid,
  input  logic [WORD_BITS-1:0] mainbandTx_bits_data,
  output logic mainbandRx_valid,
  output logic [WORD_BITS-1:0] mainbandRx_bits_data
);

  // Outputs of the design, before the fault is applied
  wire good_fdi_lpIrdy;
  wire good_fdi_lpValid;
  wire [WORD_BITS-1:0] good_fdi_lpData;
  wire [7:0] good_fdi_lpStream;
  wire [3:0] good_fdi_lpStateReq;
  wire good_fdi_lpLinkError;
  wire good_fdi_lpRxActiveSts;
  wire good_fdi_lpStallAck;
  wire good_fdi_lpClkAck;
  wire good_fdi_lpWakeReq;
  wire good_fdi_lpCfgVld;
  wire good_fdi_lpCfgCrd;
  wire good_status_negotiatedProtocolValid;
  wire good_status_stalled;
  wire good_status_errCorrectable;
  wire good_status_fdiNonFatalError;
  wire good_status_fdiFatalError;
  wire good_status_errUncorrectable;
  wire [STATUS_BITS-1:0] good_status;
  wire good_mainbandRx_valid;
  wire [WORD_BITS-1:0] good_mainbandRx_bits_data;

  // User's word as the design receives it
  wire shown_word_valid;

  ProtocolLayerView good_design (
    .fdi_lpIrdy (good_fdi_lpIrdy),
    .fdi_lpValid (good_fdi_lpValid),
    .fdi_lpData (good_fdi_lpData),
    .fdi_lpStream (good_fdi_lpStream),
    .fdi_lpStateReq (good_fdi_lpStateReq),
    .fdi_lpLinkError (good_fdi_lpLinkError),
    .fdi_lpRxActiveSts (good_fdi_lpRxActiveSts),
    .fdi_lpStallAck (good_fdi_lpStallAck),
    .fdi_lpClkAck (good_fdi_lpClkAck),
    .fdi_lpWakeReq (good_fdi_lpWakeReq),
    .fdi_lpCfgVld (good_fdi_lpCfgVld),
    .fdi_lpCfgCrd (good_fdi_lpCfgCrd),
    .status_negotiatedProtocolValid (good_status_negotiatedProtocolValid),
    .status_stalled (good_status_stalled),
    .status_errCorrectable (good_status_errCorrectable),
    .status_fdiNonFatalError (good_status_fdiNonFatalError),
    .status_fdiFatalError (good_status_fdiFatalError),
    .status_errUncorrectable (good_status_errUncorrectable),
    .status_linkState (good_status[3:0]),
    .status_phyInRecenter (good_status[4]),
    .status_phyInL1 (good_status[5]),
    .status_phyInL2 (good_status[6]),
    .status_speedmode (good_status[9:7]),
    .status_maxSpeedmode (good_status[10]),
    .status_lnkCfg (good_status[13:11]),
    .mainbandTx_valid (shown_word_valid),
    .mainbandRx_valid (good_mainbandRx_valid),
    .mainbandRx_bits_data (good_mainbandRx_bits_data),
    .*
  );

  localparam logic [3:0] RESET = 4'b0000;
  localparam logic [3:0] NOP = 4'b0000;
  localparam logic [3:0] ACTIVE = 4'b0001;
  localparam logic [3:0] ACTIVE_PMNAK = 4'b0011;
  localparam logic [3:0] LINKERROR = 4'b1010;
  localparam logic [3:0] SLEEP = 4'b0100;
  localparam logic [3:0] LINKRESET = 4'b1001;
  localparam logic [3:0] RETRAIN = 4'b1011;
  localparam logic [3:0] DISABLED = 4'b1100;
  localparam int unsigned LATE_CLOCKS = 6;

  wire is_active = fdi_plStateSts == ACTIVE;
  wire offers = good_fdi_lpIrdy && good_fdi_lpValid;

  // Fault uses the clock of the pins it changes. In a design with one clock
  // all three are the same.
  logic fault_clock;
  always_comb
    case (fault)
      FaultLosesWordDown, FaultChangesWaitingWord, FaultWithdrawsOffer, FaultFlipsBitDown,
      FaultNamesWrongStream, FaultSendsInStall, FaultLeavesWordInReset,
      FaultSendsWithdrawnWord, FaultOffersOneEdgeTooLong, FaultOffersAgainInReset,
      FaultOffersWithoutLinkError, FaultOffersAgainInLinkError, FaultIgnoresUserWord,
      FaultSendsLateInStall,
      FaultSendsOldWordAfterLinkReset, FaultSendsOldWordAfterDisabled,
      FaultSendsOldWordAfterLinkError:
        fault_clock = fdi_txLclk;
      FaultLosesWordUp, FaultFlipsBitUp, FaultDoublesWordUp, FaultPassesBadWord,
      FaultRepeatsWordAfterLinkReset, FaultRepeatsWordAfterDisabled,
      FaultRepeatsWordAfterLinkError, FaultWithholdsWordsUp:
        fault_clock = fdi_rxLclk;
      default: fault_clock = clk;
    endcase

  // State in the previous clock
  logic waited;
  logic [3:0] past_request;
  logic [3:0] past_status;

  logic past_word_up_valid;
  logic past_receiver;
  logic past_wake;
  logic past_linkerror;
  logic past_cerror;
  logic [WORD_BITS-1:0] past_word_up;
  logic [LATE_CLOCKS-1:0] clock_answers;
  logic was_in_reset;

  always_ff @(posedge fault_clock) begin
    waited <= offers && !fdi_plTrdy;
    past_request <= good_fdi_lpStateReq;
    past_status <= fdi_plStateSts;
    past_receiver <= good_fdi_lpRxActiveSts;
    past_wake <= good_fdi_lpWakeReq;
    past_linkerror <= good_fdi_lpLinkError;
    past_cerror <= fdi_plCError;
    past_word_up_valid <= good_mainbandRx_valid;
    past_word_up <= good_mainbandRx_bits_data;
    clock_answers <= {clock_answers[LATE_CLOCKS-2:0], good_fdi_lpClkAck};
    was_in_reset <= dom_rst;
  end

  // Words that follow others in Active. Separate checks exist for the first
  // words after a link was down.
  localparam int unsigned SETTLED_CLOCKS = 20;
  int unsigned active_clocks;
  logic down_is_settled;
  logic up_is_settled;
  always_ff @(posedge fault_clock)
    if (dom_rst || !is_active) begin
      active_clocks <= 0;
      down_is_settled <= 0;
      up_is_settled <= 0;
    end else begin
      active_clocks <= active_clocks + 1;
      if (offers && fdi_plTrdy) down_is_settled <= 1;
      if (good_mainbandRx_valid && active_clocks > SETTLED_CLOCKS)
        up_is_settled <= 1;
    end

  // Last word that the user withdrew
  logic user_waited;
  logic has_old_word;
  logic [WORD_BITS-1:0] past_user_word;
  logic [WORD_BITS-1:0] old_word;

  // Last word in each direction, and the state that ended the link since
  // then. A data clock may be stopped for a whole state, so this logic follows
  // the state directly.
  logic has_word_up;
  logic [WORD_BITS-1:0] last_word_up;
  logic has_word_down;
  logic [WORD_BITS-1:0] last_word_down;
  logic [3:0] way_down;
  wire is_down = fdi_plStateSts inside {LINKRESET, DISABLED, LINKERROR};
  wire goes_up = good_mainbandRx_valid && !is_down;
  wire goes_down = offers && fdi_plTrdy && is_active;
  wire sends_old_word = fault inside {FaultSendsOldWordAfterLinkReset,
                                      FaultSendsOldWordAfterDisabled,
                                      FaultSendsOldWordAfterLinkError};
  always_ff @(posedge fault_clock)
    if (dom_rst) begin
      has_word_up <= 0;
      has_word_down <= 0;
    end else begin
      if (good_mainbandRx_valid) begin
        has_word_up <= 1;
        last_word_up <= good_mainbandRx_bits_data;
      end
      if (goes_down) begin
        has_word_down <= 1;
        last_word_down <= good_fdi_lpData;
      end
    end
  always @(posedge fault_clock or fdi_plStateSts or dom_rst)
    if (dom_rst) way_down <= RESET;
    else if (fdi_plStateSts inside {LINKRESET, DISABLED, LINKERROR})
      way_down <= fdi_plStateSts;
    else if (sends_old_word ? goes_down : goes_up) way_down <= RESET;

  // First word since then, for as long as it is offered
  wire is_first_down = has_word_down && offers && is_active &&
                       (fault == FaultSendsOldWordAfterLinkReset &&
                            way_down == LINKRESET ||
                        fault == FaultSendsOldWordAfterDisabled &&
                            way_down == DISABLED ||
                        fault == FaultSendsOldWordAfterLinkError &&
                            way_down == LINKERROR);

  // Longer than the reaction time of the block, since the last request of the
  // user and since the link was present
  localparam int unsigned REACTION_CLOCKS = 5;
  int unsigned clocks_since_reset;
  int unsigned clocks_since_active;
  int unsigned clocks_since_disable;
  int unsigned clocks_since_link;
  always_ff @(posedge clk)
    if (dom_rst) begin
      clocks_since_reset <= 0;
      clocks_since_active <= 0;
      clocks_since_disable <= 0;
      clocks_since_link <= 0;
    end else begin
      clocks_since_reset <= clocks_since_reset + 1;
      clocks_since_active <= ctrl_requestActive ? 0 : clocks_since_active + 1;
      clocks_since_disable <= ctrl_requestDisable ? 0
                                                  : clocks_since_disable + 1;
      clocks_since_link <= fdi_plInbandPres ? 0 : clocks_since_link + 1;
    end
  wire is_running = clocks_since_reset >= REACTION_CLOCKS;

  // Clocks since the last corrupted word, whose report may arrive later
  int unsigned clocks_since_bad_word;
  logic had_bad_word;
  always_ff @(posedge clk or posedge fdi_plError or posedge dom_rst)
    if (dom_rst) begin
      clocks_since_bad_word <= 0;
      had_bad_word <= 0;
    end else if (fdi_plError) begin
      clocks_since_bad_word <= 0;
      had_bad_word <= 1;
    end else clocks_since_bad_word <= clocks_since_bad_word + 1;
  wire has_no_report = had_bad_word && clocks_since_bad_word > quiet_clocks &&
                       !fdi_plCError && !past_cerror &&
                       !good_status_errCorrectable &&
                       !good_status_errUncorrectable;
  wire rests_in_reset = is_running && fdi_plStateSts == RESET &&
                        past_status == RESET && past_request == NOP &&
                        good_fdi_lpStateReq == NOP;

  // FDI status in the previous clock, in the order of good_status
  wire [STATUS_BITS-1:0] status_pins = {
      fdi_plLnkCfg, fdi_plMaxSpeedmode, fdi_plSpeedmode, fdi_plPhyInL2,
      fdi_plPhyInL1, fdi_plPhyInRecenter, fdi_plStateSts};
  logic [STATUS_BITS-1:0] past_status_pins;
  always_ff @(posedge clk) past_status_pins <= status_pins;

  // Whether an offer from Active may still be valid, and one in Reset. After an
  // exit during a stall no offer remains. The last signal allows the block to
  // withdraw an offer, because the block detects late that the state was not
  // Active.
  logic active_lately;
  logic pause_lately;
  logic no_stall_lately;
  logic had_error;
  logic was_stalled;
  logic was_active;
  logic left_in_stall;
`ifdef PROTOCOL_HAS_DATA_CLOCKS
  crossing_round_model active_round (
    .control_clock (clk),
    .transmit_clock (tx_clk),
    .reset (dom_rst),
    .level (fdi_plStateSts inside {ACTIVE, ACTIVE_PMNAK}),
    .is_lately (active_lately)
  );
  crossing_round_model pause_round (
    .control_clock (clk),
    .transmit_clock (tx_clk),
    .reset (dom_rst),
    .level (!(fdi_plStateSts inside {ACTIVE, ACTIVE_PMNAK})),
    .is_lately (pause_lately)
  );
  crossing_round_model no_stall_round (
    .control_clock (clk),
    .transmit_clock (tx_clk),
    .reset (dom_rst),
    .level (!fdi_plStallReq),
    .is_lately (no_stall_lately)
  );
`else
  assign active_lately = 0;
  assign pause_lately = 0;
  assign no_stall_lately = 0;
`endif
  logic was_active_lately;
  logic was_no_stall_lately;
  always_ff @(posedge fault_clock or posedge dom_rst)
    if (dom_rst) begin
      was_active_lately <= 0;
      was_no_stall_lately <= 0;
    end else begin
      was_active_lately <= active_lately;
      was_no_stall_lately <= no_stall_lately;
    end
  always_ff @(posedge clk or posedge dom_rst)
    if (dom_rst) begin
      had_error <= 0;
      was_stalled <= 0;
      was_active <= 0;
      left_in_stall <= 0;
    end else begin
      was_active <= fdi_plStateSts inside {ACTIVE, ACTIVE_PMNAK};
      was_stalled <= good_fdi_lpStallAck;
      if (fdi_plStateSts inside {ACTIVE, ACTIVE_PMNAK}) had_error <= 0;
      else if (fdi_plStateSts == LINKERROR) had_error <= 1;
      if (was_active) left_in_stall <= was_stalled && good_fdi_lpStallAck;
    end

  // Whether the fault can have an effect in this clock
  logic is_moment;
  always_comb begin
    is_moment = 0;
    if (!dom_rst)
      case (fault)
        FaultLosesWordDown:          is_moment = down_is_settled && offers &&
                                              fdi_plTrdy && !waited;

        // No word is accepted after FDI has left Active
        FaultChangesWaitingWord:     is_moment = down_is_settled && offers &&
                                              waited && is_active;
        FaultWithdrawsOffer:         is_moment = offers && waited && is_active &&
                                              !fdi_plTrdy && !fdi_plStallReq &&
                                              !pause_lately;
        FaultFlipsBitDown,
        FaultNamesWrongStream:       is_moment = down_is_settled && offers &&
                                              !waited;
        FaultLosesWordUp,
        FaultWithholdsWordsUp,
        FaultFlipsBitUp:             is_moment = up_is_settled &&
                                              way_down == RESET &&
                                              good_mainbandRx_valid;
        FaultDoublesWordUp:          is_moment = up_is_settled &&
                                              way_down == RESET &&
                                              past_word_up_valid &&
                                              !good_mainbandRx_valid;
        FaultSendsInStall:           is_moment = good_fdi_lpStallAck &&
                                              is_active && !fdi_plTrdy;
        FaultSendsLateInStall:      is_moment = good_fdi_lpStallAck &&
                                              fdi_plStallReq && is_active &&
                                              !fdi_plTrdy && !offers &&
                                              !waited && !no_stall_lately &&
                                              !was_no_stall_lately;
        FaultNeverAnswersStall:      is_moment = fdi_plStallReq &&
                                              !good_fdi_lpStallAck;
        FaultAnswersStallUnrequested:    is_moment = is_active && !fdi_plStallReq &&
                                              !good_fdi_lpStallAck && !offers;
        FaultNeverAnswersClock,
        FaultAnswersClockLate:       is_moment = !good_fdi_lpClkAck &&
                                              clock_answers == 0;
        FaultOpensReceiverUnrequested:   is_moment = !fdi_plRxActiveReq &&
                                              !good_fdi_lpRxActiveSts &&
                                              !was_in_reset;
        FaultNeverShutsReceiver:     is_moment = past_receiver &&
                                              !good_fdi_lpRxActiveSts;
        FaultRequestsWithoutNop:         is_moment = fdi_plStateSts == RESET &&
                                              good_fdi_lpStateReq == NOP &&
                                              past_request == ACTIVE;
        FaultForgetsUnrequestedReset:    is_moment = fdi_plStateSts == RESET &&
                                              past_status inside
                                              {LINKRESET, DISABLED, LINKERROR}
                                              && past_request != ACTIVE;
        FaultForgetsPresence:         is_moment = is_running &&
                                              fdi_plStateSts == RESET &&
                                              good_fdi_lpStateReq == ACTIVE &&
                                              past_request == NOP &&
                                              !ctrl_requestActive;
        FaultRequestsSleep:           is_moment = is_active &&
                                              good_fdi_lpStateReq == ACTIVE;
        FaultHidesExitRequest:           is_moment = good_fdi_lpStateReq inside
                                              {LINKRESET, DISABLED} &&
                                              good_fdi_lpStateReq !=
                                              past_request;
        FaultHidesLinkError:          is_moment = good_fdi_lpLinkError &&
                                              !past_linkerror;
        FaultRaisesLinkError:         is_moment = is_active &&
                                              !ctrl_requestLinkError;
        FaultHidesFatalReport:         is_moment = good_status_fdiFatalError;
        FaultHidesNonfatalReport:      is_moment = good_status_fdiNonFatalError;
        FaultHidesCorrectableReport:   is_moment = good_status_errCorrectable;
        FaultReportsStallWithoutCause: is_moment = !fdi_plStallReq &&
                                              !good_status_stalled;
        FaultForgetsProtocol:         is_moment = is_active;
        FaultSendsPacket,
        FaultReturnsCredit:     is_moment = is_active;
        FaultLeavesWordInReset: is_moment = was_in_reset;
        FaultDropsWakeEarly:    is_moment = past_wake && good_fdi_lpWakeReq &&
                                              !fdi_plWakeAck;
        FaultSendsWithdrawnWord:    is_moment = has_old_word && is_active &&
                                              fdi_plTrdy && !offers &&
                                              !mainbandTx_valid &&
                                              !fdi_plStallReq &&
                                              !good_fdi_lpStallAck;
        FaultOffersOneEdgeTooLong: is_moment = fdi_plStateSts == RESET &&
                                              had_error && !left_in_stall &&
                                              !active_lately &&
                                              was_active_lately;
        FaultOffersAgainInReset:    is_moment = fdi_plStateSts == RESET &&
                                              had_error && !active_lately &&
                                              !was_active_lately;
        FaultOffersWithoutLinkError: is_moment = fdi_plStateSts == RESET &&
                                              !had_error && active_lately;

        // During a stall such an offer violates another rule as well
        FaultOffersAgainInLinkError: is_moment = fdi_plStateSts == LINKERROR &&
                                               !was_active && !left_in_stall &&
                                               !active_lately &&
                                               !was_active_lately &&
                                               !fdi_plStallReq &&
                                               !good_fdi_lpStallAck;

        // Doesn't check for the design's own offer, because the fault removes
        // that offer
        FaultIgnoresUserWord:        is_moment = down_is_settled && is_active &&
                                              mainbandTx_valid && !user_waited;
        FaultPassesBadWord:          is_moment = is_active && fdi_plValid &&
                                              fdi_plError &&
                                              good_fdi_lpRxActiveSts;
        FaultRepeatsWordAfterLinkReset: is_moment = goes_up && has_word_up &&
                                                  way_down == LINKRESET;
        FaultRepeatsWordAfterDisabled:  is_moment = goes_up && has_word_up &&
                                                  way_down == DISABLED;
        FaultRepeatsWordAfterLinkError: is_moment = goes_up && has_word_up &&
                                                  way_down == LINKERROR;
        FaultSendsOldWordAfterLinkReset,
        FaultSendsOldWordAfterDisabled,
        FaultSendsOldWordAfterLinkError: is_moment = is_first_down && !waited;
        FaultNeverOpensReceiver:         is_moment = !past_receiver &&
                                              good_fdi_lpRxActiveSts;
        FaultRequestsOutOfReset: is_moment = was_in_reset;
        FaultRequestsAlone:      is_moment = rests_in_reset &&
                                              !fdi_plInbandPres &&
                                              !ctrl_requestActive &&
                                              clocks_since_active >=
                                              REACTION_CLOCKS &&
                                              clocks_since_link >=
                                              REACTION_CLOCKS;
        FaultDisablesUnrequested:         is_moment = rests_in_reset &&
                                              !ctrl_requestDisable &&
                                              clocks_since_disable >=
                                              REACTION_CLOCKS;
        FaultRetrainsInReset: is_moment = rests_in_reset;
        FaultHidesRetrain:    is_moment = good_fdi_lpStateReq == RETRAIN &&
                                              past_request != RETRAIN;
        FaultSkipsNopInRetrain,
        FaultStaysAtNopInRetrain:  is_moment = fdi_plStateSts == RETRAIN &&
                                              past_status != RETRAIN;
        FaultDropsLinkError:          is_moment = good_fdi_lpLinkError &&
                                              past_linkerror &&
                                              ctrl_requestLinkError;
        FaultEndsLinkErrorEarly:     is_moment = fdi_plStateSts == LINKERROR &&
                                              past_status != LINKERROR &&
                                              ctrl_requestLinkError;
        FaultLosesBadWordReport: is_moment = good_status_errUncorrectable;
        FaultCountsBadWordOnce:  is_moment = good_status_errCorrectable &&
                                              !fdi_plCError;
        FaultKeepsBadWordReport,
        FaultHidesUncorrectableReport: is_moment = good_status_errUncorrectable;
        FaultCountsCorrectableTwice: is_moment = has_no_report &&
                                              ctrl_corrProtoReport;
        FaultCountsBadWordTwice: is_moment = has_no_report;
        FaultHidesStall:         is_moment = good_status_stalled &&
                                              !was_stalled;
        FaultShowsWrongStatus:       is_moment = is_running &&
                                              good_status == status_pins &&
                                              status_pins == past_status_pins;
        default:                  is_moment = 0;
      endcase
  end

  // Test increments this counter as well
  always @(posedge fault_clock) if (is_moment) moments <= moments + 1;

  always_ff @(posedge fault_clock)
    if (dom_rst) begin
      user_waited <= 0;
      has_old_word <= 0;
    end else begin
      user_waited <= mainbandTx_valid && !mainbandTx_ready;
      past_user_word <= mainbandTx_bits_data;
      if (user_waited && !mainbandTx_valid) begin
        has_old_word <= 1;
        old_word <= past_user_word;
      end
    end

  // Some faults last one clock. Others remain from their first moment on, such
  // as a missing response.
  logic has_begun;
  wire begins = is_moment && moments + 1 == first_moment;
  wire lasts = has_begun || begins;
  always_ff @(posedge fault_clock)
    if (dom_rst) has_begun <= 0;
    else if (begins) has_begun <= 1;

  // Assignment isn't sensitive to a signal that a function reads by itself,
  // so the fault is an argument
  function automatic logic on(fault_e selected, fault_e wanted, logic holds);
    return selected == wanted && holds;
  endfunction

  // Remains while the offer is allowed, so only the last edge is one too many
  wire stands_on = fdi_plStateSts == RESET && had_error && !left_in_stall &&
                   active_lately;

  assign fdi_lpIrdy = !on(fault, FaultLosesWordDown, begins) &&
                      !on(fault, FaultWithdrawsOffer, begins) &&
                      (good_fdi_lpIrdy || on(fault, FaultSendsInStall, begins) ||
                       on(fault, FaultSendsLateInStall, begins) ||
                       on(fault, FaultSendsWithdrawnWord, begins) ||
                       on(fault, FaultOffersOneEdgeTooLong, stands_on || begins) ||
                       on(fault, FaultOffersAgainInReset, begins) ||
                       on(fault, FaultOffersWithoutLinkError, begins) ||
                       on(fault, FaultOffersAgainInLinkError, begins));
  assign fdi_lpValid = !on(fault, FaultLosesWordDown, begins) &&
                       !on(fault, FaultWithdrawsOffer, begins) &&
                       (good_fdi_lpValid || on(fault, FaultSendsInStall, begins) ||
                        on(fault, FaultSendsLateInStall, begins) ||
                        on(fault, FaultSendsWithdrawnWord, begins));
  assign fdi_lpData = on(fault, FaultSendsWithdrawnWord, begins) ? old_word :
                      is_first_down && lasts ? last_word_down :
                      good_fdi_lpData ^
                      {on(fault, FaultChangesWaitingWord, begins) ||
                       on(fault, FaultFlipsBitDown, lasts), 510'b0,
                       on(fault, FaultLeavesWordInReset, begins)};
  assign fdi_lpStream = on(fault, FaultNamesWrongStream, lasts) ? ~good_fdi_lpStream
                                                       : good_fdi_lpStream;
  assign fdi_lpStallAck = on(fault, FaultNeverAnswersStall, lasts) ? 1'b0 :
                          on(fault, FaultAnswersStallUnrequested, begins) ||
                          good_fdi_lpStallAck;
  assign fdi_lpClkAck = on(fault, FaultNeverAnswersClock, lasts) ? 1'b0 :
                        on(fault, FaultAnswersClockLate, lasts) ?
                        clock_answers[LATE_CLOCKS-1] :
                        good_fdi_lpClkAck;
  assign fdi_lpRxActiveSts = on(fault, FaultOpensReceiverUnrequested, begins) ||
                             on(fault, FaultNeverShutsReceiver, lasts) ||
                             good_fdi_lpRxActiveSts &&
                             !on(fault, FaultNeverOpensReceiver, lasts);
  assign fdi_lpStateReq =
      on(fault, FaultRequestsWithoutNop, lasts) && good_fdi_lpStateReq == NOP ? ACTIVE :
      on(fault, FaultForgetsUnrequestedReset, lasts) && fdi_plStateSts == RESET &&
      good_fdi_lpStateReq == ACTIVE ? NOP :
      on(fault, FaultForgetsPresence, lasts) && fdi_plStateSts == RESET &&
      good_fdi_lpStateReq == ACTIVE && !ctrl_requestActive ? NOP :
      on(fault, FaultRequestsSleep, begins) ? SLEEP :
      on(fault, FaultHidesExitRequest, lasts) &&
      good_fdi_lpStateReq inside {LINKRESET, DISABLED} ? ACTIVE :
      on(fault, FaultRequestsOutOfReset, begins) || on(fault, FaultRequestsAlone, begins) ? ACTIVE :
      on(fault, FaultDisablesUnrequested, begins) ? DISABLED :
      on(fault, FaultRetrainsInReset, begins) ? RETRAIN :
      on(fault, FaultHidesRetrain, lasts) && good_fdi_lpStateReq == RETRAIN ? ACTIVE :
      on(fault, FaultSkipsNopInRetrain, lasts) && fdi_plStateSts == RETRAIN &&
      good_fdi_lpStateReq == NOP ? ACTIVE :
      on(fault, FaultStaysAtNopInRetrain, lasts) && fdi_plStateSts == RETRAIN &&
      good_fdi_lpStateReq == ACTIVE ? NOP :
      good_fdi_lpStateReq;
  assign fdi_lpLinkError = on(fault, FaultHidesLinkError, lasts) ||
                           on(fault, FaultDropsLinkError, begins) ||
                           on(fault, FaultEndsLinkErrorEarly, lasts) &&
                           fdi_plStateSts == LINKERROR ? 1'b0 :
                           on(fault, FaultRaisesLinkError, begins) || good_fdi_lpLinkError;
  assign fdi_lpWakeReq = good_fdi_lpWakeReq && !on(fault, FaultDropsWakeEarly, begins);
  assign fdi_lpCfgVld = good_fdi_lpCfgVld || on(fault, FaultSendsPacket, begins);
  assign fdi_lpCfgCrd = good_fdi_lpCfgCrd || on(fault, FaultReturnsCredit, begins);

  assign status_fdiFatalError = good_status_fdiFatalError &&
                                !on(fault, FaultHidesFatalReport, lasts);
  assign status_fdiNonFatalError = good_status_fdiNonFatalError &&
                                   !on(fault, FaultHidesNonfatalReport, lasts);
  assign status_errCorrectable = good_status_errCorrectable &&
                                 !on(fault, FaultHidesCorrectableReport, lasts) &&
                                 !((on(fault, FaultLosesBadWordReport, lasts) ||
                                    on(fault, FaultCountsBadWordOnce, lasts)) &&
                                   !fdi_plCError) ||
                                 on(fault, FaultCountsCorrectableTwice, begins) ||
                                 on(fault, FaultCountsBadWordTwice, begins) ||
                                 on(fault, FaultKeepsBadWordReport, lasts);
  assign status_errUncorrectable = good_status_errUncorrectable &&
                                   !on(fault, FaultLosesBadWordReport, lasts) &&
                                   !on(fault, FaultHidesUncorrectableReport, lasts) ||
                                   on(fault, FaultCountsBadWordTwice, begins) ||
                                   on(fault, FaultKeepsBadWordReport, lasts);
  assign status_stalled = good_status_stalled && !on(fault, FaultHidesStall, lasts) ||
                          on(fault, FaultReportsStallWithoutCause, begins);
  assign {status_lnkCfg, status_maxSpeedmode, status_speedmode, status_phyInL2,
          status_phyInL1, status_phyInRecenter, status_linkState} =
      good_status ^ STATUS_BITS'(on(fault, FaultShowsWrongStatus, begins)) << wrong_bit;
  assign status_negotiatedProtocolValid = good_status_negotiatedProtocolValid &&
                                          !on(fault, FaultForgetsProtocol, begins);

  assign shown_word_valid = mainbandTx_valid && !on(fault, FaultIgnoresUserWord, lasts);
  assign mainbandRx_valid = on(fault, FaultDoublesWordUp, begins) ||
                            on(fault, FaultPassesBadWord, begins) ||
                            good_mainbandRx_valid &&
                            !on(fault, FaultLosesWordUp, begins) &&
                            !on(fault, FaultWithholdsWordsUp, lasts);
  assign mainbandRx_bits_data =
      on(fault, FaultDoublesWordUp, begins) ? past_word_up :
      on(fault, FaultRepeatsWordAfterLinkReset, begins) ||
      on(fault, FaultRepeatsWordAfterDisabled, begins) ||
      on(fault, FaultRepeatsWordAfterLinkError, begins) ? last_word_up :
      good_mainbandRx_bits_data ^ {on(fault, FaultFlipsBitUp, begins), 511'b0};
endmodule

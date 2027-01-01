// Faults on the design's pins, one for each run
package protocol_fault_pkg;
  typedef enum int {
    FaultNone,
    FaultLosesWordDown,
    FaultChangesWaitingWord,
    FaultWithdrawsOffer,
    FaultFlipsBitDown,
    FaultLosesWordUp,
    FaultDoublesWordUp,
    FaultFlipsBitUp,
    FaultSendsInStall,
    FaultNeverAnswersStall,
    FaultAnswersStallUnrequested,
    FaultNeverAnswersClock,
    FaultAnswersClockLate,
    FaultOpensReceiverUnrequested,
    FaultNeverShutsReceiver,
    FaultRequestsWithoutNop,
    FaultForgetsUnrequestedReset,
    FaultRequestsSleep,
    FaultHidesExitRequest,
    FaultHidesLinkError,
    FaultRaisesLinkError,
    FaultHidesFatalReport,
    FaultHidesNonfatalReport,
    FaultHidesCorrectableReport,
    FaultReportsStallWithoutCause,
    FaultForgetsProtocol,
    FaultNamesWrongStream,
    FaultSendsPacket,
    FaultReturnsCredit,
    FaultLeavesWordInReset,
    FaultDropsWakeEarly,
    FaultSendsWithdrawnWord,
    FaultIgnoresUserWord,
    FaultPassesBadWord,
    FaultRepeatsWordAfterLinkReset,
    FaultRepeatsWordAfterDisabled,
    FaultRepeatsWordAfterLinkError,
    FaultSendsOldWordAfterLinkReset,
    FaultSendsOldWordAfterDisabled,
    FaultSendsOldWordAfterLinkError,
    FaultWithholdsWordsUp,
    FaultForgetsPresence,
    FaultNeverOpensReceiver,
    FaultRequestsOutOfReset,
    FaultRequestsAlone,
    FaultDisablesUnrequested,
    FaultRetrainsInReset,
    FaultHidesRetrain,
    FaultSkipsNopInRetrain,
    FaultStaysAtNopInRetrain,
    FaultDropsLinkError,
    FaultEndsLinkErrorEarly,
    FaultLosesBadWordReport,
    FaultCountsBadWordOnce,
    FaultKeepsBadWordReport,
    FaultHidesStall,
    FaultShowsWrongStatus,

    // Only in a design with separate data clocks
    FaultOffersOneEdgeTooLong,
    FaultOffersAgainInReset,
    FaultOffersWithoutLinkError,
    FaultOffersAgainInLinkError,
    FaultSendsLateInStall,
    FaultCountsCorrectableTwice,
    FaultCountsBadWordTwice,
    FaultHidesUncorrectableReport,

    // Faults of the testbench instead of the pins
    FaultStopsClockInTraining,
    FaultShowsLinkBeforeClock,
    FaultSleepsAfterReset,
    FaultStaysInReset
  } fault_e;

  // Test sets the fault before the first clock, and the faulty layer counts
  // its moments
  fault_e fault = FaultNone;
  int unsigned moments;

  // Fault is a force in the design, from protocol_design_faults.sv
  bit is_in_design;

  // Moment at which the fault starts, which differs between runs
  int unsigned first_moment = 1;

  // After this many clocks no report of a corrupted word can be pending
  int unsigned quiet_clocks;

  // Number of FDI status bits that the block passes on, and the bit that a
  // fault inverts
  localparam int unsigned STATUS_BITS = 14;
  int unsigned wrong_bit;
endpackage

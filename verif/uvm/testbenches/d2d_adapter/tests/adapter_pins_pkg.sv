// Faults that show that each rule on register accesses detects its violation.
// The checkers get wrong observations, as the design itself can't be made to do
// it
package adapter_pins_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import sideband_packet_pkg::*;
  import sideband_agent_pkg::*;
  import layer_types_pkg::*;
  import layer_agent_pkg::*;
  import fdi_agent_pkg::*;
  import adapter_register_types_pkg::*;
  import test_common_pkg::*;
  import adapter_test_pkg::*;
  `include "uvm_macros.svh"

  typedef enum int {
    AccessFaultLosesCompletion,
    AccessFaultCompletesTwice,
    AccessFaultAnswersRemoteTwice,
    AccessFaultAccessesTwice,
    AccessFaultNamesWrongSender,
    AccessFaultHidesAccess,
    AccessFaultChangesAnswer,
    AccessFaultAnswersPoison,
    AccessFaultServesReservedBlock,
    AccessFaultAnswersOldRequest,
    AccessFaultDropsTrainingAccess,
    AccessFaultServesBrokenRequest,
    AccessFaultServesUndefinedDestination,
    AccessFaultLosesAnswerBesideTwin,
    AccessFaultAnswersTwiceBesideTwin,
    AccessFaultSendsTwice,
    AccessFaultSendsLongAfterReset,
    AccessFaultSendsWithdrawnRequest,
    AccessFaultChangesRequest,
    AccessFaultChangesStatus,
    AccessFaultChangesData,
    AccessFaultChangesHeader,
    AccessFaultAcceptsPoisonedAnswer,
    AccessFaultKeepsAccessWithoutLink,
    AccessFaultLosesLastAnswer,
    AccessFaultTakesAnswerOfLostLink,
    AccessFaultGivesErrorAfterLoss,
    AccessFaultLosesAnswerInError,
    AccessFaultLosesAnswerAtLimit,
    AccessFaultCountsCutAccess,
    AccessFaultSendsInError,
    AccessFaultEndsHeldAccess,
    AccessFaultCountsHeldAccess,
    AccessFaultReportsHeldAccess,
    AccessFaultTakesUnrequestedAnswer,
    AccessFaultTakesForgedAnswer,
    AccessFaultTakesLateAnswer,
    AccessFaultDropsEarliestAnswer,
    AccessFaultGoesByDestination,
    AccessFaultSucceedsWithoutAnswer,
    AccessFaultGivesErrorEarly,
    AccessFaultGivesUpEarly,
    AccessFaultWaitsTooLong,
    AccessFaultReportsEarly,
    AccessFaultHidesReport,
    AccessFaultHidesLastTimeout,
    AccessFaultKeepsLink,
    AccessFaultAcceptsMalformed,
    AccessFaultIgnoresUnknownBlock,
    AccessFaultKeepsRequestBack,
    AccessFaultTakesAnyStall,
    AccessFaultStartsOverInRetrain,
    AccessFaultIgnoresStall,
    AccessFaultLosesAnswer,
    AccessFaultTakesLateStall,
    AccessFaultClearsTagsInLinkReset,
    AccessFaultTakesAnswerOfResetAccess,
    AccessFaultEndsWithBrokenAnswer,
    AccessFaultTakesBrokenAnswer,
    AccessFaultLosesResult,
    AccessFaultHidesParityReport,
    AccessFaultRepeatsParityReport,
    AccessFaultHidesLostMessage,
    AccessFaultRepeatsLostMessage,
    AccessFaultKeepsSpoiledLink,
    AccessFaultKeepsUndefinedLink,
    AccessFaultKeepsUnknownLink,
    AccessFaultKeepsLinkOfNobody,
    AccessFaultEndsLinkForNothing,
    AccessFaultRequestsRdiForSleep,
    AccessFaultTakesResetBitForRequest,
    AccessFaultStaysAfterAgreedExit,
    AccessFaultEntersActiveTwice,
    AccessFaultAnswersActiveAgain,
    AccessFaultRequestsInLostRetrain,
    AccessFaultEntersInLostRetrain,
    AccessFaultRequestsTwiceForActive,
    AccessFaultTimesOutAfterAnswer,
    AccessFaultAnswersLateInRetrain,
    AccessFaultOffersOldWord,
    AccessFaultOffersWordInLinkError,
    AccessFaultKeepsFdiUp,

    // The same for an FDI that only comes up as RDI enters LinkError, or after
    // it
    AccessFaultKeepsLateFdiUp,

    // The same as RDI enters LinkReset or Disabled. FDI comes up in the stall
    // before that
    AccessFaultKeepsLateFdiInExit,

    AccessFaultTakesSecondRoundTrip,
    AccessFaultLingersAfterAgreedExit,
    AccessFaultLingersAfterAnswer,
    AccessFaultLingersAfterRequest,

    // FDI leaves LinkError without RDI, RDI gets a request to leave without one
    // on FDI, and FDI never shows the state that RDI entered in the meantime
    AccessFaultLeavesLinkErrorAlone,
    AccessFaultLeavesLinkErrorUnrequested,
    AccessFaultForgetsMissedExit,

    // FDI doesn't return to LinkError if RDI fails again just as FDI leaves
    AccessFaultForgetsCrossedFailure,

    // After LinkError the top module shows LinkReset for Disabled and Disabled
    // for LinkReset
    AccessFaultTakesOtherExit,

    // It requests Active on RDI in the third clock of LinkError, for one clock
    AccessFaultRequestsInLinkError,

    // It doesn't count a credit that returns in a request of the remote
    AccessFaultMissesCreditInRequest,

    // It reports the timeout of the exchange as one of a request for LinkReset,
    // which doesn't exist
    AccessFaultBlamesLinkResetForExchange,

    // Next ones occur in any LinkError
    AccessFaultRequestsAheadOfFdi,

    // Request for Active from before LinkError stays permanently, or one
    // clock longer than it may
    AccessFaultKeepsRequestForGood,
    AccessFaultKeepsRequestAClock,
    AccessFaultOutlastsExitWait,
    AccessFaultKeepsFdiUpAfterPass,
    AccessFaultKeepsFdiUpInExit,
    AccessFaultStallsFdiInLinkError,
    AccessFaultDelaysWordDown,
    AccessFaultDelaysWordUp,
    AccessFaultHidesLoneError,
    AccessFaultSleepsAfterLinkLoss,
    AccessFaultHidesBadWord,
    AccessFaultLosesLastWordsDown,
    AccessFaultLosesFirstWordDown,
    AccessFaultLosesWordBeforeRetrain,
    AccessFaultSendsOldWordOnNextLink,
    AccessFaultShutsPathBeforeStall,
    AccessFaultShutsPathWithAnswer,
    AccessFaultHidesTraining,
    AccessFaultHidesRetraining,
    AccessFaultKeepsTraining,

    // For this one the top module drops a request on the pins
    AccessFaultHidesOldExit,

    // Adapter misses the agreement on an exit, and only follows RDI
    AccessFaultHoldsFdiForRdi,

    // Receive path closes in a stall after the Adapter's answer, although
    // the remote may still send. With the second one it never closes again
    AccessFaultShutsPathInStall,
    AccessFaultHoldsPathForEver,

    // Disabled replaced LinkReset on a link that is up, and the Adapter stops
    // at LinkReset
    AccessFaultDropsLaterDisabled,

    // The remote requests LinkReset while our request for Disabled is open. The
    // Adapter correctly waits for the answer to that, but then stays even
    // longer
    AccessFaultLingersAfterBothAnswers,

    // For this one the top module hides an error from the pins, for longer than
    // the Adapter may
    AccessFaultDropsErrorAfterOpening,

    // Top module withholds every result of the mailbox
    AccessFaultHoldsAccessForEver,

    // Same until software resets the link, and that reset is too late
    AccessFaultHoldsAccessUntilReset,

    // Mailbox accepts no access any more once software has reset the link
    AccessFaultTakesNoAccessAfterReset,

    AccessFaultCompletesNothingOnFdi,
    AccessFaultCompletesOtherBytesOnFdi,
    AccessFaultCompletesOtherLengthOnFdi,
    AccessFaultReusesTagOnFdi,

    // Checker of the messages on RDI gets this one
    AccessFaultAnswersNobodyAfterLoss,

    // For these the top module forces the wait inside the design
    AccessFaultRefusesSleepEarly,
    AccessFaultRefusesSleepLate,

    // Design gets a setting without a timeout, and the checkers don't
    AccessFaultWaitsForEver,
    AccessFaultWaitsForEverToOffer,
    AccessFaultWaitsForEverInReset,

    // Design gets a wait that is a few clocks shorter or longer than the
    // spec permits, and the checkers don't
    AccessFaultGivesUpHandshakeSoon,
    AccessFaultGivesUpHandshakeLate,
    AccessFaultGivesUpOfferSoon,
    AccessFaultGivesUpOfferLate,
    AccessFaultGivesUpMailboxSoon,
    AccessFaultGivesUpMailboxLate,

    // After a stall the design raises lp_irdy to find out whether the PHY
    // continues, on a clock that samples the answer too late. Or it misses
    // pl_trdy
    AccessFaultRequestsAfterStall,
    AccessFaultMissesReadyAfterStall,
    AccessFaultMissesEarlyReady,
    AccessFaultTakesReadyUnderStall,

    // Top module keeps the receiver open for longer in an agreed exit, up
    // to the end of the time that the checker allows
    AccessFaultShutsReceiverLate,

    // The same with single edges of the receive clock, until the fifth silence
    // there has ended or for as long as RDI stays
    AccessFaultWaitsForFifthSilence,
    AccessFaultWaitsForEverInSilence,
    AccessFaultWaitsForEverAfterAnswer,

    // With RDI down the receiver stays open for longer than any clock of the
    // PHY can explain, and with the second one only once the transmit clock has
    // stopped
    AccessFaultLingersBehindRdi,
    AccessFaultLingersInTransmitStop,

    // Design receives an old exit request again on the next link, or the
    // request of the Protocol Layer for that link is hidden from it
    AccessFaultKeepsOldRequest,
    AccessFaultKeepsNextLinkDown,

    // Only once the PHY has stalled that link during its Active entry
    AccessFaultKeepsStalledLinkDown,

    // Software writes a longer timeout after one was reported. The report stays
    // high, returns before the new time has ended, or the wait is lost and not
    // reported again
    AccessFaultIgnoresLongerTime,
    AccessFaultReportsAgainEarly,
    AccessFaultForgetsWaitAtWrite,

    // With RDI down the design ignores a request of the remote for a state that
    // FDI hasn't entered. With the second fault it only does so once RDI has
    // gone down again without a link in between. For LinkReset it also ignores
    // that RDI is in that state, which would take FDI there as well
    AccessFaultIgnoresLateDisable,
    AccessFaultIgnoresSecondDisable,
    AccessFaultIgnoresLateLinkReset,

    // Next training began with RDI still down, and FDI entered the state
    // only then. On that link the design ignores a new request of the remote
    // for it
    AccessFaultIgnoresNextDisable,
    AccessFaultIgnoresNextLinkReset,

    // Answer to the remote's request for LinkReset stays in the design,
    // permanently or until the remote would have timed out
    AccessFaultNeverAnswersLinkReset,
    AccessFaultNeverAnswersLinkResetOfTraining,
    AccessFaultAnswersLinkResetLate,
    AccessFaultNeverAnswersDisable,

    // Answer stays for longer than the limit with no word waiting for
    // pl_trdy, or for longer than such a word explains. With the third fault
    // the PHY never accepts a word again
    AccessFaultAnswersLateWithoutWait,
    AccessFaultAnswersLateAfterWait,
    AccessFaultKeepsReadyLow,

    // It reports the timeout of an open request, but never requests LinkError
    // on RDI
    AccessFaultHidesLinkErrorOfTimeout,

    // It doesn't request Active on RDI, although the Protocol Layer has started
    // a training or the PHY shows a link. The third one requests it with
    // neither of the two
    AccessFaultLosesStart,
    AccessFaultMissesPresentLink,
    AccessFaultStartsUnasked,

    // pl_stallreq of RDI gets no lp_stallack, or one that never ends
    AccessFaultIgnoresRdiStall,
    AccessFaultKeepsRdiStallAnswer,

    // Checker gets Reset instead of Disabled
    AccessFaultStopsAtLinkReset,
    AccessFaultForgetsSeenDisabled,
    AccessFaultForgetsRemoteDisabled,
    AccessFaultForgetsRemoteLinkReset,
    AccessFaultAnswersWithoutLink,

    // Checker gets each visit to LinkReset or Disabled twice
    AccessFaultShowsExitTwice,

    // Checker gets the request only now, with the bus still busy from
    // before
    AccessFaultAnswersBehindTraffic
  } access_fault_e;

  // Number of times that AccessFaultRequestsAfterStall kept lp_irdy high in
  // Reset
  int unsigned asked_in_reset;

  // FDI passed through Active on its way down
  bit passes_active;

  // Remote has requested an exit, and our answer hasn't left yet
  bit owes_answer_to_exit;

  // We have requested an exit, and the remote hasn't answered yet
  bit awaits_exit_answer;

  // Remote with exactly the time of the spec would have timed out on our
  // answer
  bit linkreset_answer_is_late;

  // Additional clocks that the checker allows FDI if the receive clock has
  // stopped
  int unsigned stopped_clock_clocks;

  // Both dies have agreed on an exit, and the link is going down
  bit exit_is_due;

  // Last exit request arrived when it had no effect any more, and its
  // header on the bus
  bit has_old_request;
  bit [63:0] old_request_header;

  // Number of times that the design took such a request for a new one and took
  // FDI down alone. Usually RDI has gone down first by then, and FDI has to
  // follow
  int unsigned alone_exits;

  // Clocks since the remote's request for LinkReset, 0 without one, and the
  // limit for its answer. The third is the number of times that one of the last
  // faults had its moment
  int unsigned linkreset_age;
  int unsigned answer_limit_clocks;
  int unsigned kept_waiting;

  // Number of timeouts without a request for LinkError after which RDI entered
  // another state
  int unsigned hidden_linkerrors;

  // Words of the PHY behind such a request that the design hasn't received yet,
  // and the number that arrived later than sent
  int unsigned words_left;
  int unsigned words_late;

  // Number of answers to the mailbox that the design handled wrongly
  int unsigned spoiled_answers;

  // Number of longer timeouts written after a timeout that were handled wrongly
  int unsigned spoiled_extensions;

  // Number of requests of the remote that the design didn't receive
  int unsigned ignored_requests;

  // Number of timeouts of the exchange that were reported with another reason
  int unsigned wrong_reasons;

  // Number of requests for Active on RDI that were too late or had no cause
  int unsigned wrong_starts;

  // Number of stalls of RDI that were left open
  int unsigned open_stalls;

  // Number of requests whose credit was hidden from the design
  int unsigned hidden_credits;

  function automatic void note_ignored(bit [63:0] header,
                                       bit is_deaf_to_disable,
                                       bit is_deaf_to_linkreset);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.unpack_bits(header, 0);
    ignored_requests +=
        packet.message == SidebandMsgLinkMgmtAdapter0ReqDisable && is_deaf_to_disable ||
        packet.message == SidebandMsgLinkMgmtAdapter0ReqLinkReset &&
            is_deaf_to_linkreset;
  endfunction

  `include "twin_request_sequence.svh"
  `include "adapter_late_active_sequence.svh"
  `include "adapter_late_pass_sequence.svh"
  `include "adapter_untaken_request_sequence.svh"
  `include "faulty_access_scoreboard.svh"
  `include "faulty_software_checker.svh"
  `include "faulty_link_checker.svh"
  `include "faulty_mailbox_checker.svh"
  `include "faulty_spoiled_checker.svh"
  `include "faulty_message_checker.svh"
  `include "faulty_hierarchy_checker.svh"
  `include "faulty_priority_checker.svh"
  `include "faulty_data_scoreboard.svh"
  `include "faulty_training_checker.svh"
  `include "adapter_access_error_test.svh"
endpackage

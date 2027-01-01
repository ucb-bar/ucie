// Rules that RDI and FDI share, by checker
typedef enum int {
  // States and requests
  LayerRequestDefined,
  LayerResetRequestFromNop,
  LayerStatusDefined,
  LayerPmRequestHeld,
  LayerPmnakAnsweredWithActive,
  LayerTransitionLegal,
  LayerActiveHasPresence,
  LayerResetExitRequested,
  LayerRetrainExitRequested,
  LayerPmnakRequested,
  LayerPmnakExitRequested,
  LayerPmRequested,
  LayerLinkErrorHeldWhileRequested,
  LayerLinkErrorMinResidency,

  // Stall handshake
  LayerStallRequestRiseWithoutAcknowledge,
  LayerStallRequestFallAfterAcknowledge,
  LayerStallRequestFromActive,
  LayerNoStallInLinkError,
  LayerStallAcknowledgeRiseAfterRequest,
  LayerStallAcknowledgeFallAfterRequest,
  LayerStallStopsData,
  LayerStallAcknowledgeAtFlitEnd,
  LayerStallBeforeActiveExit,
  LayerStallPendingWordAccepted,
  LayerStallEndsBetweenStateChanges,

  // Clock ungating handshakes
  LayerWakeRequestRiseWithoutAcknowledge,
  LayerWakeRequestFallAfterAcknowledge,
  LayerWakeAcknowledgeRiseAfterRequest,
  LayerWakeAcknowledgeFallAfterRequest,
  LayerWakeWithRequest,
  LayerWakeWithLinkError,
  LayerWakeBeforeConfig,
  LayerClockRequestRiseWithoutAcknowledge,
  LayerClockRequestFallAfterAcknowledge,
  LayerClockAcknowledgeRiseAfterRequest,
  LayerClockAcknowledgeFallAfterRequest,
  LayerClockBeforeExit,
  LayerClockBeforeConfig,
  LayerClockBeforeErrorReport,
  LayerClockWithPresence,
  LayerClockWithRecenter,
  LayerClockWithLinkError,

  // Data and link status
  LayerFlitWithoutBubble,
  LayerNoDataInReset,
  LayerDataEndsWithActive,
  LayerReadyOnlyInActive,
  LayerTrainErrorHeldUntilReset,
  LayerMaxSpeedChangesOnlyInReset,
  LayerLinkWidthDefined,
  LayerNoRetimerCredit,

  // Configuration bus
  LayerConfigPhasesConsecutive,
  LayerConfigCreditAvailable,
  LayerConfigCreditsWithinAdvertised,
  LayerConfigCreditsAllReturned,

  // Reset
  LayerPinsKnown,
  LayerDataKnown,
  LayerPinsLowOutOfReset
} layer_rule_e;

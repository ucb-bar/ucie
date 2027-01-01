typedef enum int {
  LayerEventStatusChanged,
  LayerEventRequestChanged,
  LayerEventLinkErrorRaised,
  LayerEventPresenceChanged,
  LayerEventTrainingChanged,
  LayerEventSpeedLimitChanged,
  LayerEventStallAcknowledged,
  LayerEventStallFinished,

  // First pl_trdy after a stall without a change of state, and a word that
  // was offered before that pl_trdy
  LayerEventLinkResumed,
  LayerEventWordOfferedInGap,

  // First word offered after each entry to Active, and each rise of
  // lp_valid in another state
  LayerEventWordOffered,
  LayerEventWakeAcknowledged,
  LayerEventClockAcknowledged,
  LayerEventClockReleased,
  LayerEventErrorReported,
  LayerEventResetStarted,
  LayerEventResetEnded,

  // Only on FDI
  LayerEventReceiverOpened,
  LayerEventReceiverClosing,
  LayerEventReceiverClosed
} layer_event_e;

// Event on the interface other than data and packets
class layer_event extends uvm_sequence_item;
  layer_event_e   kind;

  // Pins one clock before the event and in the clock of the event
  layer_pins_s    past;
  layer_pins_s    now;
  realtime        past_time;

  // Length of a handshake
  int unsigned    clocks;

  `uvm_object_utils(layer_event)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function void do_copy(uvm_object rhs);
    layer_event other;
    super.do_copy(rhs);
    if (!$cast(other, rhs)) `uvm_fatal("copy", "not a layer_event")
    kind = other.kind;
    past = other.past;
    now = other.now;
    past_time = other.past_time;
    clocks = other.clocks;
  endfunction

  virtual function string convert2string();
    return $sformatf("%s status %s to %s, request %s to %s%s", kind.name(),
                     status_name(past.pl_state_sts),
                     status_name(now.pl_state_sts),
                     request_name(past.lp_state_req),
                     request_name(now.lp_state_req), training_text());
  endfunction

  local function string training_text();
    if (!(kind inside {LayerEventPresenceChanged, LayerEventTrainingChanged})) return "";
    return $sformatf(", pl_inband_pres 0b%0b, pl_phyinrecenter 0b%0b",
                     now.pl_inband_pres, now.pl_phyinrecenter);
  endfunction
endclass

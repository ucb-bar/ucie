typedef enum int {
  UserEventRequestsChanged,
  UserEventEnablesChanged,
  UserEventReportRaised,
  UserEventWordSent,
  UserEventWordWithdrawn,
  UserEventWordReceived,
  UserEventReset
} user_event_e;

// Change that the monitor observed above the Protocol Layer
class protocol_user_event extends uvm_sequence_item;
  user_event_e kind;
  user_pins_s  past;
  user_pins_s  now;

  // Clocks for which a word was offered, and the clocks since the previous
  // word
  int unsigned waited;
  int unsigned gap;

  // FDI state in which a word was withdrawn
  logic [3:0]  fdi_state;

  `uvm_object_utils(protocol_user_event)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf("%s requests 0b%05b enables 0b%03b", kind.name(),
                     now.requests, now.enables);
  endfunction
endclass

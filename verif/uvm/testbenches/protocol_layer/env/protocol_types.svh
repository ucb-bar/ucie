// One sample of both sides of the block. The words are excluded because of
// their width.
typedef struct packed {
  layer_pins_s fdi;
  user_pins_s  user;
} protocol_pins_s;

// One word below and above the block, in the clock of its direction
typedef struct packed {
  word_t fdi;
  word_t user;
} protocol_words_s;

// How the PHY controls its transmit clock when no logic needs it. In Reset,
// LinkReset and Disabled the spec allows a pause. In Retrain only this PHY
// pauses, for a new rate or phase, and restarts the clock without a request. No
// PHY may stop the clock in LinkError and for the whole Retrain as the last
// value does, so runs with that value don't count for coverage.
typedef enum int {
  TransmitClockHabitRuns, TransmitClockHabitPauses, TransmitClockHabitStops
} transmit_clock_habit_e;

// Situations that a test creates on purpose, see protocol_rare_scene_sequence
typedef enum int {
  ProtocolSceneReceiverOpenFirst, ProtocolSceneReceiverOpenWithNothingRequested,
  ProtocolSceneTrainingEndsFirst, ProtocolSceneActiveDespiteRetrainRequest,
  ProtocolSceneBadWordInReset, ProtocolSceneBadWordInRetrain, ProtocolSceneNewWordInStall,
  ProtocolSceneWordTakenIntoLinkError, ProtocolSceneStallAnsweredEarly
} protocol_scene_e;

function automatic word_t to_word(logic [DATA_BITS_MAX-1:0] data);
  return data[WORD_BITS-1:0];
endfunction

// Word is transferred when all three pins are 1, regardless of the state
function automatic bit moves_word(layer_pins_s pins);
  return pins.lp_valid && pins.lp_irdy && pins.pl_trdy;
endfunction

function automatic bit offers_word(layer_pins_s pins);
  return pins.lp_valid && pins.lp_irdy;
endfunction

// States in which words may be lost. Reset alone isn't one of them.
function automatic bit loses_words(logic [3:0] status);
  return is_link_down(status) && status != StatusReset;
endfunction

function automatic bit asks(user_pins_s pins, user_request_e request);
  return pins.requests[request];
endfunction

// Adapter ignores a request that the state doesn't accept, so such a
// request doesn't hide a lower one. LinkReset and Disabled also count in their
// own state, because a user who holds them requests to stay there.
function automatic user_requests_t effective_requests(protocol_pins_s pins);
  logic [3:0] status = pins.fdi.pl_state_sts;
  user_requests_t requests = pins.user.requests;
  if (!is_active(status) || !pins.user.status.protocol_valid ||
      pins.user.status.format != FORMAT_RAW) requests[UserRequestRetrain] = 0;
  if (status inside {StatusDisabled, StatusLinkError})
    requests[UserRequestLinkReset] = 0;
  if (status == StatusLinkError) requests[UserRequestDisabled] = 0;
  return requests;
endfunction

// No higher request that counts in this state is asserted
function automatic bit asks_at_most(protocol_pins_s pins,
                                    user_request_e request);
  return (effective_requests(pins) >> (request + 1)) == 0;
endfunction

function automatic logic [3:0] state_request_of(user_request_e request);
  case (request)
    UserRequestActive:    return RequestActive;
    UserRequestRetrain:   return RequestRetrain;
    UserRequestLinkReset: return RequestLinkReset;
    UserRequestDisabled:  return RequestDisabled;
    default:              return RequestNop;
  endcase
endfunction

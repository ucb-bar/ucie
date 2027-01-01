// User's request compared with the present or the next state of the link
typedef enum int {
  UserWishNone, UserWishThisState, UserWishLowerPriorityState, UserWishHigherPriorityState
} user_wish_e;

// Word at the start of a stall that leads to a change of state
typedef enum int {
  StallMomentFoundNoWord, StallMomentFoundWaitingWord, StallMomentFoundMovingWord,
  StallMomentFoundNewWord
} stall_moment_e;

typedef enum int {
  StallResultLinkResumed, StallResultStateLeft, StallResultEndedFirst, StallResultAborted
} stall_result_e;

typedef enum int {
  FreedomErrorWithoutWord, FreedomReadyWithoutWord, FreedomGapBetweenWords, FreedomWakeHeldThrough,
  FreedomPresenceBeforeClockRequest, FreedomPresenceAfterClockRequest,
  FreedomReceiverReopened, FreedomHeldInRetrain, FreedomExitRequestedAgain, FreedomTrainingDelayed
} freedom_e;

typedef enum int {ClockSpeedFaster, ClockSpeedSame, ClockSpeedSlower} clock_speed_e;

// Transmit clock while the state wasn't Active
typedef enum int {ClockRestNone, ClockRestPaused, ClockRestStopped} clock_rest_e;

function automatic user_request_e way_to(logic [3:0] status);
  case (status)
    StatusRetrain:   return UserRequestRetrain;
    StatusLinkReset: return UserRequestLinkReset;
    StatusDisabled:  return UserRequestDisabled;
    StatusLinkError: return UserRequestLinkError;
    default:         return UserRequestActive;
  endcase
endfunction

function automatic user_wish_e compare_wish(user_requests_t requests,
                                            logic [3:0] status);
  user_request_e way = way_to(status);
  if (requests == 0) return UserWishNone;
  if ((requests >> (way + 1)) != 0) return UserWishHigherPriorityState;
  return requests[way] ? UserWishThisState : UserWishLowerPriorityState;
endfunction

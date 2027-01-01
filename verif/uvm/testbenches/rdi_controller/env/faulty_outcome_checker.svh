// Outcome checker with injected faults. The block shows a wrong state or omits
// a message
class faulty_outcome_checker extends request_outcome_checker;
  typedef enum int {
    OutcomeErrorNone,
    OutcomeErrorFollowsOvertakenRequest,
    OutcomeErrorHidesLinkErrorAnswer,
    OutcomeErrorHidesNewExitRequest,
    OutcomeErrorHidesNextRetrainRequested,
    OutcomeErrorStaysWithOldRequest,
    OutcomeErrorTakesOtherWayDown,
    OutcomeErrorHidesRefusedSleep,
    OutcomeErrorRefusesSleepTwice,
    OutcomeErrorIgnoresLateExit,
    OutcomeErrorIgnoresRemoteLinkError
  } outcome_error_e;

  local outcome_error_e error;

  // Number of times that the fault had an effect
  int unsigned moments;
  local bit    stands_still;

  // RDI is in LinkReset and the checker receives Disabled
  local bit    shows_disabled;

  // Response to a Retrain request arrived and RDI already showed Retrain
  local bit    hides_retrain;

  `uvm_component_utils(faulty_outcome_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string error_name;
    super.build_phase(phase);

    // Fault may belong to another checker
    if ($value$plusargs("error=%s", error_name))
      void'(enum_from_id #(outcome_error_e)::find(error_name, error));
  endfunction

  // RDI state as if the block had entered a different state
  virtual function void write_event(layer_event item);
    layer_event changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an event")

    // Checker receives no further events until the time limit for the exit
    // has passed
    stands_still |= error == OutcomeErrorStaysWithOldRequest && moments == 0 &&
                    granted_at != NEVER && item.kind == LayerEventStatusChanged;
    if (stands_still || hides_linkerror(item)) return;
    if (hides_retrain && item.kind == LayerEventStatusChanged &&
        item.now.pl_state_sts == StatusRetrain) begin
      moments++;
      hides_retrain = 0;
    end
    if (has_other_way(item)) begin
      moments++;
      shows_disabled = 1;
    end
    changed.past.pl_state_sts = shown(item.past.pl_state_sts);
    changed.now.pl_state_sts = shown(item.now.pl_state_sts);
    super.write_event(changed);
    if (item.now.pl_state_sts != StatusLinkReset) shows_disabled = 0;
  endfunction

  // Remote requested LinkReset and has received the response. The Adapter
  // now requests Disabled, and the remote has not been informed of that
  local function bit has_other_way(layer_event item);
    return error == OutcomeErrorTakesOtherWayDown && moments == 0 &&
           item.kind == LayerEventStatusChanged &&
           item.now.pl_state_sts == StatusLinkReset &&
           replaced_at != NEVER && exit_goal == RequestDisabled &&
           !exit_was_asked && is_granted.exists(SidebandMsgLinkMgmtRdiReqLinkReset);
  endfunction

  // Simulates an RDI that keeps its state until the time limit for the
  // LinkError entry has passed
  local function bit hides_linkerror(layer_event item);
    if (error != OutcomeErrorIgnoresRemoteLinkError || linkerror_owed_at == NEVER ||
        item.now.pl_state_sts != StatusLinkError) return 0;
    moments++;
    return 1;
  endfunction

  local function logic [3:0] shown(logic [3:0] status);
    case (error)
      OutcomeErrorFollowsOvertakenRequest:
        if (status == StatusLinkError) return StatusLinkReset;
      OutcomeErrorHidesRefusedSleep:
        if (status == StatusActivePmnak) return StatusActive;
      OutcomeErrorTakesOtherWayDown:
        if (shows_disabled && status == StatusLinkReset)
          return StatusDisabled;
      default: ;
    endcase
    return status;
  endfunction

  // Messages of the block, with one message removed
  virtual function void write_message(sideband_packet packet);
    if (stands_still ||
        packet.direction == SidebandDirectionToRemote && is_hidden(packet.message) ||
        packet.direction == SidebandDirectionFromRemote && hides_from_remote(packet)) return;
    super.write_message(packet);
    if (error == OutcomeErrorRefusesSleepTwice && packet.direction == SidebandDirectionToRemote &&
        packet.message == SidebandMsgLinkMgmtRdiRspPmnak && !packet.is_stall()) begin
      moments++;
      super.write_message(packet);
    end
  endfunction

  // Simulates an RDI that enters its next Retrain without a message from the
  // remote
  local function bit hides_from_remote(sideband_packet packet);
    bit is_late = packet.message == SidebandMsgLinkMgmtRdiRspRetrain &&
                  !packet.is_stall() && status == StatusRetrain;
    if (error != OutcomeErrorHidesNextRetrainRequested) return 0;
    if (hides_retrain)
      return packet.message inside {SidebandMsgLinkMgmtRdiReqRetrain,
                                    SidebandMsgLinkMgmtRdiRspRetrain};
    hides_retrain = is_late;
    return 0;
  endfunction

  local function bit is_hidden(sideband_msg_e message);
    case (error)
      OutcomeErrorHidesLinkErrorAnswer: return message == SidebandMsgLinkMgmtRdiRspLinkError;
      OutcomeErrorHidesNewExitRequest:
        return message inside {SidebandMsgLinkMgmtRdiReqLinkReset,
                               SidebandMsgLinkMgmtRdiReqDisable};
      default: return 0;
    endcase
  endfunction

  protected virtual function void judge_exit(logic [3:0] status);
    moments += 32'(stands_still);
    stands_still = 0;
    super.judge_exit(status);
  endfunction

  protected virtual function void judge_owed_exit(bit is_followed);
    moments += error == OutcomeErrorIgnoresLateExit;
    super.judge_owed_exit(is_followed && error != OutcomeErrorIgnoresLateExit);
  endfunction

  protected virtual function void judge_exit_request(bit was_sent);
    moments += error == OutcomeErrorHidesNewExitRequest;
    super.judge_exit_request(was_sent);
  endfunction

  protected virtual function void judge_answer(bit was_sent);
    moments += error == OutcomeErrorHidesLinkErrorAnswer;
    super.judge_answer(was_sent);
  endfunction

  // The other faults take effect in every run
  function bit has_struck();
    return error inside {OutcomeErrorNone, OutcomeErrorFollowsOvertakenRequest,
                         OutcomeErrorHidesRefusedSleep} ||
           moments != 0;
  endfunction
endclass

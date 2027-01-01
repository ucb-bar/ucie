// Design can accept the data of an early register write as {SBINIT done
// req} or {SBINIT done resp}, which is part of a known deviation. The
// consequences violate six rules, and `early_request_watch` determines whether
// such a write is the cause. Each write excuses each rule once
class early_data_catcher extends uvm_report_catcher;
  early_request_watch early;

  `uvm_object_utils(early_data_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    if (get_severity() != UVM_ERROR || !is_excused(get_id(), get_message()))
      return THROW;
    set_severity(UVM_INFO);
    set_id("known_deviation");
    set_message({early.is_from_other_sender ?
                     "early request, data with another sender: " :
                     "early request, data taken for a message: ",
                     get_message()});
    return THROW;
  endfunction

  local function bit is_excused(string id, string text);
    case (id)
      "sideband_link_response_has_request":
        return uvm_is_match("SidebandDirectionToRemote*SBINIT done resp*", text) &&
               early.excuses(EarlyReqEffectRespWithoutReq);
      "done_answered_once": return early.excuses(EarlyReqEffectRespRepeated);
      "done_is_answered":
        return uvm_is_match("*before MBINIT*", text) &&
               early.excuses(EarlyReqEffectValidReqUnanswered);
      "data_not_taken_as_message": return early.excuses(EarlyReqEffectMbInitWithoutResp);
      "req_after_resp":
        return uvm_is_match("*to SidebandMsgSbInitDoneReq first*", text) &&
               early.excuses(EarlyReqEffectNextReqEarly);
      "no_handshake_from_sbinit": return early.excuses(EarlyReqEffectEndWithHandshake);
      default: return 0;
    endcase
  endfunction
endclass

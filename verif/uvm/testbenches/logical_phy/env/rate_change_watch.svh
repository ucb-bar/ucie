// Derives from the messages when the design may be in SPEEDIDLE and hasn't
// reported yet that the new rate is set. The design enters the state once it
// has the remote's request and the response to its own request, which is before
// the last response is on the wire
class rate_change_watch extends uvm_subscriber #(sideband_packet);
  message_spoiler spoiler;

  bit is_changing;
  int unsigned changes_seen;

  local bit has_request;
  local bit has_response;

  `uvm_component_utils(rate_change_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) forget();
    else if (t.direction == SidebandDirectionFromRemote) note_remote(t);
    else if (t.message == SidebandMsgMbTrainSpeedIdleDoneReq) forget();

    // Message out of order gives no information about the training after it
    if (spoiler.disturbs_training) forget();
    if (!has_request || !has_response) return;
    is_changing = 1;
    judging_log::note(get_name());
    changes_seen++;
    has_request = 0;
    has_response = 0;
  endfunction

  local function void forget();
    is_changing = 0;
    has_request = 0;
    has_response = 0;
  endfunction

  local function void note_remote(sideband_packet t);
    case (t.message)
      SidebandMsgMbTrainDataVrefEndReq,
      SidebandMsgPhyRetrainRetrainStartReq: has_request = 1;
      SidebandMsgMbTrainDataVrefEndResp: has_response = 1;
      SidebandMsgPhyRetrainRetrainStartResp:
        has_response = t.message_info[2:0] == RetrainEncodingSpeedIdle;
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
      SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeResp: begin
        has_request = 1;
        has_response = 1;
      end
      SidebandMsgMbTrainTxSelfCalDoneReq, SidebandMsgMbTrainRepairInitReq,
      SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp: forget();
      default: ;
    endcase
  endfunction
endclass

// Excuses one known limit of the design. The Adapter answers a request for
// LinkReset or Disabled that arrives in a training only once RDI is in Active.
// If the training takes longer than the 8 ms of the remote, the answer is too
// late. No other late answer is excused
class late_answer_catcher extends uvm_report_catcher;
  late_answer_watch watch;

  int unsigned reports_excused;

  `uvm_object_utils(late_answer_catcher)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    if (get_severity() != UVM_ERROR ||
        get_id() != "sideband_link_response_in_time" ||
        !(is_about(SidebandMsgLinkMgmtAdapter0ReqLinkReset) ||
          is_about(SidebandMsgLinkMgmtAdapter0ReqDisable))) return THROW;
    reports_excused++;
    set_severity(UVM_INFO);
    set_id("known_limit");
    return THROW;
  endfunction

  // Each request is excused once
  local function bit is_about(sideband_msg_e request);
    string pattern = {"SidebandDirectionToRemote expected an answer to ",
                      request.name(), " within *"};
    return uvm_is_match(pattern, get_message()) &&
           watch.take_outlasted(request);
  endfunction
endclass

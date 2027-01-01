// Remote PHY of this testbench. A test can delay its responses or suppress
// them, and may send Stall responses in their place
class remote_phy_partner extends sideband_rdi_partner;
  // Request that the remote sends after the link has trained, in place of
  // Active
  sideband_msg_e exit_request = SidebandMsgUndefined;

  // Remote sends nothing after the link has trained, and the test sends its
  // messages
  bit is_left_to_test;

  // Number of responses received to its LinkReset and Disabled requests
  int unsigned exits_answered;

  local bit is_holding;

  // Number of sent messages of each kind
  local int unsigned departures[sideband_msg_e];

  // Remote trains only once it is in Retrain itself, which its response
  // shows
  local bit owes_retrain;

  // Remote requested LinkError and leaves that state only for Reset. It
  // can't enter Retrain any more, which its response to a Retrain request would
  // indicate
  local bit is_in_linkerror;

  // One entry for each kind, as a repeated request still gets one response
  local sideband_packet held[sideband_msg_e];

  `uvm_object_utils(remote_phy_partner)

  function new(string name = "");
    super.new(name);
  endfunction

  function void hold_answers();
    is_holding = 1;
  endfunction

  function void give_answers();
    sideband_packet given[$];
    is_holding = 0;

    // LinkError restarts the link, which clears the others
    foreach (held[message]) given.push_back(held[message]);
    held.delete();
    foreach (given[i]) begin
      super.observe(given[i]);
      if (given[i].message == SidebandMsgLinkMgmtRdiReqLinkError) break;
    end
  endfunction

  function void forget_requests();
    is_holding = 0;
    held.delete();
  endfunction

  task wait_for_request(sideband_msg_e request);
    wait (held.exists(request));
  endtask

  function bit has_request(sideband_msg_e request);
    return held.exists(request);
  endfunction

  // Waits for the next request from this point on
  task wait_for_own_request(sideband_msg_e request);
    int unsigned count = departures[request];
    wait (departures[request] != count);
  endtask

  function bit is_ready_to_train();
    return !owes_retrain;
  endfunction

  function void finish_training();
    is_in_linkerror = 0;
    if (is_left_to_test) return;
    if (exit_request == SidebandMsgUndefined) link_trained();
    else plan(exit_request);
    exit_request = SidebandMsgUndefined;
  endfunction

  virtual function void note_departure(sideband_msg_e message);
    super.note_departure(message);
    departures[message]++;
    if (message == SidebandMsgLinkMgmtRdiRspRetrain) owes_retrain = 0;
  endfunction

  // Request leaves once the configured behavior of the remote allows it
  task bring(sideband_msg_e request);
    plan(request);
    wait_for_own_request(request);
  endtask

  // New link has no record of earlier requests
  virtual function void restart();
    super.restart();
    held.delete();
    owes_retrain = 0;
  endfunction

  virtual function void observe(sideband_packet packet);
    if (packet.direction == SidebandDirectionFromRemote &&
        (packet.is_stall() || packet.has_undefined_info())) return;
    if (packet.direction == SidebandDirectionFromRemote &&
        packet.message == SidebandMsgLinkMgmtRdiReqLinkError) is_in_linkerror = 1;
    if (packet.direction == SidebandDirectionToRemote &&
        packet.message == SidebandMsgLinkMgmtRdiReqRetrain) begin
      if (is_in_linkerror) return;
      owes_retrain = 1;
    end
    if (packet.direction == SidebandDirectionToRemote &&
        packet.message inside {SidebandMsgLinkMgmtRdiRspLinkReset,
                               SidebandMsgLinkMgmtRdiRspDisable}) exits_answered++;
    if (is_holding && packet.direction == SidebandDirectionToRemote &&
        sideband_message_table::get().is_link_management_request(
            packet.message)) hold(packet);
    else super.observe(packet);
  endfunction

  // LinkError ends every earlier request, with or without a response
  local function void hold(sideband_packet packet);
    if (packet.message == SidebandMsgLinkMgmtRdiReqLinkError) restart();
    held[packet.message] = packet;
  endfunction
endclass

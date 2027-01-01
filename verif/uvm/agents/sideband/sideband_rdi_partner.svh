// Models the RDI state machine of the remote PHY as far as its sideband
// messages show it. The environment reports when the link is trained and when
// it is lost.
class sideband_rdi_partner extends sideband_state_partner;
  // Cleared because power management is not implemented. With this bit set, the
  // remote's Adapter always requests the same PM state as this die.
  bit grants_power_management;

  // Copy of the setting in sideband_config, made by the remote sequence
  bit link_loss_ends_requests = 1;

  `uvm_object_utils(sideband_rdi_partner)

  function new(string name = "");
    super.new(name);
    active_request = SidebandMsgLinkMgmtRdiReqActive;
    active_response = SidebandMsgLinkMgmtRdiRspActive;
  endfunction

  // Remote's Adapter requests Active after its PHY has reported a trained
  // link
  function void link_trained();
    wants_active = 1;
    plan_active_entry();
  endfunction

  // LinkError or a new link initialization ends every handshake. Any other
  // loss of the link only ends the entry to Active.
  virtual function bit is_stale(planned_message_s message);
    return message.message inside {SidebandMsgLinkMgmtRdiReqActive,
                                   SidebandMsgLinkMgmtRdiRspActive} &&
           message.generation != generation ||
           message.ended_exchanges != ended_exchanges &&
           (link_loss_ends_requests || message.message inside {
                SidebandMsgLinkMgmtRdiRspL1, SidebandMsgLinkMgmtRdiRspL2,
                SidebandMsgLinkMgmtRdiRspPmnak});
  endfunction

  // Remote leaves Active with its response and sends no further requests
  // from Active
  virtual function void note_departure(sideband_msg_e message);
    super.note_departure(message);
    if (message inside {SidebandMsgLinkMgmtRdiRspRetrain, SidebandMsgLinkMgmtRdiRspLinkReset,
                        SidebandMsgLinkMgmtRdiRspDisable, SidebandMsgLinkMgmtRdiRspLinkError})
      link_lost();
  endfunction

  virtual function void observe(sideband_packet packet);
    if (packet.message == SidebandMsgLinkMgmtRdiReqLinkError) restart();
    if (packet.direction == SidebandDirectionToRemote) receive(packet.message);
    else
      case (packet.message)
        SidebandMsgLinkMgmtRdiRspActive: response_sent = 1;
        SidebandMsgLinkMgmtRdiRspRetrain, SidebandMsgLinkMgmtRdiRspLinkReset,
        SidebandMsgLinkMgmtRdiRspDisable, SidebandMsgLinkMgmtRdiRspLinkError: link_lost();
        default: ;
      endcase
  endfunction

  local function sideband_msg_e answer_to_sleep(sideband_msg_e grant);
    return grants_power_management ? grant : SidebandMsgLinkMgmtRdiRspPmnak;
  endfunction

  local function void receive(sideband_msg_e message);
    case (message)
      SidebandMsgLinkMgmtRdiReqActive: begin
        request_is_open = 1;
        plan_active_entry();
      end
      SidebandMsgLinkMgmtRdiRspActive:    response_received = 1;
      SidebandMsgLinkMgmtRdiReqL1:        plan(answer_to_sleep(SidebandMsgLinkMgmtRdiRspL1));
      SidebandMsgLinkMgmtRdiReqL2:        plan(answer_to_sleep(SidebandMsgLinkMgmtRdiRspL2));
      SidebandMsgLinkMgmtRdiReqRetrain:   plan(SidebandMsgLinkMgmtRdiRspRetrain);
      SidebandMsgLinkMgmtRdiReqLinkReset: plan(SidebandMsgLinkMgmtRdiRspLinkReset);
      SidebandMsgLinkMgmtRdiReqDisable:   plan(SidebandMsgLinkMgmtRdiRspDisable);
      SidebandMsgLinkMgmtRdiReqLinkError: plan(SidebandMsgLinkMgmtRdiRspLinkError);
      SidebandMsgLinkMgmtRdiRspRetrain, SidebandMsgLinkMgmtRdiRspLinkReset,
      SidebandMsgLinkMgmtRdiRspDisable, SidebandMsgLinkMgmtRdiRspLinkError: link_lost();
      default: ;
    endcase
  endfunction
endclass

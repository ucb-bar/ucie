bind D2DAdapterView message_count_inv u_inv_count (
  .clk, .rst(u_fv.rst_checks), .rdi_up(u_fv.rdi_up),
  .rdi_in_reset(u_fv.rdi_in_reset), .inband_pres(rdi_plInbandPres),
  .fresh(u_fv.u_message_pause.fresh_now),
  .owed(u_fv.u_message_pause.owed),
  .message_starts(u_fv.u_message_pause.message_starts),
  .message_comes(u_fv.u_message_pause.message_comes),
  .link_changes(u_fv.u_message_pause.link_changes),
  .waits(u_inv_link.owes), .started(u_inv_link.started),
  .inside_now(u_inv_messages.not_out |
    (u_inv_messages.out_first ? u_inv_messages.out_kind : '0)),
  .next_valid(u_inv.next_valid), .next_packet(u_inv.next_packet),
  .out_busy(u_inv.out_busy), .out_packet(u_inv.out_packet),

  // Request for LinkReset or Disabled is no longer answered once its Link has
  // ended
  .answer_pending({
    dut.linkManager.responder.reqDisableRcvd &&
      !dut.linkManager.responder.rspDisableSent &&
      !(dut.linkManager.responder.linkOver_1 ||
        dut.linkManager.responder.io_linkDown ||
        dut.linkManager.responder.io_noLink),
    dut.linkManager.responder.reqLinkResetRcvd &&
      !dut.linkManager.responder.rspLinkResetSent &&
      !(dut.linkManager.responder.linkOver ||
        dut.linkManager.responder.io_linkDown ||
        dut.linkManager.responder.io_noLink),
    dut.linkManager.responder.parityReqPending,
    dut.linkManager.responder.pmReqPending,
    dut.linkManager.responder.reqActiveRcvd &&
      !dut.linkManager.responder.rspActiveSent}),
  .caps_queued(dut.linkManager.initSM.advCapQueued),
  .caps_sent(dut.linkManager.initSM.advCapSentFlag),
  .resolved(dut.linkManager.initSM.resolvedReg),
  .rdi_goes_down(dut.linkManager.rdiDown &&
    rdi_plStateSts != dut.linkManager.rdiPrev),
  .link_ending(dut.linkManager.linkEnding),
  .asks_active(rdi_lpStateReq == 4'h1),
  .active_asked(u_fv.u_rdi_phy.active_req_after_nop_q),
  .caps_started(u_fv.u_exchange.started),
  .caps_received(dut.linkManager.initSM.advCapRcvdFlag),
  .request_free(!dut.linkManager.requester.busy),
  .request_sent({dut.linkManager.requester.sentReqDisable,
    dut.linkManager.requester.sentReqLinkReset,
    dut.linkManager.requester.sentReqActive}),
  .request_left({dut.linkManager.requester.leftReqDisable,
    dut.linkManager.requester.leftReqLinkReset,
    dut.linkManager.requester.leftReqActive}),
  .request_answered({dut.linkManager.requester.rcvdRspDisable,
    dut.linkManager.requester.rcvdRspLinkReset,
    dut.linkManager.requester.rcvdRspActive}),
  .power_sent(dut.linkManager.requester.sentReqPm),
  .lsm_down(dut.linkManager.lsmDown),
  .reset_seen(dut.linkManager.fsm.rdiResetSeenReg),
  .flags(u_inv_messages.flags),
  .exchange_over(dut.linkManager.initSM.stateReg >= 3'd3 ||
    dut.linkManager.initSM.resolvedReg ||
    dut.linkManager.fsm.stateReg inside {4'h1, 4'h3, 4'hB}),
  .caps_pending(!dut.linkManager.initSM.advCapQueued &&
    !dut.linkManager.initSM.waiting));

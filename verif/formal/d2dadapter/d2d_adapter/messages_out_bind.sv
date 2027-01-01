// Path of each kind of message to the Adapter of the remote, and of the
// exchange that comes before them

bind D2DAdapterView messages_out_inv u_inv_out (
  .clk, .rst(u_fv.rst_checks), .rdi_up(u_fv.rdi_up),
  .inband_pres(rdi_plInbandPres), .moves(u_inv_wait.moves),
  .no_credit(u_fv.tx_no_credit), .awake(rdi_lpWakeReq && rdi_plWakeAck),
  .wake_req(rdi_lpWakeReq), .credits(6'(u_inv.out_credits)),
  .pin_credits(6'(u_fv.u_tx_port.credits)),
  .message_starts(u_fv.tx_start &&
    sideband_packet_pkg::is_message(rdi_lpCfg[4:0])),
  .not_out(u_inv_messages.not_out |
    (u_inv_messages.out_first ? u_inv_messages.out_kind : '0)),
  .buffer_full(!u_inv.buffer_empty), .offers(u_inv.manager_sends),
  .offered(u_inv_messages.send_kind), .takes(u_inv.manager_ready),
  .owes(u_inv_link.owes), .started(u_inv_link.started),
  .dropped(u_inv_link.dropped), .power_owed(u_fv.u_handshake.power_owed),
  .clears_pending(dut.linkManager.responder.io_clearPending),
  .fdi_active(u_fv.fdi_active),
  .link_down(u_fv.u_handshake.link_down),
  .power_asked({u_inv_answers.asked[2][1], u_inv_answers.asked[1][1]}),
  .power_pending(dut.linkManager.responder.pmReqPending),
  .power_due(dut.linkManager.responder.pmNakDue),
  .power_floor(5'(dut.linkManager.responder.pmFloorLeft)),
  .power_waits(u_inv_messages.not_out[11]),
  .power_leaves(u_inv_messages.out_kind[11]),
  .power_flag(u_inv_messages.flags[11]),
  .parity_comes(u_fv.u_handshake.rx_parity));

// Nak for the parity feature
bind D2DAdapterView message_path_inv u_path_parity (
  .clk, .rst(u_fv.rst_checks),
  .alive(rdi_plInbandPres && !u_fv.u_handshake.link_down),
  .owed(u_fv.u_handshake.parity_owed),
  .asked(u_inv_out.parity_asked),
  .pending(dut.linkManager.responder.parityReqPending),
  .flag(u_inv_messages.flags[12]),
  .offered(u_inv_messages.send_kind[12]),
  .takes(u_inv.manager_ready),
  .waits(u_inv_messages.not_out[12]), .leaves(u_inv_messages.out_kind[12]),
  .owes(u_inv_link.owes[12]), .started(u_inv_link.started[12]),
  .dropped(u_inv_link.dropped[12]), .moves(u_inv_wait.moves));

// Response to a request for Active
bind D2DAdapterView message_path_inv u_path_active (
  .clk, .rst(u_fv.rst_checks),
  .alive(rdi_plInbandPres && !u_fv.u_handshake.link_down),
  .owed(u_fv.u_handshake.active_owed),
  .asked({u_inv_answers.asked[2][0], u_inv_answers.asked[1][0]}),
  .pending(dut.linkManager.responder.reqActiveRcvd &&
    !dut.linkManager.responder.rspActiveSent),
  .flag(u_inv_messages.flags[5]),
  .offered(u_inv_messages.send_kind[5]),
  .takes(u_inv.manager_ready),
  .waits(u_inv_messages.not_out[5]), .leaves(u_inv_messages.out_kind[5]),
  .owes(u_inv_link.owes[5]), .started(u_inv_link.started[5]),
  .dropped(u_inv_link.dropped[5]), .moves(u_inv_wait.moves));

// Responses to LinkReset and Disabled
bind D2DAdapterView message_path_inv u_path_linkreset (
  .clk, .rst(u_fv.rst_checks),
  .alive(rdi_plInbandPres && !u_fv.u_handshake.link_down),
  .owed(u_fv.u_handshake.down_owed[0]),
  .asked({u_inv_answers.asked[2][2], u_inv_answers.asked[1][2]}),
  .pending(dut.linkManager.responder.reqLinkResetRcvd &&
    !dut.linkManager.responder.rspLinkResetSent),
  .flag(u_inv_messages.flags[6]),
  .offered(u_inv_messages.send_kind[6]),
  .takes(u_inv.manager_ready),
  .waits(u_inv_messages.not_out[6]), .leaves(u_inv_messages.out_kind[6]),
  .owes(u_inv_link.owes[6]), .started(u_inv_link.started[6]),
  .dropped(u_inv_link.dropped[6]), .moves(u_inv_wait.moves));
bind D2DAdapterView message_path_inv u_path_disabled (
  .clk, .rst(u_fv.rst_checks),
  .alive(rdi_plInbandPres && !u_fv.u_handshake.link_down),
  .owed(u_fv.u_handshake.down_owed[1]),
  .asked({u_inv_answers.asked[2][3], u_inv_answers.asked[1][3]}),
  .pending(dut.linkManager.responder.reqDisableRcvd &&
    !dut.linkManager.responder.rspDisableSent),
  .flag(u_inv_messages.flags[7]),
  .offered(u_inv_messages.send_kind[7]),
  .takes(u_inv.manager_ready),
  .waits(u_inv_messages.not_out[7]), .leaves(u_inv_messages.out_kind[7]),
  .owes(u_inv_link.owes[7]), .started(u_inv_link.started[7]),
  .dropped(u_inv_link.dropped[7]), .moves(u_inv_wait.moves));

// Local capabilities, which are also sent to a remote that sends nothing
bind D2DAdapterView message_path_inv u_path_caps (
  .clk, .rst(u_fv.rst_checks),
  .alive(u_fv.u_exchange.rdi_active && rdi_plInbandPres &&
    !u_fv.u_exchange.fdi_down),
  .owed(!u_fv.u_exchange.sent), .asked('0),
  .pending(!dut.linkManager.initSM.advCapQueued),
  .flag(u_inv_messages.flags[8]), .offered(u_inv_messages.send_kind[8]),
  .takes(u_inv.manager_ready), .waits(u_inv_messages.not_out[8]),
  .leaves(u_inv_messages.out_kind[8]), .owes(u_inv_link.owes[8]),
  .started(u_inv_link.started[8]), .dropped(u_inv_link.dropped[8]),
  .moves(u_inv_wait.moves));

bind D2DAdapterView exchange_steps_inv u_steps_exchange (
  .clk, .rst(u_fv.rst_checks), .rdi_active(u_fv.u_exchange.rdi_active),
  .fdi_down(u_fv.u_exchange.fdi_down),
  .agrees(u_fv.u_exchange.agrees),
  .refused(u_fv.u_exchange.refused),
  .success(u_fv.u_exchange.exchange_success),
  .invalid_seen(u_fv.u_exchange.invalid_seen),
  .fdi_in_reset(u_fv.u_exchange.fdi_in_reset),
  .clocks_on(dut.linkManager.io_fdi_clocks_on),
  .shown(u_fv.u_exchange.fdi_inband_pres &&
    u_fv.u_exchange.fdi_protocol_vld));

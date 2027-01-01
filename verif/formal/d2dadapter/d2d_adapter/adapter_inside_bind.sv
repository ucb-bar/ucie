// Connects the proof helpers to all internal signals that they use
bind D2DAdapterView adapter_inside_inv u_inv (
  .clk, .rst(u_fv.rst_checks), .rdi_active(u_fv.rdi_active),
  .rdi_up(u_fv.rdi_up),
  .fdi_down({u_fv.fdi_at_disabled, u_fv.fdi_at_linkreset}),
  .tx_word(u_fv.u_tx.word), .tx_opcode(u_fv.u_tx.op_held),
  .tx_held(u_fv.u_tx.held), .tx_done(u_fv.tx_done),
  .tx_packet(u_fv.tx_packet), .tx_credits(u_fv.u_tx_port.credits),
  .wake_req(u_fv.rdi_lpWakeReq), .wake_ack(u_fv.rdi_plWakeAck),
  .rx_word(u_fv.u_rx.word), .rx_rest(u_fv.u_rx.rest),
  .rx_unsure(u_fv.rx_place_unsure), .rx_damaged(u_fv.rx_damaged),
  .parity_shown(u_fv.u_errors.reported[0]),
  .error_told(u_fv.u_errors.packet_told),
  .rx_opcode(u_fv.u_rx.op_held),
  .rx_held(u_fv.u_rx.held), .rx_done(u_fv.rx_done),
  .rx_good(u_fv.rx_good),
  .rx_packet(u_fv.rx_packet),
  .round({u_fv.round_req_sent, u_fv.round_rsp_got, u_fv.round_req_got,
          u_fv.round_rsp_sent}),
  .answer_spent(u_fv.answer_spent),
  .request_open(u_fv.u_handshake.open_q),
  .request_sub(u_fv.u_handshake.open_sub),
  .agreed({u_fv.u_handshake.disabled_agreed,
           u_fv.u_handshake.linkreset_agreed}),
  .caps_sent(u_fv.u_exchange.sent),
  .caps_sent_bits(u_fv.u_exchange.sent_caps),
  .caps_got(u_fv.u_exchange.got_q),
  .caps_got_bits(u_fv.u_exchange.got_caps_q),
  .out_busy(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.serializer.inProgress),
  .out_beat(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.serializer.beatCounter),
  .out_last_beat(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.serializer.lastBeat),
  .out_rest(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.serializer.dataReg),
  .out_credits(dut.d2dSideband.sidebandChannel.rdiIntfNode.txCreditCounter),
  .next_valid(
    dut.d2dSideband.sidebandChannel.rdiIntfNode._txDequeue_io_out_valid),
  .next_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode._txDequeue_io_out_bits),
  .next_last_beat(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.serializer.loadLastBeat),
  .in_busy(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.deserializer.inProgress),
  .in_beat(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.deserializer.beatCounter),
  .in_words({
    dut.d2dSideband.sidebandChannel.rdiIntfNode.deserializer.dataReg_3,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.deserializer.dataReg_2,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.deserializer.dataReg_1,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.deserializer.dataReg_0}),
  .arrived(dut.d2dSideband.sidebandChannel.rdiIntfNode.io_rxArrived_valid),
  .arrived_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.io_rxArrived_bits),
  .request_sends(dut.d2dSideband.mailbox.io_request_valid),
  .request_packet(dut.d2dSideband.mailbox.io_request_bits),
  .completion_sends(dut.d2dSideband.mailbox.io_completion_valid),
  .completion_packet(dut.d2dSideband.mailbox.io_completion_bits),
  .buffer_empty(dut.d2dSideband.sidebandChannel.layerInBuffer.bypassReg),
  .buffer_packet(dut.d2dSideband.sidebandChannel.layerInBuffer.dataReg),
  .manager_sends(dut.linkManager.io_sb_snd_valid),
  .manager_send_packet(dut.linkManager.io_sb_snd_bits),
  .manager_ready(dut.linkManager.io_sb_rdy),
  .manager_left(dut.linkManager.io_sb_left_valid),
  .manager_left_packet(dut.linkManager.io_sb_left_bits),
  .manager_receives(dut.linkManager.io_sb_rcv_valid),
  .manager_receive_packet(dut.linkManager.io_sb_rcv_bits),
  .req_sent({dut.linkManager.requester.sentReqDisable,
    dut.linkManager.requester.sentReqLinkReset,
    dut.linkManager.requester.sentReqActive}),
  .req_left({dut.linkManager.requester.leftReqDisable,
    dut.linkManager.requester.leftReqLinkReset,
    dut.linkManager.requester.leftReqActive}),
  .rsp_received({dut.linkManager.requester.rcvdRspDisable,
    dut.linkManager.requester.rcvdRspLinkReset,
    dut.linkManager.requester.rcvdRspActive}),
  .req_received({dut.linkManager.responder.reqDisableRcvd,
    dut.linkManager.responder.reqLinkResetRcvd,
    dut.linkManager.responder.reqActiveRcvd}),
  .rsp_sent({dut.linkManager.responder.rspDisableSent,
    dut.linkManager.responder.rspLinkResetSent,
    dut.linkManager.responder.rspActiveSent}),
  .rsp_left({dut.linkManager.responder.rspDisableLeft,
    dut.linkManager.responder.rspLinkResetLeft,
    dut.linkManager.responder.rspActiveLeft}),
  .fsm_agreed({dut.linkManager.fsm.disabledAgreed,
               dut.linkManager.fsm.linkResetAgreed}),
  .init_caps_sent(dut.linkManager.initSM.advCapSentFlag),
  .init_caps_sent_bits(dut.linkManager.initSM.advCapSentPayload),
  .init_caps_got(dut.linkManager.initSM.advCapRcvdFlag),
  .init_caps_got_bits(dut.linkManager.initSM.advCapRcvdPayload));

// Opcodes that can be sent on RDI, and those that arrive on FDI and may be
// forwarded
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b100), .NO_CREDITS(1'b1)) u_inv_rdi_0 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b010), .NO_LINK_MESSAGES(1'b1),
  .ANSWERS_PAY(1'b1)) u_inv_rdi_1 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b001), .NO_LINK_MESSAGES(1'b1),
  .NO_CREDITS(1'b1)) u_inv_rdi_2 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b000), .NO_LINK_MESSAGES(1'b1)) u_inv_rdi_3 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_3.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_3.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_3.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_3.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_3.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_3.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b000)) u_inv_fdi_0 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_0.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_0.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_0.maybe_full),
  .puts(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue.queues_0.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_0.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_0.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b000)) u_inv_fdi_1 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_1.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_1.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_1.maybe_full),
  .puts(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue.queues_1.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_1.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_1.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b001)) u_inv_fdi_2 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_2.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_2.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_2.maybe_full),
  .puts(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue.queues_2.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_2.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_2.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b000)) u_inv_fdi_3 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_3.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_3.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_3.maybe_full),
  .puts(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue.queues_3.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_3.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue
      .queues_3.ram_ext.Memory));

// Only completions are sent on FDI
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b000)) u_inv_up_0 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_0.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_0.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_0.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_0.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_0.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_0.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b010)) u_inv_up_1 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_1.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_1.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_1.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_1.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_1.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_1.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b000)) u_inv_up_2 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_2.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_2.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_2.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_2.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_2.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_2.ram_ext.Memory));
bind D2DAdapterView queue_opcodes_inv #(
  .HOLDS(3'b000)) u_inv_up_3 (
  .clk, .rst(dom_rst),
  .queue_in(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_3.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_3.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_3.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_3.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_3.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.txQueues_3.ram_ext.Memory));

// Buffer in front of the internal logic of the Adapter accepts packets from
// both ports, and stores one more bit for the port
bind D2DAdapterView shared_buffer_inv u_inv_shared_view (
  .clk, .rst(dom_rst),
  .slot_in(dut.d2dSideband.sidebandChannel.layerOutBuffer.enq_ptr_value),
  .puts(dut.d2dSideband.sidebandChannel.layerOutBuffer.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.layerOutBuffer.io_enq_bits_packet),
  .memory(dut.d2dSideband.sidebandChannel.layerOutBuffer.ram_ext.Memory),
  .packets(), .from_rdi());
bind D2DAdapterView queue_opcodes_inv #(
  .SLOTS(2)) u_inv_shared (
  .clk, .rst(dom_rst),
  .queue_in(dut.d2dSideband.sidebandChannel.layerOutBuffer.enq_ptr_value),
  .queue_out(dut.d2dSideband.sidebandChannel.layerOutBuffer.deq_ptr_value),
  .maybe_full(dut.d2dSideband.sidebandChannel.layerOutBuffer.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.layerOutBuffer.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.layerOutBuffer.io_enq_bits_packet),
  .memory(u_inv_shared_view.packets));

bind D2DAdapterView message_queue_inv u_inv_messages (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .rdi_up(u_fv.rdi_up),
  .flags({dut.linkManager.responder.waiting_6,
    dut.linkManager.responder.waiting_5, dut.linkManager.responder.waiting_4,
    dut.linkManager.responder.waiting_3, dut.linkManager.initSM.waiting,
    dut.linkManager.responder.waiting_2, dut.linkManager.responder.waiting_1,
    dut.linkManager.responder.waiting, dut.linkManager.requester.waiting_4,
    dut.linkManager.requester.waiting_3, dut.linkManager.requester.waiting_2,
    dut.linkManager.requester.waiting_1, dut.linkManager.requester.waiting}),
  .sends(u_inv.manager_sends), .send_packet(u_inv.manager_send_packet),
  .ready(u_inv.manager_ready), .buffer_empty(u_inv.buffer_empty),
  .buffer_packet(u_inv.buffer_packet),
  .out_busy(u_inv.out_busy), .out_beat(u_inv.out_beat),
  .out_packet(u_inv.out_packet),
  .left(u_inv.tx_done_q), .left_packet(u_inv.tx_packet_q),
  .drops(dut.d2dSideband.sidebandChannel.io_rdi_txMessageDrop),
  .next_valid(dut.d2dSideband.sidebandChannel.io_rdi_txMessageNext_valid),
  .next_header(dut.d2dSideband.sidebandChannel.io_rdi_txMessageNext_bits),
  .rdi_active(u_fv.rdi_active),
  .rdi_in_error(rdi_plStateSts == spec_fdi_pkg::STS_LINKERROR),
  .fdi_down(u_fv.fdi_at_linkreset),
  .queue_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.io_enq_bits),
  .takes(dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.do_deq),
  .memory(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_0.ram_ext.Memory));

bind D2DAdapterView message_wait_inv u_inv_wait (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .moves(u_fv.rdi_up && !u_fv.tx_held_up), .takes(u_inv_messages.takes),
  .any_queued(u_inv_messages.count != '0),
  .queued(u_inv_messages.queued),
  .in_buffer(u_inv_messages.buffer_kind), .at_slot(u_inv_messages.at_slot),
  .queue_out(u_inv_messages.queue_out),
  .at_first(u_inv_messages.out_first ? u_inv_messages.out_kind : '0),
  .owes(u_inv_link.owes), .started(u_inv_link.started),
  .dropped(u_inv_link.dropped));

bind D2DAdapterView message_pace_inv u_inv_pace (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .takes(u_inv_messages.takes), .any_queued(u_inv_messages.count != '0),
  .queued(u_inv_messages.queued), .head_for(u_inv_wait.head_for),
  .waited({u_inv_wait.g_kind[12].waited, u_inv_wait.g_kind[11].waited,
    u_inv_wait.g_kind[10].waited, u_inv_wait.g_kind[9].waited,
    u_inv_wait.g_kind[8].waited, u_inv_wait.g_kind[7].waited,
    u_inv_wait.g_kind[6].waited, u_inv_wait.g_kind[5].waited,
    u_inv_wait.g_kind[4].waited, u_inv_wait.g_kind[3].waited,
    u_inv_wait.g_kind[2].waited, u_inv_wait.g_kind[1].waited,
    u_inv_wait.g_kind[0].waited}),
  .served({u_inv_wait.g_kind[12].served, u_inv_wait.g_kind[11].served,
    u_inv_wait.g_kind[10].served, u_inv_wait.g_kind[9].served,
    u_inv_wait.g_kind[8].served, u_inv_wait.g_kind[7].served,
    u_inv_wait.g_kind[6].served, u_inv_wait.g_kind[5].served,
    u_inv_wait.g_kind[4].served, u_inv_wait.g_kind[3].served,
    u_inv_wait.g_kind[2].served, u_inv_wait.g_kind[1].served,
    u_inv_wait.g_kind[0].served}),
  .follows());

bind D2DAdapterView link_messages_inv u_inv_link (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .sends(u_inv.manager_sends), .ready(u_inv.manager_ready),
  .send_packet(u_inv.manager_send_packet),
  .starts(u_fv.tx_start), .start_packet(u_inv.out_packet),
  .waiting(u_inv_messages.not_out),
  .dropped(u_inv_messages.drops ? u_inv_messages.head_kind : '0),
  .owes(), .started());

bind D2DAdapterView received_messages_inv #(
  .CREDITS(verif_cfg_pkg::CREDITS)) u_inv_received (
  .clk, .rst(dom_rst),
  .message(u_fv.rx_start && sideband_packet_pkg::is_message(rdi_plCfg[4:0])),
  .done(u_fv.rx_done), .packet(u_fv.rx_packet), .credit_return(rdi_lpCfgCrd),
  .link_starts(u_fv.link_starts),
  .request_starts(u_fv.rx_start &&
    !sideband_packet_pkg::is_message(rdi_plCfg[4:0]) &&
    !sideband_packet_pkg::is_completion(rdi_plCfg[4:0])),
  .completion_starts(u_fv.tx_start &&
    sideband_packet_pkg::is_completion(rdi_lpCfg[4:0])),
  .request_completed(u_fv.u_their_requests.last_answer),
  .request_waits(regs_sidebandRegTarget_req_valid &&
    !regs_sidebandRegTarget_req_ready),
  .awake(rdi_lpWakeReq && rdi_plWakeAck), .word(u_fv.u_rx.word),
  .packet_in_progress(u_fv.rx_open), .under_way_opcode(u_fv.u_rx.op_held),
  .port_credits(u_fv.u_rx_port.credits),
  .taken_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode._deserializer_io_out_valid ||
    dut.d2dSideband.sidebandChannel.rdiIntfNode._deserializer_io_outInvalid ||
    dut.d2dSideband.sidebandChannel.rdiIntfNode._deserializer_io_headerError ||
    dut.d2dSideband.sidebandChannel.rdiIntfNode
      ._deserializer_io_headerRefused),
  .taken_opcode(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.deserializer.dataReg_0[4:0]),
  .puts({
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_3
      .do_enq,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_2
      .do_enq,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_1
      .do_enq,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_0
      .do_enq}),
  .put_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_0
      .io_enq_bits),
  .takes({
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_3
      .do_deq,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_2
      .do_deq,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_1
      .do_deq,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_0
      .do_deq}),
  .queue_in({
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_3
      .enq_ptr_value,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_2
      .enq_ptr_value,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_1
      .enq_ptr_value,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_0
      .enq_ptr_value}),
  .queue_out({
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_3
      .deq_ptr_value,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_2
      .deq_ptr_value,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_1
      .deq_ptr_value,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_0
      .deq_ptr_value}),
  .maybe_full({
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_3
      .maybe_full,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_2
      .maybe_full,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_1
      .maybe_full,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_0
      .maybe_full}),
  .held('{
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_0
      .ram_ext.Memory,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_1
      .ram_ext.Memory,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_2
      .ram_ext.Memory}),
  .pending(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.rxCreditsPending),
  .queued_requests(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.queuedRegRequestCount),
  .due(dut.d2dSideband.sidebandChannel.rdiIntfNode.totalCreditsOwed),
  .new_due(dut.d2dSideband.sidebandChannel.rdiIntfNode.newCreditsOwed),
  .cleared(dut.d2dSideband.sidebandChannel.rdiIntfNode.flushedQueuedRequests));

bind D2DAdapterView reset_credits_inv #(
  .CREDITS(verif_cfg_pkg::CREDITS)) u_inv_back (
  .rst(dom_rst), .owed(u_fv.u_reset_credits.credits_pending),
  .old(u_fv.u_reset_credits.old_credits_pending),
  .unpaid(u_inv_received.unpaid[0] + u_inv_received.unpaid[1]),
  .packet_in_progress(u_fv.rx_open &&
    !sideband_packet_pkg::is_completion(u_fv.u_rx.op_held)));

bind D2DAdapterView remote_requests_inv u_inv_remote (
  .clk, .rst(u_fv.rst_checks), .link_starts(u_fv.link_starts),
  .low(!u_fv.link_there && !u_fv.link_there_q), .dry(u_fv.quiet >= 8),
  .long_low(!u_fv.link_there && u_fv.unlinked_for >= 8),
  .credits(u_fv.u_their_requests.credits),
  .unanswered(u_fv.u_their_requests.unanswered),
  .arrived(u_inv_received.arrived_request),
  .queued(u_inv_received.queued[1]),
  .shared_in(dut.d2dSideband.sidebandChannel.layerOutBuffer.enq_ptr_value),
  .shared_out(dut.d2dSideband.sidebandChannel.layerOutBuffer.deq_ptr_value),
  .shared_maybe_full(
    dut.d2dSideband.sidebandChannel.layerOutBuffer.maybe_full),
  .shared_memory(
    u_inv_shared_view.packets),
  .shared_from_rdi(u_inv_shared_view.from_rdi),
  .contexts({dut.d2dSideband.mailbox.ctxValid_3,
    dut.d2dSideband.mailbox.ctxValid_2, dut.d2dSideband.mailbox.ctxValid_1,
    dut.d2dSideband.mailbox.ctxValid_0}),
  .buffer_empty(u_inv.buffer_empty), .buffer_packet(u_inv.buffer_packet),
  .completions_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.enq_ptr_value),
  .completions_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.deq_ptr_value),
  .completions_maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.maybe_full),
  .out_busy(u_inv.out_busy), .out_packet(u_inv.out_packet),
  .comes(u_fv.u_their_requests.takes),
  .queue_takes(u_inv_received.takes[2]),
  .shared_takes(dut.d2dSideband.sidebandChannel.layerOutBuffer.do_deq),
  .completions_puts(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.do_enq),
  .completions_takes(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.do_deq),
  .out_done(u_fv.tx_done && sideband_packet_pkg::is_completion(
    sideband_packet_pkg::opcode(u_fv.tx_packet))));

bind D2DAdapterView own_request_inv u_inv_own (
  .clk, .rst(u_fv.rst_checks),
  .fires(dut.d2dSideband.mailbox.io_requestFire),
  .still_queued(dut.d2dSideband.mailbox.requestQueued),
  .commits(dut.d2dSideband.mailbox.io_txPacketCommit_valid),
  .commit_packet(dut.d2dSideband.mailbox.io_txPacketCommit_bits),
  .block_credits(dut.d2dSideband.mailbox.e2eCredits),
  .block_returns(dut.d2dSideband.mailbox.creditsAdded),
  .new_epoch(dut.d2dSideband.mailbox.io_newRdiEpoch),
  .rdi_turns_active(u_fv.rdi_active && u_fv.rdi_in_reset_q),
  .some_reset(!u_fv.rdi_up && u_fv.reset_cycles >= 4),
  .long_reset(!u_fv.rdi_up && u_fv.reset_cycles >= 8),
  .pin_credits(32'(u_fv.u_our_requests.credits)),
  .pin_takes(u_fv.u_our_requests.takes),
  .buffer_empty(u_inv.buffer_empty), .buffer_packet(u_inv.buffer_packet),
  .queue_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.io_enq_bits));

bind D2DAdapterView credit_returns_inv u_inv_returns (
  .clk, .rst(u_fv.rst_checks), .comes(u_fv.rx_good), .packet(u_fv.rx_packet),
  .puts(u_inv_received.puts[2:0]), .put_packet(u_inv_received.put_packet),
  .takes(u_inv_received.takes[2:0]),
  .flushes({
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_2
      .io_flush,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.priorityQueue.queues_1
      .io_flush, 1'b0}),
  .queue_in(u_inv_received.queue_in[2:0]),
  .queue_out(u_inv_received.queue_out[2:0]),
  .maybe_full(u_inv_received.maybe_full[2:0]), .held(u_inv_received.held),
  .shared_in(dut.d2dSideband.sidebandChannel.layerOutBuffer.enq_ptr_value),
  .shared_out(dut.d2dSideband.sidebandChannel.layerOutBuffer.deq_ptr_value),
  .shared_maybe_full(
    dut.d2dSideband.sidebandChannel.layerOutBuffer.maybe_full),
  .shared_memory(
    u_inv_shared_view.packets),
  .shared_from_rdi(u_inv_shared_view.from_rdi),
  .block_returns(dut.d2dSideband.mailbox.creditsAdded),
  .block_credits(dut.d2dSideband.mailbox.e2eCredits),
  .starting(u_inv_own.starting),
  .pin_credits(10'(u_fv.u_our_requests.credits)),
  .shared_puts(dut.d2dSideband.sidebandChannel.layerOutBuffer.do_enq),
  .shared_takes(dut.d2dSideband.sidebandChannel.layerOutBuffer.do_deq),
  .commits(u_inv_own.commits_mine), .fresh(u_fv.u_our_requests.fresh),
  .early(u_fv.u_our_requests.early),
  .pin_early(10'(u_fv.u_our_requests.given_early)));

bind D2DAdapterView stall_inv u_inv_stall (
  .clk, .rst(u_fv.rst_checks), .rdi_active(u_fv.rdi_active),
  .rdi_in_retrain(rdi_plStateSts == spec_fdi_pkg::STS_RETRAIN),
  .rdi_leaves(u_fv.rdi_leaves), .fdi_active(u_fv.fdi_active),
  .stalling(dut.linkManager.rdiStalling),
  .leaving(dut.linkManager.rdiLeaving),
  .fdi_is_stalled(dut.fdiStallRequester.io_ctrl_isStalled),
  .fdi_stallreq(fdi_plStallReq), .fdi_stallack(fdi_lpStallAck),
  .wanted(dut.linkManager.io_linkmgmt_stallreq),
  .fdi_in_reset(fdi_plStateSts == spec_fdi_pkg::STS_RESET),
  .rdi_in_error(rdi_plStateSts == spec_fdi_pkg::STS_LINKERROR),
  .tx_shut(dut.linkManager.fsm.io_txShut),
  .left_behind(u_fv.u_state.left_behind),
  .link_was_over(u_fv.u_mainband.link_was_over),
  .stall_age(u_fv.stall_age),
  .stall_cycles(dut.fdiStallRequester.io_ctrl_timedOut_cycles),
  .stall_waits(dut.fdiStallRequester.handshakeOutstanding));

bind D2DAdapterView down_owed_inv #(
  .COUNT_WIDTH($bits(u_fv.reset_cycles))) u_inv_owed (
  .clk, .rst(u_fv.rst_checks),
  .rdi_sts(rdi_plStateSts), .fdi_sts(fdi_plStateSts),
  .down_owed(u_fv.u_state.rdi_down_owed), .agreed(u_inv.fsm_agreed),
  .rdi_up(u_fv.rdi_up), .reset_cycles(u_fv.reset_cycles),
  .fdi_stallreq(fdi_plStallReq), .fdi_stallack(fdi_lpStallAck),
  .fdi_rx_req(fdi_plRxActiveReq), .fdi_rx_sts(fdi_lpRxActiveSts));

bind D2DAdapterView stall_answer_inv u_inv_answer (
  .clk, .rst(dom_rst),
  .rdi_up(spec_fdi_pkg::is_active(rdi_plStateSts)),
  .fdi_up(spec_fdi_pkg::is_active(fdi_plStateSts)),
  .link_was_over(u_fv.u_mainband.link_was_over),
  .both_active(dut.bothActive), .rdi_down(dut.rdiDown),
  .fdi_held(dut.fdiHeld),
  .gate_open(dut.d2dMainband.txGate.io_out), .gate_shut(dut.gateShut),
  .leaving(dut.linkManager.rdiLeaving),
  .stalling(dut.linkManager.rdiStalling),
  .wanted(dut.linkManager.io_linkmgmt_stallreq),
  .asking(dut.fdiStallRequester.currentState == 2'd1),
  .is_stalled(dut.fdiStallRequester.io_ctrl_isStalled),
  .fdi_stallreq(fdi_plStallReq), .fdi_stallack(fdi_lpStallAck),
  .fdi_offer(fdi_lpIrdy && fdi_lpValid), .fdi_trdy(fdi_plTrdy),
  .rdi_stallreq(rdi_plStallReq), .rdi_stallack(rdi_lpStallAck),
  .rdi_offer(rdi_lpIrdy && rdi_lpValid), .rdi_trdy(rdi_plTrdy),
  .rdi_was_full(u_fv.u_rdi_stall.stall_acked_seen),
  .rdi_carried_on(u_fv.u_rdi_stall.carried_on));

bind D2DAdapterView timers_inv u_inv_timers (
  .clk, .rst(u_fv.rst_checks),
  .exchange_timer(dut.linkManager.initSM.paramTimer),
  .exchange_age(u_fv.u_exchange.age),
  .exchange_stall_ago(u_fv.u_exchange.stall_ago),
  .response_timer(dut.linkManager.requester.requestTimer),
  .waits(u_inv.req_sent & ~u_inv.rsp_received), .left(u_inv.req_left),
  .open_q(u_fv.u_handshake.open_q),
  .open_age(u_fv.u_handshake.open_age),
  .open_stall_ago(u_fv.u_handshake.stall_ago),
  .closed_ago(u_fv.u_handshake.closed_ago),
  .closed_age(u_fv.u_handshake.closed_age),
  .unsent_age({u_fv.u_handshake.g_kept_in[2].unsent_age,
    u_fv.u_handshake.g_kept_in[1].unsent_age,
    u_fv.u_handshake.g_kept_in[0].unsent_age}),
  .busy_age(u_fv.u_handshake.busy_age),
  .entry_timer(dut.linkManager.peerActiveTimer),
  .request_seen(u_fv.u_handshake.their_request_seen),
  .request_heard(u_inv.req_received[0] || dut.linkManager.peerActiveCame),
  .missing(u_fv.u_handshake.their_request_missing),
  .missing_age(u_fv.u_handshake.missing_age),
  .missing_stall_ago(u_fv.u_handshake.active_stall_ago),
  .missing_ago(u_fv.u_handshake.missing_ago),
  .missed_age(u_fv.u_handshake.missed_age));

bind D2DAdapterView link_ends_inv u_inv_ends (
  .clk, .rst(u_fv.rst_checks), .dom_rst(u_fv.dom_rst), .fdi_sts(fdi_plStateSts),
  .rdi_sts(rdi_plStateSts), .lp_rx_active_sts(fdi_lpRxActiveSts),
  .down_owed(u_fv.u_state.rdi_down_owed),
  .to_show({u_fv.u_state.disabled_to_show, u_fv.u_state.linkreset_to_show}),
  .link_coming(u_fv.u_state.link_coming),
  .state(dut.linkManager.fsm.stateReg),
  .next_state(dut.linkManager.fsm.nextState),
  .rx_active_req(dut.linkManager.rxActive.reqReg),
  .may_open(dut.linkManager.rxActive.io_enable &&
    dut.linkManager.rxActive.io_stateAllowsAssert),
  .init_state(dut.linkManager.initSM.stateReg),
  .link_ending(dut.linkManager.linkEnding),
  .linkreset_pending(dut.linkManager.rdiLinkResetPending),
  .disabled_pending(dut.linkManager.rdiDisablePending),
  .theirs(u_fv.u_state.theirs | u_fv.u_state.has_to_go),
  .agreed(u_inv.fsm_agreed),
  .rsp_sent(u_inv.rsp_sent[2:1]), .rsp_left(u_inv.rsp_left[2:1]),
  .rsp_received(u_inv.rsp_received[2:1]));

bind D2DAdapterView data_path_inv u_inv_down (
  .clk(u_fv.tx_clk), .rst(u_fv.tx_rst),
  .may_drop(u_fv.u_mainband.u_transmit.may_drop),
  .in_accepted(u_fv.u_mainband.u_transmit.in_accepted),
  .out_accepted(u_fv.u_mainband.u_transmit.out_accepted),
  .any_held(u_fv.u_mainband.u_transmit.words_held != '0),
  .followed(u_fv.u_mainband.u_transmit.tracking_now &&
    !u_fv.u_mainband.u_transmit.in_accepted));
bind D2DAdapterView data_path_inv u_inv_up (
  .clk(u_fv.rx_clk), .rst(u_fv.rx_rst),
  .may_drop(u_fv.u_mainband.u_receive.may_drop),
  .in_accepted(u_fv.u_mainband.u_receive.in_accepted),
  .out_accepted(u_fv.u_mainband.u_receive.out_accepted),
  .any_held(u_fv.u_mainband.u_receive.words_held != '0),
  .followed(u_fv.u_mainband.u_receive.tracking_now &&
    !u_fv.u_mainband.u_receive.in_accepted));

bind D2DAdapterView speed_inv u_inv_speed (
  .clk, .rst(dom_rst), .power_asked(u_fv.u_rdi_phy.power_state_req_seen),
  .rdi_in_pmnak(rdi_plStateSts == spec_fdi_pkg::STS_PMNAK),
  .last_speed(u_fv.last_speed),
  .block_speed({dut.io_fdi_plSpeedmode_r, dut.io_fdi_plLnkCfg_r}));

bind D2DAdapterView drain_inv u_inv_drain (
  .clk(u_fv.tx_clk), .rst(u_fv.tx_rst),
  .link_over(u_fv.u_mainband.link_over),
  .link_was_over(u_fv.u_mainband.link_was_over),
  .link_ending(dut.linkManager.linkEnding),
  .fdi_sts(fdi_plStateSts), .rdi_sts(rdi_plStateSts),
  .gate_open(dut.d2dMainband.txGate.io_out),
  .drain_open(dut.d2dMainband.txSink.io_out),
  .word_taken(fdi_lpIrdy && fdi_lpValid && fdi_plTrdy),
  .word_offered(rdi_lpIrdy && rdi_lpValid),
  .word_sent(rdi_lpIrdy && rdi_lpValid && rdi_plTrdy), .control_clk(clk));
bind D2DAdapterView fdi_arrival_inv u_inv_arrival (
  .clk, .rst(dom_rst), .word(u_fv.u_fdi_config.u_request.phase),
  .ends(u_fv.u_fdi_config.req_last), .odd(u_fv.u_fdi_config.req_opcode_unknown),
  .header(u_fv.u_fdi_config.req_header),
  .held({u_fv.u_fdi_config.u_request.packet_q[1],
         u_fv.u_fdi_config.u_request.packet_q[0]}),
  .open(u_fv.u_fdi_config.req_in_progress),
  .given_up(u_fv.u_fdi_config.u_request.ignore_phases),
  .lost(u_fv.u_fdi_config.req_last &&
    !spec_fdi_pkg::is_request(u_fv.u_fdi_config.req_opcode) &&
    !spec_fdi_pkg::is_completion(u_fv.u_fdi_config.req_opcode)),
  .in_beat(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.deserializer.beatCounter),
  .in_words({
    dut.d2dSideband.sidebandChannel.fdiIntfNode.deserializer.dataReg_1,
    dut.d2dSideband.sidebandChannel.fdiIntfNode.deserializer.dataReg_0}),
  .leaves(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.deserializer.io_out_valid),
  .left_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.deserializer.io_out_bits),
  .to_queue(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue.io_enq_valid),
  .queue_packet(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.priorityQueue.io_enq_bits));

bind D2DAdapterView request_away_inv u_inv_away (
  .clk, .rst(dom_rst),
  .sends(u_inv.request_sends), .send_packet(u_inv.request_packet),
  .buffer_empty(u_inv.buffer_empty), .buffer_packet(u_inv.buffer_packet),
  .queue_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.maybe_full),
  .puts(dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.do_enq),
  .put_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.io_enq_bits),
  .memory(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_2.ram_ext.Memory),
  .next_valid(u_inv.next_valid), .next_packet(u_inv.next_packet),
  .out_busy(u_inv.out_busy), .out_packet(u_inv.out_packet));

bind D2DAdapterView mailbox_tags_inv u_inv_tags (
  .clk, .rst(u_fv.rst_checks),
  .watched(u_fv.u_mailbox_request.tracked_tag),
  .leaves(u_fv.u_mailbox_request.leaves),
  .cut_off(u_fv.u_mailbox_request.cut_off),
  .tx_word(u_fv.u_tx.word),
  .tx_held(u_fv.u_tx.held), .tx_packet(u_fv.tx_packet),
  .rx_starts(u_fv.rx_start), .rx_word(u_fv.u_rx.word),
  .rx_closes(u_fv.u_mailbox_request.rx_closes), .rx_packet(u_fv.rx_packet),
  .tag_open(u_fv.u_mailbox_request.tag_open),
  .after_open(u_fv.u_mailbox_request.after_open),
  .rdi_up(u_fv.rdi_up), .link_gone(u_fv.u_mailbox_request.link_gone),
  .reset_cycles(32'(u_fv.reset_cycles)),
  .left_valid({dut.d2dSideband.io_sb_left_valid_r_1,
    dut.d2dSideband.io_sb_left_valid_r,
    dut.d2dSideband.sidebandChannel.rdiIntfNode.io_txPacketLeft_valid}),
  .left_header('{
    dut.d2dSideband.sidebandChannel.rdiIntfNode.io_txPacketLeft_bits,
    dut.d2dSideband.io_sb_left_bits_r, dut.d2dSideband.io_sb_left_bits_r_1}),
  .came_valid({dut.d2dSideband.mailbox.io_rxArrived_valid, u_inv.arrived}),
  .came_packet('{dut.d2dSideband.mailbox.io_rxArrived_bits,
    u_inv.arrived_packet}),
  .open_tags(dut.d2dSideband.mailbox.openTags),
  .tags_out(dut.d2dSideband.mailbox.tagsOut),
  .gone_valid({dut.d2dSideband.mailbox.leftTags_2_valid,
    dut.d2dSideband.mailbox.leftTags_1_valid,
    dut.d2dSideband.mailbox.leftTags_0_valid}),
  .gone_tag('{dut.d2dSideband.mailbox.leftTags_0_bits,
    dut.d2dSideband.mailbox.leftTags_1_bits,
    dut.d2dSideband.mailbox.leftTags_2_bits}),
  .completes(dut.d2dSideband.mailbox.requestCompleted),
  .completed(dut.d2dSideband.mailbox.completedTag),
  .in_buffer(u_inv_own.in_buffer), .buffer_packet(u_inv_own.buffer_packet),
  .in_queue(u_inv_own.in_queue),
  .queue_packet(u_inv_away.memory[u_inv_own.queue_out]),
  .commits(u_inv_own.commits_mine), .commit_packet(u_inv_own.commit_packet),
  .starting(u_inv_own.starting), .out_busy(u_inv.out_busy),
  .tx_starts(u_fv.u_mailbox_request.tx_starts),
  .start_tag(rdi_lpCfg[26:22]), .out_packet(u_inv.out_packet));

bind D2DAdapterView mailbox_answer_inv u_inv_mine (
  .clk, .rst(u_fv.rst_checks),
  .waits(u_fv.u_mailbox_request.waits_now),
  .left(u_fv.u_mailbox_request.left),
  .closed(u_fv.u_mailbox_request.tag_closed_q),
  .heard(u_fv.u_mailbox_request.my_answer),
  .answers(u_fv.u_mailbox_request.answers_mine),
  .answered(u_fv.u_mailbox_request.answered_q),
  .answer(u_fv.u_mailbox_request.answer_q),
  .meant({u_fv.u_mailbox_request.mine[127:64], u_fv.u_mailbox_request.meant}),
  .my_header(u_fv.u_mailbox_request.my_header),
  .my_tag(u_fv.u_mailbox_request.my_tag),
  .tag_open(u_fv.u_mailbox_request.tag_open),
  .rdi_up(u_fv.rdi_up),
  .after_open(u_fv.u_mailbox_request.after_open),
  .after_left(u_fv.u_mailbox_request.after_q),
  .rx_midway(u_fv.u_rx.word != '0),
  .rdi_active(u_fv.rdi_active),
  .bus_lost(u_fv.u_mailbox_request.bus_lost),
  .cut_off(u_fv.u_mailbox_request.cut_off),
  .tx_midway(u_fv.u_tx.word != '0),
  .tracked_tag(u_fv.tracked_tag),
  .taken(u_fv.u_mailbox_request.taken || u_fv.u_mailbox_request.watch_off),
  .shared(u_fv.u_mailbox_request.shared || u_fv.u_mailbox_request.watch_off),
  .watched_enables(u_fv.u_mailbox_request.watched_enables[3:0]),
  .fires(u_inv_own.fires), .fire_packet(u_inv.request_packet),
  .on_path(u_inv_own.on_path),
  .path_packet(u_inv_own.in_buffer ? u_inv_own.buffer_packet :
    u_inv_away.memory[u_inv_own.queue_out]),
  .commits(u_inv_own.commits_mine), .commit_packet(u_inv_own.commit_packet),
  .starting(u_inv_own.starting), .out_packet(u_inv.out_packet),
  .leaves(u_fv.u_mailbox_request.leaves), .tx_packet(u_fv.tx_packet),
  .counts(u_inv_tags.counts_mine), .heard_ago(u_inv_tags.heard_ago),
  .rx_done(u_fv.rx_done), .rx_packet(u_fv.rx_packet),
  .state(dut.d2dSideband.mailbox.requesterState),
  .canceled(dut.d2dSideband.mailbox.requestCanceled),
  .its_opcode(dut.d2dSideband.mailbox.requestOpcode),
  .its_enables(dut.d2dSideband.mailbox.requestBe),
  .its_address(dut.d2dSideband.mailbox.requestAddr),
  .its_data(dut.d2dSideband.mailbox.requestWdata),
  .its_tag(dut.d2dSideband.mailbox.requestTag),
  .its_header(dut.d2dSideband.mailbox.requestHeaderReg),
  .next_header(dut.d2dSideband.mailbox.requestHeader),
  .open_tags(dut.d2dSideband.mailbox.openTags),
  .arrived(dut.d2dSideband.mailbox.io_rxArrived_valid),
  .arrived_packet(dut.d2dSideband.mailbox.io_rxArrived_bits),
  .fits(dut.d2dSideband.mailbox.matchingCompletion),
  .success(dut.d2dSideband.mailbox.scCompletion),
  .its_status(dut.d2dSideband.mailbox.responseStatus), .alike_inside());

bind D2DAdapterView answer_status_inv u_inv_status (
  .clk, .rst(u_fv.rst_checks),
  .ready({dut.d2dSideband.mailbox.ctxCompletionReady_3,
    dut.d2dSideband.mailbox.ctxCompletionReady_2,
    dut.d2dSideband.mailbox.ctxCompletionReady_1,
    dut.d2dSideband.mailbox.ctxCompletionReady_0}),
  .its_status({dut.d2dSideband.mailbox.ctxStatus_3,
    dut.d2dSideband.mailbox.ctxStatus_2, dut.d2dSideband.mailbox.ctxStatus_1,
    dut.d2dSideband.mailbox.ctxStatus_0}),
  .sends(u_inv.completion_sends), .packet(u_inv.completion_packet),
  .buffer_empty(u_inv.buffer_empty), .buffer_packet(u_inv.buffer_packet),
  .queue_in(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.enq_ptr_value),
  .queue_out(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.deq_ptr_value),
  .maybe_full(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.maybe_full),
  .memory(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.txQueues_1.ram_ext.Memory),
  .next_valid(u_inv.next_valid), .next_packet(u_inv.next_packet),
  .out_busy(u_inv.out_busy), .out_packet(u_inv.out_packet));

bind D2DAdapterView answer_credit_inv u_inv_paid (
  .clk, .rst(u_fv.rst_checks), .awake(u_inv_received.awake),
  .owed(8'(u_inv_received.u_answer.credits_pending)),
  .open(8'(u_inv_received.u_answer.completions_pending)),
  .unpaid(8'(u_inv_received.unpaid[1])), .queued(8'(u_inv_received.queued[1])),
  .arrived(u_inv_received.arrived[1]),
  .arrived_good(u_inv_received.arrived_request),
  .packet_in_progress(u_inv_received.packet_in_progress &&
    !sideband_packet_pkg::is_message(u_inv_received.under_way_opcode) &&
    !sideband_packet_pkg::is_completion(u_inv_received.under_way_opcode)),
  .in_shared(u_inv_remote.in_shared), .contexts(u_inv_remote.contexts),
  .word_pending(8'(u_inv_remote.word_pending)),
  .completion_starts(u_inv_received.completion_starts),
  .request_completed(u_inv_received.request_completed),
  .unanswered(8'(u_fv.u_their_requests.unanswered)));

bind D2DAdapterView down_exit_inv u_inv_exit (
  .clk, .rst(u_fv.rst_checks), .rdi_sts(rdi_plStateSts),
  .rdi_req(rdi_lpStateReq), .rdi_linkerror(rdi_lpLinkError),
  .fdi_sts(fdi_plStateSts), .fdi_req(fdi_lpStateReq),
  .fdi_linkerror(fdi_lpLinkError), .fdi_rx_req(fdi_plRxActiveReq),
  .fdi_rx_sts(fdi_lpRxActiveSts), .fdi_stallreq(fdi_plStallReq),
  .fdi_stallack(fdi_lpStallAck), .asks(u_fv.u_state.ask_active),
  .start_given(u_fv.u_state.start_given),
  .both_in_error(u_fv.u_state.both_in_error),
  .error_served(u_fv.u_state.error_served),
  .error_age(32'(u_fv.u_state.error_age)),
  .error_stands(u_fv.u_state.error_stands),
  .ends_first(dut.linkManager.linkEnding || dut.linkManager.lsmDown ||
    dut.linkManager.rdiLinkResetPending ||
    dut.linkManager.rdiDisablePending || dut.linkManager.takeLinkReset ||
    dut.linkManager.takeDisable),
  .init_state(3'(dut.linkManager.initSM.stateReg)),
  .init_asks(dut.linkManager.activeReqEdgeReg),
  .state(dut.linkManager.fsm.stateReg),
  .error_count(dut.linkManager.fsm.linkErrorCount),
  .saw_error(dut.linkManager.fsm.linkErrorPhySts),
  .error_held(dut.linkManager.fsm.rdiLpLinkErrorReg),
  .recovery_ready(dut.linkManager.fsm.io_linkErrorRecoveryReady),
  .error_wanted(dut.internalLinkErrorRequest),
  .sideband_wants(dut.d2dSideband.io_linkErrorRequest),
  .exchange_wants(dut.linkManager.io_invalid_param_exchange),
  .stall_wanted(dut.linkManager.io_linkmgmt_stallreq),
  .stall_idle(dut.fdiStallRequester.currentState == '0),
  .stall_timed_out(dut.fdiStallRequester.io_ctrl_timedOut));

bind D2DAdapterView mailbox_timer_inv u_inv_timer (
  .clk, .rst(u_fv.dom_rst),
  .state(dut.d2dSideband.mailbox.requesterState),
  .handed_over(dut.d2dSideband.mailbox.requestCommitted),
  .held(dut.d2dSideband.mailbox.timerHeld),
  .timer(dut.d2dSideband.mailbox.timeoutCounter),
  .its_tag(dut.d2dSideband.mailbox.requestTag),
  .on_path(u_inv_own.on_path),
  .path_tag(u_inv_own.in_buffer ? u_inv_own.buffer_packet[26:22] :
    u_inv_away.memory[u_inv_own.queue_out][26:22]),
  .starting(u_inv_own.starting), .out_beat(u_inv.out_beat),
  .out_tag(u_inv.out_packet[26:22]),
  .leaves(u_fv.u_mailbox_request.leaves),
  .waits(u_fv.u_mailbox_request.waits_now),
  .left(u_fv.u_mailbox_request.left),
  .left_age(u_fv.u_mailbox_request.left_age),
  .stall_ago(u_fv.u_mailbox_request.stall_ago));

bind D2DAdapterView message_form_inv u_inv_form (
  .clk, .rst(u_fv.rst_checks), .sends(u_inv.manager_sends),
  .send_packet(u_inv.manager_send_packet), .buffer_empty(u_inv.buffer_empty),
  .buffer_packet(u_inv.buffer_packet), .puts(u_inv_messages.puts),
  .put_packet(u_inv_messages.put_packet), .filled(u_inv_messages.filled),
  .memory(u_inv_messages.memory), .next_valid(u_inv.next_valid),
  .next_packet(u_inv.next_packet), .out_busy(u_inv.out_busy),
  .out_packet(u_inv.out_packet));

bind D2DAdapterView word_round_inv u_inv_round (
  .clk, .rst(u_fv.rst_checks), .fdi_active(u_fv.fdi_active),
  .rdi_active(u_fv.rdi_active), .rdi_up(u_fv.rdi_up),
  .left_behind(u_inv_stall.left_behind), .round_crossed(u_fv.round_crossed),
  .may_be_active(u_fv.we_may_be_active), .word_out(rdi_lpValid),
  .req_sent(u_fv.round_req_sent), .req_got(u_fv.round_req_got),
  .rsp_got(u_fv.round_rsp_got), .asked(u_fv.u_our_crossing.asked),
  .request_there(u_fv.u_our_crossing.request_there),
  .response_there(u_fv.u_our_crossing.response_there),
  .inband_pres(rdi_plInbandPres), .link_down(u_fv.link_down),
  .starts_over(u_fv.u_our_crossing.starts_over),
  .at_linkreset(u_fv.fdi_at_linkreset),
  .next_state(dut.linkManager.fsm.nextState), .agreed(u_inv.fsm_agreed));

bind D2DAdapterView stall_cause_inv u_inv_cause (
  .clk, .rst(u_fv.dom_rst), .fdi_active(u_fv.fdi_active),
  .rdi_active(u_fv.rdi_active),
  .rdi_in_error(rdi_plStateSts == spec_fdi_pkg::STS_LINKERROR),
  .fdi_stallreq(fdi_plStallReq), .stall_cause(u_fv.u_state.stall_cause),
  .stall_cause_ago(|u_fv.u_state.stall_cause_ago),
  .stall_owed(u_fv.u_state.stall_owed), .ours(u_fv.u_state.ours_down),
  .theirs(u_fv.u_state.theirs), .has_to_go(u_fv.u_state.has_to_go),
  .live(u_fv.u_state.live),
  .to_show({u_fv.u_state.disabled_to_show, u_fv.u_state.linkreset_to_show}),
  .at_state(u_fv.u_state.at_state), .link_over(u_fv.u_state.link_over),
  .asked({dut.linkManager.fdiReqDisable, dut.linkManager.fdiReqLinkReset}),
  .pending({dut.linkManager.rdiDisablePending,
            dut.linkManager.rdiLinkResetPending}),
  .req_sent(u_inv.req_sent[2:1]), .rsp_received(u_inv.rsp_received[2:1]),
  .req_received(u_inv.req_received[2:1]), .rsp_left(u_inv.rsp_left[2:1]),
  .agreed(u_inv.fsm_agreed),
  .error_waits(dut.linkManager.fsm.linkErrorWaits),
  .leaving(dut.linkManager.rdiLeaving),
  .stalling(dut.linkManager.rdiStalling),
  .trigger(dut.linkManager.fsm.io_stallTrigger),
  .wanted(dut.linkManager.fsm.stallReqReg));

bind D2DAdapterView ways_down_inv u_inv_ways (
  .clk, .rst(u_fv.rst_checks), .rdi_sts(rdi_plStateSts),
  .rdi_up(u_fv.rdi_up), .fdi_sts(fdi_plStateSts), .fdi_req(fdi_lpStateReq),
  .ours(u_fv.u_state.ours_down),
  .theirs(u_fv.u_state.theirs | u_fv.u_state.has_to_go),
  .at(u_inv.fdi_down), .left_behind(u_fv.u_state.left_behind),
  .ended_in(u_fv.u_state.ended_in), .state(dut.linkManager.fsm.stateReg),
  .next_state(dut.linkManager.fsm.nextState),
  .asked({dut.linkManager.fdiReqDisable, dut.linkManager.fdiReqLinkReset}),
  .pending({dut.linkManager.rdiDisablePending,
            dut.linkManager.rdiLinkResetPending}),
  .req_sent(u_inv.req_sent[2:1]), .rsp_received(u_inv.rsp_received[2:1]),
  .req_received(u_inv.req_received[2:1]), .rsp_left(u_inv.rsp_left[2:1]),
  .agreed(u_inv.fsm_agreed));

bind D2DAdapterView error_times_inv u_inv_times (
  .clk, .rst(u_fv.rst_checks), .up_in(u_fv.u_errors.up_in),
  .up_out(u_fv.u_errors.up_out), .came(u_fv.u_errors.came),
  .reported(u_fv.u_errors.reported),
  .waiting({u_fv.u_errors.g_kind[6].waiting, u_fv.u_errors.g_kind[5].waiting,
            u_fv.u_errors.g_kind[4].waiting, u_fv.u_errors.g_kind[3].waiting,
            u_fv.u_errors.g_kind[2].waiting, u_fv.u_errors.g_kind[1].waiting,
            u_fv.u_errors.g_kind[0].waiting}),
  .rx_done(u_fv.rx_done), .rx_parity_error(u_fv.rx_parity_error),
  .rx_packet(u_fv.rx_packet), .arrived(u_inv.arrived),
  .arrived_packet(u_inv.arrived_packet),
  .fdi_parity_error(u_fv.u_errors.fdi_parity_error),
  .fdi_linkerror(fdi_lpLinkError),
  .soon_fatal({u_fv.u_errors.exchange_invalid, u_fv.u_errors.access_timeout,
               u_fv.u_errors.timeout_valid, u_fv.u_errors.internal_fatal}),
  .late_fatal(u_fv.u_errors.rx_astray || u_fv.u_errors.rx_undefined ||
    u_fv.u_errors.rx_odd || u_fv.u_errors.fdi_odd ||
    u_fv.rx_done && u_fv.rx_parity_error || u_fv.u_errors.fdi_parity_error),
  .error_owed(u_fv.u_errors.error_owed || u_fv.u_errors.fatal_now ||
    u_fv.u_errors.may_be_fatal),
  .error_held(dut.linkManager.fsm.rdiLpLinkErrorReg),
  .error_wanted(dut.internalLinkErrorRequest),
  .rdi_linkerror(rdi_lpLinkError),
  .rdi_in_linkerror(u_fv.u_errors.rdi_in_linkerror));

bind D2DAdapterView error_events_inv u_inv_events (
  .clk, .rst(u_fv.dom_rst), .rx_astray(u_fv.rx_astray),
  .rx_undefined(u_fv.rx_undefined), .rx_odd(u_fv.rx_odd),
  .rx_parity(u_fv.u_errors.rx_parity), .fdi_odd(u_fv.u_errors.fdi_odd),
  .fdi_parity_error(u_fv.u_errors.fdi_parity_error),
  .refused(dut.d2dSideband.sidebandChannel.rdiIntfNode.io_rxRefused),
  .fdi_refused(dut.d2dSideband.sidebandChannel.fdiIntfNode.io_rxRefused),
  .dropped(dut.d2dSideband.sidebandChannel.switch.io_err_invalidRouteLower),
  .undefined(dut.d2dSideband.undefinedMessage),
  .never({dut.d2dSideband.sidebandChannel.switch.io_err_invalidRouteUpper,
    dut.d2dSideband.sidebandChannel.switch.io_err_invalidRouteCurr}),
  .parity(dut.d2dSideband.sidebandChannel.rdiIntfNode.io_sbParityErrEvent),
  .fdi_parity(
    dut.d2dSideband.sidebandChannel.fdiIntfNode.io_sbParityErrEvent));

bind D2DAdapterView answer_owed_inv u_inv_answers (
  .clk, .rst(u_fv.rst_checks), .rdi_up(u_fv.rdi_up),
  .asks(u_fv.u_handshake.asks),
  .open({u_fv.u_handshake.g_answer[3].open, u_fv.u_handshake.g_answer[2].open,
    u_fv.u_handshake.g_answer[1].open, u_fv.u_handshake.g_answer[0].open}),
  .late({u_fv.u_handshake.g_answer[3].late, u_fv.u_handshake.g_answer[2].late,
    u_fv.u_handshake.g_answer[1].late, u_fv.u_handshake.g_answer[0].late}),
  .heard(dut.linkManager.responder.io_rx_valid),
  .heard_packet(dut.linkManager.responder.io_rx_bits),
  .rx_done(u_fv.rx_done), .rx_packet(u_fv.rx_packet),
  .waits({u_inv_messages.not_out[7], u_inv_messages.not_out[6],
    u_inv_messages.not_out[11], u_inv_messages.not_out[5]}),
  .goes_out({u_inv_messages.out_kind[7], u_inv_messages.out_kind[6],
    u_inv_messages.out_kind[11], u_inv_messages.out_kind[5]}));

bind D2DAdapterView one_request_inv u_inv_one (
  .clk, .rst(u_fv.rst_checks), .rdi_up(u_fv.rdi_up),
  .was_up(u_inv_messages.was_up), .waiting(u_inv_messages.flags[2:0]),
  .open({dut.linkManager.requester.leftReqDisable &&
           !dut.linkManager.requester.rcvdRspDisable,
         dut.linkManager.requester.leftReqLinkReset &&
           !dut.linkManager.requester.rcvdRspLinkReset,
         dut.linkManager.requester.openReqActive}),
  .starts(u_fv.tx_start), .out(u_inv_messages.out_kind[2:0]),
  .left({u_inv_messages.left_kind_2[2:0], u_inv_messages.left_kind_1[2:0]}),
  .request_open(u_fv.u_handshake.open_q),
  .asked_nobody(u_fv.u_handshake.asked_nobody),
  .request_sub(u_fv.u_handshake.open_sub),
  .request_sent(u_fv.u_handshake.tx_req),
  .open_at_start(u_fv.u_handshake.open_at_start),
  .inband_pres(rdi_plInbandPres),
  .down_waits(dut.linkManager.requester.awaitingDisable ||
    dut.linkManager.requester.awaitingLinkReset),
  .clear_down(dut.linkManager.requester.io_clearDown),
  .active_out(dut.linkManager.requester.activeOut),
  .stall_seen(dut.linkManager.requester.stallSeen),
  .request_leaves(dut.linkManager.requester.requestLeaves),
  .time_runs(dut.linkManager.requester.requestWaiting),
  .mark_ends(dut.linkManager.requester.left ||
    dut.linkManager.requester.drop));

bind D2DAdapterView down_known_inv u_inv_agreed (
  .clk, .rst(u_fv.rst_checks), .rdi_up(u_fv.rdi_up),
  .goes_down(dut.linkManager.goesDown),
  .times_end(dut.linkManager.activeTimesEnd),
  .timeout_for_active(u_fv.u_handshake.timeout_for_active),
  .answer_waits(u_inv_messages.flags[7:6]),
  .answer_out(u_inv_messages.out_kind[7:6]),
  .our_answer_out(u_fv.u_handshake.our_answer_out),
  .their_answer_in(u_fv.u_handshake.their_answer_in),
  .fdi_down(u_fv.u_handshake.fdi_down_or_error));
bind D2DAdapterView response_hold_inv u_inv_hold (
  .clk, .rst(u_fv.rst_checks), .left_1(u_inv_messages.left_kind_1[7:6]),
  .left_2(u_inv_messages.left_kind_2[7:6]),
  .leaves({dut.linkManager.responder.rspDisableLeaves,
           dut.linkManager.responder.rspLinkResetLeaves}),
  .left_mark({dut.linkManager.responder.rspDisableLeft,
              dut.linkManager.responder.rspLinkResetLeft}),
  .answered(dut.linkManager.answeredLinkReset ||
    dut.linkManager.answeredDisable),
  .in_down_state(dut.linkManager.lsmDown),
  .in_active_column(dut.linkManager.inActiveColumn),
  .holds(dut.linkManager.rspHold),
  .held_for(dut.linkManager.rspHoldExpired_cycles),
  .we_agreed(u_receive_path_end.we_agreed),
  .last_for(u_receive_path_end.last_for),
  .agreed_for(u_receive_path_end.agreed_for));
bind D2DAdapterView error_marks_inv u_inv_error_marks (
  .rst(u_fv.dom_rst), .rst_q(u_fv.rst_q),
  .state(dut.linkManager.fsm.stateReg), .fdi_sts_q(u_fv.u_state.fdi_sts_q),
  .rdi_sts_q(u_fv.u_state.rdi_sts_q),
  .is_old_q(u_fv.u_state.error_is_old_q),
  .active_waits(dut.linkManager.fsm.linkErrorActiveReqPendingReg),
  .reset_seen(dut.linkManager.fsm.rdiResetSeenReg),
  .counts(dut.linkManager.fsm.linkErrorCount != '0),
  .disabled_pending(dut.linkManager.rdiDisablePending),
  .linkreset_pending(dut.linkManager.rdiLinkResetPending));
bind D2DAdapterView request_timer_inv u_inv_request_timer (
  .clk, .rst(u_fv.rst_checks), .rdi_active(u_fv.rdi_active),
  .rdi_up(u_fv.rdi_up), .inband_pres(rdi_plInbandPres),
  .tx_done_q(u_inv.tx_done_q), .tx_packet_q(u_inv.tx_packet_q),
  .rx_good_q(u_inv.rx_good_q), .rx_packet_q(u_inv.rx_packet_q),
  .goes_down(dut.linkManager.requester.io_goesDown),
  .runs(dut.linkManager.requester.requestWaiting),
  .timer(dut.linkManager.requester.requestTimer),
  .waits(u_inv.req_sent & ~u_inv.rsp_received), .left(u_inv.req_left),
  .is_out(u_inv_one.open), .stall_seen(dut.linkManager.requester.stallSeen),
  .open_q(u_fv.u_handshake.open_q),
  .asked_nobody(u_fv.u_handshake.asked_nobody),
  .open_sub(u_fv.u_handshake.open_sub),
  .open_age(u_fv.u_handshake.open_age),
  .stall_ago(u_fv.u_handshake.stall_ago),
  .closed_ago(u_fv.u_handshake.closed_ago),
  .closed_sub(u_fv.u_handshake.closed_sub),
  .closed_age(u_fv.u_handshake.closed_age));

// The same with RDI down as well, where messages from before may still be sent
bind D2DAdapterView message_wait_inv u_inv_wait_down (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .moves(!u_fv.tx_held_up && rdi_lpWakeReq), .takes(u_inv_messages.takes),
  .any_queued(u_inv_messages.count != '0),
  .queued(u_inv_messages.queued),
  .in_buffer(u_inv_messages.buffer_kind), .at_slot(u_inv_messages.at_slot),
  .queue_out(u_inv_messages.queue_out),
  .at_first(u_inv_messages.out_first ? u_inv_messages.out_kind : '0),
  .owes(u_inv_link.owes), .started(u_inv_link.started),
  .dropped(u_inv_link.dropped));
bind D2DAdapterView message_pace_inv u_inv_pace_down (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .takes(u_inv_messages.takes), .any_queued(u_inv_messages.count != '0),
  .queued(u_inv_messages.queued), .head_for(u_inv_wait_down.head_for),
  .waited({u_inv_wait_down.g_kind[12].waited, u_inv_wait_down.g_kind[11].waited,
    u_inv_wait_down.g_kind[10].waited, u_inv_wait_down.g_kind[9].waited,
    u_inv_wait_down.g_kind[8].waited, u_inv_wait_down.g_kind[7].waited,
    u_inv_wait_down.g_kind[6].waited, u_inv_wait_down.g_kind[5].waited,
    u_inv_wait_down.g_kind[4].waited, u_inv_wait_down.g_kind[3].waited,
    u_inv_wait_down.g_kind[2].waited, u_inv_wait_down.g_kind[1].waited,
    u_inv_wait_down.g_kind[0].waited}),
  .served({u_inv_wait_down.g_kind[12].served, u_inv_wait_down.g_kind[11].served,
    u_inv_wait_down.g_kind[10].served, u_inv_wait_down.g_kind[9].served,
    u_inv_wait_down.g_kind[8].served, u_inv_wait_down.g_kind[7].served,
    u_inv_wait_down.g_kind[6].served, u_inv_wait_down.g_kind[5].served,
    u_inv_wait_down.g_kind[4].served, u_inv_wait_down.g_kind[3].served,
    u_inv_wait_down.g_kind[2].served, u_inv_wait_down.g_kind[1].served,
    u_inv_wait_down.g_kind[0].served}),
  .follows());
bind D2DAdapterView remote_answer_inv u_inv_remote_answer (
  .clk, .rst(u_fv.rst_checks), .rdi_up(u_fv.rdi_up),
  .inband_pres(rdi_plInbandPres), .rx_good_q(u_inv.rx_good_q),
  .rx_packet_q(u_inv.rx_packet_q), .tx_done_q(u_inv.tx_done_q),
  .tx_packet_q(u_inv.tx_packet_q), .in_buffer(u_inv_messages.buffer_kind),
  .queued(u_inv_messages.queued), .in_out(u_inv_messages.out_kind),
  .received(u_inv.req_received), .sent(u_inv.rsp_sent),
  .left(u_inv.rsp_left),
  .refusal_owed(dut.linkManager.responder.owePmNak),
  .request_open(u_fv.u_remote.request_open),
  .request_answer(u_fv.u_remote.request_answer),
  .is_open({u_fv.u_handshake.g_answer[1].open != '0,
            u_fv.u_handshake.g_answer[3].open != '0,
            u_fv.u_handshake.g_answer[2].open != '0,
            u_fv.u_handshake.g_answer[0].open != '0}),
  .is_late({u_fv.u_handshake.g_answer[1].late != '0,
            u_fv.u_handshake.g_answer[3].late != '0,
            u_fv.u_handshake.g_answer[2].late != '0,
            u_fv.u_handshake.g_answer[0].late != '0}));

// The six messages that need a reason, each with its window
bind D2DAdapterView wake_low_inv u_inv_wake_low (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_no_credit), .owes(u_inv_link.owes != '0),
  .queued(u_inv_messages.count != '0), .out_busy(u_inv_messages.out_busy),
  .rdi_up(u_fv.rdi_up), .wake_req(rdi_lpWakeReq), .wake_ack(rdi_plWakeAck));
bind D2DAdapterView message_window_inv u_inv_window_request (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[0] || u_inv_messages.queued[0]),
  .goes(u_inv_messages.out_kind[0]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[0]),
  .owed_for(u_inv_wait_down.g_kind[0].owed_for),
  .stands(u_fv.u_handshake.active_asked),
  .late(u_fv.u_handshake.u_asked_lately.left != '0),
  .left(u_fv.u_handshake.u_asked_lately.left));
bind D2DAdapterView message_window_inv u_inv_window_active (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[5] || u_inv_messages.queued[5]),
  .goes(u_inv_messages.out_kind[5]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[5]),
  .owed_for(u_inv_wait_down.g_kind[5].owed_for),
  .stands(u_fv.u_handshake.g_answer[0].open != '0),
  .late(u_fv.u_handshake.g_answer[0].late != '0),
  .left(u_fv.u_handshake.g_answer[0].u_late.left));
bind D2DAdapterView message_window_inv u_inv_window_linkreset (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[6] || u_inv_messages.queued[6]),
  .goes(u_inv_messages.out_kind[6]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[6]),
  .owed_for(u_inv_wait_down.g_kind[6].owed_for),
  .stands(u_fv.u_handshake.g_answer[2].open != '0),
  .late(u_fv.u_handshake.g_answer[2].late != '0),
  .left(u_fv.u_handshake.g_answer[2].u_late.left));
bind D2DAdapterView message_window_inv u_inv_window_disabled (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[7] || u_inv_messages.queued[7]),
  .goes(u_inv_messages.out_kind[7]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[7]),
  .owed_for(u_inv_wait_down.g_kind[7].owed_for),
  .stands(u_fv.u_handshake.g_answer[3].open != '0),
  .late(u_fv.u_handshake.g_answer[3].late != '0),
  .left(u_fv.u_handshake.g_answer[3].u_late.left));
bind D2DAdapterView message_window_inv u_inv_window_refusal (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[11] || u_inv_messages.queued[11]),
  .goes(u_inv_messages.out_kind[11]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[11]),
  .owed_for(u_inv_wait_down.g_kind[11].owed_for),
  .stands(u_fv.u_handshake.g_answer[1].open != '0),
  .late(u_fv.u_handshake.g_answer[1].late != '0),
  .left(u_fv.u_handshake.g_answer[1].u_late.left));
bind D2DAdapterView message_window_inv u_inv_window_parity (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[12] || u_inv_messages.queued[12]),
  .goes(u_inv_messages.out_kind[12]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[12]),
  .owed_for(u_inv_wait_down.g_kind[12].owed_for),
  .stands(u_fv.u_handshake.parity_open),
  .late(u_fv.u_handshake.u_parity_late.left != '0),
  .left(u_fv.u_handshake.u_parity_late.left));
bind D2DAdapterView message_window_inv #(.WINDOW(48)) u_inv_window_rdi_request (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[0] || u_inv_messages.queued[0]),
  .goes(u_inv_messages.out_kind[0]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[0]),
  .owed_for(u_inv_wait_down.g_kind[0].owed_for),
  .stands(u_fv.rdi_active), .late(u_fv.u_rdi_lately.left != '0), .left(u_fv.u_rdi_lately.left));
bind D2DAdapterView message_window_inv #(.WINDOW(48)) u_inv_window_rdi_response (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[5] || u_inv_messages.queued[5]),
  .goes(u_inv_messages.out_kind[5]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[5]),
  .owed_for(u_inv_wait_down.g_kind[5].owed_for),
  .stands(u_fv.rdi_active), .late(u_fv.u_rdi_lately.left != '0), .left(u_fv.u_rdi_lately.left));
bind D2DAdapterView message_window_inv #(.WINDOW(48)) u_inv_window_rdi_caps (
  .clk, .rst(u_fv.rst_checks), .inband_pres(rdi_plInbandPres),
  .no_credit(u_fv.tx_held_up), .asleep(!rdi_lpWakeReq),
  .low_for(u_inv_wake_low.low_for),
  .waits(u_inv_messages.buffer_kind[8] || u_inv_messages.queued[8]),
  .goes(u_inv_messages.out_kind[8]), .beat(u_inv_messages.out_beat),
  .owes(u_inv_link.owes[8]),
  .owed_for(u_inv_wait_down.g_kind[8].owed_for),
  .stands(u_fv.rdi_active), .late(u_fv.u_rdi_lately.left != '0), .left(u_fv.u_rdi_lately.left));

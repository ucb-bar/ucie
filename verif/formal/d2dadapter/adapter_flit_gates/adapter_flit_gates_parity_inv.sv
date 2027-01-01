// Proof helpers that relate the parity negotiation to RDI and the parameter
// exchange. The mainband takes any time to follow.

module adapter_flit_gates_parity_inv
  import spec_fdi_pkg::*;
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [2:0] exchange,
  input logic has_flits,
  input logic link_gone,
  input logic link_over,
  input logic was_over,
  input logic [3:0] state,
  input logic [3:0] state_q,
  input logic reset_seen,
  input logic link_ending,
  input logic [3:0] rdi,
  input logic [3:0] rdi_q,
  input logic [3:0] rdi_req,
  input logic active_asked,

  // Clocks since RDI entered Retrain
  input logic [2:0] cycles_in_retrain,

  // On a request for LinkReset or Disabled RDI may leave Retrain at once
  input logic down_seen,
  input logic follows,
  input logic remote_keeps,
  input logic tx_on,
  input logic rx_on,
  input logic asked,
  input logic left,
  input logic decided,
  input logic released,
  input logic pres,

  // Clocks since `pl_inband_pres` fell
  input int pres_low,
  input logic cap_received,

  // Link of the remote has ended, delayed as far as its messages show
  input logic remote_gone,

  // State of the local Rsp.Active
  input logic rsp_active_sent,
  input logic rsp_active_left,
  input logic rsp_active_stale,
  input logic rsp_active_waits,

  // Buffer ahead of the queues. `answers_queued` marks the entries of the
  // first queue that hold an Rsp.Active.
  input logic first_valid,
  input logic [63:0] first_packet,

  // Messages of the registers, a request and a completion
  input logic [1:0] registers_send,
  input logic [1:0][4:0] registers_opcode,
  input logic [31:0] answers_queued,
  input logic rdi_back,

  // Packet that leaves on RDI with its beat, and the last two registers
  // behind it
  input logic leaves,
  input logic [1:0] leaves_beat,
  input logic [1:0] leaves_last,
  input logic [63:0] leaves_packet,
  input logic left_new,
  input logic [63:0] left_new_packet,
  input logic left_old,
  input logic [63:0] left_old_packet,
  input logic closes,
  input logic rx_req,
  input logic rx_sts,
  input logic rx_closing,
  input logic rx_flushes
);

  // Last two states of the exchange
  wire known = exchange >= 3'd3;
  wire down = state inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR};
  wire up = known && !down && !link_ending;
  wire i_up = !(up && rdi == STS_ACTIVE && rdi_q == STS_ACTIVE) || follows ||
    !remote_keeps || link_gone;
  wire i_asks = !(rdi == STS_RETRAIN && rdi_q == STS_RETRAIN &&
    (rdi_req == REQ_ACTIVE || active_asked)) || released || !up;
  wire i_flits = !(tx_on || rx_on || asked || left) || has_flits ||
    link_over;

  // Local parity request is answered before Active is requested from RDI
  wire i_released = !released || decided;

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // `pl_inband_pres` stays high until a Link with a finished exchange ends
  wire rdi_up = rdi inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN};
  wire i_heard = !(remote_gone && pres && !(rdi inside
    {STS_LINKRESET, STS_DISABLED, STS_LINKERROR})) || !cap_received;
  wire i_there = !(up && link_gone && rdi_up && pres);

  // State of an ended Link is cleared only after RDI was down
  wire i_was_over = !(link_gone && pres) || link_over || was_over;

  assert_flit_gates_inv_parity_there: assert property (
      i_heard && i_there && i_was_over
  );

  // Rsp.Active that is overtaken by a Retrain can still leave if it was in
  // flight. After that it is dropped.
  function automatic logic is_answer(input logic [63:0] packet);
    return is_msg(packet_t'(128'(packet)), CODE_ADAPTER0_RSP, SUB_ACTIVE);
  endfunction
  logic was_too_old;
  wire too_old = was_too_old || rdi == STS_ACTIVE;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_too_old <= 1'b0;
    else was_too_old <= rsp_active_stale && too_old;
  end
  wire goes = leaves && is_answer(leaves_packet);
  wire goes_new = left_new && is_answer(left_new_packet);
  wire goes_old = left_old && is_answer(left_old_packet);
  wire i_goes = !goes || leaves_last == 2'd1 && leaves_beat <= 2'd1;
  wire i_stale = !rsp_active_stale || !(goes || goes_new || goes_old) ||
    down && !reset_seen || link_gone && !rdi_up ||
    rdi != STS_ACTIVE && !was_too_old &&
    (rdi != STS_RETRAIN || cycles_in_retrain <= (goes_old ? 3'd4 :
      goes_new ? 3'd3 : 3'(leaves_beat) + 3'd1));

  // Down state is requested from RDI only once FDI is in one, and FDI stays
  // there until RDI was down
  wire i_asks_down = !(rdi_req inside {REQ_LINKRESET, REQ_DISABLED}) &&
    !down_seen || down && !reset_seen ||
    rdi inside {STS_RESET, STS_LINKRESET, STS_DISABLED, STS_LINKERROR};

  assert_flit_gates_inv_parity_asks_down: assert property (i_asks_down);

  assert_flit_gates_inv_parity_stale: assert property (i_goes && i_stale);

  // Local Rsp.Active keeps the receive gate open until FDI was in Active.
  // The exception is the time in which the gate shuts in a Retrain, which ends
  // before Active is requested from RDI.
  wire answered =
    rsp_active_left || rsp_active_sent && !(rsp_active_stale && too_old);
  wire counts = state == STS_RESET || state == STS_RETRAIN && rdi_back;
  wire i_opened = !(answered && counts && !link_gone && !closes) ||
    known && rx_req && rx_sts && !rx_closing;
  wire i_no_flush = !(rdi == STS_RETRAIN && rdi_q == STS_RETRAIN &&
    (rdi_req == REQ_ACTIVE || active_asked)) || !rx_flushes;

  // Answer belongs to the current Link, and none is sent once LinkError has
  // shut the receive gate
  wire i_our_link = (!rsp_active_left || rsp_active_sent) &&
    (!rsp_active_sent || rdi_q inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN} &&
     !(state == STS_LINKERROR && reset_seen)) &&
    !(state == STS_LINKERROR && state_q == STS_LINKERROR && rx_req &&
      !rx_closing);

  // Answer waits or has left, and an answer that waits in a Retrain is
  // overtaken
  wire i_waits = !(rsp_active_waits && rsp_active_left) &&
    (!rsp_active_sent || rsp_active_waits || rsp_active_left || link_gone) &&
    (!rsp_active_waits || rsp_active_stale || rdi_q != STS_RETRAIN ||
     !(rdi inside {STS_ACTIVE, STS_RETRAIN})) &&
    (rsp_active_waits || !rsp_active_stale) &&
    (!rsp_active_waits || rdi_q != STS_RESET && (rdi != STS_RESET || !pres));

  // Answer is in one place only, in the queue or behind it
  wire enters = first_valid && is_answer(first_packet);
  wire i_registers =
    (!registers_send[1] || registers_opcode[1] != OP_MESSAGE) &&
    (!registers_send[0] || registers_opcode[0] != OP_MESSAGE);

  // Answer is addressed to the remote and not to FDI
  wire i_first = !enters || first_packet[58];
  wire i_once = i_registers && i_first &&
    $onehot0({enters, answers_queued, goes, goes_new, goes_old}) &&
    (answers_queued == '0 && !enters || rsp_active_waits) &&
    (!(goes || goes_new || goes_old) || rsp_active_waits ||
     (pres ? rdi inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR} :
      pres_low <= (goes_old ? 5 : goes_new ? 4 : int'(leaves_beat) + 2)));

  assert_flit_gates_inv_parity_once: assert property (i_once);

  // `rdi_back` is set once RDI was Active after FDI was
  wire was_up = rdi_q inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN};
  wire i_back = rdi_back || (state != STS_RESET || !was_up) &&
    (is_active(state) || is_active(state_q) || rdi_q != STS_ACTIVE) &&
    !(state == STS_LINKERROR && reset_seen && was_up);

  assert_flit_gates_inv_parity_waits: assert property (i_waits && i_back);

  assert_flit_gates_inv_parity_local_link: assert property (i_our_link);

  assert_flit_gates_inv_parity_opened: assert property (i_opened);

  assert_flit_gates_inv_parity_no_flush: assert property (i_no_flush);

  assert_flit_gates_inv_parity_up: assert property (i_up);

  assert_flit_gates_inv_parity_asks: assert property (i_asks);

  assert_flit_gates_inv_parity_flits: assert property (i_flits);

  assert_flit_gates_inv_parity_released: assert property (i_released);

endmodule

// Proof helper for one queue of the sideband. Only the first queue holds
// messages.
module adapter_flit_gates_sideband_queue_inv
  import sideband_packet_pkg::*;
#(
  parameter int DEPTH = 32,
  parameter bit HAS_MESSAGES = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic [$clog2(DEPTH)-1:0] enq,
  input logic [$clog2(DEPTH)-1:0] deq,
  input logic maybe_full,
  input logic [127:0] mem [DEPTH]
);

  localparam int WIDTH = $clog2(DEPTH);
  wire [DEPTH-1:0] is_ok, answers;
  for (genvar i = 0; i < DEPTH; i++) begin : g_entry
    wire holds = enq == deq ? maybe_full :
      WIDTH'(WIDTH'(i) - deq) < WIDTH'(enq - deq);
    assign is_ok[i] = !holds || HAS_MESSAGES ||
      !(opcode(packet_t'(mem[i])) inside {OP_MESSAGE, OP_MESSAGE_64});
    assign answers[i] = holds &&
      is_msg(packet_t'(mem[i]), CODE_ADAPTER0_RSP, SUB_ACTIVE);
  end
  wire i_queue = &is_ok;

  assert_flit_gates_inv_sideband_queue_empty: assert property (@(posedge clk) disable iff (rst)
    i_queue);

endmodule

`define BIND_QUEUE(K) \
bind D2DAdapterView adapter_flit_gates_sideband_queue_inv #(.HAS_MESSAGES(K == 0)) \
  u_queue_``K``_inv ( \
  .clk, .rst(dom_rst), \
  .enq(`QUEUES.txQueues_``K``.enq_ptr_value), \
  .deq(`QUEUES.txQueues_``K``.deq_ptr_value), \
  .maybe_full(`QUEUES.txQueues_``K``.maybe_full), \
  .mem(`QUEUES.txQueues_``K``.ram_ext.Memory));
`define QUEUES dut.d2dSideband.sidebandChannel.rdiIntfNode
`BIND_QUEUE(0)
`BIND_QUEUE(1)
`BIND_QUEUE(2)
`BIND_QUEUE(3)
`undef BIND_QUEUE
`undef QUEUES

bind D2DAdapterView adapter_flit_gates_parity_inv u_parity_inv (
  .clk, .rst(dom_rst), .exchange(dut.linkManager.initSM.stateReg),
  .has_flits(dut.linkManager.parity.io_hasFlits),
  .link_gone(u_parity.link_gone),
  .link_over(dut.linkManager.parity.io_linkOver),
  .was_over(u_parity.was_over),
  .state(dut.linkManager.fsm.stateReg),
  .state_q(dut.linkManager.statePrev),
  .reset_seen(dut.linkManager.fsm.rdiResetSeenReg),
  .link_ending(dut.linkManager.linkEnding), .rdi(rdi_plStateSts),
  .rdi_q(dut.linkManager.rdiRequest.statusPrev), .rdi_req(rdi_lpStateReq),
  .active_asked(u_rdi_phy.active_req_after_nop_q), .follows(u_parity.follows),
  .remote_keeps(u_pins.remote_keeps),
  .tx_on(u_parity.tx_on), .rx_on(u_parity.rx_on),
  .asked(dut.linkManager.parity.asked),
  .left(dut.linkManager.parity.left),
  .decided(dut.linkManager.parity.decided),
  .released(dut.linkManager.parity.released),
  .pres(rdi_plInbandPres), .pres_low(int'(u_rdi_phy.inband_pres_low_cycles)),
  .cap_received(dut.linkManager.initSM.advCapRcvdFlag),
  .remote_gone(dut.linkManager.initSM.io_remoteDown),
  .rsp_active_sent(dut.linkManager.responder.rspActiveSent),
  .rsp_active_left(u_parity.rsp_active_left),
  .rsp_active_stale(dut.linkManager.responder.stale),
  .rsp_active_waits(dut.linkManager.responder.waiting),
  .first_valid(!dut.d2dSideband.sidebandChannel.layerInBuffer.bypassReg),
  .first_packet(64'(dut.d2dSideband.sidebandChannel.layerInBuffer.dataReg)),
  .registers_send({dut.d2dSideband.mailbox.requesterState == 2'd1,
                   dut.d2dSideband.mailbox.io_completion_valid}),
  .registers_opcode({dut.d2dSideband.mailbox.io_request_bits[4:0],
                     dut.d2dSideband.mailbox.io_completion_bits[4:0]}),
  .answers_queued(u_queue_0_inv.answers),
  .rdi_back(dut.linkManager.rdiBack), .cycles_in_retrain(u_rdi_phy.g_retrain_min.cycles_in_retrain),
  .down_seen(u_rdi_phy.g_retrain_min.down_seen || u_rdi_phy.down_wanted),
  .leaves(dut.d2dSideband.sidebandChannel.rdiIntfNode.serializer.inProgress),
  .leaves_beat(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.serializer.beatCounter),
  .leaves_last(dut.d2dSideband.sidebandChannel.rdiIntfNode.serializer.lastBeat),
  .leaves_packet(
    dut.d2dSideband.sidebandChannel.rdiIntfNode.io_txPacketLeft_bits_r),
  .left_new(dut.d2dSideband.io_sb_left_valid_r),
  .left_new_packet(dut.d2dSideband.io_sb_left_bits_r),
  .left_old(dut.d2dSideband.io_sb_left_valid_r_1),
  .left_old_packet(dut.d2dSideband.io_sb_left_bits_r_1),
  .closes(u_parity.closes),
  .rx_req(dut.linkManager.rxActive.reqReg), .rx_sts(fdi_lpRxActiveSts),
  .rx_closing(dut.linkManager.rxActive.closingReg),
  .rx_flushes(dut.rxFlushes));

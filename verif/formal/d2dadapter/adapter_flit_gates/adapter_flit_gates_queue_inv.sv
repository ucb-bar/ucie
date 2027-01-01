// Proof helpers for adapter_flit_gates_queue_props. They track the Adapter's
// own messages from the buffer to RDI.

module adapter_flit_gates_queue_inv
  import spec_fdi_pkg::*;
  import sideband_packet_pkg::*;
#(
  parameter int DEPTH = 32
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi,

  // State of the Adapter, and whether RDI was in Reset since the Adapter
  // entered LinkError
  input logic [3:0] fdi,
  input logic reset_seen,

  // Remote waits for the local answer on parity
  input logic owed,

  // LinkError is entered once the transmit side is shut
  input logic error_waits,
  input logic present,

  // Clocks since `present` fell
  input int pres_low,

  // `present` rose after RDI was last up
  input logic pres_new,
  input logic pres_q,
  input logic link_over,

  // Last clocks, with a bit set where `present` was low
  input logic [7:0] ended,
  input logic [3:0] queued,
  input logic [3:0] goes_in,

  // Flops of the design with the same meaning as `queued`
  input logic [3:0] waiting,

  // Messages of the registers, a request and a completion
  input logic [1:0] registers_send,
  input logic [1:0][4:0] registers_opcode,

  // Buffer ahead of the queue, and the queue
  input logic first_valid,
  input logic [127:0] first_packet,
  input logic [$clog2(DEPTH)-1:0] enq,
  input logic [$clog2(DEPTH)-1:0] deq,
  input logic maybe_full,
  input logic [127:0] mem[DEPTH],

  // Packet that leaves with its beat, and the two registers behind its last
  // beat
  input logic leaves,
  input logic [1:0] leaves_beat,
  input logic [1:0] last_beat,
  input logic [63:0] leaves_packet,
  input logic left_new,
  input logic [63:0] left_new_packet,
  input logic left_old,
  input logic [63:0] left_old_packet
);

  localparam int WIDTH = $clog2(DEPTH);
  localparam int REQ = 0, ACK = 1, NAK = 2, CAPS = 3, KINDS = 4;
  function automatic logic [KINDS-1:0] kind(input logic [127:0] p);
    kind[REQ] = is_msg(packet_t'(p), CODE_PARITY_REQ, 8'h00);
    kind[ACK] = is_msg(packet_t'(p), CODE_PARITY_RSP, SUB_PARITY_ACK);
    kind[NAK] = is_msg(packet_t'(p), CODE_PARITY_RSP, SUB_PARITY_NAK);
    kind[CAPS] = is_msg_64(packet_t'(p), CODE_ADV_CAP, SUB_CAP_ADAPTER);
  endfunction
  wire [KINDS-1:0] first = first_valid ? kind(first_packet) : '0;
  wire [KINDS-1:0] goes = leaves ? kind(128'(leaves_packet)) : '0;
  wire [KINDS-1:0] goes_new = left_new ? kind(128'(left_new_packet)) : '0;
  wire [KINDS-1:0] goes_old = left_old ? kind(128'(left_old_packet)) : '0;
  logic [KINDS-1:0][DEPTH-1:0] in_queue;
  for (genvar i = 0; i < DEPTH; i++) begin : g_entry
    wire holds = enq == deq ? maybe_full :
      WIDTH'(WIDTH'(i) - deq) < WIDTH'(enq - deq);
    wire [KINDS-1:0] is_kind = holds ? kind(mem[i]) : '0;
    for (genvar k = 0; k < KINDS; k++) begin : g_kind
      assign in_queue[k][i] = is_kind[k];
    end
  end

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [KINDS-1:0] is_once, waits, is_late, just_ended;
  for (genvar k = 0; k < KINDS; k++) begin : g_facts
    // Message is in one place only, and a message that waits is marked as
    // queued
    assign is_once[k] = $onehot0({first[k], in_queue[k], goes[k], goes_new[k],
                                  goes_old[k]});
    assign waits[k] = in_queue[k] == '0 && !first[k] || queued[k];

    // Message in flight as RDI went down has left before RDI comes up again
    assign is_late[k] = queued[k] ||
      !(goes[k] || goes_new[k] || goes_old[k]) ||
      (present ? rdi inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR} :
       pres_low <= (goes_old[k] ? 7 : goes_new[k] ? 6 : int'(leaves_beat) + 2));
    assign just_ended[k] = queued[k] || !present ||
      !(goes[k] || goes_new[k] || goes_old[k]) ||
      8'(ended << (goes_old[k] ? 1 : goes_new[k] ? 2 : 6 - int'(leaves_beat)))
        != '0;
  end

  assert_flit_gates_inv_queued_matches_waiting_flops: assert property (waiting == queued);
  wire [1:0] is_register;
  for (genvar i = 0; i < 2; i++) begin : g_registers
    assign is_register[i] = !registers_send[i] ||
      !(registers_opcode[i] inside {OP_MESSAGE, OP_MESSAGE_64});
  end

  assert_flit_gates_inv_registers_send_no_message: assert property (&is_register);

  // Messages are addressed to the remote and not to FDI
  assert_flit_gates_inv_first_message_goes_to_remote: assert property (
      first == '0 || first_packet[58]
  );

  // With 32 bits for each beat a message takes two beats, and a message with
  // data takes four
  assert_flit_gates_inv_message_beat_count: assert property (
      goes != '0 |->
      leaves_beat <= last_beat && last_beat == (goes[CAPS] ? 3 : 1)
  );

  assert_flit_gates_inv_new_presence_is_present: assert property (pres_new |-> pres_q);

  // Adapter leaves LinkError only after a Reset of RDI. `link_over`
  // therefore falls with RDI up only where RDI passes through Active before
  // that, and no message is queued in LinkError.
  assert_flit_gates_inv_error_waits_only_in_active: assert property (
      error_waits |-> fdi inside {STS_ACTIVE, STS_PMNAK}
  );

  assert_flit_gates_inv_no_parity_message_in_linkerror_after_reset: assert property (
      fdi == STS_LINKERROR && reset_seen &&
      rdi inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN} |->
      queued[NAK:REQ] == '0
  );

  assert_flit_gates_inv_no_answer_owed_after_reset: assert property (reset_seen |-> !owed);

  assert_flit_gates_inv_link_ends_only_with_rdi_down: assert property (
      ##1 $fell(link_over) |->
      !($past(rdi) inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN}) ||
      $past(fdi == STS_LINKERROR && reset_seen)
  );

  assert_flit_gates_inv_no_parity_message_while_link_over: assert property (
      ##1 link_over && $past(link_over) |-> goes_in[ACK:REQ] == '0
  );

  // No message of the last Link remains as `present` rises, and none is queued
  // before RDI is up
  assert_flit_gates_inv_no_parity_message_at_new_presence: assert property (
      link_over && (pres_new || present && !pres_q) |->
      queued[NAK:REQ] == '0
  );

  assert_flit_gates_inv_message_kind_in_one_place: assert property (&is_once);

  assert_flit_gates_inv_message_in_queue_is_queued: assert property (&waits);

  assert_flit_gates_inv_late_message_out_before_rdi_returns: assert property (&is_late);

  assert_flit_gates_inv_late_message_only_after_rdi_end: assert property (&just_ended);

  assert_flit_gates_inv_parity_message_on_its_way_is_queued: assert property (
      present && !link_over |->
      ((goes | goes_new | goes_old) & ~queued & 4'b0111) == '0
  );

endmodule

`define NODE dut.d2dSideband.sidebandChannel.rdiIntfNode
bind D2DAdapterView adapter_flit_gates_queue_inv u_queue_inv (
  .clk, .rst(dom_rst), .rdi(rdi_plStateSts),
  .fdi(dut.linkManager.fsm.stateReg),
  .reset_seen(dut.linkManager.fsm.rdiResetSeenReg),
  .owed(dut.linkManager.responder.parityReqPending),
  .error_waits(dut.linkManager.fsm.linkErrorWaits),
  .present(rdi_plInbandPres), .pres_low(int'(u_rdi_phy.inband_pres_low_cycles)),
  .pres_new(u_rdi_phy.inband_pres_is_new), .pres_q(u_rdi_phy.inband_pres_q),
  .link_over(dut.linkManager.parity.io_linkOver),
  .queued(u_queue.queued), .goes_in(u_queue.goes_in),
  .ended(u_queue.ended),
  .waiting({dut.linkManager.initSM.waiting,
    dut.linkManager.responder.waiting_7, dut.linkManager.responder.waiting_1,
    dut.linkManager.parity.waiting}),
  .registers_send(u_parity_inv.registers_send),
  .registers_opcode(u_parity_inv.registers_opcode),
  .first_valid(!dut.d2dSideband.sidebandChannel.layerInBuffer.bypassReg),
  .first_packet(dut.d2dSideband.sidebandChannel.layerInBuffer.dataReg),
  .enq(`NODE.txQueues_0.enq_ptr_value), .deq(`NODE.txQueues_0.deq_ptr_value),
  .maybe_full(`NODE.txQueues_0.maybe_full),
  .mem(`NODE.txQueues_0.ram_ext.Memory),
  .leaves(`NODE.serializer.inProgress),
  .leaves_beat(`NODE.serializer.beatCounter),
  .last_beat(`NODE.serializer.lastBeat),
  .leaves_packet(`NODE.io_txPacketLeft_bits_r),
  .left_new(dut.d2dSideband.io_sb_left_valid_r),
  .left_new_packet(dut.d2dSideband.io_sb_left_bits_r),
  .left_old(dut.d2dSideband.io_sb_left_valid_r_1),
  .left_old_packet(dut.d2dSideband.io_sb_left_bits_r_1));
`undef NODE

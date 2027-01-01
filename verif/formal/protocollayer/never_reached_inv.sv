// Values that the UVM runs of this block can never cover, as facts that fail
// once this changes. FDI permits some of them and this design never produces
// them, others are pairs of values that exclude each other. None of this is a
// rule of the spec. Internal names of the block are connected only in the bind.

module never_reached_inv
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic tx_clk,
  input logic tx_rst,
  input logic lp_irdy,
  input logic lp_valid,
  input logic pl_rx_active_req,
  input logic lp_rx_active_sts,
  input logic pl_clk_req,
  input logic lp_clk_ack,
  input logic lp_wake_req,
  input logic pl_stallreq,
  input logic lp_stallack,
  input logic [3:0] lp_state_req,
  input logic [3:0] pl_state_sts,

  // Requester of the wake handshake. The is_ names are its own decoding,
  // which the coverage report uses.
  input logic [1:0] wake_state,
  input logic wake_is_0,
  input logic wake_is_1,
  input logic wake_is_2,
  input logic wake_ack,
  input logic [2:0] clock_state,
  input logic [1:0] receiver_state,

  // Next state for each state of the three handshakes
  input logic [3:0][1:0] wake_next,
  input logic [7:0][2:0] clock_next,
  input logic [3:0][1:0] receiver_next,

  // Packets received on the config path, counted in words
  input logic [1:0] packet_word,
  input logic [1:0] packet_last_word,
  input logic packet_in_progress,

  input logic pl_inband_pres,
  input logic pl_protocol_vld,
  input logic reset_without_link,
  input logic reset_with_protocol,

  input logic want_active,
  input logic active_legal,
  input logic active_column,
  input logic format_known,
  input logic [3:0] format
);

  default clocking cb @(posedge clk); endclocking
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end
  default disable iff (rst || rst_q);

  // Generator renumbers its names when nearby logic changes. The facts
  // below would then refer to another signal, and these assertions fail.
  assert_wake_decoding: assert property (
      {wake_is_2, wake_is_1, wake_is_0} ==
        {wake_state == 2'd2, wake_state == 2'd1, wake_state == 2'd0}
  );

  assert_link_decoding: assert property (
      {reset_with_protocol, reset_without_link} ==
        {pl_state_sts == STS_RESET && pl_inband_pres && pl_protocol_vld,
         pl_state_sts == STS_RESET && !pl_inband_pres}
  );

  // Time until an answer. FDI has no limit for the first two.
  assert_never_receiver_opens_late: assert property (
      pl_rx_active_req [*3] |-> lp_rx_active_sts
  );

  assert_never_clock_answer_late: assert property (
      pl_clk_req [*3] |-> lp_clk_ack
  );

  assert_never_stall_answer_next: assert property (
      $rose(pl_stallreq) |=> !$rose(lp_stallack)
  );

  assert_never_ready_alone: assert property (
      @(posedge tx_clk) disable iff (tx_rst) lp_irdy |-> lp_valid
  );
  if (SEPARATE == 0) begin : g_one_clock
    assert_never_ready_in_reset: assert property (
        pl_state_sts == STS_RESET |-> !lp_irdy
    );
  end

  // First cycle still shows the earlier request, and LinkError lasts much
  // longer than that
  assert_never_other_request_in_linkerror: assert property (
      pl_state_sts == STS_LINKERROR [*2] |->
        lp_state_req inside {REQ_NOP, REQ_ACTIVE}
  );

  // State 3 would release the wake request
  assert_never_wake_state_3: assert property (wake_state != 2'd3);

  assert_never_wake_let_go: assert property (lp_wake_req |=> lp_wake_req);

  // Decodings of one state that exclude each other
  assert_never_wake_low_and_2: assert property (
      !((wake_is_0 || wake_is_1) && wake_is_2)
  );

  assert_never_wake_0_and_above: assert property (
      !(wake_is_0 && (wake_is_1 || wake_is_2))
  );

  assert_never_wake_2_and_3: assert property (
      !(wake_is_2 && wake_state == 2'd3 && !wake_ack)
  );

  assert_never_clock_low_and_high: assert property (
      !(clock_state inside {3'd0, 3'd1} && clock_state inside {3'd2, 3'd3})
  );

  assert_never_receiver_low_and_2: assert property (
      !(receiver_state inside {2'd0, 2'd1} && receiver_state == 2'd2)
  );

  // Entries of the three tables that have a fixed value
  assert_never_wake_table_moves: assert property (wake_next[0] == 2'd1);

  assert_never_clock_table_moves: assert property (
      clock_next[2] == 3'd3 && clock_next[4] == 3'd0 &&
      !clock_next[1][2] && !clock_next[1][0]
  );

  assert_never_receiver_table_moves: assert property (
      !receiver_next[1][0] && !receiver_next[3][0]
  );

  // Packet has two or four words. Counted from 0, the last one is odd.
  assert_never_even_last_word: assert property (packet_last_word[0]);

  assert_never_word_outside_packet: assert property (
      packet_word != 0 |-> packet_in_progress
  );

  assert_never_with_and_without_link: assert property (
      !(reset_without_link && reset_with_protocol)
  );

  // Only L1, L2 and unused codes are in neither list of states
  assert_never_other_state: assert property (active_legal || active_column);

  assert_never_wanted_in_other_state: assert property (
      !(want_active && !active_legal && !active_column)
  );
`ifndef HAS_FLIT_FORMATS
  assert_never_other_format: assert property (
      !(active_column && format_known && format != FORMAT_RAW)
  );
`endif

endmodule

bind ProtocolLayerView never_reached_inv u_never (
  .clk, .rst(dom_rst),

  // Checker selects the right clock and reset in either build
  .tx_clk(u_fv.tx_clk), .tx_rst(u_fv.tx_rst),
  .lp_irdy(fdi_lpIrdy), .lp_valid(fdi_lpValid),
  .pl_rx_active_req(fdi_plRxActiveReq), .lp_rx_active_sts(fdi_lpRxActiveSts),
  .pl_clk_req(fdi_plClkReq), .lp_clk_ack(fdi_lpClkAck),
  .lp_wake_req(fdi_lpWakeReq), .pl_stallreq(fdi_plStallReq),
  .lp_stallack(fdi_lpStallAck), .lp_state_req(fdi_lpStateReq),
  .pl_state_sts(fdi_plStateSts),
  .wake_state(dut.stateController.wakeHandshake.currentState),
  .wake_is_0(dut.stateController.wakeHandshake._GEN),
  .wake_is_1(dut.stateController.wakeHandshake._GEN_0),
  .wake_is_2(dut.stateController.wakeHandshake._GEN_1),
  .wake_ack(dut.stateController.wakeHandshake.io_ack),
  .clock_state(dut.stateController.clkHandshake.currentState),
  .receiver_state(dut.stateController.rxActive.currentState),
  .wake_next(dut.stateController.wakeHandshake._GEN_2),
  .clock_next(dut.stateController.clkHandshake._GEN),
  .receiver_next(dut.stateController.rxActive._GEN_0),
  .packet_word(dut.sidebandChannel.fdiIntfNode.deserializer.beatCounter),
  .packet_last_word(dut.sidebandChannel.fdiIntfNode.deserializer.lastBeat),
  .packet_in_progress(dut.sidebandChannel.fdiIntfNode.deserializer.inProgress),
  .pl_inband_pres(fdi_plInbandPres), .pl_protocol_vld(fdi_plProtocolVld),
  .reset_without_link(dut.stateController._GEN_0),
  .reset_with_protocol(dut.stateController._GEN_1),
  .want_active(dut.stateController.stateRequest.wantActive),
  .active_legal(dut.stateController.stateRequest.activeLegal),
  .active_column(dut.stateController.stateRequest.inActiveColumn),
  .format_known(dut.stateController.stateRequest.io_negotiatedValid),
  .format(dut.stateController.stateRequest.io_negotiatedFlitFormat));

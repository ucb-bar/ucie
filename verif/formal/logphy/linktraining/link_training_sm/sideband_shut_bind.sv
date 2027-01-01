// Rules for the time in which the sideband carries packets but accepts no new
// one. A packet of the Adapter that waits then must keep its credit until this
// time ends.
module sideband_shut_props (
  input logic clk,
  input logic rst,
  input logic packet_mode,
  input logic frozen,
  input logic all_sent,

  // High in TRAINERROR once the LTSM no longer waits for RDI
  input logic te_free,
  input logic in_linkerror,
  input logic force_linkerror,

  // High while the TRAINERROR request of the remote die has no local response
  input logic remote_asks,
  input logic in_te,
  input logic rdi_up,
  input logic offers,
  input logic takes,
  input logic in_reset,
  input logic sideband_reset,

  // High while the minimum time in RESET is set to 1024 cycles or more
  input logic min_is_long
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire shut = frozen && packet_mode;

  // Channel eventually sends everything while it is frozen, as
  // `assert_sideband_channel_all_eventually_sent_when_frozen` proves. This
  // depends only on the local serializer and not on the remote die.
  assume_sideband_shut_channel_drains: assume property (
      frozen |-> s_eventually (all_sent || !frozen)
  );

  assert_sideband_shut_open_in_link_error: assert property (in_linkerror |-> !shut);

  assert_sideband_shut_only_in_free_train_error: assert property (shut |-> te_free);

  assert_sideband_shut_raw_mode_after_all_sent: assert property (
      shut && all_sent |=> !packet_mode
  );

  assert_sideband_shut_ends_eventually: assert property (shut |-> s_eventually !shut);

  // Channel eventually accepts what the training logic offers, as
  // `assert_sideband_channel_ltsm_word_eventually_accepted` proves. This also
  // depends only on the local side.
  assume_sideband_shut_channel_takes: assume property (
      offers |-> s_eventually (takes || !offers)
  );

  // Sideband may open again for the answer to a late request of the remote
  // die. It still reaches RESET, unless RDI enters LinkError again. The proof
  // has these steps:
  // - Answer is eventually sent, and one answer is enough
  // - Closed time begins once nothing else is left to wait for
  // - Closed time lasts until RESET
  assert_sideband_shut_remote_req_answered: assert property (in_te && packet_mode && remote_asks |->
    s_eventually (!remote_asks || !packet_mode));
  logic answered;
  always_ff @(posedge clk) begin
    if (rst || !in_te) answered <= 1'b0;
    else answered <= answered || remote_asks;
  end

  assert_sideband_shut_one_answer_enough: assert property (
      in_te && packet_mode && answered && !remote_asks |=>
        !remote_asks || !packet_mode
  );

  assert_sideband_shut_in_train_error_until_raw: assert property (
      in_te && packet_mode |=> in_te || !packet_mode
  );

  assert_sideband_shut_closes_without_req: assert property (in_te && packet_mode && !remote_asks |->
    frozen || force_linkerror || in_linkerror || rdi_up);

  assert_sideband_shut_rdi_stays_down: assert property (shut |=>
    !rdi_up || force_linkerror || in_linkerror || !packet_mode);

  assert_sideband_shut_reaches_raw_mode: assert property (shut |->
    s_eventually (!packet_mode || force_linkerror || in_linkerror));

  assert_sideband_shut_reopens_only_for_cause: assert property (shut ##1 !shut && packet_mode |->
    force_linkerror || in_linkerror || remote_asks);

  cover_sideband_shut_then_raw_mode: cover property (shut ##1 !packet_mode);

  cover_sideband_shut_after_link_error: cover property (
      in_linkerror && te_free == 1'b0 && packet_mode ##[1:$] shut
  );

  // RAW mode lasts for the whole RESET, so at least 1024 cycles, before packets
  // are accepted again. The sideband channel relies on that
  // (`assume_sideband_channel_min_raw_mode_time`) and counts in the same way.
  // The time until the next RESET has no such limit, as RDI can return the LTSM
  // there at any time.
  localparam int RAW_LASTS = 1024;
  logic [10:0] raw_cycles, reset_cycles;
  logic packet_mode_q, was_in_reset, min_was_long;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      raw_cycles <= '0;
      reset_cycles <= '0;
      packet_mode_q <= 1'b0;
      was_in_reset <= 1'b0;
      min_was_long <= 1'b1;
    end else begin
      if (packet_mode || sideband_reset) raw_cycles <= '0;
      else if (raw_cycles != 11'(RAW_LASTS)) raw_cycles <= raw_cycles + 11'd1;
      if (!in_reset) reset_cycles <= '0;
      else if (reset_cycles != 11'(RAW_LASTS)) begin
        reset_cycles <= reset_cycles + 11'd1;
      end
      packet_mode_q <= packet_mode;
      was_in_reset <= in_reset;
      min_was_long <= min_was_long && min_is_long;
    end
  end
  wire long_min = min_was_long && min_is_long;

  assert_sideband_shut_raw_for_whole_reset: assert property (
      in_reset |-> !packet_mode && raw_cycles + 11'd1 >= reset_cycles
  );

  assert_sideband_shut_reset_lasts_minimum: assert property (
      long_min && was_in_reset && !in_reset && !in_te |->
        reset_cycles == 11'(RAW_LASTS)
  );

  assert_sideband_shut_raw_long_after_reset: assert property (
      long_min && !in_reset && !in_te && !packet_mode |->
        raw_cycles == 11'(RAW_LASTS) ||
          was_in_reset && raw_cycles == 11'(RAW_LASTS - 1)
  );

  assert_sideband_shut_raw_lasts_minimum: assert property (
      long_min && !packet_mode_q && packet_mode |->
        raw_cycles == 11'(RAW_LASTS)
  );

  cover_sideband_shut_raw_lasts_minimum: cover property (
      long_min && !packet_mode_q && packet_mode
  );

endmodule

bind LinkTrainingSMView sideband_shut_props u_shut (
  .clk, .rst, .packet_mode(sbCtrlIo_rxTxMode),
  .frozen(sbCtrlIo_freezeAcceptingPackets),
  .all_sent(sbCtrlIo_allPacketsSent), .te_free(u_fv.te_handshake_complete),
  .in_linkerror(rdi_plStateSts == u_fv.STATUS_LINKERROR),
  .force_linkerror(forceRdiLinkError),
  .remote_asks(u_fv.te_remote && !u_fv.te_resp_done),
  .in_te(ltState == spec_ltsm_pkg::LT_TRAINERROR),
  .rdi_up(u_fv.is_link_up_status(rdi_plStateSts)),
  .offers(sbLaneIo_tx_valid), .takes(sbLaneIo_tx_valid && sbLaneIo_tx_ready),
  .in_reset(ltState == spec_ltsm_pkg::LT_RESET),
  .sideband_reset(sbCtrlIo_sbReset), .min_is_long(resetMin >= 24'd1024));

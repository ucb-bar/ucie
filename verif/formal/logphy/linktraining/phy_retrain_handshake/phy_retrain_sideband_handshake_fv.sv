// Checks the PHYRETRAIN retrain start handshake and the resolution of the
// retrain encodings of both dies, over any number of retrains between resets

module phy_retrain_sideband_handshake_fv (
  input logic clk,
  input logic rst,
  input logic active,
  input logic enter,
  input logic ending,
  input logic abort,
  input logic in_retrain,
  input logic busy,
  input logic repair_needed,
  input logic repair_available,
  input logic rx_valid,
  input logic [127:0] rx_data,
  input logic req_rx_ready,
  input logic resp_rx_ready,
  input logic req_tx_valid,
  input logic req_tx_ready,
  input logic [127:0] req_tx_data,
  input logic resp_tx_valid,
  input logic resp_tx_ready,
  input logic [127:0] resp_tx_data,
  input logic done,
  input logic [2:0] local_encoding,
  input logic resolved_valid,
  input logic [2:0] resolved_encoding,
  input logic remote_req_valid,
  input logic [2:0] remote_req_encoding
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  ////////////////////////////
  // Encodings and messages //
  ////////////////////////////
  // Retrain encodings, named for the state to which each retrain exits
  localparam logic [2:0] TXSELFCAL = 3'b001, SPEEDIDLE = 3'b010,
                         REPAIR = 3'b100;

  function automatic logic is_defined_encoding(logic [2:0] retrain_code);
    return retrain_code == TXSELFCAL || retrain_code == SPEEDIDLE ||
        retrain_code == REPAIR;
  endfunction

  function automatic logic [2:0] resolve_encoding(
      logic [2:0] local_code, logic [2:0] remote_code);
    if (local_code == SPEEDIDLE || remote_code == SPEEDIDLE) return SPEEDIDLE;
    if (local_code == REPAIR || remote_code == REPAIR) return REPAIR;
    return TXSELFCAL;
  endfunction

  // Local encoding that the Runtime Link Test Status register requires
  logic [2:0] expected_local_encoding;
  assign expected_local_encoding = !busy || !repair_needed ? TXSELFCAL :
                                   repair_available ? REPAIR : SPEEDIDLE;

  localparam logic [4:0] OPCODE_MSG_WITHOUT_DATA = 5'b10010;
  localparam logic [2:0] SRCID_PHY = 3'b010;
  localparam logic [2:0] DSTID_REMOTE_PHY = 3'b110;
  localparam logic [7:0] START_REQ_CODE = 8'hC5, START_RESP_CODE = 8'hCA;
  localparam logic [7:0] START_SUBCODE = 8'h01;

  function automatic logic is_msg(logic [127:0] packet_bits, logic [7:0] code);
    return packet_bits[4:0] == OPCODE_MSG_WITHOUT_DATA &&
        packet_bits[21:14] == code &&
           packet_bits[39:32] == START_SUBCODE;
  endfunction

  function automatic logic sent_msg(
      logic [127:0] packet_bits, logic [7:0] code, logic [2:0] retrain_code);
    return is_msg(packet_bits, code) && packet_bits[13:5] == '0 &&
        packet_bits[28:22] == '0 &&
           packet_bits[31:29] == SRCID_PHY &&
               packet_bits[55:40] == {13'b0, retrain_code} &&
           packet_bits[58:56] == DSTID_REMOTE_PHY && packet_bits[61:59] == '0;
  endfunction

  logic rx_start_req, rx_start_resp, req_accepted, resp_accepted;
  assign rx_start_req = rx_valid && (active || in_retrain) &&
                        is_msg(rx_data, START_REQ_CODE);
  assign rx_start_resp = rx_valid && in_retrain &&
      is_msg(rx_data, START_RESP_CODE);
  assign req_accepted = req_tx_valid && req_tx_ready;
  assign resp_accepted = resp_tx_valid && resp_tx_ready;

  // LTSM is offered no message with an undefined encoding
  assume_phy_retrain_handshake_only_defined_encodings: assume property (
      rx_valid && (is_msg(rx_data, START_REQ_CODE) ||
                   is_msg(rx_data, START_RESP_CODE)) |->
        is_defined_encoding(rx_data[42:40])
  );

  /////////////////////////////
  // Progress of the retrain //
  /////////////////////////////
  // PHYRETRAIN returns to ACTIVE only through MBTRAIN, so ACTIVE never follows
  // it directly
  logic in_retrain_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) in_retrain_q <= 1'b0;
    else in_retrain_q <= in_retrain;
  end

  logic req_sent, resp_received, remote_req_seen, resp_sent, abort_seen;
  logic [2:0] remote_req_seen_encoding;
  logic [1:0] cycles_since_remote_req;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      req_sent <= 1'b0;
      resp_received <= 1'b0;
      remote_req_seen <= 1'b0;
      resp_sent <= 1'b0;
      remote_req_seen_encoding <= '0;
      cycles_since_remote_req <= '0;
      abort_seen <= 1'b0;
    end else if (!in_retrain) begin
      req_sent <= 1'b0;
      resp_received <= 1'b0;
      resp_sent <= 1'b0;
      cycles_since_remote_req <= '0;

      // Remote die may send its req before the local die enters PHYRETRAIN,
      // and the req is kept
      if (in_retrain_q) remote_req_seen <= 1'b0;
      else if (rx_start_req && !remote_req_seen) begin
        remote_req_seen <= 1'b1;
        remote_req_seen_encoding <= rx_data[42:40];
      end
    end else begin
      if (req_accepted) req_sent <= 1'b1;
      if (resp_accepted) resp_sent <= 1'b1;
      if (rx_start_resp && req_sent && !resp_received) begin
        resp_received <= 1'b1;
      end
      if (rx_start_req && !remote_req_seen) begin
        remote_req_seen <= 1'b1;
        remote_req_seen_encoding <= rx_data[42:40];
      end
      if (remote_req_seen && cycles_since_remote_req != 2'd2) begin
        cycles_since_remote_req <= cycles_since_remote_req + 2'd1;
      end
      if (abort) abort_seen <= 1'b1;
    end
  end

  assume_phy_retrain_handshake_not_active_during_retrain: assume property (
      in_retrain || in_retrain_q |-> !active
  );

  // ACTIVE may also end in TRAINERROR, with or without a remote req. The module
  // stays in that state until RESET.
  logic active_lost;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) active_lost <= 1'b0;
    else if ($fell(active) && !in_retrain) active_lost <= 1'b1;
  end

  assume_phy_retrain_handshake_enter_starts_retrain: assume property (
      active && enter |=> in_retrain
  );

  logic [2:0] expected_resp_encoding;
  assign expected_resp_encoding = resolve_encoding(expected_local_encoding,
      remote_req_seen_encoding);

  /////////////////
  // Assumptions //
  /////////////////
  // The LTSM holds the local encoding from PHYRETRAIN entry regardless of
  // software writes, as link_training_sm proves
  // (`assert_link_training_retrain_encoding_held`). Holding the source fields
  // has the same effect in this module.
  assume_phy_retrain_handshake_test_status_held_in_retrain: assume property (
      in_retrain && !$rose(in_retrain) |->
      $stable({busy, repair_needed, repair_available})
  );

  // From TRAINERROR the LTSM passes through RESET, which resets the module, so
  // neither PHYRETRAIN nor ACTIVE returns before that
  assume_phy_retrain_handshake_no_reentry_after_abort: assume property (
      abort_seen || active_lost || $fell(active) && !in_retrain |->
          !enter && !active
  );

  // `ending` is high once the training has to end, and stays high until the
  // LTSM leaves PHYRETRAIN for TRAINERROR
  assume_phy_retrain_handshake_ending_held: assume property (
      ending && in_retrain |=> ending || !in_retrain
  );

  //////////////////////////
  // Requester assertions //
  //////////////////////////
  assert_phy_retrain_handshake_local_encoding_from_status: assert property (
      local_encoding == expected_local_encoding
  );

  assert_phy_retrain_handshake_req_well_formed: assert property (
      req_accepted |->
          sent_msg(req_tx_data, START_REQ_CODE, expected_local_encoding)
  );

  assert_phy_retrain_handshake_req_sent_once: assert property (
      req_accepted |-> !req_sent
  );

  assert_phy_retrain_handshake_req_offered_until_sent: assert property (
      in_retrain && !req_sent |-> req_tx_valid
  );

  // Req belongs to PHYRETRAIN, so none is sent in ACTIVE or TRAINERROR
  assert_phy_retrain_handshake_req_only_in_retrain: assert property (
      req_tx_valid |-> in_retrain
  );

  // Only a resp that follows the local req is accepted
  assert_phy_retrain_handshake_resp_claimed_after_req: assert property (
      req_rx_ready == (rx_start_resp && req_sent && !resp_received)
  );

  //////////////////////////
  // Responder assertions //
  //////////////////////////
  assert_phy_retrain_handshake_remote_req_recorded: assert property (
      in_retrain |-> remote_req_valid == remote_req_seen &&
                     (!remote_req_seen ||
                         remote_req_encoding == remote_req_seen_encoding)
  );

  assert_phy_retrain_handshake_first_req_claimed: assert property (
      resp_rx_ready == (rx_start_req && !remote_req_seen)
  );

  // Req is answered in PHYRETRAIN and not before
  assert_phy_retrain_handshake_resp_only_in_retrain: assert property (
      resp_tx_valid |-> in_retrain
  );

  assert_phy_retrain_handshake_encodings_resolved: assert property (
      resolved_valid && in_retrain |->
          resolved_encoding == expected_resp_encoding
  );

  assert_phy_retrain_handshake_resp_well_formed: assert property (
      resp_accepted |-> remote_req_seen && !resp_sent &&
        sent_msg(resp_tx_data, START_RESP_CODE, expected_resp_encoding)
  );

  assert_phy_retrain_handshake_resp_sent_once: assert property (
      resp_accepted |-> !resp_sent
  );

  // Resp is offered after the resolution has had one cycle to settle
  assert_phy_retrain_handshake_resp_offered_in_time: assert property (
      in_retrain && cycles_since_remote_req == 2'd2 && !resp_sent |->
          resp_tx_valid
  );

  /////////////////////
  // Exit assertions //
  /////////////////////
  // The module exits only after the local resp has been sent and the remote
  // resp received
  assert_phy_retrain_handshake_done_only_after_both_resps: assert property (
      done && in_retrain |-> resp_received && resp_sent
  );

  assert_phy_retrain_handshake_done_after_both_resps: assert property (
      in_retrain && resp_received && resp_sent |-> done
  );

  ////////////
  // Covers //
  ////////////
  cover_phy_retrain_handshake_exit_to_txselfcal: cover property (
      done && in_retrain && resolved_encoding == TXSELFCAL
  );

  cover_phy_retrain_handshake_exit_to_speedidle: cover property (
      done && in_retrain && resolved_encoding == SPEEDIDLE &&
      expected_local_encoding == REPAIR
  );

  cover_phy_retrain_handshake_exit_to_repair: cover property (
      done && in_retrain && resolved_encoding == REPAIR &&
      expected_local_encoding == TXSELFCAL
  );

  cover_phy_retrain_handshake_second_retrain: cover property (
      done && in_retrain ##[1:$] done && in_retrain
  );

  cover_phy_retrain_handshake_req_seen_before_local_req: cover property (
      remote_req_seen && !req_sent ##[1:$] done
  );

  cover_phy_retrain_handshake_remote_req_in_active: cover property (
      active && rx_start_req ##[1:$] in_retrain && done
  );

  // Remote req arrives in ACTIVE, and the LTSM then leaves ACTIVE for
  // TRAINERROR
  cover_phy_retrain_handshake_active_lost_after_remote_req: cover property (
      active_lost && remote_req_seen
  );

  cover_phy_retrain_handshake_waits_for_ending: cover property (
      in_retrain && ending && done ##5 in_retrain && ending && done
  );

  cover_phy_retrain_handshake_abort_mid_retrain: cover property (
      in_retrain && req_sent && abort
  );

endmodule

bind PhyRetrainView phy_retrain_sideband_handshake_fv u_fv (.*);

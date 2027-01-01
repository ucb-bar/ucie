// Checks Standard Package SBINIT word by word. The 8 ms timer of the LTSM is
// the free input `timeout`, which may end the state in any cycle.

module sb_init_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic timeout,
  input logic rx_valid,
  input logic [63:0] rx_data,
  input logic req_rx_ready,
  input logic resp_rx_ready,
  input logic req_tx_valid,
  input logic req_tx_ready,
  input logic [63:0] req_tx_data,
  input logic resp_tx_valid,
  input logic resp_tx_ready,
  input logic [63:0] resp_tx_data,
  input logic tx_word_starts,
  input logic tx_idle,
  input logic start,
  input logic in_sbinit,
  input logic done,
  input logic parity_error,
  input logic route_error
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  ////////////////////////
  // Words and messages //
  ////////////////////////
  // 64 UI of clock pattern, starting with 1 on D0
  localparam logic [63:0] CLOCK_PATTERN = {32{2'b01}};

  // Header fields of a message without data, and the srcid and dstid of a PHY
  // to PHY message
  localparam logic [4:0] OPCODE_MSG_WITHOUT_DATA = 5'b10010;
  localparam logic [2:0] SRCID_PHY = 3'b010;
  localparam logic [2:0] DSTID_REMOTE_PHY = 3'b110;

  localparam logic [7:0] OUT_OF_RESET_CODE = 8'h91,
      OUT_OF_RESET_SUBCODE = 8'h00;
  localparam logic [7:0] DONE_REQ_CODE = 8'h95, DONE_RESP_CODE = 8'h9A;
  localparam logic [7:0] DONE_SUBCODE = 8'h01;

  // Received message is identified by its opcode, MsgCode and MsgSubcode
  function automatic logic is_msg(
      logic [63:0] value, logic [7:0] code, logic [7:0] msg_subcode);
    return value[4:0] == OPCODE_MSG_WITHOUT_DATA && value[21:14] == code &&
        value[39:32] == msg_subcode;
  endfunction

  // Sent message must also have every other field correct, except CP and DP,
  // which the link node fills in. Only the MsgInfo bits in info_mask are
  // checked.
  function automatic logic sent_msg(
      logic [63:0] value, logic [7:0] code, logic [7:0] msg_subcode,
      logic [15:0] info_mask);
    return is_msg(value, code, msg_subcode) && value[13:5] == '0 &&
        value[28:22] == '0 &&
           value[31:29] == SRCID_PHY && (value[55:40] & info_mask) == '0 &&
           value[58:56] == DSTID_REMOTE_PHY && value[61:59] == '0;
  endfunction

  // CP is even parity over the header without DP, and DP is 0 without data. A
  // RAW word is only a header, so DP can be checked for messages without data.
  logic rx_control_parity_ok, rx_parity_ok;
  assign rx_control_parity_ok = rx_data[62] == ^rx_data[61:0];
  assign rx_parity_ok = rx_control_parity_ok && !rx_data[63];

  // Sender on the link is an Adapter, a PHY or a management port, and every
  // SBINIT message is for the remote PHY
  logic rx_route_ok, rx_packet_good;
  assign rx_route_ok = rx_data[31:29] inside {3'b001, 3'b010, 3'b011} &&
                       rx_data[58:56] == DSTID_REMOTE_PHY;
  assign rx_packet_good = rx_parity_ok && rx_route_ok;

  // Lanes stay routed in the cycle in which the timer expires
  logic rx_word, rx_pattern, rx_out_of_reset, rx_done_req, rx_done_resp;
  assign rx_word = rx_valid && in_sbinit;
  assign rx_pattern = rx_word && rx_data == CLOCK_PATTERN;
  assign rx_out_of_reset = rx_word &&
      is_msg(rx_data, OUT_OF_RESET_CODE, OUT_OF_RESET_SUBCODE);

  // MsgInfo other than 0000h is undefined for these two, so such a word is
  // not the message
  assign rx_done_req = rx_word && rx_data[55:40] == '0 &&
                       is_msg(rx_data, DONE_REQ_CODE, DONE_SUBCODE);
  assign rx_done_resp = rx_word && rx_data[55:40] == '0 &&
                        is_msg(rx_data, DONE_RESP_CODE, DONE_SUBCODE);

  cover_sb_init_done_req_with_undefined_msg_info: cover property (
      rx_word && rx_packet_good && rx_data[55:40] != '0 &&
      is_msg(rx_data, DONE_REQ_CODE, DONE_SUBCODE) ##[1:$] done
  );

  cover_sb_init_done_resp_with_undefined_msg_info: cover property (
      rx_word && rx_packet_good && rx_data[55:40] != '0 &&
      is_msg(rx_data, DONE_RESP_CODE, DONE_SUBCODE) ##[1:$] done
  );

  logic req_accepted, resp_accepted, tx_pattern, tx_out_of_reset, tx_done_req,
      tx_done_resp;
  assign req_accepted = req_tx_valid && req_tx_ready;
  assign resp_accepted = resp_tx_valid && resp_tx_ready;
  assign tx_pattern = req_accepted && req_tx_data == CLOCK_PATTERN;

  // Low four MsgInfo bits of Out of Reset are its Result field
  assign tx_out_of_reset = req_accepted &&
                           sent_msg(req_tx_data, OUT_OF_RESET_CODE,
                               OUT_OF_RESET_SUBCODE, 16'hFFF0);
  assign tx_done_req = req_accepted &&
                       sent_msg(req_tx_data, DONE_REQ_CODE, DONE_SUBCODE, '1);
  assign tx_done_resp = resp_accepted &&
                        sent_msg(resp_tx_data, DONE_RESP_CODE, DONE_SUBCODE,
                            '1);

  ///////////////////
  // Clock pattern //
  ///////////////////
  // Two consecutive pattern words are 128 UI of clock pattern
  logic [1:0] consecutive_pattern_words;
  logic detected, detected_q;
  assign detected = consecutive_pattern_words == 2'd2;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) consecutive_pattern_words <= '0;
    else if (rx_word && !detected) begin
      consecutive_pattern_words <= rx_pattern ?
          consecutive_pattern_words + 2'd1 : 2'd0;
    end
  end

  always_ff @(posedge clk or posedge rst) begin
    if (rst) detected_q <= 1'b0;
    else detected_q <= detected;
  end

  // Pattern is sent for 1 ms and then held low for 1 ms, until detection.
  // Words that are already queued are still sent, so the low period starts
  // after them.
  localparam int MS_COUNT_WIDTH = $clog2(ONE_MS + 1);
  logic [MS_COUNT_WIDTH-1:0] ms_cycle_count;
  logic on_period;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      ms_cycle_count <= '0;
      on_period <= 1'b1;
    end else if (!detected) begin
      if (!on_period && !tx_idle) begin
        ms_cycle_count <= '0;
      end else if (ms_cycle_count == MS_COUNT_WIDTH'(ONE_MS - 1)) begin
        ms_cycle_count <= '0;
        on_period <= !on_period;
      end else begin
        ms_cycle_count <= ms_cycle_count + 1'b1;
      end
    end
  end

  // Accepted words wait in queues until the link has sent the earlier ones.
  // words_queued counts all of them, patterns_queued the patterns, which are
  // sent first.
  logic [3:0] words_queued;
  logic [2:0] patterns_queued;
  logic pattern_starts_on_link;
  assign pattern_starts_on_link = tx_word_starts && patterns_queued != '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      words_queued <= '0;
      patterns_queued <= '0;
    end else begin
      words_queued <= words_queued + 4'(req_accepted) + 4'(resp_accepted) -
                      4'(tx_word_starts);
      patterns_queued <=
          patterns_queued + 3'(tx_pattern) - 3'(pattern_starts_on_link);
    end
  end

  // Patterns that started on the link after detection, and all that will start
  logic [2:0] patterns_on_link_after_detection, extra_patterns;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) patterns_on_link_after_detection <= '0;
    else if (detected && pattern_starts_on_link) begin
      patterns_on_link_after_detection <=
      patterns_on_link_after_detection + 3'd1;
    end
  end
  assign extra_patterns = detected ?
      patterns_on_link_after_detection + patterns_queued : 3'd0;

  ////////////////////////////////////
  // Out of Reset and done messages //
  ////////////////////////////////////
  // The Out of Reset step starts after the module has sent its four extra
  // iterations
  logic out_of_reset_phase, out_of_reset_sent, out_of_reset_seen_q,
      out_of_reset_seen, out_of_reset_done, out_of_reset_done_q;
  assign out_of_reset_seen = out_of_reset_seen_q ||
                             (out_of_reset_phase && rx_out_of_reset &&
                                 rx_packet_good);
  assign out_of_reset_done = out_of_reset_sent && out_of_reset_seen_q;

  logic done_req_sent, done_resp_received, done_req_received, done_resp_sent;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      out_of_reset_phase <= 1'b0;
      out_of_reset_done_q <= 1'b0;
      out_of_reset_sent <= 1'b0;
      out_of_reset_seen_q <= 1'b0;
      done_req_sent <= 1'b0;
      done_resp_received <= 1'b0;
      done_req_received <= 1'b0;
      done_resp_sent <= 1'b0;
    end else begin
      if (extra_patterns == 3'd4) out_of_reset_phase <= 1'b1;
      out_of_reset_done_q <= out_of_reset_done;
      if (tx_out_of_reset) out_of_reset_sent <= 1'b1;
      out_of_reset_seen_q <= out_of_reset_seen;
      if (tx_done_req) done_req_sent <= 1'b1;
      if (out_of_reset_done && rx_done_resp && rx_packet_good) begin
        done_resp_received <= 1'b1;
      end
      if (out_of_reset_done && rx_done_req && rx_packet_good) begin
        done_req_received <= 1'b1;
      end
      if (tx_done_resp) done_resp_sent <= 1'b1;
    end
  end

  /////////////////
  // Assumptions //
  /////////////////
  // Cycles since the first Out of Reset and the done req of the module,
  // saturating at 2
  logic [1:0] cycles_since_out_of_reset, cycles_since_done_req;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_out_of_reset <= '0;
      cycles_since_done_req <= '0;
    end else begin
      if (cycles_since_out_of_reset != 0 ?
          cycles_since_out_of_reset == 2'd1 : tx_out_of_reset) begin
        cycles_since_out_of_reset <= cycles_since_out_of_reset + 2'd1;
      end
      if (cycles_since_done_req != 0 ?
          cycles_since_done_req == 2'd1 : tx_done_req) begin
        cycles_since_done_req <= cycles_since_done_req + 2'd1;
      end
    end
  end

  // Remote die sends its done req only after receiving the Out of Reset of
  // the module, and its done resp to the done req of the module. Neither can
  // arrive in the next cycle, because a sideband message takes 64 UI to cross.
  assume_sb_init_remote_done_req_after_out_of_reset: assume property (
      rx_done_req |-> cycles_since_out_of_reset == 2'd2
  );

  assume_sb_init_remote_done_resp_after_done_req: assume property (
      rx_done_resp |-> cycles_since_done_req == 2'd2
  );

  // Link sends only words that the module has queued, at least one cycle
  // later. The queues may hold more than the four patterns.
  assume_sb_init_link_sends_only_queued_words: assume property (
      tx_word_starts |-> words_queued != '0
  );

  // Link is idle once nothing is queued and the last word and its low UI
  // have been sent (`assert_logical_phy_tx_idle_waits_for_channel`,
  // `assert_logical_phy_tx_idle_only_with_channel_idle`)
  assume_sb_init_idle_only_when_all_sent: assume property (
      tx_idle |-> words_queued == '0 && !tx_word_starts
  );

  ///////////////////////////////
  // Requester lane assertions //
  ///////////////////////////////
  // Until detection only the pattern is sent. Each send obligation allows the
  // cycle that the module takes to move to its next step.
  assert_sb_init_only_pattern_before_detection: assert property (
      req_accepted && !detected |-> tx_pattern
  );

  // Pattern is offered throughout each 1 ms on period. With four patterns
  // queued the link never runs out, and a fifth could exceed the four extra
  // iterations if detection happened in this cycle.
  assert_sb_init_search_on_sends_pattern: assert property (
      start && !detected && on_period && patterns_queued != 3'd4 |->
          req_tx_valid
  );

  // Held low for each 1 ms off period
  assert_sb_init_search_off_sends_nothing: assert property (
      !detected && !on_period |-> !req_tx_valid
  );

  // Link itself is low for the whole period before the next pattern
  logic [MS_COUNT_WIDTH-1:0] low_cycle_count;
  logic has_sent;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      low_cycle_count <= '0;
      has_sent <= 1'b0;
    end else begin
      low_cycle_count <= !tx_idle ? '0 : low_cycle_count == '1 ?
          '1 : low_cycle_count + 1'b1;
      has_sent <= has_sent || req_accepted;
    end
  end

  assert_sb_init_low_whole_off_period: assert property (
      has_sent && !detected && !$past(on_period) && req_tx_valid |->
        low_cycle_count >= MS_COUNT_WIDTH'(ONE_MS)
  );

  cover_sb_init_pattern_sent_again: cover property (
      has_sent && !detected && !$past(on_period) && tx_pattern
  );

  // After detection exactly four more patterns start on the link, including
  // those queued at that moment, whatever the queues hold
  assert_sb_init_at_most_four_extra_patterns: assert property (
      extra_patterns <= 3'd4
  );

  assert_sb_init_no_other_word_before_four_extra: assert property (
      tx_word_starts && !pattern_starts_on_link |->
          detected && patterns_on_link_after_detection == 3'd4
  );

  assert_sb_init_pattern_until_four_extra: assert property (
      req_accepted && detected && extra_patterns != 3'd4 |-> tx_pattern
  );

  assert_sb_init_extra_patterns_offered: assert property (
      start && detected_q && extra_patterns != 3'd4 |-> req_tx_valid
  );

  // Out of Reset is then repeated until it has been sent and the remote one has
  // been received. Each waits until the previous one has been sent, so no
  // further one is queued when the remote one arrives.
  assert_sb_init_out_of_reset_after_patterns: assert property (
      req_accepted && extra_patterns == 3'd4 && !out_of_reset_done |->
          tx_out_of_reset
  );

  assert_sb_init_out_of_reset_offered: assert property (
      start && out_of_reset_phase && !(out_of_reset_sent && out_of_reset_seen) &&
          tx_idle |->
        req_tx_valid
  );

  assert_sb_init_one_out_of_reset_queued: assert property (
      tx_out_of_reset |-> tx_idle
  );

  // Therefore at most four patterns or one Out of Reset are queued, followed by
  // the done req and the done resp
  assert_sb_init_at_most_four_words_queued: assert property (
      words_queued <= 4'd4
  );

  cover_sb_init_out_of_reset_repeated: cover property (
      tx_out_of_reset ##[1:$] tx_out_of_reset
  );

  // Standard Package sideband has one data lane and one clock lane, so a
  // completed detection means that CKSB sampled DATASB, Result 0001b
  assert_sb_init_out_of_reset_result: assert property (
      tx_out_of_reset |-> req_tx_data[43:40] == 4'b0001
  );

  // Finally one done req is sent, and nothing after it
  assert_sb_init_one_done_req_after_out_of_reset: assert property (
      req_accepted && out_of_reset_done |-> tx_done_req && !done_req_sent
  );

  assert_sb_init_done_req_offered: assert property (
      start && out_of_reset_done_q && !done_req_sent |-> req_tx_valid
  );

  ///////////////////////////////
  // Responder lane assertions //
  ///////////////////////////////
  // One done resp, only to a done req that arrived after the Out of Reset
  // exchange had completed
  assert_sb_init_one_done_resp_to_done_req: assert property (
      resp_accepted |-> tx_done_resp && done_req_received && !done_resp_sent
  );

  assert_sb_init_done_resp_offered: assert property (
      start && done_req_received && !done_resp_sent |-> resp_tx_valid
  );

  ////////////////////////////////
  // Exit and parity assertions //
  ////////////////////////////////
  // Exit once the done req and the done resp have both been sent and received
  assert_sb_init_done_only_after_both_exchanges: assert property (
      done && in_sbinit |->
          done_req_sent && done_resp_received && done_resp_sent
  );

  assert_sb_init_done_after_both_exchanges: assert property (
      in_sbinit && done_req_sent && done_resp_received && done_resp_sent |->
          done
  );

  // First packet of the remote die may follow its done resp after the
  // shortest gap, so the exit cannot wait once all three have been sent or
  // received
  assert_sb_init_done_at_once_after_last_resp: assert property (
      out_of_reset_done && rx_done_resp && rx_packet_good && done_req_sent &&
        done_resp_sent |=> done || !in_sbinit
  );

  assert_sb_init_done_at_once_after_own_resp: assert property (
      in_sbinit && done_req_sent && done_resp_received && tx_done_resp |=>
        done || !in_sbinit
  );

  // Word that no client claims is logged as unhandled. Before the done step
  // the module claims everything, and afterwards each message that a compliant
  // remote die can send.
  assert_sb_init_all_words_claimed_early: assert property (
      rx_valid && start && !out_of_reset_done |-> req_rx_ready
  );

  assert_sb_init_legal_messages_claimed: assert property (
      out_of_reset_done && rx_packet_good &&
      (rx_done_resp && !done_resp_received ||
       (rx_done_req || rx_out_of_reset) && !done_req_received)
      |-> req_rx_ready || resp_rx_ready
  );

  cover_sb_init_done_resp_claimed: cover property (
      out_of_reset_done && rx_packet_good && rx_done_resp && !done_resp_received
  );

  cover_sb_init_done_req_claimed: cover property (
      out_of_reset_done && rx_packet_good && rx_done_req && !done_req_received
  );

  cover_sb_init_out_of_reset_claimed: cover property (
      out_of_reset_done && rx_packet_good && rx_out_of_reset &&
          !done_req_received
  );

  // After the pattern is detected, every other word is a packet, and a corrupt
  // packet is a fatal error
  logic rx_packet, rx_is_msg_without_data;
  assign rx_packet = rx_word && detected && rx_data != CLOCK_PATTERN;
  assign rx_is_msg_without_data = rx_data[4:0] == OPCODE_MSG_WITHOUT_DATA;

  assert_sb_init_parity_error_flagged: assert property (
      rx_packet && (!rx_control_parity_ok ||
          rx_is_msg_without_data && rx_data[63])
      |-> parity_error
  );

  cover_sb_init_bad_control_parity: cover property (
      rx_packet && !rx_control_parity_ok
  );

  cover_sb_init_data_parity_without_data: cover property (
      rx_packet && rx_control_parity_ok && rx_is_msg_without_data && rx_data[63]
  );

  assert_sb_init_parity_error_only_for_bad_parity: assert property (
      parity_error |-> rx_packet && !rx_parity_ok
  );

  // Packet with good parity that names no sender, or is not for this die, is
  // also fatal. A packet with data belongs to a later state.
  assert_sb_init_route_error_flagged: assert property (
      rx_packet && rx_is_msg_without_data && rx_parity_ok && !rx_route_ok |->
        route_error
  );

  assert_sb_init_route_error_only_for_bad_route: assert property (
      route_error |-> rx_packet && rx_parity_ok && !rx_route_ok
  );

  cover_sb_init_misrouted_out_of_reset: cover property (
      route_error && rx_out_of_reset
  );

  cover_sb_init_misrouted_done_req: cover property (route_error && rx_done_req);

  cover_sb_init_misrouted_done_resp: cover property (
      route_error && rx_done_resp
  );

  ////////////
  // Covers //
  ////////////
  cover_sb_init_done: cover property (done);

  // SBINIT completes again after a reset interrupts it. The reset is no disable
  // condition here, so a trace can contain it.
  cover_sb_init_done_after_reset_mid_state: cover property (
      disable iff (1'b0) out_of_reset_phase && !done ##1 rst ##[1:$] done
  );

  // Queues are empty at detection, hold some or hold all four patterns
  for (genvar value = 0; value <= 4; value++) begin : g_patterns_queued
    cover_sb_init_detection_with_queued_patterns: cover property (
        !detected ##1 detected && patterns_queued == 3'(value) ##[1:$] done
    );
  end

  cover_sb_init_detect_off_period: cover property (
      !detected ##1 detected && !on_period
  );

  cover_sb_init_detect_late_after_full_period: cover property (
      !detected && !on_period ##1 on_period ##[1:$] detected
  );

  cover_sb_init_remote_out_of_reset_first: cover property (
      out_of_reset_seen_q && !out_of_reset_sent ##[1:$] done
  );

  // The module answers the remote done req before its own done req is answered
  cover_sb_init_answers_before_answered: cover property (
      done_resp_sent && !done_resp_received ##[1:$] done
  );

  cover_sb_init_parity_error: cover property (parity_error);

  cover_sb_init_timeout_in_out_of_reset: cover property (
      out_of_reset_phase && !out_of_reset_done && timeout
  );

endmodule

bind SBInitView sb_init_fv u_fv (.*);

// Checks Standard Package SBINIT word by word. The LTSM's 8 ms timer is the
// free input `timeout`, which may end the state on any cycle.

module SBInit_checker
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
  input logic start,
  input logic in_sbinit,
  input logic done,
  input logic parity_error
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // ==========================================================================
  // Words and messages
  // ==========================================================================
  // 64 UI of clock pattern, starting with 1 on D0
  localparam logic [63:0] CLOCK_PATTERN = {32{2'b01}};

  // Header fields of a message without data, and the srcid and dstid of a
  // PHY to PHY message
  localparam logic [4:0] OP_MSG_NO_DATA = 5'b10010;
  localparam logic [2:0] SRCID_PHY = 3'b010;
  localparam logic [2:0] DSTID_REMOTE_PHY = 3'b110;

  localparam logic [7:0] OOR_CODE = 8'h91, OOR_SUB = 8'h00;
  localparam logic [7:0] DONE_REQ_CODE = 8'h95, DONE_RESP_CODE = 8'h9A;
  localparam logic [7:0] DONE_SUB = 8'h01;

  // A received message is known by its opcode, MsgCode and MsgSubcode
  function automatic logic is_msg(logic [63:0] w, logic [7:0] code,
                                  logic [7:0] sub);
    return w[4:0] == OP_MSG_NO_DATA && w[21:14] == code && w[39:32] == sub;
  endfunction

  // A sent one must have every other field right too, except CP and DP,
  // which the link node fills in. Only the MsgInfo bits in info_mask count.
  function automatic logic sent_msg(logic [63:0] w, logic [7:0] code,
                                    logic [7:0] sub, logic [15:0] info_mask);
    return is_msg(w, code, sub) && w[13:5] == '0 && w[28:22] == '0 &&
           w[31:29] == SRCID_PHY && (w[55:40] & info_mask) == '0 &&
           w[58:56] == DSTID_REMOTE_PHY && w[61:59] == '0;
  endfunction

  // CP is even parity over the header without DP, and DP is 0 with no data.
  // A RAW word is only a header, so DP can be judged for no-data messages.
  logic rx_cp_ok, rx_parity_ok;
  assign rx_cp_ok = rx_data[62] == ^rx_data[61:0];
  assign rx_parity_ok = rx_cp_ok && !rx_data[63];

  // The lanes stay routed in the cycle the timer fires
  logic rx_word, rx_pattern, rx_oor, rx_done_req, rx_done_resp;
  assign rx_word = rx_valid && in_sbinit;
  assign rx_pattern = rx_word && rx_data == CLOCK_PATTERN;
  assign rx_oor = rx_word && is_msg(rx_data, OOR_CODE, OOR_SUB);
  assign rx_done_req = rx_word && is_msg(rx_data, DONE_REQ_CODE, DONE_SUB);
  assign rx_done_resp = rx_word && is_msg(rx_data, DONE_RESP_CODE, DONE_SUB);

  logic req_fire, resp_fire, tx_pattern, tx_oor, tx_done_req, tx_done_resp;
  assign req_fire = req_tx_valid && req_tx_ready;
  assign resp_fire = resp_tx_valid && resp_tx_ready;
  assign tx_pattern = req_fire && req_tx_data == CLOCK_PATTERN;
  // The low four MsgInfo bits of Out of Reset are its Result field
  assign tx_oor = req_fire &&
                  sent_msg(req_tx_data, OOR_CODE, OOR_SUB, 16'hFFF0);
  assign tx_done_req = req_fire &&
                       sent_msg(req_tx_data, DONE_REQ_CODE, DONE_SUB, '1);
  assign tx_done_resp = resp_fire &&
                        sent_msg(resp_tx_data, DONE_RESP_CODE, DONE_SUB, '1);

  // ==========================================================================
  // Sending and detecting the clock pattern
  // ==========================================================================
  // Two pattern words in a row are 128 UI of clock pattern
  logic [1:0] pattern_run;
  logic detected, detected_q;
  assign detected = pattern_run == 2'd2;
  always_ff @(posedge clk or posedge rst)
    if (rst) pattern_run <= '0;
    else if (rx_word && !detected)
      pattern_run <= rx_pattern ? pattern_run + 2'd1 : 2'd0;

  always_ff @(posedge clk or posedge rst)
    if (rst) detected_q <= 1'b0;
    else detected_q <= detected;

  // 1 ms sending, then 1 ms low, until detection
  logic [7:0] ms_count;
  logic sending;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      ms_count <= '0;
      sending <= 1'b1;
    end else if (!detected) begin
      if (ms_count == 8'(ONE_MS - 1)) begin
        ms_count <= '0;
        sending <= !sending;
      end else begin
        ms_count <= ms_count + 8'd1;
      end
    end

  // Pattern words sent after detection
  logic [2:0] extra;
  always_ff @(posedge clk or posedge rst)
    if (rst) extra <= '0;
    else if (detected && tx_pattern && extra != 3'd4) extra <= extra + 3'd1;

  // ==========================================================================
  // The Out of Reset and done messages
  // ==========================================================================
  // The Out of Reset step starts once the module has sent its four extra
  // iterations
  logic oor_phase, oor_sent, oor_seen, oor_seen_now, oor_done, oor_done_q;
  assign oor_seen_now = oor_seen ||
                        (oor_phase && rx_oor && rx_parity_ok);
  assign oor_done = oor_sent && oor_seen;

  logic done_req_sent, done_resp_seen, done_req_seen, done_resp_sent;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      oor_phase <= 1'b0;
      oor_done_q <= 1'b0;
      oor_sent <= 1'b0;
      oor_seen <= 1'b0;
      done_req_sent <= 1'b0;
      done_resp_seen <= 1'b0;
      done_req_seen <= 1'b0;
      done_resp_sent <= 1'b0;
    end else begin
      if (extra == 3'd4) oor_phase <= 1'b1;
      oor_done_q <= oor_done;
      if (tx_oor) oor_sent <= 1'b1;
      oor_seen <= oor_seen_now;
      if (tx_done_req) done_req_sent <= 1'b1;
      if (oor_done && rx_done_resp && rx_parity_ok) done_resp_seen <= 1'b1;
      if (oor_done && rx_done_req && rx_parity_ok) done_req_seen <= 1'b1;
      if (tx_done_resp) done_resp_sent <= 1'b1;
    end

  // ==========================================================================
  // Assume, the remote
  // ==========================================================================
  // Cycles since the module's first Out of Reset and its done req,
  // saturating at 2
  logic [1:0] oor_age, done_req_age;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      oor_age <= '0;
      done_req_age <= '0;
    end else begin
      if (oor_age != 0 ? oor_age == 2'd1 : tx_oor) oor_age <= oor_age + 2'd1;
      if (done_req_age != 0 ? done_req_age == 2'd1 : tx_done_req)
        done_req_age <= done_req_age + 2'd1;
    end

  // The remote sends its done req only once it has the module's Out of
  // Reset, and its done resp to the module's done req. Neither can come
  // back the next cycle, as a sideband message takes 64 UI to cross.
  assume_sbi_remote_req: assume property (rx_done_req |-> oor_age == 2'd2);
  assume_sbi_remote_resp: assume property (
    rx_done_resp |-> done_req_age == 2'd2);

  // ==========================================================================
  // Assert, what goes out on the requester lane
  // ==========================================================================
  // Until detection only the pattern goes out. Each obligation to send
  // allows the cycle the module takes to move to its next step.
  assert_sbi_search_word: assert property (
    req_fire && !detected |-> tx_pattern);
  // Sent for the whole of each 1 ms on period
  assert_sbi_search_on: assert property (
    start && !detected && sending |-> req_tx_valid);
  // It is held low for each 1 ms off period
  assert_sbi_search_off: assert property (
    !detected && !sending |-> !req_tx_valid);

  // After detection, exactly four more pattern iterations go out
  assert_sbi_four_word: assert property (
    req_fire && detected && extra != 3'd4 |-> tx_pattern);
  assert_sbi_four_sent: assert property (
    start && detected_q && extra != 3'd4 |-> req_tx_valid);

  // Out of Reset then goes out until it is sent and the remote's has come
  // in
  assert_sbi_oor_word: assert property (
    req_fire && extra == 3'd4 && !oor_done |-> tx_oor);
  assert_sbi_oor_sent: assert property (
    start && oor_phase && !(oor_sent && oor_seen_now) |-> req_tx_valid);

  // A standard package sideband has one data and one clock lane, so a
  // finished detection means CKSB sampled DATASB, Result 0001b
  assert_sbi_oor_result: assert property (
    tx_oor |-> req_tx_data[43:40] == 4'b0001);

  // Finally one done req goes out, and nothing after it
  assert_sbi_done_req_word: assert property (
    req_fire && oor_done |-> tx_done_req && !done_req_sent);
  assert_sbi_done_req_sent: assert property (
    start && oor_done_q && !done_req_sent |-> req_tx_valid);

  // ==========================================================================
  // Assert, what goes out on the responder lane
  // ==========================================================================
  // One done resp, only to a done req that came after the Out of Reset
  // exchange finished
  assert_sbi_resp_word: assert property (
    resp_fire |-> tx_done_resp && done_req_seen && !done_resp_sent);
  assert_sbi_resp_sent: assert property (
    start && done_req_seen && !done_resp_sent |-> resp_tx_valid);

  // ==========================================================================
  // Assert, exit and parity
  // ==========================================================================
  // Exit once done req and done resp have both gone out and come in
  assert_sbi_done_only: assert property (
    done && in_sbinit |-> done_req_sent && done_resp_seen && done_resp_sent);
  assert_sbi_done_exit: assert property (
    in_sbinit && done_req_sent && done_resp_seen && done_resp_sent |-> done);

  // A word no client claims is logged as unhandled. Before the done step the
  // module claims everything, then each message a compliant remote can send.
  assert_sbi_claim_early: assert property (
    rx_valid && start && !oor_done |-> req_rx_ready);
  assert_sbi_claim_done: assert property (
    oor_done && rx_parity_ok &&
    (rx_done_resp && !done_resp_seen ||
     (rx_done_req || rx_oor) && !done_req_seen)
    |-> req_rx_ready || resp_rx_ready);
  // The done resp, the done req and Out of Reset are each claimed after
  // Out of Reset is done
  cover_sbi_claim_done_resp: cover property (
    oor_done && rx_parity_ok && rx_done_resp && !done_resp_seen);
  cover_sbi_claim_done_req: cover property (
    oor_done && rx_parity_ok && rx_done_req && !done_req_seen);
  cover_sbi_claim_oor: cover property (
    oor_done && rx_parity_ok && rx_oor && !done_req_seen);

  // Once the pattern is found every other word is a packet, and a corrupt
  // one is a fatal error
  logic rx_packet, rx_msg_no_data;
  assign rx_packet = rx_word && detected && rx_data != CLOCK_PATTERN;
  assign rx_msg_no_data = rx_data[4:0] == OP_MSG_NO_DATA;
  assert_sbi_parity_flag: assert property (
    rx_packet && (!rx_cp_ok || rx_msg_no_data && rx_data[63])
    |-> parity_error);
  // A packet with a bad control parity, and a message without data whose
  // data parity bit is set
  cover_sbi_parity_cp: cover property (rx_packet && !rx_cp_ok);
  cover_sbi_parity_dp: cover property (
    rx_packet && rx_cp_ok && rx_msg_no_data && rx_data[63]);
  assert_sbi_parity_only: assert property (
    parity_error |-> rx_packet && !rx_parity_ok);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // SBINIT completes
  cover_sbi_done: cover property (done);
  // Detection in an off period, and after a whole on and off cycle
  cover_sbi_detect_off: cover property (!detected ##1 detected && !sending);
  cover_sbi_detect_late: cover property (
    !detected && !sending ##1 sending ##[1:$] detected);
  // The remote's Out of Reset arrives before the module sends its own
  cover_sbi_oor_first: cover property (oor_seen && !oor_sent ##[1:$] done);
  // The module answers the remote's done req before it is answered
  cover_sbi_resp_first: cover property (
    done_resp_sent && !done_resp_seen ##[1:$] done);
  // A corrupt message is flagged
  cover_sbi_parity: cover property (parity_error);
  // The timer ends the state during the Out of Reset step
  cover_sbi_timeout_oor: cover property (oor_phase && !oor_done && timeout);

endmodule

bind SBInitView SBInit_checker u_checker (.*);

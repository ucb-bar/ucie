// Checks MBINIT at the level of sideband messages. The remote die is a spec
// model that sends only what a compliant module may send next, with any timing.

module mbinit_sm_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic start,
  input logic pause_after_param,
  input logic cal_done,
  input logic [2:0] init_width_code,
  input logic width_reset,
  input logic repair_clk_bypass,
  input logic rx_clk_src_settled,
  input logic rx_clk_from_txq_req,
  input logic loc_valid,
  input logic [3:0] loc_rate,
  input logic [4:0] loc_vswing,
  input logic loc_mode,
  input logic loc_phase,
  input logic [1:0] loc_module_id,
  input logic loc_x8,
  input logic loc_sfes,
  input logic loc_tarr,
  input logic [2:0] state,
  input logic done,
  input logic error,
  input logic interop_fail,
  input logic paused,
  input logic pause_resume,
  input logic cal_start,
  input logic lane_reversal,
  input logic step,
  input logic stall,
  input logic width_valid,
  input logic adv_phase,
  input logic neg_valid,
  input logic [3:0] neg_rate,
  input logic neg_mode,
  input logic neg_phase,
  input logic neg_x8,
  input logic neg_tarr,
  input logic neg_sfes,
  input logic [4:0] neg_vswing,
  input logic [15:0] neg_bits,
  input logic [2:0] tx_code,
  input logic [2:0] rx_code,
  input logic [2:0] apply_tx_code,
  input logic [2:0] apply_rx_code,
  input logic [N_LANES-1:0] tx_data_en,
  input logic tx_clk_en,
  input logic tx_valid_en,
  input logic tx_track_en,
  input logic tx_track_pattern,
  input logic [N_LANES-1:0] rx_data_en,
  input logic rx_clk_en,
  input logic rx_valid_en,
  input logic rx_track_en,
  input logic req_tx_valid,
  input logic req_tx_ready,
  input logic [127:0] req_tx_data,
  input logic rsp_tx_valid,
  input logic rsp_tx_ready,
  input logic [127:0] rsp_tx_data,
  input logic rx_valid,
  input logic [127:0] rx_data,
  input logic rx_ready,
  input logic rx_req_ready,
  input logic rx_rsp_ready,
  input logic pw_using,
  input logic pr_using,
  input logic pw_req_valid,
  input logic pw_req_ready,
  input logic [1:0] pw_req_type,
  input logic pw_req_burst,
  input logic [15:0] pw_req_count,
  input logic pw_complete,
  input logic pw_sending,
  input logic pr_req_valid,
  input logic pr_req_ready,
  input logic [1:0] pr_req_type,
  input logic pr_req_aggregate,
  input logic [15:0] pr_req_threshold,
  input logic pr_req_consecutive,
  input logic pr_req_burst,
  input logic [15:0] pr_req_ui,
  input logic pr_done,
  input logic pr_resp_valid,
  input logic pr_resp_ready,
  input logic [N_LANES-1:0] pr_resp_lanes,
  input logic pr_resp_valid_lane,
  input logic pr_verdict_final,
  input logic d2c_tx_start,
  input logic [1:0] d2c_tx_type,
  input logic d2c_tx_done,
  input logic d2c_tx_results_valid,
  input logic [N_LANES-1:0] d2c_tx_results,
  input logic d2c_tx_valid_pass,
  input logic [2:0] d2c_data_pattern,
  input logic [2:0] d2c_valid_pattern,
  input logic [3:0] d2c_clock_phase,
  input logic d2c_burst_mode,
  input logic [15:0] d2c_iterations,
  input logic [15:0] d2c_idle_count,
  input logic [15:0] d2c_burst_count,
  input logic [15:0] d2c_threshold,
  input logic d2c_aggregate,
  input logic d2c_rx_start,
  input logic [1:0] d2c_rx_type,
  input logic d2c_rx_detect,
  input logic d2c_rx_done,

  // How the remote die treats a degrade. Left unconnected, so every remote die
  // that the text of the spec allows is covered.
  input logic r_early,
  input logic r_follows
);

  default clocking @(posedge clk); endclocking

  // Rules of MBINIT apply during a run. After the LTSM stops MBINIT, only
  // the interface properties apply.
  logic mbinit_start_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) mbinit_start_seen <= 1'b0;
    else if (start) mbinit_start_seen <= 1'b1;
  end
  wire mbinit_stopped = mbinit_start_seen && !start;
  default disable iff (rst || mbinit_stopped);

  // Control clock cycles from a local send to the answer of the remote die. A
  // message is at least 96 UI long on the wire.
  localparam int ANSWER_GAP_CYCLES = 4;

  //////////////////////////
  // MBINIT message codes //
  //////////////////////////
  localparam logic [4:0] OPCODE_MSG_WITHOUT_DATA = 5'b10010;
  localparam logic [4:0] OPCODE_MSG_WITH_DATA = 5'b11011;
  localparam logic [7:0] MSGCODE_MBINIT_REQ = 8'hA5;
  localparam logic [7:0] MSGCODE_MBINIT_RESP = 8'hAA;

  // One kind for each req and resp pair, in spec order
  typedef enum logic [3:0] {
    MSG_NONE,
    MSG_PARAM,
    MSG_CAL,
    MSG_REPAIRCLK_INIT,
    MSG_REPAIRCLK_RESULT,
    MSG_REPAIRCLK_DONE,
    MSG_REPAIRVAL_INIT,
    MSG_REPAIRVAL_RESULT,
    MSG_REPAIRVAL_DONE,
    MSG_REVERSAL_INIT,
    MSG_REVERSAL_CLEAR,
    MSG_REVERSAL_RESULT,
    MSG_REVERSAL_DONE,
    MSG_REPAIRMB_START,
    MSG_REPAIRMB_DEGRADE,
    MSG_REPAIRMB_END
  } message_kind_t;

  // Sub-states in spec order, matching the encoding of the state port
  localparam logic [2:0] SUBSTATE_PARAM = 3'd0;
  localparam logic [2:0] SUBSTATE_CAL = 3'd1;
  localparam logic [2:0] SUBSTATE_REPAIRCLK = 3'd2;
  localparam logic [2:0] SUBSTATE_REPAIRVAL = 3'd3;
  localparam logic [2:0] SUBSTATE_REVERSALMB = 3'd4;
  localparam logic [2:0] SUBSTATE_REPAIRMB = 3'd5;
  localparam logic [2:0] SUBSTATE_DONE = 3'd6;

  function automatic message_kind_t kind_of_subcode(input logic [7:0] subcode);
    case (subcode)
      8'h00: return MSG_PARAM;
      8'h02: return MSG_CAL;
      8'h03: return MSG_REPAIRCLK_INIT;
      8'h04: return MSG_REPAIRCLK_RESULT;
      8'h08: return MSG_REPAIRCLK_DONE;
      8'h09: return MSG_REPAIRVAL_INIT;
      8'h0A: return MSG_REPAIRVAL_RESULT;
      8'h0C: return MSG_REPAIRVAL_DONE;
      8'h0D: return MSG_REVERSAL_INIT;
      8'h0E: return MSG_REVERSAL_CLEAR;
      8'h0F: return MSG_REVERSAL_RESULT;
      8'h10: return MSG_REVERSAL_DONE;
      8'h11: return MSG_REPAIRMB_START;
      8'h14: return MSG_REPAIRMB_DEGRADE;
      8'h13: return MSG_REPAIRMB_END;
      default: return MSG_NONE;
    endcase
  endfunction

  function automatic logic [2:0] substate_of_kind(input message_kind_t kind);
    case (kind)
      MSG_PARAM: return SUBSTATE_PARAM;
      MSG_CAL: return SUBSTATE_CAL;
      MSG_REPAIRCLK_INIT, MSG_REPAIRCLK_RESULT,
          MSG_REPAIRCLK_DONE: return SUBSTATE_REPAIRCLK;
      MSG_REPAIRVAL_INIT, MSG_REPAIRVAL_RESULT,
          MSG_REPAIRVAL_DONE: return SUBSTATE_REPAIRVAL;
      MSG_REVERSAL_INIT, MSG_REVERSAL_CLEAR, MSG_REVERSAL_RESULT,
          MSG_REVERSAL_DONE: return SUBSTATE_REVERSALMB;
      default: return SUBSTATE_REPAIRMB;
    endcase
  endfunction

  function automatic logic is_last_exchange(input message_kind_t kind);
    return kind inside {MSG_PARAM, MSG_CAL, MSG_REPAIRCLK_DONE,
        MSG_REPAIRVAL_DONE, MSG_REVERSAL_DONE,
                        MSG_REPAIRMB_END};
  endfunction

  // MSG_NONE for anything other than a well formed MBINIT req or resp
  function automatic message_kind_t decode_message(
      input logic [127:0] msg, input logic resp);
    message_kind_t kind;
    logic has_data;
    kind = kind_of_subcode(msg[39:32]);
    has_data = kind == MSG_PARAM || (kind == MSG_REVERSAL_RESULT && resp);
    if (msg[21:14] != (resp ? MSGCODE_MBINIT_RESP : MSGCODE_MBINIT_REQ)) begin
      return MSG_NONE;
    end
    if (msg[4:0] != (has_data ? OPCODE_MSG_WITH_DATA : OPCODE_MSG_WITHOUT_DATA)) begin
      return MSG_NONE;
    end
    return kind;
  endfunction

  // PARAM resp of a module, from the local req and the req that it answers
  function automatic logic [15:0] resolve_param(
      input logic [15:0] own, input logic [15:0] other);
    logic [3:0] rate;
    logic [15:0] resp;
    rate = own[3:0] < other[3:0] ? own[3:0] : other[3:0];
    resp = '0;
    resp[3:0] = rate;
    resp[9] = other[9];
    resp[10] = other[10] && (rate == 4'h4 || rate == 4'h5);
    resp[14] = own[14] && other[14];
    resp[15] = own[15] && other[15];
    return resp;
  endfunction

  localparam logic [15:0] PARAM_RESP_FIELDS = 16'hC60F;

  // Checks every header field that decode_message does not read. Reserved
  // fields are 0, the source is the local PHY and the destination the remote
  // PHY.
  function automatic logic is_header_correct(input logic [127:0] w);
    return w[13:5] == '0 && w[28:22] == '0 && w[31:29] == 3'b010 &&
           w[58:56] == 3'b110 && w[61:59] == '0;
  endfunction

  logic req_accepted, resp_accepted;
  assign req_accepted = req_tx_valid && req_tx_ready;
  assign resp_accepted = rsp_tx_valid && rsp_tx_ready;

  message_kind_t req_kind, resp_kind, rx_req_kind, rx_resp_kind;
  assign req_kind = decode_message(req_tx_data, 1'b0);
  assign resp_kind = decode_message(rsp_tx_data, 1'b1);
  assign rx_req_kind = decode_message(rx_data, 1'b0);
  assign rx_resp_kind = decode_message(rx_data, 1'b1);

  logic [15:0] req_info, resp_info, rx_info;
  logic [63:0] req_payload, resp_payload, rx_payload;
  assign req_info = req_tx_data[55:40];
  assign resp_info = rsp_tx_data[55:40];
  assign rx_info = rx_data[55:40];
  assign req_payload = req_tx_data[127:64];
  assign resp_payload = rsp_tx_data[127:64];
  assign rx_payload = rx_data[127:64];

  // Traffic for other blocks, such as the D2C point test
  logic rx_other_block;
  assign rx_other_block =
    rx_data[21:14] != MSGCODE_MBINIT_REQ &&
        rx_data[21:14] != MSGCODE_MBINIT_RESP;

  logic [15:0] local_param_bits;
  assign local_param_bits = {loc_tarr, loc_sfes, loc_x8, loc_module_id,
      loc_phase,
                             loc_mode, loc_vswing, loc_rate};

  ////////////////////
  // LTSM interface //
  ////////////////////
  // The MBInitSM part of the Trainer's assumptions, and the guarantees of the
  // LTSM as link_training_sm proves them. The Trainer observes the LTSM code of
  // the sub-state, with TOMBTRAIN reported as REPAIRMB. The LTSM may stop
  // MBINIT at any time on its timeout.
  logic [4:0] trainer_state_code;
  assign trainer_state_code = state <= 3'd5 ? 5'(state) + 5'h02 : 5'h07;
  trainer_intf_props #(.LTSM_IS_DUT(1'b1), .PART(2)) u_trainer (
    .clk, .rst, .in_part(1'b1), .state(trainer_state_code), .action_valid(1'b0),
    .action_ready(1'b0), .action_kind(1'b0), .action_test(1'b0),
    .result_valid(1'b0), .result_ready(1'b0), .init_cal_done(cal_done),
    .tx_sweep_decision_accepted(1'b0), .tx_sweep_decision_is_finish(1'b0),
        .engine_start(1'b0),
    .engine_done(1'b0), .engine_is_sweep(1'b0), .engine_results_valid(1'b0));

  ltsm_to_mbinit_props #(.LTSM_IS_DUT(1'b0)) u_ltsm (
    .clk, .rst, .start, .loc_valid, .local_param_bits,
        .width_code(init_width_code),
    .loc_rate, .loc_sfes, .pause_after_param, .pause_resume,
    .in_repairclk(state == SUBSTATE_REPAIRCLK),
        .clk_settled(rx_clk_src_settled));

  // MBINIT is entered after RESET has loaded the width, as link_training_sm
  // proves (`assert_link_training_target_width_loaded_before_mbinit`)
  assume_mbinit_no_width_reset_at_start: assume property (
      start |-> !width_reset
  );
  logic width_loaded_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) width_loaded_seen <= 1'b0;
    else if (width_reset) width_loaded_seen <= 1'b1;
  end

  assume_mbinit_width_loaded_at_start: assume property (
      start |-> width_loaded_seen
  );

  // Tx point test requester and responder, as d2c_engines proves them.
  // MBInitSM guarantees its side of the handshake to them.
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1),
      .RESULTS_BEFORE_DONE(1'b1))
  u_d2c_tx (
    .clk, .rst, .stop(1'b0), .start(d2c_tx_start), .pattern(d2c_tx_type),
    .done(d2c_tx_done), .results_valid(d2c_tx_results_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b1), .IS_RESPONDER(1'b1),
      .MAY_ABANDON_TEST(1'b1))
  u_d2c_rx (
    .clk, .rst, .stop(1'b0), .start(d2c_rx_start), .pattern(d2c_rx_type),
    .done(d2c_rx_done), .results_valid(1'b0));

  logic pr_window_accepted, reader_armed;

  // Guarantees of MBInitSM to the LTSM, which link_training_sm assumes
  mbinit_to_ltsm_props #(.MBINIT_IS_DUT(1'b1)) u_ltsm_view (
    .clk, .rst, .start, .done, .error, .step, .stall, .substate_paused(paused), .width_valid,
    .state, .interop_fail, .reversal(lane_reversal), .negotiated(neg_valid),
    .neg_bits, .adv_phase, .x8_negotiated(neg_x8), .tx_code(apply_tx_code),
    .rx_code(apply_rx_code), .d2c_requester_start(d2c_tx_start),
    .d2c_requester_done(d2c_tx_done), .d2c_responder_start(d2c_rx_start),
    .d2c_responder_pattern(d2c_rx_type),
    .using_writer(pw_using), .using_reader(pr_using),
    .pw_req_accepted(pw_req_valid &&
        pw_req_ready), .pw_pattern_type(pw_req_type),
    .writer_pending, .loc_rate, .negotiated_rate(neg_rate),
    .sideband_rx_valid(rx_valid), .sideband_rx_data(rx_data),
        .req_rx_ready(rx_req_ready),
    .rsp_rx_ready(rx_rsp_ready), .clk_bypass(repair_clk_bypass),
    .clk_req(rx_clk_from_txq_req), .clk_settled(rx_clk_src_settled),
    .pr_window_req(pr_req_valid), .pr_window_accepted,
        .pr_window_open(reader_armed));

  ///////////////////////////////
  // Pattern writer and reader //
  ///////////////////////////////
  // The writer, as pattern_writer_cross proves it
  logic writer_pending;
  pattern_writer_host_props #(.HOST_IS_DUT(1'b0)) u_pw_host (
    .clk, .rst, .ltsm_in_reset(1'b0), .req_valid(pw_req_valid),
    .req_ready(pw_req_ready), .complete(pw_complete));
  assign writer_pending = u_pw_host.req_pending;

  // Reader, as pattern_reader_cross proves it. MBINIT uses no aggregate
  // result, and no LTSM reset reaches the host, because MBINIT is reset
  // together with the LTSM.
  assign pr_window_accepted = pr_req_valid && pr_req_ready;
  pattern_reader_host_props #(.HOST_IS_DUT(1'b0), .N_LANES(N_LANES)) u_pr_host (
    .clk, .rst, .ltsm_in_reset(1'b0), .req_valid(pr_req_valid),
    .req_ready(pr_req_ready), .done(pr_done), .resp_valid(pr_resp_valid),
    .resp_ready(pr_resp_ready), .resp_lanes(pr_resp_lanes),
    .resp_valid_lane(pr_resp_valid_lane),
    .resp_aggregate(1'b0), .verdict_final(pr_verdict_final));
  assign reader_armed = u_pr_host.window_open;

  // Kinds of window that MBINIT requests, which the reader assumes
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b1)) u_pr_kinds (
    .clk, .rst, .req_valid(pr_req_valid), .req_type(pr_req_type),
    .req_aggregate(pr_req_aggregate), .req_consecutive(pr_req_consecutive),
    .req_burst(pr_req_burst), .req_ui(pr_req_ui));

  // MBInitSM holds the writer from the request to complete, and the reader from
  // the request to the response, as link_training_sm assumes
  pattern_writer_client_props #(
    .CLIENT_IS_DUT(1'b1), .ENGINE(1'b0)
  ) u_pw_client (
    .clk, .rst, .using_writer(pw_using), .req_valid(pw_req_valid),
    .req_ready(pw_req_ready), .req_type(pw_req_type),
    .complete(pw_complete), .done(1'b0));
  pattern_reader_client_props #(.CLIENT_IS_DUT(1'b1)) u_pr_client (
    .clk, .rst, .using_reader(pr_using), .req_valid(pr_req_valid),
    .req_ready(pr_req_ready), .req_bits({pr_req_type, pr_req_aggregate,
      pr_req_threshold, pr_req_consecutive, pr_req_burst, pr_req_ui,
      mbi.io_patternReaderIo_req_bits_iterationCount,
      mbi.io_patternReaderIo_req_bits_idleUi}),
    .done(pr_done), .resp_valid(pr_resp_valid), .resp_ready(pr_resp_ready));

  // Window is requested only between the remote req and the local resp, which
  // the responder half sends
  pattern_reader_ask_props #(.CLIENT_IS_DUT(1'b1)) u_pr_ask (
    .clk, .rst, .rx_valid, .rx_ready, .rx_data,
    .tx_valid(rsp_tx_valid), .tx_ready(rsp_tx_ready), .tx_data(rsp_tx_data),
    .req_valid(pr_req_valid), .req_accepted(pr_req_valid && pr_req_ready),
    .req_done(pr_done), .let_go(1'b0));
  pattern_reader_ask_props #(.CLIENT_IS_DUT(1'b1), .HAS_READER(1'b0)) u_req_ask (
    .clk, .rst, .rx_valid(1'b0), .rx_ready(1'b0), .rx_data,
    .tx_valid(req_tx_valid), .tx_ready(req_tx_ready), .tx_data(req_tx_data),
    .req_valid(1'b0), .req_accepted(1'b0), .req_done(1'b0), .let_go(1'b0));

  //////////////////
  // Remote model //
  //////////////////
  // The two directions are separate wires, so a remote message may arrive
  // immediately after a local one is sent. Only an answer has to come later.
  // This applies to a remote resp after the local req, and to the next remote
  // req after the local resp.
  logic [ANSWER_GAP_CYCLES-1:0] cycles_clear_since_local_req,
      cycles_clear_since_local_resp;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_clear_since_local_req <= '0;
      cycles_clear_since_local_resp <= '1;
    end else begin
      cycles_clear_since_local_req <= req_accepted ?
          '0 : {cycles_clear_since_local_req[ANSWER_GAP_CYCLES-2:0], 1'b1};
      cycles_clear_since_local_resp <= resp_accepted ?
          '0 : {cycles_clear_since_local_resp[ANSWER_GAP_CYCLES-2:0], 1'b1};
    end
  end

  // Sub-state and requester of the remote die
  logic [2:0] remote_substate;
  message_kind_t remote_last_kind;
  logic remote_req_pending, remote_last_req_done, remote_last_resp_done;

  message_kind_t local_req_kind;
  logic local_req_pending;

  // What the remote die has received, which determines its next step
  logic [15:0] remote_received_param;
  logic clock_passed_at_remote, valid_passed_at_remote,
      reversal_passed_at_remote, reversal_retried_at_remote;

  logic [N_LANES-1:0] reversal_result_bits;
  logic remote_is_x8;
  assign reversal_result_bits = resp_payload[N_LANES-1:0];
  assign remote_is_x8 = loc_x8 || remote_received_param[13];

  // REPAIRMB of the remote die. Both of its widths start at the width that
  // PARAM negotiated and change only on an apply degrade round, where its own
  // Target Link Width may narrow its code. The spec names the Receiver for a
  // degrade received from the local die, and then requires both to be set
  // before the resp. Therefore the remote die may narrow its Transmitter
  // immediately or with its own next code. The remote die tests again when one
  // of its widths has changed. Whether a new local code also counts as a change
  // of width is its choice, because the remote die may assume that the local
  // die narrowed earlier.
  assume_mbinit_remote_degrade_style_constant: assume property (
      $stable({r_early, r_follows})
  );
  logic [2:0] remote_tx_code, remote_rx_code, remote_req_code, local_req_code,
      local_req_code_prev, remote_req_code_prev, remote_tx_code_next,
      remote_rx_code_next;
  assign remote_tx_code_next = r_early &&
      remote_req_code == 3'b011 ? local_req_code : remote_req_code;
  assign remote_rx_code_next = local_req_code == 3'b011 ?
      remote_req_code : local_req_code;

  // Last round of the remote die named a different code from the previous
  // one, and its next test is running
  logic remote_code_changed, remote_test_pending;
  logic remote_degrade_req_seen, remote_degrade_resp_seen, remote_round_ended,
      remote_repeats, remote_stopped, remote_test_done;
  logic remote_round_complete, remote_repeat_expected, remote_repairmb_over;

  // Lanes that a Lane Map code enables
  function automatic logic [15:0] lanes_of_code(
      input logic [2:0] c, input logic x8);
    case (c)
      3'b011: return x8 ? 16'h00FF : 16'hFFFF;
      3'b001: return 16'h00FF;
      3'b010: return 16'hFF00;
      3'b100: return 16'h000F;
      3'b101: return 16'h00F0;
      default: return '0;
    endcase
  endfunction

  assign remote_round_complete = remote_degrade_req_seen &&
      remote_degrade_resp_seen && !remote_req_pending;

  function automatic logic is_package_code(
      input logic [2:0] code, input logic x8);
    return x8 ? code inside {3'b011, 3'b100, 3'b101}
              : code inside {3'b001, 3'b010, 3'b011};
  endfunction

  // Lanes 0 to 7 are every Lane of x8, so an x8 remote die may name them with
  // 001b or 011b and may switch between the two. Both codes mean that all of
  // its Lanes work, and neither is a change of width. A code that the package
  // does not define names no Lanes.
  logic [2:0] rx_lane_code;
  assign rx_lane_code =
    remote_is_x8 && rx_info[2:0] == 3'b001 ? 3'b011 :
    is_package_code(rx_info[2:0], remote_is_x8) ? rx_info[2:0] : 3'b000;

  // Lane Map codes that the current code of a module may degrade to
  function automatic logic is_legal_degrade(
      input logic [2:0] cur, input logic [2:0] code, input logic x8);
    if (code == cur || code == 3'b000) return 1'b1;
    if (cur != 3'b011) return 1'b0;
    return x8 ? code inside {3'b100, 3'b101} : code inside {3'b001, 3'b010};
  endfunction

  logic rx_req_legal, rx_resp_legal;
  always_comb begin
    rx_req_legal = !remote_req_pending && remote_substate != SUBSTATE_DONE &&
        rx_req_kind != MSG_NONE &&
                   substate_of_kind(rx_req_kind) == remote_substate;
    case (rx_req_kind)
      MSG_REPAIRCLK_RESULT: begin
        rx_req_legal &= remote_last_kind ==
            MSG_REPAIRCLK_INIT;
      end
      MSG_REPAIRCLK_DONE: begin
        rx_req_legal &= remote_last_kind ==
            MSG_REPAIRCLK_RESULT && clock_passed_at_remote;
      end
      MSG_REPAIRVAL_RESULT: begin
        rx_req_legal &= remote_last_kind ==
            MSG_REPAIRVAL_INIT;
      end
      MSG_REPAIRVAL_DONE: begin
        rx_req_legal &= remote_last_kind ==
            MSG_REPAIRVAL_RESULT && valid_passed_at_remote;
      end
      MSG_REVERSAL_CLEAR: begin
        rx_req_legal &= remote_last_kind == MSG_REVERSAL_INIT ||
                        remote_last_kind == MSG_REVERSAL_RESULT &&
                            !reversal_passed_at_remote &&
                            !reversal_retried_at_remote;
      end
      MSG_REVERSAL_RESULT: begin
        rx_req_legal &= remote_last_kind ==
            MSG_REVERSAL_CLEAR;
      end
      MSG_REVERSAL_DONE: begin
        rx_req_legal &= remote_last_kind ==
            MSG_REVERSAL_RESULT && reversal_passed_at_remote;
      end
      MSG_REPAIRMB_DEGRADE: begin
        rx_req_legal &= remote_test_done && !remote_stopped &&
                        is_legal_degrade(remote_tx_code, rx_lane_code,
                            remote_is_x8) &&
                        (remote_last_kind == MSG_REPAIRMB_START ||
                         remote_last_kind == MSG_REPAIRMB_DEGRADE &&
                             remote_round_ended && remote_repeats);
      end
      MSG_REPAIRMB_END: begin
        rx_req_legal &= remote_last_kind == MSG_REPAIRMB_DEGRADE &&
            remote_round_ended && !remote_repeats &&
                        !remote_stopped;
      end
      default: rx_req_legal &= remote_last_kind == MSG_NONE;
    endcase

    // Apply degrade resp of the remote die waits for both of its widths,
    // which are known after its own test, but not for its own req to be sent. A
    // remote die that has finished still answers a last local round.
    rx_resp_legal = local_req_pending && rx_resp_kind == local_req_kind &&
                    substate_of_kind(local_req_kind) == remote_substate &&
                    (local_req_kind != MSG_REPAIRMB_DEGRADE ||
                     (remote_degrade_req_seen || remote_test_done ||
                         remote_repairmb_over) && !remote_stopped);
  end

  // Remote messages may arrive back to back, because a queue may have held
  // them. The first cycle of MBINIT is too early for one, since the last SBINIT
  // message has only just been accepted, or the local message has not reached
  // the remote die.
  logic start_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) start_q <= 1'b0;
    else start_q <= start;
  end

  assume_mbinit_no_rx_before_start: assume property (rx_valid |-> start_q);

  cover_mbinit_back_to_back_messages: cover property (
      rx_valid && rx_ready && !rx_other_block ##1 rx_valid && !rx_other_block
  );

  assume_mbinit_remote_answers_after_gap: assume property (
      (rx_remote_req && !rx_other_block |-> &cycles_clear_since_local_resp) and
      (rx_resp_to_local && !rx_other_block |-> &cycles_clear_since_local_req)
  );

  // Remote req arrives in the cycle after the local req is sent, and the
  // remote resp in the cycle after the local resp
  cover_mbinit_remote_req_crosses_local_req: cover property (
      req_accepted ##1 rx_remote_req && !rx_other_block
  );

  cover_mbinit_remote_resp_crosses_local_resp: cover property (
      resp_accepted ##1 rx_resp_to_local && !rx_other_block
  );

  assume_mbinit_remote_sends_legal_messages: assume property (
      rx_valid |-> rx_other_block || rx_req_legal ||
                                  rx_resp_legal
  );

  // Whether the remote die requests a repeat of the current or last round
  logic remote_wants_repeat;
  assign remote_wants_repeat = remote_tx_code_next != remote_tx_code ||
      remote_rx_code_next != remote_rx_code ||
                               r_follows &&
                                   local_req_code != local_req_code_prev;
  assign remote_repeat_expected = remote_round_ended ?
      remote_repeats : remote_wants_repeat;
  assign remote_repairmb_over = remote_last_kind == MSG_REPAIRMB_END ||
                                remote_last_kind == MSG_REPAIRMB_DEGRADE &&
                                    remote_round_ended && !remote_repeats;

  // Start req of the remote point test is addressed to the responder of the
  // test, which accepts it only while listening. MBInitSM only observes it.
  logic rx_test_start_req;
  assign rx_test_start_req = rx_valid && rx_data[4:0] == OPCODE_MSG_WITH_DATA &&
                             rx_data[21:14] == 8'h85 && rx_data[39:32] == 8'h01;

  assume_mbinit_remote_test_start_req_while_listening: assume property (
      rx_test_start_req |->
          d2c_rx_start && remote_substate == SUBSTATE_REPAIRMB &&
          !remote_req_pending &&
        !remote_test_pending && !remote_test_done &&
        (remote_last_kind == MSG_REPAIRMB_START ||
         remote_last_kind == MSG_REPAIRMB_DEGRADE && remote_round_ended &&
             remote_repeats)
  );

  assume_mbinit_remote_test_done_after_start: assume property (
      d2c_rx_done && remote_substate == SUBSTATE_REPAIRMB |->
          remote_test_pending
  );

  logic rx_remote_req, rx_resp_to_local;
  assign rx_remote_req = rx_valid && rx_req_legal;
  assign rx_resp_to_local = rx_valid && !rx_req_legal && rx_resp_legal;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      remote_substate <= SUBSTATE_PARAM;
      remote_last_kind <= MSG_NONE;
      remote_req_pending <= 1'b0;
      remote_last_req_done <= 1'b0;
      remote_last_resp_done <= 1'b0;
      local_req_kind <= MSG_NONE;
      local_req_pending <= 1'b0;
      remote_received_param <= '0;
      clock_passed_at_remote <= 1'b0;
      valid_passed_at_remote <= 1'b0;
      reversal_passed_at_remote <= 1'b0;
      reversal_retried_at_remote <= 1'b0;
      remote_tx_code <= 3'b011;
      remote_rx_code <= 3'b011;
      remote_req_code <= '0;
      local_req_code <= '0;
      local_req_code_prev <= 3'b011;
      remote_req_code_prev <= 3'b011;
      remote_code_changed <= 1'b0;
      remote_test_pending <= 1'b0;
      remote_degrade_req_seen <= 1'b0;
      remote_degrade_resp_seen <= 1'b0;
      remote_round_ended <= 1'b0;
      remote_repeats <= 1'b0;
      remote_stopped <= 1'b0;
      remote_test_done <= 1'b0;
    end else begin
      if (!start) begin
        remote_tx_code <= 3'b011;
        remote_rx_code <= 3'b011;
        local_req_code_prev <= 3'b011;
        remote_req_code_prev <= 3'b011;
      end
      if (rx_test_start_req) remote_test_pending <= 1'b1;
      if (d2c_rx_done && remote_substate == SUBSTATE_REPAIRMB) begin
        remote_test_pending <= 1'b0;
        remote_test_done <= 1'b1;
      end
      if (req_accepted && req_kind == MSG_REPAIRMB_DEGRADE) begin
        local_req_code <= req_info[2:0];
      end
      if (rx_remote_req && rx_req_kind == MSG_REPAIRMB_DEGRADE) begin
        remote_req_code <= rx_lane_code;
        remote_degrade_req_seen <= 1'b1;
        remote_round_ended <= 1'b0;
        remote_test_done <= 1'b0;
      end
      if (rx_resp_to_local && rx_resp_kind == MSG_REPAIRMB_DEGRADE) begin
        remote_degrade_resp_seen <= 1'b1;
      end

      // Remote die decides from its own widths whether to repeat
      if (remote_round_complete && !remote_round_ended) begin
        remote_degrade_req_seen <= 1'b0;
        remote_degrade_resp_seen <= 1'b0;
        remote_round_ended <= 1'b1;
        remote_tx_code <= remote_tx_code_next;
        remote_rx_code <= remote_rx_code_next;
        local_req_code_prev <= local_req_code;
        remote_req_code_prev <= remote_req_code;
        remote_code_changed <= remote_req_code != remote_req_code_prev;
        remote_repeats <= remote_wants_repeat;
        if (remote_req_code == 3'b000 || local_req_code == 3'b000) begin
          remote_stopped <= 1'b1;
        end
      end
      if (rx_remote_req) begin
        remote_last_kind <= rx_req_kind;
        remote_req_pending <= 1'b1;
        if (rx_req_kind == MSG_PARAM) remote_received_param <= rx_payload[15:0];
        if (rx_req_kind == MSG_REVERSAL_CLEAR &&
            remote_last_kind == MSG_REVERSAL_RESULT) begin
          reversal_retried_at_remote <= 1'b1;
        end
      end
      if (resp_accepted && remote_req_pending &&
          resp_kind == remote_last_kind) begin
        remote_req_pending <= 1'b0;
        if (is_last_exchange(remote_last_kind)) remote_last_req_done <= 1'b1;
        if (resp_kind == MSG_REPAIRCLK_RESULT) begin
          clock_passed_at_remote <= &resp_info[2:0];
        end
        if (resp_kind == MSG_REPAIRVAL_RESULT) begin
          valid_passed_at_remote <= resp_info[0];
        end
        if (resp_kind == MSG_REVERSAL_RESULT) begin
          reversal_passed_at_remote <= remote_is_x8 ?
              $countones(reversal_result_bits[7:0]) > 4 :
                                       $countones(
                                           reversal_result_bits) > N_LANES / 2;
        end
      end
      if (req_accepted) begin
        local_req_pending <= 1'b1;
        local_req_kind <= req_kind;
      end
      if (rx_resp_to_local) begin
        local_req_pending <= 1'b0;
        if (is_last_exchange(local_req_kind)) remote_last_resp_done <= 1'b1;
      end
      if (remote_last_req_done && remote_last_resp_done) begin
        remote_substate <= remote_substate + 3'd1;
        remote_last_kind <= MSG_NONE;
        remote_last_req_done <= 1'b0;
        remote_last_resp_done <= 1'b0;
      end
    end
  end

  /////////////////
  // Local state //
  /////////////////
  // The PARAM fields of each die
  logic param_req_received, param_resp_received, param_req_seen_sent,
      param_resp_seen_sent, param_resp_received_first;
  logic [15:0] remote_param_req, remote_param_resp;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      param_req_received <= 1'b0;
      param_resp_received <= 1'b0;
      param_req_seen_sent <= 1'b0;
      param_resp_seen_sent <= 1'b0;
      param_resp_received_first <= 1'b0;
      remote_param_req <= '0;
      remote_param_resp <= '0;
    end else begin
      if (rx_remote_req && rx_req_kind == MSG_PARAM) begin
        param_req_received <= 1'b1;
        remote_param_req <= rx_payload[15:0];
      end
      if (rx_resp_to_local && rx_resp_kind == MSG_PARAM) begin
        param_resp_received <= 1'b1;
        remote_param_resp <= rx_payload[15:0];
        if (!param_req_received) param_resp_received_first <= 1'b1;
      end
      if (req_accepted && req_kind == MSG_PARAM) param_req_seen_sent <= 1'b1;
      if (resp_accepted && resp_kind == MSG_PARAM) param_resp_seen_sent <= 1'b1;
    end
  end

  logic [3:0] common_data_rate;
  logic [15:0] expected_local_resp, expected_remote_resp, param_bits_compared;
  logic params_compatible, clock_phase_applies;
  assign expected_local_resp = resolve_param(local_param_bits,
      remote_param_req);
  assign expected_remote_resp = resolve_param(remote_param_req,
      local_param_bits);
  assign common_data_rate = expected_local_resp[3:0];

  // Clock Phase has no effect below 24 GT/s, so a remote die that reflects the
  // local bit there is still compatible
  assign clock_phase_applies = common_data_rate == 4'h4 ||
      common_data_rate == 4'h5;
  assign param_bits_compared = clock_phase_applies ?
      PARAM_RESP_FIELDS : PARAM_RESP_FIELDS & ~16'h0400;
  assign params_compatible = (remote_param_resp & param_bits_compared) ==
      (expected_remote_resp & param_bits_compared);

  // Last exchange of the current sub-state in each direction, before this cycle
  logic [2:0] state_q;
  logic last_resp_received_now, last_resp_sent_now, last_resp_received_q,
      last_resp_sent_q;
  logic last_resp_received, last_resp_sent;
  assign last_resp_received_now = rx_resp_to_local && rx_ready &&
      is_last_exchange(rx_resp_kind) &&
                                  substate_of_kind(rx_resp_kind) == state;
  assign last_resp_sent_now = resp_accepted && is_last_exchange(resp_kind) &&
                              substate_of_kind(resp_kind) == state;
  assign last_resp_received = state == state_q && last_resp_received_q;
  assign last_resp_sent = state == state_q && last_resp_sent_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      state_q <= SUBSTATE_PARAM;
      last_resp_received_q <= 1'b0;
      last_resp_sent_q <= 1'b0;
    end else begin
      state_q <= state;
      last_resp_received_q <= last_resp_received || last_resp_received_now;
      last_resp_sent_q <= last_resp_sent || last_resp_sent_now;
    end
  end

  // Local side of the repair sub-states. The results are those that the remote
  // die reported.
  logic pattern_done_seen, pattern_start_seen, calibration_done_seen;
  logic clock_result_passed, valtrain_result_passed;
  logic [1:0] reader_type_q;
  logic reader_consecutive_q, reader_aggregate_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      pattern_done_seen <= 1'b0;
      pattern_start_seen <= 1'b0;
      calibration_done_seen <= 1'b0;
      clock_result_passed <= 1'b0;
      valtrain_result_passed <= 1'b0;
      reader_type_q <= '0;
      reader_consecutive_q <= 1'b0;
      reader_aggregate_q <= 1'b0;
    end else begin
      if (req_accepted) begin
        pattern_done_seen <= 1'b0;
        pattern_start_seen <= 1'b0;
      end
      if (pw_req_valid && pw_req_ready) pattern_start_seen <= 1'b1;
      if (pw_complete) pattern_done_seen <= 1'b1;
      if (cal_done && state == SUBSTATE_CAL) calibration_done_seen <= 1'b1;
      if (rx_resp_to_local && rx_ready && rx_resp_kind == MSG_REPAIRCLK_RESULT) begin
        clock_result_passed <= &rx_info[2:0];
      end
      if (rx_resp_to_local && rx_ready && rx_resp_kind == MSG_REPAIRVAL_RESULT) begin
        valtrain_result_passed <= rx_info[0];
      end
      if (pr_window_accepted) begin
        reader_type_q <= pr_req_type;
        reader_consecutive_q <= pr_req_consecutive;
        reader_aggregate_q <= pr_req_aggregate;
      end
    end
  end

  logic link_is_x8, reversal_has_majority, reversal_retried, test_done_seen,
      test_running_q, degrade_resp_seen_sent;

  // High if the remote die had finished REPAIRMB before the last local round
  logic local_round_is_alone;
  logic [N_LANES-1:0] test_lanes_passed;
  logic [2:0] tx_code_at_test_start, rx_code_at_test_start, received_lane_code;
  logic [N_LANES-1:0] rx_lanes;
  assign link_is_x8 = loc_x8 || remote_param_req[13];
  assign rx_lanes = rx_payload[N_LANES-1:0];
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      reversal_has_majority <= 1'b0;
      reversal_retried <= 1'b0;
      test_done_seen <= 1'b0;
      test_running_q <= 1'b0;
      test_lanes_passed <= '0;
      degrade_resp_seen_sent <= 1'b0;
      local_round_is_alone <= 1'b0;
      tx_code_at_test_start <= '0;
      rx_code_at_test_start <= '0;
      received_lane_code <= '0;
    end else begin
      if (rx_resp_to_local && rx_ready && rx_resp_kind == MSG_REVERSAL_RESULT) begin
        reversal_has_majority <= link_is_x8 ? $countones(rx_lanes[7:0]) > 4 :
                                 $countones(rx_lanes) > N_LANES / 2;
      end
      if (req_accepted && req_kind == MSG_REVERSAL_CLEAR &&
          local_req_kind == MSG_REVERSAL_RESULT) begin
        reversal_retried <= 1'b1;
      end
      if (req_accepted) test_done_seen <= 1'b0;
      if (req_accepted) begin
        local_round_is_alone <= req_kind == MSG_REPAIRMB_DEGRADE &&
        remote_repairmb_over;
      end
      if (d2c_tx_done) test_done_seen <= 1'b1;
      test_running_q <= d2c_tx_start;

      // Width from which a REPAIRMB pattern run starts
      if (d2c_tx_start && !test_running_q) begin
        tx_code_at_test_start <= tx_code;
        rx_code_at_test_start <= rx_code;
        degrade_resp_seen_sent <= 1'b0;
      end

      // Receiver Lanes that the last round disabled are the same for both
      // dies, so remote reports for those Lanes are meaningless and none of the
      // Lanes is usable. Valid frames every Lane, so without Valid no Lane is
      // usable.
      if (d2c_tx_start && d2c_tx_results_valid) begin
        test_lanes_passed <= d2c_tx_valid_pass ?
          d2c_tx_results & N_LANES'(lanes_of_code(remote_rx_code,
              link_is_x8)) : '0;
      end
      if (resp_accepted && resp_kind == MSG_REPAIRMB_DEGRADE) begin
        degrade_resp_seen_sent <= 1'b1;
      end
      if (rx_remote_req && rx_req_kind == MSG_REPAIRMB_DEGRADE) begin
        received_lane_code <= rx_lane_code;
      end
    end
  end

  logic width_changed;
  assign width_changed = tx_code != tx_code_at_test_start ||
      rx_code != rx_code_at_test_start;

  // Lane Map code of the local Transmitter after a REPAIRMB pattern run
  function automatic logic [2:0] degraded_lane_code(
      input logic [2:0] cur,
      input logic [N_LANES-1:0]
                                                        pass,
      input logic x8);
    logic [15:0] kept, fail;
    logic lower_half_failed, upper_half_failed;
    case (cur)
      3'b011: kept = x8 ? 16'h00FF : 16'hFFFF;
      3'b001: kept = 16'h00FF;
      3'b010: kept = 16'hFF00;
      3'b100: kept = 16'h000F;
      3'b101: kept = 16'h00F0;
      default: kept = '0;
    endcase
    fail = kept & ~16'(pass);
    if (fail == '0) return cur;
    if (cur != 3'b011) return 3'b000;
    lower_half_failed = x8 ? |fail[3:0] : |fail[7:0];
    upper_half_failed = x8 ? |fail[7:4] : |fail[15:8];
    if (lower_half_failed && upper_half_failed) return 3'b000;
    if (upper_half_failed) return x8 ? 3'b100 : 3'b001;
    return x8 ? 3'b101 : 3'b010;
  endfunction

  // Target Link Width of x8 narrows a x16 code to Lanes 0 to 7. When PARAM
  // negotiated x8, the code already means those Lanes.
  logic [2:0] expected_tx_code, degraded_code_from_test;
  assign degraded_code_from_test = degraded_lane_code(tx_code_at_test_start,
      test_lanes_passed, link_is_x8);
  assign expected_tx_code = !link_is_x8 && init_width_code == 3'b001 &&
                            degraded_code_from_test == 3'b011 ?
                                3'b001 : degraded_code_from_test;

  // Next req that the spec permits, given the last local req and the answer
  function automatic logic is_legal_next_req(input message_kind_t kind);
    case (kind)
      MSG_PARAM: return local_req_kind == MSG_NONE;
      MSG_CAL: return local_req_kind == MSG_PARAM && calibration_done_seen;
      MSG_REPAIRCLK_INIT: return local_req_kind == MSG_CAL;
      MSG_REPAIRCLK_RESULT: begin
        return local_req_kind == MSG_REPAIRCLK_INIT &&
            pattern_done_seen;
      end
      MSG_REPAIRCLK_DONE: begin
        return local_req_kind == MSG_REPAIRCLK_RESULT &&
            clock_result_passed;
      end
      MSG_REPAIRVAL_INIT: return local_req_kind == MSG_REPAIRCLK_DONE;
      MSG_REPAIRVAL_RESULT: begin
        return local_req_kind == MSG_REPAIRVAL_INIT &&
            pattern_done_seen;
      end
      MSG_REPAIRVAL_DONE: begin
        return local_req_kind == MSG_REPAIRVAL_RESULT &&
            valtrain_result_passed;
      end
      MSG_REVERSAL_INIT: return local_req_kind == MSG_REPAIRVAL_DONE;
      MSG_REVERSAL_CLEAR: begin
        return local_req_kind == MSG_REVERSAL_INIT ||
               local_req_kind == MSG_REVERSAL_RESULT &&
                   !reversal_has_majority && !reversal_retried;
      end
      MSG_REVERSAL_RESULT: begin
        return local_req_kind == MSG_REVERSAL_CLEAR &&
            pattern_done_seen;
      end
      MSG_REVERSAL_DONE: begin
        return local_req_kind == MSG_REVERSAL_RESULT &&
            reversal_has_majority;
      end
      MSG_REPAIRMB_START: return local_req_kind == MSG_REVERSAL_DONE;
      MSG_REPAIRMB_DEGRADE: begin
        return (local_req_kind == MSG_REPAIRMB_START ||
            local_req_kind == MSG_REPAIRMB_DEGRADE) && test_done_seen;
      end
      MSG_REPAIRMB_END: begin
        return local_req_kind == MSG_REPAIRMB_DEGRADE &&
               (local_round_is_alone ||
                   degrade_resp_seen_sent && !width_changed &&
                   !remote_repeat_expected);
      end
      default: return 1'b0;
    endcase
  endfunction

  // Repair sub-states send each pattern once, after the init resp
  function automatic logic is_pattern_legal(input logic [1:0] pattern);
    case (state)
      SUBSTATE_REPAIRCLK: begin
        return local_req_kind == MSG_REPAIRCLK_INIT &&
            pattern == 2'd0;
      end
      SUBSTATE_REPAIRVAL: begin
        return local_req_kind == MSG_REPAIRVAL_INIT &&
            pattern == 2'd1;
      end
      SUBSTATE_REVERSALMB: begin
        return local_req_kind == MSG_REVERSAL_CLEAR &&
            pattern == 2'd2;
      end
      default: return 1'b1;
    endcase
  endfunction

  // In simulation an assert samples its own operands early, but not the
  // registers that a function reads beyond its arguments. always_comb, unlike
  // assign, is also sensitive to what the functions read.
  logic req_in_order, pattern_in_order;
  always_comb begin
    req_in_order = is_legal_next_req(req_kind);
    pattern_in_order = is_pattern_legal(pw_req_type);
  end

  // Every cause of an error for which the spec requires TRAINERROR. After a
  // reversal, a result fails only without a majority of the Lanes.
  wire rx_has_majority = link_is_x8 ? $countones(rx_lanes[7:0]) > 4 :
                            $countones(rx_lanes) > N_LANES / 2;
  logic error_cause_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) error_cause_seen <= 1'b0;
    else if (rx_resp_to_local && rx_ready &&
             (rx_resp_kind == MSG_REPAIRCLK_RESULT && !(&rx_info[2:0]) ||
              rx_resp_kind == MSG_REPAIRVAL_RESULT && !rx_info[0] ||
              rx_resp_kind == MSG_REVERSAL_RESULT && reversal_retried &&
                  !rx_has_majority) ||
             req_accepted && req_kind == MSG_REPAIRMB_DEGRADE &&
                 req_info[2:0] == '0 ||
             rx_remote_req && rx_req_kind == MSG_REPAIRMB_DEGRADE &&
                 rx_lane_code == '0) begin
      error_cause_seen <= 1'b1;
    end
  end

  ///////////////////////
  // MBINIT assertions //
  ///////////////////////
  assert_mbinit_substates_in_order: assert property (
      state != SUBSTATE_DONE |=>
          state == $past(state) || state == $past(state) + 1
  );

  // Each sub-state ends after its last resp has been sent and received
  assert_mbinit_substate_left_after_last_resps: assert property (
      1 |=> state == $past(state) ||
        $past((last_resp_received || last_resp_received_now) && (last_resp_sent ||
            last_resp_sent_now))
  );

  // Only MBINIT messages are sent, with their spec encodings
  assert_mbinit_only_mbinit_messages_sent: assert property (
      (req_tx_valid |-> req_kind != MSG_NONE) and
      (rsp_tx_valid |-> resp_kind != MSG_NONE)
  );
  phy_message_props #(.HAS_RAW(1'b0)) u_req_message (
    .clk, .rst, .packet_mode(1'b1), .valid(req_tx_valid), .word(req_tx_data));
  phy_message_props #(.HAS_RAW(1'b0)) u_rsp_message (
    .clk, .rst, .packet_mode(1'b1), .valid(rsp_tx_valid), .word(rsp_tx_data));

  assert_mbinit_req_in_substate_one_at_a_time: assert property (
      req_accepted |-> substate_of_kind(req_kind) == state && !local_req_pending
  );

  assert_mbinit_resp_to_pending_req: assert property (
      resp_accepted |-> remote_req_pending && resp_kind == remote_last_kind
  );

  assert_mbinit_remote_message_accepted: assert property (
      rx_valid && !rx_other_block && !error |-> rx_ready
  );

  assert_mbinit_foreign_message_not_accepted: assert property (
      rx_valid && rx_other_block |-> !rx_ready
  );

  /////////////////////////
  // Progress assertions //
  /////////////////////////
  // The 8 ms timeout of the LTSM would hide a hang as a failed training. Each
  // step must therefore occur within a few cycles of the event that the spec
  // makes it wait for, with the sideband free. Those events are remote
  // messages, the engines, the receive clock of the PHY, software calibration
  // and a pause.
  localparam int PROMPT_CYCLES = 4;
  function automatic logic [3:0] saturating_increment(input logic [3:0] a);
    return a == '1 ? a : a + 4'd1;
  endfunction
  wire can_progress = start && !error && !error_cause_seen && !paused;

  // Nothing local changed in the last round, but the remote die named a new
  // code or finished first. Only the next remote message then shows how
  // REPAIRMB continues.
  wire wait_for_remote = local_round_is_alone ||
      remote_code_changed && !width_changed;

  // Both kinds of message share one sideband. The remote end req may arrive
  // while the last local degrade is pending, and the resp to the end req is
  // then sent first.
  wire end_resp_pending = remote_last_kind == MSG_REPAIRMB_END &&
      rsp_tx_valid && !rsp_tx_ready;
  logic req_due;
  always_comb begin
    req_due = 1'b0;
    for (int k = int'(MSG_PARAM); k <= int'(MSG_REPAIRMB_END); k++) begin
      if (substate_of_kind(message_kind_t'(k)) == state &&
          is_legal_next_req(message_kind_t'(k)) &&
          (message_kind_t'(k) != MSG_REPAIRMB_END || !wait_for_remote ||
              remote_last_kind == MSG_REPAIRMB_END)) begin
        req_due = can_progress && !local_req_pending && !end_resp_pending;
      end
    end
  end

  // Remote req can be answered once the local die has reached that step. An
  // init or clear req waits for the reader and its sampling clock, a result req
  // for the final verdict, and a degrade req for the local code, because the
  // local code may set both widths.
  logic degrade_req_seen_sent, resp_due, resp_blocked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) degrade_req_seen_sent <= 1'b0;
    else if (d2c_tx_start) degrade_req_seen_sent <= 1'b0;
    else if (req_accepted && req_kind == MSG_REPAIRMB_DEGRADE) begin
      degrade_req_seen_sent <= 1'b1;
    end
  end
  always_comb begin
    case (remote_last_kind)
      MSG_REPAIRCLK_INIT, MSG_REPAIRVAL_INIT, MSG_REVERSAL_INIT,
          MSG_REVERSAL_CLEAR: begin
        resp_blocked = !reader_armed && !(pr_req_ready && rx_clk_src_settled);
      end
      MSG_REPAIRCLK_RESULT, MSG_REPAIRVAL_RESULT, MSG_REVERSAL_RESULT: begin
        resp_blocked = !(pr_resp_valid && pr_verdict_final);
      end
      MSG_REPAIRMB_DEGRADE: resp_blocked = !degrade_req_seen_sent;
      default: resp_blocked = 1'b0;
    endcase
  end
  assign resp_due = can_progress && remote_req_pending &&
      substate_of_kind(remote_last_kind) == state && !resp_blocked;

  // Result req stops the comparison
  wire reader_stop_due = can_progress && remote_req_pending &&
      substate_of_kind(remote_last_kind) == state &&
    remote_last_kind inside {MSG_REPAIRCLK_RESULT, MSG_REPAIRVAL_RESULT,
        MSG_REVERSAL_RESULT};

  // Pattern after an init or clear resp
  wire pattern_due = can_progress && !local_req_pending &&
      !pattern_start_seen && !pattern_done_seen &&
    substate_of_kind(local_req_kind) == state &&
    local_req_kind inside {MSG_REPAIRCLK_INIT, MSG_REPAIRVAL_INIT,
        MSG_REVERSAL_CLEAR};

  // Local point test, and the local end of the remote test
  wire test_due = can_progress && state == SUBSTATE_REPAIRMB &&
      !local_req_pending && !test_done_seen &&
    (local_req_kind == MSG_REPAIRMB_START ||
        local_req_kind == MSG_REPAIRMB_DEGRADE && degrade_resp_seen_sent &&
     (width_changed ||
      remote_repeat_expected && (!remote_code_changed || remote_test_pending ||
          remote_test_done)));
  wire listen_due = can_progress && state == SUBSTATE_REPAIRMB &&
      remote_substate == SUBSTATE_REPAIRMB && !remote_req_pending &&
    !remote_test_done && !remote_stopped &&
        (remote_last_kind == MSG_REPAIRMB_START ||
                                             remote_last_kind ==
                                                 MSG_REPAIRMB_DEGRADE &&
                                                 remote_round_ended &&
                                             remote_repeats);
  wire exit_due = can_progress && state != SUBSTATE_DONE &&
      last_resp_received && last_resp_sent &&
    !(state == SUBSTATE_PARAM && pause_after_param);

  logic [3:0] req_wait_cycles, resp_wait_cycles, stop_wait_cycles,
      pattern_wait_cycles, test_wait_cycles, listen_wait_cycles;
  logic [3:0] exit_wait_cycles, done_wait_cycles, error_wait_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {req_wait_cycles, resp_wait_cycles, stop_wait_cycles, pattern_wait_cycles,
          test_wait_cycles} <= '0;
      {listen_wait_cycles, exit_wait_cycles, done_wait_cycles,
          error_wait_cycles} <= '0;
    end else begin
      req_wait_cycles <= req_due && req_tx_ready &&
          !req_accepted ? saturating_increment(req_wait_cycles) : '0;
      resp_wait_cycles <= resp_due && rsp_tx_ready &&
          !resp_accepted ? saturating_increment(resp_wait_cycles) : '0;
      stop_wait_cycles <= reader_stop_due &&
          !pr_done ? saturating_increment(stop_wait_cycles) : '0;
      pattern_wait_cycles <= pattern_due &&
          pw_req_ready ? saturating_increment(pattern_wait_cycles) : '0;
      test_wait_cycles <= test_due &&
          !d2c_tx_start ? saturating_increment(test_wait_cycles) : '0;
      listen_wait_cycles <= listen_due &&
          !d2c_rx_start ? saturating_increment(listen_wait_cycles) : '0;
      exit_wait_cycles <= exit_due ?
          saturating_increment(exit_wait_cycles) : '0;
      done_wait_cycles <= start && !error && state == SUBSTATE_DONE && !done ?
        saturating_increment(done_wait_cycles) : '0;
      error_wait_cycles <= start && error_cause_seen &&
          !error ? saturating_increment(error_wait_cycles) : '0;
    end
  end

  assert_mbinit_req_sent_in_time: assert property (
      req_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbinit_resp_sent_in_time: assert property (
      resp_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbinit_reader_stopped_in_time: assert property (
      stop_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbinit_pattern_started_in_time: assert property (
      pattern_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbinit_point_test_started_in_time: assert property (
      test_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbinit_responder_listens_in_time: assert property (
      listen_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbinit_substate_left_in_time: assert property (
      exit_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbinit_done_in_time: assert property (
      done_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbinit_error_raised_in_time: assert property (
      error_wait_cycles <= PROMPT_CYCLES
  );

  //////////////////////
  // PARAM assertions //
  //////////////////////
  // The req carries the local settings and nothing else
  assert_mbinit_param_req_fields: assert property (
      req_accepted && req_kind == MSG_PARAM |->
        req_payload == {48'h0, local_param_bits} && req_info == '0
  );

  assert_mbinit_param_req_sent_once: assert property (
      req_accepted && req_kind == MSG_PARAM |-> !param_req_seen_sent
  );

  assert_mbinit_param_resp_after_req: assert property (
      resp_accepted && resp_kind == MSG_PARAM |-> param_req_received
  );

  assert_mbinit_param_resp_sent_once: assert property (
      resp_accepted && resp_kind == MSG_PARAM |-> !param_resp_seen_sent
  );

  assert_mbinit_param_resp_data_rate: assert property (
      resp_accepted && resp_kind == MSG_PARAM |->
          resp_payload[3:0] == common_data_rate
  );

  assert_mbinit_param_resp_clock_mode: assert property (
      resp_accepted && resp_kind == MSG_PARAM |->
          resp_payload[9] == remote_param_req[9]
  );

  assert_mbinit_param_resp_clock_phase: assert property (
      resp_accepted && resp_kind == MSG_PARAM |->
          resp_payload[10] == expected_local_resp[10]
  );

  assert_mbinit_param_resp_sideband_extensions: assert property (
      resp_accepted && resp_kind == MSG_PARAM |->
          resp_payload[14] == expected_local_resp[14]
  );

  assert_mbinit_param_resp_tx_adjust_runtime: assert property (
      resp_accepted && resp_kind == MSG_PARAM |->
          resp_payload[15] == expected_local_resp[15]
  );

  assert_mbinit_param_resp_reserved_bits_zero: assert property (
      resp_accepted && resp_kind == MSG_PARAM |->
        (resp_payload & ~{48'h0, PARAM_RESP_FIELDS}) == '0 && resp_info == '0
  );

  // CAL follows only after both resps, with interoperable parameters
  assert_mbinit_param_left_with_compatible_values: assert property (
      state == SUBSTATE_PARAM |=> state == SUBSTATE_PARAM ||
        $past(param_resp_seen_sent && param_resp_received && params_compatible)
  );

  assert_mbinit_paused_param_holds: assert property (
      state == SUBSTATE_PARAM && pause_after_param |=> state == SUBSTATE_PARAM
  );

  // Training pauses only in PARAM, where the spec puts the pause point. A later
  // request must not stop a later state, because a pause disables that state's
  // timeout.
  assert_mbinit_pause_only_in_param: assert property (
      paused |-> state == SUBSTATE_PARAM
  );

  // While paused, the remote CAL Done req is a trigger to resume, and the only
  // one that MBInitSM raises. The Resume Training bit is passed to the LTSM.
  assert_mbinit_cal_done_req_resumes_pause: assert property (
      paused && rx_valid && rx_req_kind == MSG_CAL |-> pause_resume
  );

  assert_mbinit_resume_only_from_cal_done_req: assert property (
      pause_resume |-> paused && rx_valid && rx_req_kind == MSG_CAL
  );

  // Incompatible resp from the remote die is an error, and nothing else in
  // PARAM is
  assert_mbinit_incompatible_resp_is_error: assert property (
      param_req_received && param_resp_received && !params_compatible |=>
          interop_fail && error
  );

  assert_mbinit_interop_fail_only_if_incompatible: assert property (
      interop_fail |->
          param_req_received && param_resp_received && !params_compatible
  );

  assert_mbinit_param_error_only_from_interop: assert property (
      state == SUBSTATE_PARAM && error |-> interop_fail
  );

  assert_mbinit_negotiated_values: assert property (
      neg_valid |->
          param_req_received && param_resp_received && params_compatible &&
        neg_rate == common_data_rate && neg_mode == remote_param_req[9] &&
        neg_phase == expected_local_resp[10] &&
            neg_tarr == expected_local_resp[15] &&
        neg_sfes == expected_local_resp[14] &&
            neg_vswing == remote_param_req[8:4]
  );

  // Link is x8 if either die reports x8
  assert_mbinit_x8_if_either_die_reports: assert property (
      neg_valid |-> neg_x8 == (loc_x8 || remote_param_req[13])
  );

  assert_mbinit_req_header_fields: assert property (
      req_accepted |-> is_header_correct(req_tx_data)
  );

  assert_mbinit_resp_header_fields: assert property (
      resp_accepted |-> is_header_correct(rsp_tx_data)
  );

  // Mainband Transmitters are tri-stated
  assert_mbinit_transmitters_off_in_param_and_cal: assert property (
      state inside {SUBSTATE_PARAM, SUBSTATE_CAL} |->
        tx_data_en == '0 && !tx_clk_en && !tx_valid_en && !tx_track_en
  );

  /////////////////////////////////////////////
  // CAL, REPAIRCLK and REPAIRVAL assertions //
  /////////////////////////////////////////////
  // Reqs are sent in spec order, each after the previous one has been answered
  assert_mbinit_cal_req_in_order: assert property (
      req_accepted && req_kind == MSG_CAL |-> req_in_order
  );

  assert_mbinit_repairclk_reqs_in_order: assert property (
      req_accepted && substate_of_kind(req_kind) == SUBSTATE_REPAIRCLK |->
          req_in_order
  );

  assert_mbinit_repairval_reqs_in_order: assert property (
      req_accepted && substate_of_kind(req_kind) == SUBSTATE_REPAIRVAL |->
          req_in_order
  );

  assert_mbinit_calibration_in_cal: assert property (
      cal_start == (state == SUBSTATE_CAL)
  );

  // Only REPAIRCLK requests the clock-detect switch of the PHY, unless
  // bypassed. The PHY takes some time to switch its receive clock and to switch
  // it back, and no reader may arm while the clock source is the wrong one.
  assert_mbinit_rx_clock_switch_in_repairclk: assert property (
      rx_clk_from_txq_req == (!repair_clk_bypass && state == SUBSTATE_REPAIRCLK)
  );

  assert_mbinit_reader_armed_on_settled_clock: assert property (
      pr_window_accepted &&
          state inside {SUBSTATE_REPAIRCLK, SUBSTATE_REPAIRVAL} |->
          rx_clk_src_settled
  );

  cover_mbinit_reader_waits_for_switched_clock: cover property (
      $rose(pr_req_valid) && state == SUBSTATE_REPAIRCLK &&
          !$past(rx_clk_src_settled)
      ##[0:$] pr_window_accepted && state == SUBSTATE_REPAIRCLK
  );

  cover_mbinit_reader_waits_for_restored_clock: cover property (
      $rose(pr_req_valid) && state == SUBSTATE_REPAIRVAL &&
          !$past(rx_clk_src_settled)
      ##[0:$] pr_window_accepted && state == SUBSTATE_REPAIRVAL
  );

  // One clock repair or VALTRAIN pattern per init, after its resp
  assert_mbinit_repair_pattern_once_after_init: assert property (
      pw_req_valid && pw_req_ready &&
          state inside {SUBSTATE_REPAIRCLK, SUBSTATE_REPAIRVAL} |->
        pattern_in_order && !local_req_pending && !pattern_start_seen
  );

  assert_mbinit_failed_repair_result_is_error: assert property (
      rx_resp_to_local && rx_ready &&
        (rx_resp_kind == MSG_REPAIRCLK_RESULT && !(&rx_info[2:0]) ||
         rx_resp_kind == MSG_REPAIRVAL_RESULT && !rx_info[0]) |=> error
  );

  cover_mbinit_clock_repair_fails: cover property (
      rx_resp_to_local && rx_ready && rx_resp_kind == MSG_REPAIRCLK_RESULT &&
          !(&rx_info[2:0])
  );

  cover_mbinit_valtrain_fails: cover property (
      rx_resp_to_local && rx_ready && rx_resp_kind == MSG_REPAIRVAL_RESULT &&
          !rx_info[0]
  );

  assert_mbinit_error_only_for_listed_causes: assert property (
      error |-> error_cause_seen || interop_fail
  );

  // Init resp states that the receiver is ready, so the reader must be
  // armed for a per Lane comparison of 16 consecutive iterations
  assert_mbinit_reader_armed_at_clock_init_resp: assert property (
      resp_accepted && resp_kind == MSG_REPAIRCLK_INIT |->
        reader_armed && reader_type_q == 2'd0 && reader_consecutive_q &&
            !reader_aggregate_q
  );

  assert_mbinit_reader_armed_at_val_init_resp: assert property (
      resp_accepted && resp_kind == MSG_REPAIRVAL_INIT |->
        reader_armed && reader_type_q == 2'd1 && reader_consecutive_q &&
            !reader_aggregate_q
  );

  // Remote REPAIRMB pattern is Per Lane ID and judged as in REVERSALMB,
  // where a Lane passes on 16 iterations in a row
  assert_mbinit_repairmb_responder_uses_detection: assert property (
      d2c_rx_start |-> d2c_rx_detect && d2c_rx_type == 2'd2
  );

  // Every MBINIT pattern is continuous and passes on 16 of 128 iterations, so
  // the reader is given no length
  assert_mbinit_reader_in_continuous_mode: assert property (
      pr_req_valid |-> !pr_req_burst && pr_req_ui == '0
  );

  // Result resp carries the final verdict of the reader, after it has
  // stopped. With REPAIRCLK bypassed, every clock lane passes regardless of the
  // reader result.
  assert_mbinit_clock_result_is_reader_verdict: assert property (
      resp_accepted && resp_kind == MSG_REPAIRCLK_RESULT |->
        pr_done && pr_verdict_final &&
        resp_info[2:0] == (repair_clk_bypass ? 3'b111 : pr_resp_lanes[2:0]) &&
        resp_info[15:4] == '0 && resp_payload == '0
  );

  assert_mbinit_valtrain_result_is_reader_verdict: assert property (
      resp_accepted && resp_kind == MSG_REPAIRVAL_RESULT |->
        pr_done && pr_verdict_final && resp_info[0] == pr_resp_lanes[0] &&
        resp_info[15:2] == '0 && resp_payload == '0
  );

  // Clock repair is sent on both clock pins and on Track. The data and Valid
  // Transmitters stay tri-stated, because nothing enables Valid before the
  // Valid repair.
  assert_mbinit_clock_and_track_driven_in_repairclk: assert property (
      state == SUBSTATE_REPAIRCLK |->
          tx_clk_en && tx_track_en && tx_track_pattern
  );

  assert_mbinit_data_off_in_repairclk: assert property (
      start && state == SUBSTATE_REPAIRCLK |-> tx_data_en == '0
  );

  assert_mbinit_valid_off_in_repairclk: assert property (
      start && state == SUBSTATE_REPAIRCLK |-> !tx_valid_en
  );

  assert_mbinit_clock_receivers_on_in_repairclk: assert property (
      state == SUBSTATE_REPAIRCLK |-> rx_clk_en && rx_track_en
  );

  // Both Lane maps must give one width when REPAIRMB ends, which LogicalPhy
  // checks in Active
  function automatic logic [1:0] width_of_code(
      input logic [2:0] c, input logic x8);
    if (c == 3'b011) return x8 ? 2'd1 : 2'd2;
    if (c inside {3'b001, 3'b010}) return 2'd1;
    return c inside {3'b100, 3'b101} ? 2'd3 : 2'd0;
  endfunction

  assert_mbinit_widths_match_after_repairmb: assert property (
      state == SUBSTATE_DONE |->
          width_of_code(tx_code, link_is_x8) == width_of_code(rx_code,
          link_is_x8)
  );

  cover_mbinit_degraded_width_after_repairmb: cover property (
      state == SUBSTATE_DONE && tx_code != 3'b011 && tx_code != rx_code
  );

  // Remote die passes a Lane that it disabled, and the widths still end
  // equal
  logic passed_with_lanes_off;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) passed_with_lanes_off <= 1'b0;
    else if (!start) passed_with_lanes_off <= 1'b0;
    else if (d2c_tx_start && d2c_tx_results_valid &&
        remote_substate == SUBSTATE_REPAIRMB &&
             |(16'(d2c_tx_results) & lanes_of_code(tx_code, link_is_x8) &
               ~lanes_of_code(remote_rx_code, link_is_x8))) begin
      passed_with_lanes_off <= 1'b1;
    end
  end

  cover_mbinit_training_completes_after_lanes_off: cover property (
      state == SUBSTATE_DONE && passed_with_lanes_off
  );

  // Remote Receiver ends on the Lanes of the local Transmitter, which
  // mbtrain assumes at its start
  assert_mbinit_remote_rx_lanes_match_after_repairmb: assert property (
      state == SUBSTATE_DONE |->
          lanes_of_code(remote_rx_code, link_is_x8) == lanes_of_code(tx_code,
          link_is_x8)
  );

  // Data and clock are driven, and the TX domain holds them low outside the
  // pattern
  assert_mbinit_data_and_clock_driven_in_repairval: assert property (
      state == SUBSTATE_REPAIRVAL |-> &tx_data_en && tx_clk_en
  );

  // Each pattern is 128 iterations without a start req, so the request gives
  // either no length or that length
  assert_mbinit_pattern_length_of_128_iterations: assert property (
      pw_req_valid |-> !pw_req_burst && (pw_req_count == '0 ||
        pw_req_type == 2'd1 && pw_req_count == 16'd1024 ||
        pw_req_type == 2'd2 && pw_req_count == 16'd2048)
  );

  // Valid is tri-stated except while VALTRAIN is sent, which lasts until the
  // last word and its postamble have left the PHY, some words after the writer
  // completes. The clock may stop only after Valid has stayed low that long,
  // and a floating Valid does not stay low.
  logic valtrain_on_wire;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) valtrain_on_wire <= 1'b0;
    else if (pw_req_valid && pw_req_ready) begin
      valtrain_on_wire <= state == SUBSTATE_REPAIRVAL;
    end else if (!writer_pending && !pw_sending) valtrain_on_wire <= 1'b0;
  end

  assume_mbinit_writer_pending_means_sending: assume property (
      writer_pending |-> pw_sending
  );

  assert_mbinit_valid_driven_only_during_valtrain: assert property (
      state == SUBSTATE_REPAIRVAL && tx_valid_en |-> valtrain_on_wire
  );

  assert_mbinit_valid_driven_while_valtrain_sends: assert property (
      state == SUBSTATE_REPAIRVAL && valtrain_on_wire && pw_sending |->
          tx_valid_en
  );

  cover_mbinit_valid_released_after_postamble: cover property (
      state == SUBSTATE_REPAIRVAL && valtrain_on_wire && !writer_pending &&
          pw_sending ##[1:$]
      state == SUBSTATE_REPAIRVAL && !tx_valid_en
  );

  assert_mbinit_valid_receiver_on_in_repairval: assert property (
      state == SUBSTATE_REPAIRVAL |-> rx_clk_en && rx_valid_en
  );

  ///////////////////////////
  // REVERSALMB assertions //
  ///////////////////////////
  assert_mbinit_reversalmb_reqs_in_order: assert property (
      req_accepted && substate_of_kind(req_kind) == SUBSTATE_REVERSALMB |->
          req_in_order
  );

  // One Per Lane ID pattern per clear error, after its resp
  assert_mbinit_lane_id_pattern_once_after_clear: assert property (
      pw_req_valid && pw_req_ready && state == SUBSTATE_REVERSALMB |->
        pattern_in_order && !local_req_pending && !pattern_start_seen
  );

  // Reversal is applied only after a first pass without a majority, and stays
  // applied
  assert_mbinit_reversal_after_first_failed_pass: assert property (
      lane_reversal && !$past(lane_reversal) |->
        local_req_kind == MSG_REVERSAL_RESULT && !reversal_has_majority &&
            !reversal_retried
  );

  assert_mbinit_second_clear_req_after_reversal: assert property (
      req_accepted && req_kind == MSG_REVERSAL_CLEAR |->
        lane_reversal == (local_req_kind == MSG_REVERSAL_RESULT)
  );

  assert_mbinit_reversal_held: assert property (
      lane_reversal && state != SUBSTATE_PARAM |=> lane_reversal
  );

  // Second pass without a majority leads to TRAINERROR
  assert_mbinit_second_failed_pass_is_error: assert property (
      rx_resp_to_local && rx_ready && rx_resp_kind == MSG_REVERSAL_RESULT &&
          reversal_retried &&
        !(link_is_x8 ? $countones(rx_lanes[7:0]) > 4 :
                 $countones(rx_lanes) > N_LANES / 2) |=> error
  );

  // Reader is armed for Per Lane ID before the init and clear resps, with a
  // new window for the clear
  assert_mbinit_reader_armed_at_reversal_resps: assert property (
      resp_accepted &&
          resp_kind inside {MSG_REVERSAL_INIT, MSG_REVERSAL_CLEAR} |->
        reader_armed && reader_type_q == 2'd2 && reader_consecutive_q &&
            !reader_aggregate_q
  );

  // Reader is requested only while an init or clear req waits for the local
  // resp. The remote die sends its pattern only after that resp, so its clock
  // never restarts close to the arming, as pattern_reader_cross assumes.
  function automatic logic arms_reader(message_kind_t k);
    return k inside {MSG_REPAIRCLK_INIT, MSG_REPAIRVAL_INIT, MSG_REVERSAL_INIT,
        MSG_REVERSAL_CLEAR};
  endfunction

  assert_mbinit_reader_armed_only_during_exchange: assert property (
      pr_req_valid |->
          remote_req_pending && arms_reader(remote_last_kind) ||
          rx_remote_req && arms_reader(rx_req_kind)
  );

  // Two sideband messages in sequence separate the start of a window from the
  // next request, on which pattern_reader_cross relies. They are the local resp
  // and then the next remote init or clear req. Reset counts as both, because
  // SBINIT comes first.
  logic resp_sent_since_arming, req_received_since_arming, arming_req_received,
      reader_req_pending_q, reader_req_raised;
  assign reader_req_raised = pr_req_valid && !reader_req_pending_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) reader_req_pending_q <= 1'b0;
    else reader_req_pending_q <= pr_req_valid && !pr_req_ready;
  end
  assign arming_req_received = rx_remote_req && arms_reader(rx_req_kind);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      resp_sent_since_arming <= 1'b1;
      req_received_since_arming <= 1'b1;
    end else if (reader_req_raised || pr_window_accepted) begin
      resp_sent_since_arming <= 1'b0;
      req_received_since_arming <= 1'b0;
    end else begin
      if (resp_accepted && remote_req_pending && resp_kind == remote_last_kind) begin
        resp_sent_since_arming <= 1'b1;
      end
      if (resp_sent_since_arming && arming_req_received) begin
        req_received_since_arming <= 1'b1;
      end
    end
  end

  assert_mbinit_reader_requests_two_messages_apart: assert property (
      reader_req_raised |->
          req_received_since_arming ||
          resp_sent_since_arming && arming_req_received
  );
  logic reader_armed_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) reader_armed_seen <= 1'b0;
    else if (pr_window_accepted) reader_armed_seen <= 1'b1;
  end

  cover_mbinit_reader_armed_twice: cover property (
      pr_window_accepted && reader_armed_seen
  );

  // Per Lane results, of which x8 sends only the lower 8
  assert_mbinit_reversal_result_lanes: assert property (
      resp_accepted && resp_kind == MSG_REVERSAL_RESULT |->
        pr_done && pr_verdict_final && resp_info == '0 &&
        resp_payload[63:N_LANES] == '0 &&
        (link_is_x8 ? resp_payload[15:8] == '0 && resp_payload[7:0] ==
                  pr_resp_lanes[7:0] :
                resp_payload[N_LANES-1:0] == pr_resp_lanes)
  );

  // Everything is enabled, with no Track pattern, up to the handover to
  // MBTRAIN, whose first sub-state holds the Lanes low
  assert_mbinit_lanes_driven_from_reversalmb: assert property (
      state inside {SUBSTATE_REVERSALMB, SUBSTATE_REPAIRMB, SUBSTATE_DONE} |->
        &tx_data_en && tx_clk_en && tx_valid_en && tx_track_en &&
        !tx_track_pattern
  );

  assert_mbinit_receivers_on_from_reversalmb: assert property (
      state inside {SUBSTATE_REVERSALMB, SUBSTATE_REPAIRMB, SUBSTATE_DONE} |->
        rx_clk_en && rx_valid_en && &rx_data_en
  );

  /////////////////////////
  // REPAIRMB assertions //
  /////////////////////////
  assert_mbinit_repairmb_reqs_in_order: assert property (
      req_accepted && substate_of_kind(req_kind) == SUBSTATE_REPAIRMB |->
          req_in_order
  );

  // Pattern step starts after the start resp, or after a round that changed
  // a width on either die
  assert_mbinit_point_test_after_start_or_width_change: assert property (
      d2c_tx_start && !test_running_q |->
        state == SUBSTATE_REPAIRMB && !local_req_pending &&
        (local_req_kind == MSG_REPAIRMB_START ||
         local_req_kind == MSG_REPAIRMB_DEGRADE && degrade_resp_seen_sent &&
         (width_changed || remote_repeat_expected))
  );

  // 128 iterations of continuous Per Lane ID, compared per Lane
  assert_mbinit_point_test_setup: assert property (
      d2c_tx_start |-> d2c_tx_type == 2'd2 && d2c_data_pattern == 3'd1 &&
        d2c_valid_pattern == '0 && d2c_clock_phase == '0 && !d2c_burst_mode &&
        d2c_burst_count == 16'd2048 && d2c_idle_count == '0 &&
        d2c_iterations == 16'd1 && !d2c_aggregate
  );

  // Degrade req names the functional Transmitter Lanes
  assert_mbinit_degrade_req_lane_code: assert property (
      req_accepted && req_kind == MSG_REPAIRMB_DEGRADE |->
        req_info == {13'h0, expected_tx_code}
  );

  // Both widths are set when the apply degrade resp is sent
  assert_mbinit_lane_maps_set_at_degrade_resp: assert property (
      resp_accepted && resp_kind == MSG_REPAIRMB_DEGRADE |=>
        tx_code == expected_tx_code &&
        rx_code == (received_lane_code == 3'b011 ?
            expected_tx_code : received_lane_code)
  );

  // x8 remote die that names its Lanes 001b still trains, with every Lane or
  // fewer
  logic x8_named_001_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) x8_named_001_seen <= 1'b0;
    else if (state != SUBSTATE_REPAIRMB && state != SUBSTATE_DONE) begin
      x8_named_001_seen <= 1'b0;
    end else if (rx_remote_req && rx_req_kind == MSG_REPAIRMB_DEGRADE &&
        link_is_x8 &&
             rx_info[2:0] == 3'b001) x8_named_001_seen <= 1'b1;
  end

  cover_mbinit_x8_named_by_code_001: cover property (
      state == SUBSTATE_DONE && x8_named_001_seen && tx_code == 3'b011 &&
          rx_code == 3'b011
  );

  cover_mbinit_x8_named_001_then_x4: cover property (
      state == SUBSTATE_DONE && x8_named_001_seen && tx_code == 3'b100 &&
          rx_code == 3'b100
  );

  // Widths stay at the width that PARAM negotiated until REPAIRMB applies a
  // degrade, regardless of the Target Link Width
  assert_mbinit_widths_unchanged_before_repairmb: assert property (
      start && state != SUBSTATE_REPAIRMB && state != SUBSTATE_DONE |->
        tx_code == 3'b011 && rx_code == 3'b011
  );

  // 000b in either direction leads to TRAINERROR, as does an undefined code
  assert_mbinit_degrade_not_possible_is_error: assert property (
      req_accepted && req_kind == MSG_REPAIRMB_DEGRADE && req_info[2:0] == '0 ||
        rx_remote_req && rx_req_kind == MSG_REPAIRMB_DEGRADE && rx_lane_code == '0
        |-> ##[1:2] error
  );

  cover_mbinit_local_degrade_not_possible: cover property (
      req_accepted && req_kind == MSG_REPAIRMB_DEGRADE && req_info[2:0] == '0
  );

  cover_mbinit_remote_degrade_not_possible: cover property (
      rx_remote_req && rx_req_kind == MSG_REPAIRMB_DEGRADE && rx_info[2:0] == '0
  );

  // Remote die sends an undefined code, or a code of the other package
  cover_mbinit_remote_sends_undefined_code: cover property (
      rx_remote_req && rx_req_kind == MSG_REPAIRMB_DEGRADE &&
          rx_info[2:1] == 2'b11
  );

  cover_mbinit_remote_sends_code_of_other_package: cover property (
      rx_remote_req && rx_req_kind == MSG_REPAIRMB_DEGRADE &&
          rx_lane_code == '0 &&
      rx_info[2:0] == (remote_is_x8 ? 3'b010 : 3'b100)
  );

  ////////////
  // Covers //
  ////////////
  cover_mbinit_param_req_sent: cover property (
      req_accepted && req_kind == MSG_PARAM
  );

  // Remote resp arrives before the remote req, and PARAM still completes
  cover_mbinit_param_resp_before_req: cover property (
      param_resp_received_first && state == SUBSTATE_CAL
  );

  cover_mbinit_param_completes_with_x8: cover property (
      state == SUBSTATE_CAL && neg_valid && neg_x8
  );

  cover_mbinit_param_interop_error: cover property (interop_fail);

  // Remote die reflects the local Clock Phase bit at a rate where the bit
  // has no effect
  cover_mbinit_clock_phase_reflected_at_low_rate: cover property (
      state == SUBSTATE_CAL && local_param_bits[10] && remote_param_resp[10] &&
          !clock_phase_applies
  );

  cover_mbinit_pause_resumed: cover property (paused && pause_resume);

  cover_mbinit_repairclk_reached: cover property (state == SUBSTATE_REPAIRCLK);

  cover_mbinit_error_in_repairclk: cover property (
      state == SUBSTATE_REPAIRCLK && error
  );

  cover_mbinit_error_in_repairval: cover property (
      state == SUBSTATE_REPAIRVAL && error
  );

  cover_mbinit_reversalmb_reached: cover property (
      state == SUBSTATE_REVERSALMB
  );

  cover_mbinit_repairmb_with_reversal: cover property (
      state == SUBSTATE_REPAIRMB && lane_reversal
  );

  cover_mbinit_error_in_reversalmb: cover property (
      state == SUBSTATE_REVERSALMB && error
  );

  cover_mbinit_width_degraded: cover property (
      state == SUBSTATE_DONE && tx_code != rx_code && tx_code != init_width_code
  );

  cover_mbinit_width_x4: cover property (
      state == SUBSTATE_DONE && tx_code == 3'b100
  );

  // x8 target on a x16 Link ends in x8 in both directions
  cover_mbinit_target_width_x8: cover property (
      state == SUBSTATE_DONE && init_width_code == 3'b001 && !link_is_x8 &&
      tx_code == 3'b001 && rx_code == 3'b001
  );

  cover_mbinit_error_in_repairmb: cover property (
      state == SUBSTATE_REPAIRMB && error
  );

  // Remote apply degrade resp arrives before the remote req, and REPAIRMB
  // still completes, with the width kept or with both sides degraded
  logic degrade_resp_came_first;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) degrade_resp_came_first <= 1'b0;
    else if (rx_resp_to_local && rx_resp_kind == MSG_REPAIRMB_DEGRADE &&
        !remote_degrade_req_seen) begin
      degrade_resp_came_first <= 1'b1;
    end
  end

  cover_mbinit_degrade_resp_before_req: cover property (
      state == SUBSTATE_DONE && degrade_resp_came_first && tx_code == 3'b011 &&
          rx_code == 3'b011
  );

  cover_mbinit_degrade_resp_before_req_degraded: cover property (
      state == SUBSTATE_DONE && degrade_resp_came_first && tx_code == 3'b010 &&
          rx_code == 3'b001
  );

  // Fault on one side only leaves the first round with two different codes. A
  // remote die that narrows with the degrade it receives finishes after the
  // second round. The local die finishes with it if the local test found the
  // fault, and runs one more test alone if the remote test found it.
  logic local_fault_seen, remote_fault_seen, lone_round_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {local_fault_seen, remote_fault_seen, lone_round_seen} <= '0;
    else if (!start) begin
      {local_fault_seen, remote_fault_seen, lone_round_seen} <= '0;
    end else begin
      if (remote_round_complete && !remote_round_ended) begin
        if (local_req_code == 3'b010 && remote_req_code == 3'b011) begin
          local_fault_seen <= 1'b1;
        end
        if (local_req_code == 3'b011 && remote_req_code == 3'b010) begin
          remote_fault_seen <= 1'b1;
        end
      end
      if (local_round_is_alone) lone_round_seen <= 1'b1;
    end
  end
  wire ended_x8_upper_lanes = state == SUBSTATE_DONE && tx_code == 3'b010 &&
      rx_code == 3'b010;

  cover_mbinit_early_remote_local_fault: cover property (
      ended_x8_upper_lanes && r_early && local_fault_seen && !lone_round_seen
  );

  cover_mbinit_early_remote_remote_fault: cover property (
      ended_x8_upper_lanes && r_early && remote_fault_seen && lone_round_seen
  );

  // Remote die that narrows late requires a third test of both dies
  cover_mbinit_late_remote_local_fault: cover property (
      ended_x8_upper_lanes && !r_early && r_follows && local_fault_seen &&
          !lone_round_seen
  );

  cover_mbinit_late_remote_remote_fault: cover property (
      ended_x8_upper_lanes && !r_early && r_follows && remote_fault_seen &&
          !lone_round_seen
  );

endmodule

bind MBInitView mbinit_sm_fv u_fv (.r_early(), .r_follows(), .*);

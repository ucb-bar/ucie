// Checks MBINIT at the sideband message level. The remote is a spec model
// that sends only what a compliant module may send next, in any timing.

module MBInitSM_checker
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
  input logic tx_clk_low,
  input logic tx_valid_en,
  input logic tx_track_en,
  input logic tx_track_pattern,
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
  input logic pw_complete,
  input logic pr_req_valid,
  input logic pr_req_ready,
  input logic [1:0] pr_req_type,
  input logic pr_req_aggregate,
  input logic [15:0] pr_req_threshold,
  input logic pr_req_consecutive,
  input logic pr_done,
  input logic pr_resp_valid,
  input logic pr_resp_ready,
  input logic [N_LANES-1:0] pr_resp_lanes,
  input logic pr_verdict_final,
  input logic d2c_tx_start,
  input logic [1:0] d2c_tx_type,
  input logic d2c_tx_done,
  input logic d2c_tx_results_valid,
  input logic [N_LANES-1:0] d2c_tx_results,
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
  input logic d2c_rx_done
);

  default clocking @(posedge clk); endclocking
  // MBINIT's own rules hold for a run. Once the LTSM stops it, only the
  // interface properties apply.
  logic ran;
  always_ff @(posedge clk or posedge rst)
    if (rst) ran <= 1'b0;
    else if (start) ran <= 1'b1;
  wire halted = ran && !start;
  default disable iff (rst || halted);

  // Control clocks between two remote messages, and between a local send
  // and the next remote message. One message is at least 96 UI on the wire.
  localparam int GAP = 4;

  // ==========================================================================
  // MBINIT message codes
  // ==========================================================================
  localparam logic [4:0] OP_NODATA = 5'b10010;
  localparam logic [4:0] OP_DATA = 5'b11011;
  localparam logic [7:0] CODE_REQ = 8'hA5;
  localparam logic [7:0] CODE_RSP = 8'hAA;

  // One kind per req and resp pair, in spec order
  typedef enum logic [3:0] {
    K_NONE,
    K_PARAM,
    K_CAL,
    K_CLK_INIT,
    K_CLK_RESULT,
    K_CLK_DONE,
    K_VAL_INIT,
    K_VAL_RESULT,
    K_VAL_DONE,
    K_REV_INIT,
    K_REV_CLEAR,
    K_REV_RESULT,
    K_REV_DONE,
    K_RMB_START,
    K_RMB_DEGRADE,
    K_RMB_END
  } kind_t;

  // Substates in spec order, which is also the state port's numbering
  localparam logic [2:0] S_PARAM = 3'd0;
  localparam logic [2:0] S_CAL = 3'd1;
  localparam logic [2:0] S_CLK = 3'd2;
  localparam logic [2:0] S_VAL = 3'd3;
  localparam logic [2:0] S_REV = 3'd4;
  localparam logic [2:0] S_RMB = 3'd5;
  localparam logic [2:0] S_OUT = 3'd6;

  function automatic kind_t kind_of(input logic [7:0] subcode);
    case (subcode)
      8'h00: return K_PARAM;
      8'h02: return K_CAL;
      8'h03: return K_CLK_INIT;
      8'h04: return K_CLK_RESULT;
      8'h08: return K_CLK_DONE;
      8'h09: return K_VAL_INIT;
      8'h0A: return K_VAL_RESULT;
      8'h0C: return K_VAL_DONE;
      8'h0D: return K_REV_INIT;
      8'h0E: return K_REV_CLEAR;
      8'h0F: return K_REV_RESULT;
      8'h10: return K_REV_DONE;
      8'h11: return K_RMB_START;
      8'h14: return K_RMB_DEGRADE;
      8'h13: return K_RMB_END;
      default: return K_NONE;
    endcase
  endfunction

  function automatic logic [2:0] stage_of(input kind_t kind);
    case (kind)
      K_PARAM: return S_PARAM;
      K_CAL: return S_CAL;
      K_CLK_INIT, K_CLK_RESULT, K_CLK_DONE: return S_CLK;
      K_VAL_INIT, K_VAL_RESULT, K_VAL_DONE: return S_VAL;
      K_REV_INIT, K_REV_CLEAR, K_REV_RESULT, K_REV_DONE: return S_REV;
      default: return S_RMB;
    endcase
  endfunction

  // The exchange that ends each substate
  function automatic logic is_last(input kind_t kind);
    return kind inside {K_PARAM, K_CAL, K_CLK_DONE, K_VAL_DONE, K_REV_DONE,
                        K_RMB_END};
  endfunction

  // K_NONE for anything that is not a well formed MBINIT req or resp
  function automatic kind_t decode(input logic [127:0] msg,
                                   input logic resp);
    kind_t kind;
    logic with_data;
    kind = kind_of(msg[39:32]);
    with_data = kind == K_PARAM || (kind == K_REV_RESULT && resp);
    if (msg[21:14] != (resp ? CODE_RSP : CODE_REQ)) return K_NONE;
    if (msg[4:0] != (with_data ? OP_DATA : OP_NODATA)) return K_NONE;
    return kind;
  endfunction

  // The PARAM resp a module sends, from its own req and the one it answers
  function automatic logic [15:0] resolve(input logic [15:0] own,
                                          input logic [15:0] other);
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

  // Fields of a PARAM resp that are not reserved
  localparam logic [15:0] RESP_FIELDS = 16'hC60F;

  logic req_fire, rsp_fire;
  assign req_fire = req_tx_valid && req_tx_ready;
  assign rsp_fire = rsp_tx_valid && rsp_tx_ready;

  kind_t req_kind, rsp_kind, rx_req_kind, rx_rsp_kind;
  assign req_kind = decode(req_tx_data, 1'b0);
  assign rsp_kind = decode(rsp_tx_data, 1'b1);
  assign rx_req_kind = decode(rx_data, 1'b0);
  assign rx_rsp_kind = decode(rx_data, 1'b1);

  logic [15:0] req_info, rsp_info, rx_info;
  logic [63:0] req_payload, rsp_payload, rx_payload;
  assign req_info = req_tx_data[55:40];
  assign rsp_info = rsp_tx_data[55:40];
  assign rx_info = rx_data[55:40];
  assign req_payload = req_tx_data[127:64];
  assign rsp_payload = rsp_tx_data[127:64];
  assign rx_payload = rx_data[127:64];

  // Traffic for other blocks, such as the D2C point test
  logic rx_foreign;
  assign rx_foreign =
    rx_data[21:14] != CODE_REQ && rx_data[21:14] != CODE_RSP;

  logic [15:0] loc_bits;
  assign loc_bits = {loc_tarr, loc_sfes, loc_x8, loc_module_id, loc_phase,
                     loc_mode, loc_vswing, loc_rate};

  // ==========================================================================
  // LTSM side
  // ==========================================================================
  // What the LTSM promises, as link_training_sm proves it. It may stop MBINIT
  // at any time on its timeout. After that comes MBInitSM's share of what the
  // Trainer needs, where the Trainer sees the LTSM's code for our sub-state,
  // with TOMBTRAIN shown as REPAIRMB.
  logic [4:0] trn_state;
  assign trn_state = state <= 3'd5 ? 5'(state) + 5'h02 : 5'h07;
  TrainerIntf_props #(.LTSM_IS_DUT(1'b1), .PART(2)) u_trainer (
    .clk, .rst, .in_part(1'b1), .state(trn_state), .action_valid(1'b0),
    .action_ready(1'b0), .action_kind(1'b0), .action_test(1'b0),
    .result_valid(1'b0), .result_ready(1'b0), .init_cal_done(cal_done),
    .tx_dec_fire(1'b0), .tx_dec_finish(1'b0), .eng_start(1'b0),
    .eng_done(1'b0), .eng_sweep(1'b0), .eng_res(1'b0));

  LtsmToMBInit_props #(.LTSM_IS_DUT(1'b0)) u_ltsm (
    .clk, .rst, .start, .loc_valid, .loc_bits, .width_code(init_width_code),
    .loc_rate, .loc_sfes, .pause_after_param, .pause_resume);

  // MBINIT is entered after RESET loaded the width, as link_training_sm proves
  // (`assert_lt_width_loaded`)
  assume_width_reset: assume property (start |-> !width_reset);
  logic width_loaded;
  always_ff @(posedge clk or posedge rst)
    if (rst) width_loaded <= 1'b0;
    else if (width_reset) width_loaded <= 1'b1;
  assume_width_loaded: assume property (start |-> width_loaded);

  // The Tx point test requester and responder, as d2c_engines proves them.
  // MBInitSM promises them its side of the handshake.
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1), .RES_BEFORE(1'b1))
  u_d2c_tx (
    .clk, .rst, .stop(1'b0), .start(d2c_tx_start), .pattern(d2c_tx_type),
    .done(d2c_tx_done), .res_valid(d2c_tx_results_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b1), .RESPONDER(1'b1)) u_d2c_rx (
    .clk, .rst, .stop(1'b0), .start(d2c_rx_start), .pattern(d2c_rx_type),
    .done(d2c_rx_done), .res_valid(1'b0));

  // What MBInitSM promises the LTSM, which link_training_sm assumes
  MBInitToLtsm_props #(.MBINIT_IS_DUT(1'b1)) u_ltsm_view (
    .clk, .rst, .start, .done, .error, .step, .stall, .paused, .width_valid,
    .state, .interop_fail, .reversal(lane_reversal), .negotiated(neg_valid),
    .neg_bits, .adv_phase, .by8(neg_x8), .tx_code(apply_tx_code),
    .rx_code(apply_rx_code), .d2c_req_start(d2c_tx_start),
    .d2c_req_done(d2c_tx_done), .d2c_rsp_start(d2c_rx_start),
    .using_writer(pw_using), .using_reader(pr_using),
    .pw_fire(pw_req_valid && pw_req_ready), .loc_rate, .neg_rate,
    .sb_rx_valid(rx_valid), .sb_rx_data(rx_data), .req_rx_ready(rx_req_ready),
    .rsp_rx_ready(rx_rsp_ready));

  // ==========================================================================
  // Pattern engines and the D2C point test, as their targets prove them
  // ==========================================================================
  // The writer crossing host, as pattern_writer_cross proves it
  logic pw_open;
  PatternWriterHost_props #(.HOST_IS_DUT(1'b0)) u_pw_host (
    .clk, .rst, .req_valid(pw_req_valid), .req_ready(pw_req_ready),
    .complete(pw_complete));
  assign pw_open = u_pw_host.open;

  // The reader crossing host, as pattern_reader_cross proves it. MBINIT
  // reads no aggregate, and the host sees no LTSM reset here, as MBINIT is
  // reset with the LTSM.
  logic pr_fire, pr_armed;
  assign pr_fire = pr_req_valid && pr_req_ready;
  PatternReaderHost_props #(.HOST_IS_DUT(1'b0), .N_LANES(N_LANES)) u_pr_host (
    .clk, .rst, .ltsm_in_reset(1'b0), .req_valid(pr_req_valid),
    .req_ready(pr_req_ready), .done(pr_done), .resp_valid(pr_resp_valid),
    .resp_ready(pr_resp_ready), .resp_lanes(pr_resp_lanes),
    .resp_aggregate(1'b0), .verdict_final(pr_verdict_final));
  assign pr_armed = u_pr_host.armed;
  // The kinds of window MBINIT asks the reader for, which the reader assumes
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b1)) u_pr_kinds (
    .clk, .rst, .req_valid(pr_req_valid), .req_type(pr_req_type),
    .req_aggregate(pr_req_aggregate), .req_consecutive(pr_req_consecutive));
  // It holds the writer from its request to its complete, and the reader
  // from its request to its response, which link_training_sm assumes
  PatternWriterClient_props #(.CLIENT_IS_DUT(1'b1)) u_pw_client (
    .clk, .rst, .using_writer(pw_using), .req_valid(pw_req_valid),
    .req_ready(pw_req_ready), .complete(pw_complete));
  PatternReaderClient_props #(.CLIENT_IS_DUT(1'b1)) u_pr_client (
    .clk, .rst, .using_reader(pr_using), .req_valid(pr_req_valid),
    .req_ready(pr_req_ready), .resp_valid(pr_resp_valid),
    .resp_ready(pr_resp_ready));

  // ==========================================================================
  // Remote, a spec model of the other module's MBINIT
  // ==========================================================================
  logic [GAP-1:0] quiet;
  always_ff @(posedge clk or posedge rst)
    if (rst) quiet <= '0;
    else if (!start || rx_valid || req_fire || rsp_fire) quiet <= '0;
    else quiet <= {quiet[GAP-2:0], 1'b1};

  // The remote's substate and its requester
  logic [2:0] r_stage;
  kind_t r_last;
  logic r_wait, r_req_end, r_rsp_end;

  // Our outstanding req
  kind_t l_kind;
  logic l_wait;

  // What the remote has heard from us, which its next step depends on
  logic [15:0] r_param_req;
  logic clk_pass, val_pass, rev_majority, rev_second;

  logic [N_LANES-1:0] rev_lanes;
  logic r_x8;
  assign rev_lanes = rsp_payload[N_LANES-1:0];
  assign r_x8 = loc_x8 || r_param_req[13];

  // The remote in REPAIRMB. Both its widths start at the one PARAM
  // negotiated and change only on an apply degrade round, where its own
  // Target Link Width may narrow its code. Our code changing counts as a
  // width change too, since its Receiver may already mirror its own
  // Transmitter.
  logic [2:0] r_tx, r_rx, r_code, l_code, l_prev;
  logic r_round_req, r_round_rsp, r_round_end, r_repeat, r_stop, r_d2c_ok;
  logic r_round_done, r_rep_now;
  assign r_round_done = r_round_req && r_round_rsp && !r_wait;

  // Lane Map codes a module may degrade to from its current one
  function automatic logic degrade_ok(input logic [2:0] cur,
                                      input logic [2:0] code,
                                      input logic x8);
    if (code == cur || code == 3'b000) return 1'b1;
    if (cur != 3'b011) return 1'b0;
    return x8 ? code inside {3'b100, 3'b101} : code inside {3'b001, 3'b010};
  endfunction

  logic rx_req_ok, rx_rsp_ok;
  always_comb begin
    rx_req_ok = !r_wait && r_stage != S_OUT && rx_req_kind != K_NONE &&
                stage_of(rx_req_kind) == r_stage;
    case (rx_req_kind)
      K_CLK_RESULT: rx_req_ok &= r_last == K_CLK_INIT;
      K_CLK_DONE: rx_req_ok &= r_last == K_CLK_RESULT && clk_pass;
      K_VAL_RESULT: rx_req_ok &= r_last == K_VAL_INIT;
      K_VAL_DONE: rx_req_ok &= r_last == K_VAL_RESULT && val_pass;
      K_REV_CLEAR:
        rx_req_ok &= r_last == K_REV_INIT ||
                     r_last == K_REV_RESULT && !rev_majority && !rev_second;
      K_REV_RESULT: rx_req_ok &= r_last == K_REV_CLEAR;
      K_REV_DONE: rx_req_ok &= r_last == K_REV_RESULT && rev_majority;
      K_RMB_DEGRADE:
        rx_req_ok &= r_d2c_ok && !r_stop &&
                     degrade_ok(r_tx, rx_info[2:0], r_x8) &&
                     (r_last == K_RMB_START ||
                      r_last == K_RMB_DEGRADE && r_round_end && r_repeat);
      K_RMB_END:
        rx_req_ok &= r_last == K_RMB_DEGRADE && r_round_end && !r_repeat &&
                     !r_stop;
      default: rx_req_ok &= r_last == K_NONE;
    endcase
    rx_rsp_ok = l_wait && rx_rsp_kind == l_kind &&
                stage_of(l_kind) == r_stage &&
                (l_kind != K_RMB_DEGRADE || r_round_req && !r_stop);
  end

  assume_rx_gap: assume property (rx_valid |-> &quiet);
  assume_rx_legal: assume property (rx_valid |-> rx_foreign || rx_req_ok ||
                                rx_rsp_ok);

  // The remote's repeat call for the round in progress or just ended
  assign r_rep_now = r_round_end ? r_repeat :
    r_code != r_tx || (l_code == 3'b011 ? r_code : l_code) != r_rx ||
    l_code != l_prev;

  logic rx_req, rx_rsp;
  assign rx_req = rx_valid && rx_req_ok;
  assign rx_rsp = rx_valid && !rx_req_ok && rx_rsp_ok;

  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      r_stage <= S_PARAM;
      r_last <= K_NONE;
      r_wait <= 1'b0;
      r_req_end <= 1'b0;
      r_rsp_end <= 1'b0;
      l_kind <= K_NONE;
      l_wait <= 1'b0;
      r_param_req <= '0;
      clk_pass <= 1'b0;
      val_pass <= 1'b0;
      rev_majority <= 1'b0;
      rev_second <= 1'b0;
      r_tx <= 3'b011;
      r_rx <= 3'b011;
      r_code <= '0;
      l_code <= '0;
      l_prev <= 3'b011;
      r_round_req <= 1'b0;
      r_round_rsp <= 1'b0;
      r_round_end <= 1'b0;
      r_repeat <= 1'b0;
      r_stop <= 1'b0;
      r_d2c_ok <= 1'b0;
    end else begin
      if (!start) begin
        r_tx <= 3'b011;
        r_rx <= 3'b011;
        l_prev <= 3'b011;
      end
      if (d2c_rx_done && r_stage == S_RMB) r_d2c_ok <= 1'b1;
      if (req_fire && req_kind == K_RMB_DEGRADE) l_code <= req_info[2:0];
      if (rx_req && rx_req_kind == K_RMB_DEGRADE) begin
        r_code <= rx_info[2:0];
        r_round_req <= 1'b1;
        r_round_rsp <= 1'b0;
        r_round_end <= 1'b0;
        r_d2c_ok <= 1'b0;
      end
      if (rx_rsp && rx_rsp_kind == K_RMB_DEGRADE) r_round_rsp <= 1'b1;
      // The remote decides whether to repeat from its own widths
      if (r_round_done && !r_round_end) begin
        r_round_req <= 1'b0;
        r_round_end <= 1'b1;
        r_tx <= r_code;
        r_rx <= l_code == 3'b011 ? r_code : l_code;
        l_prev <= l_code;
        r_repeat <= r_code != r_tx ||
                    (l_code == 3'b011 ? r_code : l_code) != r_rx ||
                    l_code != l_prev;
        if (r_code == 3'b000 || l_code == 3'b000) r_stop <= 1'b1;
      end
      if (rx_req) begin
        r_last <= rx_req_kind;
        r_wait <= 1'b1;
        if (rx_req_kind == K_PARAM) r_param_req <= rx_payload[15:0];
        if (rx_req_kind == K_REV_CLEAR && r_last == K_REV_RESULT)
          rev_second <= 1'b1;
      end
      if (rsp_fire && r_wait && rsp_kind == r_last) begin
        r_wait <= 1'b0;
        if (is_last(r_last)) r_req_end <= 1'b1;
        if (rsp_kind == K_CLK_RESULT) clk_pass <= &rsp_info[2:0];
        if (rsp_kind == K_VAL_RESULT) val_pass <= rsp_info[0];
        if (rsp_kind == K_REV_RESULT)
          rev_majority <= r_x8 ? $countones(rev_lanes[7:0]) > 4 :
                          $countones(rev_lanes) > N_LANES / 2;
      end
      if (req_fire) begin
        l_wait <= 1'b1;
        l_kind <= req_kind;
      end
      if (rx_rsp) begin
        l_wait <= 1'b0;
        if (is_last(l_kind)) r_rsp_end <= 1'b1;
      end
      if (r_req_end && r_rsp_end) begin
        r_stage <= r_stage + 3'd1;
        r_last <= K_NONE;
        r_req_end <= 1'b0;
        r_rsp_end <= 1'b0;
      end
    end

  // ==========================================================================
  // Local bookkeeping
  // ==========================================================================
  // PARAM as each side said it
  logic got_req, got_resp, sent_req, sent_resp, resp_first;
  logic [15:0] remote_req, remote_resp;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      got_req <= 1'b0;
      got_resp <= 1'b0;
      sent_req <= 1'b0;
      sent_resp <= 1'b0;
      resp_first <= 1'b0;
      remote_req <= '0;
      remote_resp <= '0;
    end else begin
      if (rx_req && rx_req_kind == K_PARAM) begin
        got_req <= 1'b1;
        remote_req <= rx_payload[15:0];
      end
      if (rx_rsp && rx_rsp_kind == K_PARAM) begin
        got_resp <= 1'b1;
        remote_resp <= rx_payload[15:0];
        if (!got_req) resp_first <= 1'b1;
      end
      if (req_fire && req_kind == K_PARAM) sent_req <= 1'b1;
      if (rsp_fire && rsp_kind == K_PARAM) sent_resp <= 1'b1;
    end

  logic [3:0] common_rate;
  logic [15:0] own_resp;
  logic params_ok;
  assign own_resp = resolve(loc_bits, remote_req);
  assign common_rate = own_resp[3:0];
  assign params_ok =
    (remote_resp & RESP_FIELDS) == resolve(remote_req, loc_bits);

  // The last exchange of the current substate each way, before this cycle
  logic [2:0] state_q;
  logic got_last_now, sent_last_now, got_last_raw, sent_last_raw;
  logic got_last, sent_last;
  assign got_last_now = rx_rsp && rx_ready && is_last(rx_rsp_kind) &&
                        stage_of(rx_rsp_kind) == state;
  assign sent_last_now = rsp_fire && is_last(rsp_kind) &&
                         stage_of(rsp_kind) == state;
  assign got_last = state == state_q && got_last_raw;
  assign sent_last = state == state_q && sent_last_raw;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      state_q <= S_PARAM;
      got_last_raw <= 1'b0;
      sent_last_raw <= 1'b0;
    end else begin
      state_q <= state;
      got_last_raw <= got_last || got_last_now;
      sent_last_raw <= sent_last || sent_last_now;
    end

  // Our side of the repair substates. Results are what the remote reported.
  logic pat_done, pat_started, cal_seen;
  logic clk_ok, val_ok;
  logic [1:0] pr_type_q;
  logic pr_consecutive_q, pr_aggregate_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      pat_done <= 1'b0;
      pat_started <= 1'b0;
      cal_seen <= 1'b0;
      clk_ok <= 1'b0;
      val_ok <= 1'b0;
      pr_type_q <= '0;
      pr_consecutive_q <= 1'b0;
      pr_aggregate_q <= 1'b0;
    end else begin
      if (req_fire) begin
        pat_done <= 1'b0;
        pat_started <= 1'b0;
      end
      if (pw_req_valid && pw_req_ready) pat_started <= 1'b1;
      if (pw_complete) pat_done <= 1'b1;
      if (cal_done && state == S_CAL) cal_seen <= 1'b1;
      if (rx_rsp && rx_ready && rx_rsp_kind == K_CLK_RESULT)
        clk_ok <= &rx_info[2:0];
      if (rx_rsp && rx_ready && rx_rsp_kind == K_VAL_RESULT)
        val_ok <= rx_info[0];
      if (pr_fire) begin
        pr_type_q <= pr_req_type;
        pr_consecutive_q <= pr_req_consecutive;
        pr_aggregate_q <= pr_req_aggregate;
      end
    end

  // REVERSALMB and REPAIRMB on our side
  logic l_x8, rev_ok, rev_again, d2c_seen, d2c_on, rsp_degrade_sent;
  logic [N_LANES-1:0] d2c_pass;
  logic [2:0] w_tx0, w_rx0, rcv_code;
  logic [N_LANES-1:0] rx_lanes;
  assign l_x8 = loc_x8 || remote_req[13];
  assign rx_lanes = rx_payload[N_LANES-1:0];
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      rev_ok <= 1'b0;
      rev_again <= 1'b0;
      d2c_seen <= 1'b0;
      d2c_on <= 1'b0;
      d2c_pass <= '0;
      rsp_degrade_sent <= 1'b0;
      w_tx0 <= '0;
      w_rx0 <= '0;
      rcv_code <= '0;
    end else begin
      if (rx_rsp && rx_ready && rx_rsp_kind == K_REV_RESULT)
        rev_ok <= l_x8 ? $countones(rx_lanes[7:0]) > 4 :
                  $countones(rx_lanes) > N_LANES / 2;
      if (req_fire && req_kind == K_REV_CLEAR && l_kind == K_REV_RESULT)
        rev_again <= 1'b1;
      if (req_fire) d2c_seen <= 1'b0;
      if (d2c_tx_done) d2c_seen <= 1'b1;
      d2c_on <= d2c_tx_start;
      // The width a REPAIRMB pattern run starts from
      if (d2c_tx_start && !d2c_on) begin
        w_tx0 <= tx_code;
        w_rx0 <= rx_code;
        rsp_degrade_sent <= 1'b0;
      end
      if (d2c_tx_start && d2c_tx_results_valid) d2c_pass <= d2c_tx_results;
      if (rsp_fire && rsp_kind == K_RMB_DEGRADE) rsp_degrade_sent <= 1'b1;
      if (rx_req && rx_req_kind == K_RMB_DEGRADE) rcv_code <= rx_info[2:0];
    end

  logic width_changed;
  assign width_changed = tx_code != w_tx0 || rx_code != w_rx0;

  // Our Transmitter's Lane Map code after a REPAIRMB pattern run
  function automatic logic [2:0] degrade_code(input logic [2:0] cur,
                                              input logic [N_LANES-1:0] pass,
                                              input logic x8);
    logic [15:0] kept, fail;
    logic lower, upper;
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
    lower = x8 ? |fail[3:0] : |fail[7:0];
    upper = x8 ? |fail[7:4] : |fail[15:8];
    if (lower && upper) return 3'b000;
    if (upper) return x8 ? 3'b100 : 3'b001;
    return x8 ? 3'b101 : 3'b010;
  endfunction

  // A Target Link Width of x8 narrows a x16 code to Lanes 0 to 7. When
  // PARAM negotiated x8 the code already means those Lanes.
  logic [2:0] own_code, test_code;
  assign test_code = degrade_code(w_tx0, d2c_pass, l_x8);
  assign own_code = !l_x8 && init_width_code == 3'b001 &&
                    test_code == 3'b011 ? 3'b001 : test_code;

  // Lanes a Lane Map code turns on
  function automatic logic [15:0] code_lanes(input logic [2:0] c,
                                             input logic x8);
    case (c)
      3'b011: return x8 ? 16'h00FF : 16'hFFFF;
      3'b001: return 16'h00FF;
      3'b010: return 16'hFF00;
      3'b100: return 16'h000F;
      3'b101: return 16'h00F0;
      default: return '0;
    endcase
  endfunction

  // A Receiver Lane that is off detects no pattern, so the remote reports it
  // failed, as tx_d2c_responder proves (`assert_d2c_result_lanes`)
  assume_mbi_remote_rx_off: assume property (
    d2c_tx_results_valid && r_stage == S_RMB |->
      (16'(d2c_tx_results) & ~code_lanes(r_rx, l_x8)) == '0);

  // The req the spec allows next, given our last one and what came back
  function automatic logic req_next_ok(input kind_t kind);
    case (kind)
      K_PARAM: return l_kind == K_NONE;
      K_CAL: return l_kind == K_PARAM && cal_seen;
      K_CLK_INIT: return l_kind == K_CAL;
      K_CLK_RESULT: return l_kind == K_CLK_INIT && pat_done;
      K_CLK_DONE: return l_kind == K_CLK_RESULT && clk_ok;
      K_VAL_INIT: return l_kind == K_CLK_DONE;
      K_VAL_RESULT: return l_kind == K_VAL_INIT && pat_done;
      K_VAL_DONE: return l_kind == K_VAL_RESULT && val_ok;
      K_REV_INIT: return l_kind == K_VAL_DONE;
      K_REV_CLEAR:
        return l_kind == K_REV_INIT ||
               l_kind == K_REV_RESULT && !rev_ok && !rev_again;
      K_REV_RESULT: return l_kind == K_REV_CLEAR && pat_done;
      K_REV_DONE: return l_kind == K_REV_RESULT && rev_ok;
      K_RMB_START: return l_kind == K_REV_DONE;
      K_RMB_DEGRADE:
        return (l_kind == K_RMB_START || l_kind == K_RMB_DEGRADE) && d2c_seen;
      K_RMB_END:
        return l_kind == K_RMB_DEGRADE && rsp_degrade_sent && !width_changed &&
               !r_rep_now;
      default: return 1'b0;
    endcase
  endfunction

  // Patterns in the repair substates go out once, after the init resp
  function automatic logic pattern_ok(input logic [1:0] pattern);
    case (state)
      S_CLK: return l_kind == K_CLK_INIT && pattern == 2'd0;
      S_VAL: return l_kind == K_VAL_INIT && pattern == 2'd1;
      S_REV: return l_kind == K_REV_CLEAR && pattern == 2'd2;
      default: return 1'b1;
    endcase
  endfunction

  // In sim an assert samples its own operands early, but not the registers a
  // function reads beyond its arguments, so it would see those already updated.
  // always_comb, unlike assign, also wakes on what the functions read.
  logic req_ok, pat_ok;
  always_comb begin
    req_ok = req_next_ok(req_kind);
    pat_ok = pattern_ok(pw_req_type);
  end

  // Every cause of an error the spec sends to TRAINERROR
  logic err_cause;
  always_ff @(posedge clk or posedge rst)
    if (rst) err_cause <= 1'b0;
    else if (rx_rsp && rx_ready &&
             (rx_rsp_kind == K_CLK_RESULT && !(&rx_info[2:0]) ||
              rx_rsp_kind == K_VAL_RESULT && !rx_info[0] ||
              rx_rsp_kind == K_REV_RESULT && rev_again) ||
             req_fire && req_kind == K_RMB_DEGRADE && req_info[2:0] == '0 ||
             rx_req && rx_req_kind == K_RMB_DEGRADE && rx_info[2:0] == '0)
      err_cause <= 1'b1;

  // ==========================================================================
  // Assert, whole state
  // ==========================================================================
  // Substates go in spec order
  assert_mbi_order: assert property (
    state != S_OUT |=> state == $past(state) || state == $past(state) + 1);
  // Each substate ends once its last resp is sent and received
  assert_mbi_exit: assert property (
    1 |=> state == $past(state) ||
      $past((got_last || got_last_now) && (sent_last || sent_last_now)));

  // Only MBINIT messages go out, with their spec encodings
  assert_mbi_tx_known: assert property (
    (req_tx_valid |-> req_kind != K_NONE) and
    (rsp_tx_valid |-> rsp_kind != K_NONE));
  // A req belongs to the current substate, one at a time
  assert_mbi_req_stage: assert property (
    req_fire |-> stage_of(req_kind) == state && !l_wait);
  // A resp answers the remote's waiting req
  assert_mbi_rsp_owed: assert property (
    rsp_fire |-> r_wait && rsp_kind == r_last);

  // Every message a compliant remote sends is taken, and nothing else
  assert_mbi_no_drop: assert property (
    rx_valid && !rx_foreign && !error |-> rx_ready);
  assert_mbi_no_steal: assert property (rx_valid && rx_foreign |-> !rx_ready);

  // ==========================================================================
  // Assert, PARAM
  // ==========================================================================
  // The req carries the local settings and nothing else
  assert_mbi_param_req_fields: assert property (
    req_fire && req_kind == K_PARAM |->
      req_payload == {48'h0, loc_bits} && req_info == '0);
  assert_mbi_param_req_once: assert property (
    req_fire && req_kind == K_PARAM |-> !sent_req);

  // The resp answers a received req, once
  assert_mbi_param_resp_after_req: assert property (
    rsp_fire && rsp_kind == K_PARAM |-> got_req);
  assert_mbi_param_resp_once: assert property (
    rsp_fire && rsp_kind == K_PARAM |-> !sent_resp);

  // The PARAM resp fields
  assert_mbi_param_resp_rate: assert property (
    rsp_fire && rsp_kind == K_PARAM |-> rsp_payload[3:0] == common_rate);
  assert_mbi_param_resp_mode: assert property (
    rsp_fire && rsp_kind == K_PARAM |-> rsp_payload[9] == remote_req[9]);
  assert_mbi_param_resp_phase: assert property (
    rsp_fire && rsp_kind == K_PARAM |-> rsp_payload[10] == own_resp[10]);
  assert_mbi_param_resp_sfes: assert property (
    rsp_fire && rsp_kind == K_PARAM |-> rsp_payload[14] == own_resp[14]);
  assert_mbi_param_resp_tarr: assert property (
    rsp_fire && rsp_kind == K_PARAM |-> rsp_payload[15] == own_resp[15]);
  assert_mbi_param_resp_reserved: assert property (
    rsp_fire && rsp_kind == K_PARAM |->
      (rsp_payload & ~{48'h0, RESP_FIELDS}) == '0 && rsp_info == '0);

  // CAL only after both resps, with interoperable parameters
  assert_mbi_param_exit: assert property (
    state == S_PARAM |=> state == S_PARAM ||
      $past(sent_resp && got_resp && params_ok));
  // A paused PARAM holds
  assert_mbi_pause_hold: assert property (
    state == S_PARAM && pause_after_param |=> state == S_PARAM);
  // Training pauses only in PARAM, where the spec puts the pause point. A
  // request that comes later must not stop a later state, whose timeout the
  // pause turns off.
  assert_mbi_pause_where: assert property (paused |-> state == S_PARAM);

  // A wrong resp from the remote is an error, and only that is
  assert_mbi_param_interop_error: assert property (
    got_req && got_resp && !params_ok |=> interop_fail && error);
  assert_mbi_param_no_error: assert property (
    interop_fail |-> got_req && got_resp && !params_ok);
  assert_mbi_param_error_cause: assert property (
    state == S_PARAM && error |-> interop_fail);

  // What the LTSM takes as negotiated
  assert_mbi_param_negotiated: assert property (
    neg_valid |-> got_req && got_resp && params_ok &&
      neg_rate == common_rate && neg_mode == remote_req[9] &&
      neg_phase == own_resp[10] && neg_tarr == own_resp[15] &&
      neg_sfes == own_resp[14] && neg_vswing == remote_req[8:4]);
  // The link is x8 if either side said so
  assert_mbi_x8_mode: assert property (
    neg_valid |-> neg_x8 == (loc_x8 || remote_req[13]));

  // Mainband Transmitters tri-stated
  assert_mbi_param_tx_off: assert property (
    state inside {S_PARAM, S_CAL} |->
      tx_data_en == '0 && !tx_clk_en && !tx_valid_en && !tx_track_en);

  // ==========================================================================
  // Assert, CAL, REPAIRCLK and REPAIRVAL
  // ==========================================================================
  // Requests in spec order, each after the one before it was answered
  assert_mbi_cal_seq: assert property (
    req_fire && req_kind == K_CAL |-> req_ok);
  assert_mbi_clk_seq: assert property (
    req_fire && stage_of(req_kind) == S_CLK |-> req_ok);
  assert_mbi_val_seq: assert property (
    req_fire && stage_of(req_kind) == S_VAL |-> req_ok);

  // Calibration runs in CAL
  assert_mbi_cal_start: assert property (cal_start == (state == S_CAL));

  // The PHY's clock-detect switch is asked for through REPAIRCLK alone,
  // unless bypassed. This proof's PHY answers at once; the sequencer that
  // really answers is in the clock register block.
  assume_mbi_rx_clk_settled: assume property (rx_clk_src_settled);
  assert_mbi_rx_clk_req: assert property (
    rx_clk_from_txq_req == (!repair_clk_bypass && state == S_CLK));

  // One clock repair or VALTRAIN pattern per init, after its resp
  assert_mbi_repair_pattern: assert property (
    pw_req_valid && pw_req_ready && state inside {S_CLK, S_VAL} |->
      pat_ok && !l_wait && !pat_started);

  // A failed result leads to TRAINERROR
  assert_mbi_repair_fail: assert property (
    rx_rsp && rx_ready &&
      (rx_rsp_kind == K_CLK_RESULT && !(&rx_info[2:0]) ||
       rx_rsp_kind == K_VAL_RESULT && !rx_info[0]) |=> error);
  // A failed clock repair result, and a failed VALTRAIN result
  cover_mbi_repair_fail_clk: cover property (
    rx_rsp && rx_ready && rx_rsp_kind == K_CLK_RESULT && !(&rx_info[2:0]));
  cover_mbi_repair_fail_val: cover property (
    rx_rsp && rx_ready && rx_rsp_kind == K_VAL_RESULT && !rx_info[0]);
  assert_mbi_error_cause: assert property (error |-> err_cause || interop_fail);

  // The init resp says the receiver is ready, so the reader is armed for a
  // per lane compare of 16 consecutive iterations
  assert_mbi_clk_init_ready: assert property (
    rsp_fire && rsp_kind == K_CLK_INIT |->
      pr_armed && pr_type_q == 2'd0 && pr_consecutive_q && !pr_aggregate_q);
  assert_mbi_val_init_ready: assert property (
    rsp_fire && rsp_kind == K_VAL_INIT |->
      pr_armed && pr_type_q == 2'd1 && pr_consecutive_q && !pr_aggregate_q);

  // The result resp carries the reader's final verdict, after it stopped.
  // With REPAIRCLK bypassed, every clock lane passes whatever the reader saw.
  assert_mbi_clk_result: assert property (
    rsp_fire && rsp_kind == K_CLK_RESULT |->
      pr_done && pr_verdict_final &&
      rsp_info[2:0] == (repair_clk_bypass ? 3'b111 : pr_resp_lanes[2:0]) &&
      rsp_info[15:4] == '0 && rsp_payload == '0);
  assert_mbi_val_result: assert property (
    rsp_fire && rsp_kind == K_VAL_RESULT |->
      pr_done && pr_verdict_final && rsp_info[0] == pr_resp_lanes[0] &&
      rsp_info[15:2] == '0 && rsp_payload == '0);

  // Clock repair goes out on both clock pins and Track, with the data
  // Transmitters tri-stated. The Standard Package sequence says nothing of
  // Valid, so Valid is not checked.
  assert_mbi_clk_lanes: assert property (
    state == S_CLK |-> tx_clk_en && tx_track_en && tx_track_pattern);
  assert_mbi_clk_data_off: assert property (
    start && state == S_CLK |-> tx_data_en == '0);

  // Both Lane maps give one width once REPAIRMB ends, which LogicalPhy
  // checks in Active
  function automatic logic [1:0] width_of(input logic [2:0] c,
                                          input logic x8);
    if (c == 3'b011) return x8 ? 2'd1 : 2'd2;
    if (c inside {3'b001, 3'b010}) return 2'd1;
    return c inside {3'b100, 3'b101} ? 2'd3 : 2'd0;
  endfunction
  assert_mbi_width_match: assert property (
    state == S_OUT |-> width_of(tx_code, l_x8) == width_of(rx_code, l_x8));
  cover_mbi_width_degraded: cover property (
    state == S_OUT && tx_code != 3'b011 && tx_code != rx_code);
  // The remote's Receiver is left on our Transmitter's Lanes, which mbtrain
  // assumes as it starts
  assert_mbi_remote_rx: assert property (
    state == S_OUT |-> code_lanes(r_rx, l_x8) == code_lanes(tx_code, l_x8));

  // Data held low and the clock held low outside the pattern
  assert_mbi_val_lanes: assert property (
    state == S_VAL |-> &tx_data_en && tx_clk_en && tx_clk_low);
  // Valid is tri-stated except while VALTRAIN goes out
  assert_mbi_val_valid_off: assert property (
    state == S_VAL && tx_valid_en |-> pw_open);

  // ==========================================================================
  // Assert, REVERSALMB
  // ==========================================================================
  assert_mbi_rev_seq: assert property (
    req_fire && stage_of(req_kind) == S_REV |-> req_ok);
  // Per Lane ID once per clear error, after its resp
  assert_mbi_rev_pattern: assert property (
    pw_req_valid && pw_req_ready && state == S_REV |->
      pat_ok && !l_wait && !pat_started);
  // Reversal goes on only after a first pass without a majority, and stays
  assert_mbi_rev_reverse: assert property (
    lane_reversal && !$past(lane_reversal) |->
      l_kind == K_REV_RESULT && !rev_ok && !rev_again);
  assert_mbi_rev_second: assert property (
    req_fire && req_kind == K_REV_CLEAR |->
      lane_reversal == (l_kind == K_REV_RESULT));
  assert_mbi_rev_keep: assert property (
    lane_reversal && state != S_PARAM |=> lane_reversal);
  // A second pass without a majority leads to TRAINERROR
  assert_mbi_rev_fail: assert property (
    rx_rsp && rx_ready && rx_rsp_kind == K_REV_RESULT && rev_again &&
      !(l_x8 ? $countones(rx_lanes[7:0]) > 4 :
               $countones(rx_lanes) > N_LANES / 2) |=> error);

  // The reader is armed for Per Lane ID before the init and clear resps,
  // with a fresh window for the clear
  assert_mbi_rev_init_ready: assert property (
    rsp_fire && rsp_kind inside {K_REV_INIT, K_REV_CLEAR} |->
      pr_armed && pr_type_q == 2'd2 && pr_consecutive_q && !pr_aggregate_q);
  // Per lane results, with only the lower 8 sent when x8
  assert_mbi_rev_result: assert property (
    rsp_fire && rsp_kind == K_REV_RESULT |->
      pr_done && pr_verdict_final && rsp_info == '0 &&
      rsp_payload[63:N_LANES] == '0 &&
      (l_x8 ? rsp_payload[15:8] == '0 && rsp_payload[7:0] ==
                pr_resp_lanes[7:0] :
              rsp_payload[N_LANES-1:0] == pr_resp_lanes));

  // Everything on, Track low, clock low outside the pattern
  assert_mbi_rev_lanes: assert property (
    state inside {S_REV, S_RMB} |->
      &tx_data_en && tx_clk_en && tx_clk_low && tx_valid_en && tx_track_en &&
      !tx_track_pattern);

  // ==========================================================================
  // Assert, REPAIRMB
  // ==========================================================================
  assert_mbi_rmb_seq: assert property (
    req_fire && stage_of(req_kind) == S_RMB |-> req_ok);
  // The pattern step starts after the start resp, or after a round that changed
  // a width on either side
  assert_mbi_rmb_test_start: assert property (
    d2c_tx_start && !d2c_on |->
      state == S_RMB && !l_wait &&
      (l_kind == K_RMB_START ||
       l_kind == K_RMB_DEGRADE && rsp_degrade_sent &&
       (width_changed || r_rep_now)));
  // 128 iterations of continuous Per Lane ID, compared per lane
  assert_mbi_rmb_test_setup: assert property (
    d2c_tx_start |-> d2c_tx_type == 2'd2 && d2c_data_pattern == 3'd1 &&
      d2c_valid_pattern == '0 && d2c_clock_phase == '0 && !d2c_burst_mode &&
      d2c_burst_count == 16'd2048 && d2c_idle_count == '0 &&
      d2c_iterations == 16'd1 && !d2c_aggregate);
  // The degrade req names the functional Transmitter Lanes
  assert_mbi_rmb_code: assert property (
    req_fire && req_kind == K_RMB_DEGRADE |->
      req_info == {13'h0, own_code});
  // Both widths are set by the time the apply degrade resp goes out
  assert_mbi_rmb_width: assert property (
    rsp_fire && rsp_kind == K_RMB_DEGRADE |=>
      tx_code == own_code &&
      rx_code == (rcv_code == 3'b011 ? own_code : rcv_code));
  // Widths hold at the one PARAM negotiated until REPAIRMB applies a
  // degrade, whatever the Target Link Width
  assert_mbi_width_init: assert property (
    start && state != S_RMB && state != S_OUT |->
      tx_code == 3'b011 && rx_code == 3'b011);
  // 000b either way leads to TRAINERROR
  assert_mbi_rmb_fail: assert property (
    req_fire && req_kind == K_RMB_DEGRADE && req_info[2:0] == '0 ||
      rx_req && rx_req_kind == K_RMB_DEGRADE && rx_info[2:0] == '0
      |-> ##[1:2] error);
  // We send 000b, and the remote sends 000b
  cover_mbi_rmb_fail_ours: cover property (
    req_fire && req_kind == K_RMB_DEGRADE && req_info[2:0] == '0);
  cover_mbi_rmb_fail_remote: cover property (
    rx_req && rx_req_kind == K_RMB_DEGRADE && rx_info[2:0] == '0);

  // ==========================================================================
  // Cover
  // ==========================================================================
  cover_mbi_param_req: cover property (req_fire && req_kind == K_PARAM);
  // The remote's resp overtakes its req, and PARAM still completes
  cover_mbi_param_resp_first: cover property (resp_first && state == S_CAL);
  cover_mbi_param_exit: cover property (state == S_CAL && neg_valid && neg_x8);
  cover_mbi_param_interop_error: cover property (interop_fail);
  // The remote's CAL Done req resumes a paused PARAM
  cover_mbi_pause_resume: cover property (paused && pause_resume);
  cover_mbi_reach_clk: cover property (state == S_CLK);
  cover_mbi_clk_fail: cover property (state == S_CLK && error);
  cover_mbi_val_fail: cover property (state == S_VAL && error);
  cover_mbi_reach_rev: cover property (state == S_REV);
  cover_mbi_rev_reversed: cover property (state == S_RMB && lane_reversal);
  cover_mbi_rev_fail: cover property (state == S_REV && error);
  cover_mbi_rmb_degrade: cover property (
    state == S_OUT && tx_code != rx_code && tx_code != init_width_code);
  cover_mbi_rmb_x4: cover property (state == S_OUT && tx_code == 3'b100);
  // A x8 target on a x16 Link ends x8 both ways
  cover_mbi_rmb_target_x8: cover property (
    state == S_OUT && init_width_code == 3'b001 && !l_x8 &&
    tx_code == 3'b001 && rx_code == 3'b001);
  cover_mbi_rmb_fail: cover property (state == S_RMB && error);
  cover_mbi_done: cover property (done);

endmodule

bind MBInitView MBInitSM_checker u_checker (.*);

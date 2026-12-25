// Checks MBTRAIN for a Standard Package up to 32 GT/s, from the substate order
// down to each handshake and the LINKSPEED and REPAIR exits

module MBTrainSM_checker (
  input logic clk,
  input logic rst,
  input logic in_mbtrain,
  input logic training_action_valid,
  input logic training_action_ready,
  input logic training_action_bits_kind,
  input logic training_action_bits_testKind,
  input logic training_result_valid,
  input logic training_result_ready,
  input logic start,
  input logic ltsm_live,
  input logic goto_valid,
  input logic [1:0] retrain_target,
  input logic [3:0] max_rate,
  input logic by8,
  input logic [2:0] local_lanes,
  input logic [2:0] remote_lanes,
  input logic reg_change,
  input logic sw_degrade_valid,
  input logic [2:0] sw_degrade,
  input logic phy_in_retrain,
  input logic pll_lock,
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
  input logic [3:0] state,
  input logic done,
  input logic error,
  input logic stall_rcvd,
  input logic step,
  input logic freq_valid,
  input logic [3:0] freq,
  input logic idle_tx,
  input logic idle_rx,
  input logic clear_retrain,
  input logic pause,
  input logic paused,
  input logic pause_resume,
  input logic clear_busy,
  input logic tx_width_changed,
  input logic [2:0] new_local_lanes,
  input logic rx_width_changed,
  input logic [2:0] new_remote_lanes,
  input logic tx_pt_req_done,
  input logic tx_ew_req_done,
  input logic tx_ew_req_eyeSweepTestResults_valid,
  input logic rx_pt_req_done,
  input logic rx_pt_req_ptTestResults_valid,
  input logic rx_ew_req_done,
  input logic rx_ew_req_eyeSweepTestResults_valid,
  input logic tx_ew_resp_done,
  input logic rx_pt_resp_done,
  input logic rx_ew_resp_done,
  input logic rx_ew_resp_remoteEyeSweepTestResults_valid,
  input logic tx_pt_req_start,
  input logic tx_pt_req_ptTestResults_valid,
  input logic [15:0] tx_pt_results,
  input logic [15:0] tx_ew_results,
  input logic [15:0] rx_pt_results,
  input logic [15:0] rx_ew_results,
  input logic [15:0] peer_results,
  input logic [15:0] result_pass,
  input logic result_vpass,
  input logic training_remoteResult_valid,
  input logic training_remoteResult_ready,
  input logic [15:0] remote_pass,
  input logic remote_vpass,
  input logic [1:0] tx_pt_req_patternType,
  input logic tx_ew_req_start,
  input logic [1:0] tx_ew_req_patternType,
  input logic rx_pt_req_start,
  input logic [1:0] rx_pt_req_patternType,
  input logic rx_ew_req_start,
  input logic [1:0] rx_ew_req_patternType,
  input logic [1:0] tx_pt_resp_patternType,
  input logic tx_ew_resp_start,
  input logic [1:0] tx_ew_resp_patternType,
  input logic rx_pt_resp_start,
  input logic [1:0] rx_pt_resp_patternType,
  input logic rx_ew_resp_start,
  input logic [1:0] rx_ew_resp_patternType,
  input logic fwclk,
  input logic trk,
  input logic tx_pt_resp_start,
  input logic tx_pt_resp_done,
  input logic [3:0] req_state,
  input logic [3:0] resp_state,
  input logic [15:0] tx_data_en,
  input logic [15:0] rx_data_en,
  input logic lane_ctrl_txClkEn,
  input logic lane_ctrl_txClkHeldLow,
  input logic lane_ctrl_txValidEn,
  input logic lane_ctrl_txTrackEn,
  input logic lane_ctrl_rxClkEn,
  input logic lane_ctrl_rxValidEn
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst || off);

  // ==========================================================================
  // The LTSM
  // ==========================================================================
  // Set once MBTRAIN has started, and once the LTSM has stopped it without a
  // hand over, on its timeout, an error or a TRAINERROR. It does not come back
  // until reset. The module runs on unheard from then, so nothing is checked
  // past the cycle the LTSM gave up. dead also takes the module's own error,
  // and off waits a cycle on it so the error cycle itself is still checked.
  logic ran, dead_q, in_q, give_up, dead, off;
  logic [3:0] state_l;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      ran <= 1'b0;
      dead_q <= 1'b0;
      in_q <= 1'b0;
      state_l <= '0;
    end else begin
      if (start) ran <= 1'b1;
      if (dead) dead_q <= 1'b1;
      in_q <= in_mbtrain;
      state_l <= state;
    end
  assign give_up = in_mbtrain && (!start && !done || !ltsm_live) ||
    in_q && !in_mbtrain && !(state_l inside {4'd13, 4'd14});
  assign dead = dead_q || give_up || in_mbtrain && error;
  assign off = dead_q || give_up;

  // ==========================================================================
  // Substates and messages
  // ==========================================================================
  localparam logic [3:0] VALVREF = 4'd0, DATAVREF = 4'd1, SPEEDIDLE = 4'd2,
    TXSELFCAL = 4'd3, RXCLKCAL = 4'd4, VALTRAINCENTER = 4'd5,
    VALTRAINVREF = 4'd6, DATATRAINCENTER1 = 4'd7, DATATRAINVREF = 4'd8,
    RXDESKEW = 4'd9, DATATRAINCENTER2 = 4'd10, LINKSPEED = 4'd11,
    REPAIR = 4'd12, TO_PHYRETRAIN = 4'd13, TO_LINKINIT = 4'd14;

  localparam logic [7:0] REQ = 8'hB5, RESP = 8'hBA;
  localparam logic [7:0] LS_ERROR = 8'h16, LS_REPAIR = 8'h17,
    LS_SPEED = 8'h18, LS_DONE = 8'h19, LS_RETRAIN = 8'h1F;
  localparam logic [7:0] APPLY_DEGRADE = 8'h1E;

  // The MsgSubcodes of each substate's handshakes, in order.
  // LINKSPEED lists only its start, as the rest depends on the results.
  function automatic logic [7:0] step_sub(logic [3:0] s, logic [1:0] i);
    case (s)
      VALVREF: return i == 0 ? 8'h00 : 8'h01;
      DATAVREF: return i == 0 ? 8'h02 : 8'h03;
      SPEEDIDLE: return 8'h04;
      TXSELFCAL: return 8'h05;
      RXCLKCAL: return i == 0 ? 8'h06 : 8'h07;
      VALTRAINCENTER: return i == 0 ? 8'h08 : 8'h09;
      VALTRAINVREF: return i == 0 ? 8'h0A : 8'h0B;
      DATATRAINCENTER1: return i == 0 ? 8'h0C : 8'h0D;
      DATATRAINVREF: return i == 0 ? 8'h0E : 8'h10;
      RXDESKEW: return i == 0 ? 8'h11 : 8'h12;
      DATATRAINCENTER2: return i == 0 ? 8'h13 : 8'h14;
      LINKSPEED: return 8'h15;
      REPAIR: return i == 0 ? 8'h1B : i == 1 ? APPLY_DEGRADE : 8'h1D;
      default: return 8'hFF;
    endcase
  endfunction

  function automatic logic [1:0] steps(logic [3:0] s);
    case (s)
      SPEEDIDLE, TXSELFCAL, LINKSPEED: return 2'd1;
      REPAIR: return 2'd3;
      TO_PHYRETRAIN, TO_LINKINIT: return 2'd0;
      default: return 2'd2;
    endcase
  endfunction

  // The next substate in mainband training order, and each substate's last
  // step
  function automatic logic [3:0] next_of(logic [3:0] s);
    case (s)
      VALVREF: return DATAVREF;
      DATAVREF: return SPEEDIDLE;
      SPEEDIDLE: return TXSELFCAL;
      TXSELFCAL: return RXCLKCAL;
      RXCLKCAL: return VALTRAINCENTER;
      VALTRAINCENTER: return VALTRAINVREF;
      VALTRAINVREF: return DATATRAINCENTER1;
      DATATRAINCENTER1: return DATATRAINVREF;
      DATATRAINVREF: return RXDESKEW;
      RXDESKEW: return DATATRAINCENTER2;
      DATATRAINCENTER2: return LINKSPEED;
      REPAIR: return TXSELFCAL;
      default: return 4'hF;
    endcase
  endfunction

  // A substate whose exit is its last handshake
  function automatic logic fixed(logic [3:0] s);
    return s <= DATATRAINCENTER2 || s == REPAIR;
  endfunction

  function automatic logic is_msg(logic [127:0] w, logic [7:0] code,
                                  logic [7:0] sub);
    return w[4:0] == 5'b10010 && w[21:14] == code && w[39:32] == sub;
  endfunction

  // Matches every header field except CP and DP, with MsgInfo info
  function automatic logic sent_ok(logic [127:0] w, logic [7:0] code,
                                   logic [7:0] sub, logic [15:0] info);
    return is_msg(w, code, sub) && w[13:5] == '0 && w[28:22] == '0 &&
           w[31:29] == 3'b010 && w[55:40] == info && w[58:56] == 3'b110 &&
           w[61:59] == '0;
  endfunction

  // Lanes in use for a Logical Lane Map code. 011b is every Lane of the module.
  function automatic logic [15:0] kept(logic [2:0] code, logic x8);
    case (code)
      3'b001: return 16'h00FF;
      3'b010: return 16'hFF00;
      3'b011: return x8 ? 16'h00FF : 16'hFFFF;
      3'b100: return 16'h000F;
      3'b101: return 16'h00F0;
      default: return 16'h0000;
    endcase
  endfunction

  // The Lane Map codes a package can use. x8 has 011b for all its Lanes.
  function automatic logic pkg_code(logic [2:0] code, logic x8);
    return x8 ? code inside {3'b011, 3'b100, 3'b101}
              : code inside {3'b001, 3'b010, 3'b011};
  endfunction

  // The width after errors, as REPAIR picks it. x16 keeps the half without
  // errors, x8 likewise in halves of 4, and a half code with errors cannot
  // degrade.
  function automatic logic [2:0] degrade_to(logic [2:0] code, logic x8,
                                            logic [15:0] pass);
    logic [15:0] fail;
    logic lo, hi;
    fail = kept(code, x8) & ~pass;
    lo = x8 ? |fail[3:0] : |fail[7:0];
    hi = x8 ? |fail[7:4] : |fail[15:8];
    if (fail == '0) return code;
    if (code != 3'b011 || lo && hi) return 3'b000;
    if (x8) return lo ? 3'b101 : 3'b100;
    return lo ? 3'b010 : 3'b001;
  endfunction

  logic req_fire, resp_fire;
  assign req_fire = req_tx_valid && req_tx_ready;
  assign resp_fire = resp_tx_valid && resp_tx_ready;
  logic [7:0] req_sub, resp_sub;
  assign req_sub = req_tx_data[39:32];
  assign resp_sub = resp_tx_data[39:32];

  logic rx;
  assign rx = rx_valid && in_mbtrain;

  // ==========================================================================
  // The handshakes of the current substate
  // ==========================================================================
  // The model restarts whenever the module's substate changes, and the asserts
  // below check every change is one the spec allows
  logic [3:0] state_q;
  logic moved;
  assign moved = state != state_q;

  // Ours, each req answered before the next goes out
  logic [1:0] l_idx, r_idx;
  logic l_wait, l_fin, r_pend, r_fin;
  logic [1:0] l_idx_e, r_idx_e;
  logic l_wait_e, l_fin_e, r_pend_e, r_fin_e;
  assign l_idx_e = moved ? '0 : l_idx;
  assign l_wait_e = !moved && l_wait;
  assign l_fin_e = !moved && l_fin;
  assign r_idx_e = moved ? '0 : r_idx;
  assign r_pend_e = !moved && r_pend;
  assign r_fin_e = !moved && r_fin;

  logic [7:0] l_sub, r_sub;
  assign l_sub = step_sub(state, l_idx_e);
  assign r_sub = step_sub(state, r_idx_e);

  // The resp to our req, and the remote's next req. rx_data goes in as an
  // argument, since an assign wakes only on its operands.
  logic rx_l_resp, rx_r_req;
  assign rx_l_resp = rx && l_wait_e && is_msg(rx_data, RESP, l_sub);
  assign rx_r_req = rx && !r_pend_e && !r_fin_e && steps(state) != 0 &&
                    is_msg(rx_data, REQ, r_sub);
  logic l_step_req, r_step_resp;
  assign l_step_req = req_fire && !l_fin_e && req_sub == l_sub;
  assign r_step_resp = resp_fire && r_pend_e && resp_sub == r_sub;

  // Cycles since entry, since our last req, since our last resp, since the
  // remote's req, and since both last handshakes ended, each saturating at 3
  logic [1:0] st_age, l_age, r_age, pend_age, fin_age, got_age;
  logic [1:0] st_age_e;
  assign st_age_e = moved ? 2'd0 : st_age;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      state_q <= VALVREF;
      l_idx <= '0;
      r_idx <= '0;
      l_wait <= 1'b0;
      l_fin <= 1'b0;
      r_pend <= 1'b0;
      r_fin <= 1'b0;
      st_age <= '0;
      l_age <= 2'd3;
      r_age <= 2'd3;
      pend_age <= '0;
      fin_age <= '0;
      got_age <= 2'd3;
    end else begin
      state_q <= state;
      l_idx <= l_idx_e;
      r_idx <= r_idx_e;
      l_wait <= l_wait_e;
      l_fin <= l_fin_e;
      r_pend <= r_pend_e;
      r_fin <= r_fin_e;
      if (l_step_req) l_wait <= 1'b1;
      if (rx_l_resp) begin
        l_wait <= 1'b0;
        if (l_idx_e + 2'd1 == steps(state)) l_fin <= 1'b1;
        else l_idx <= l_idx_e + 2'd1;
      end
      if (rx_r_req) r_pend <= 1'b1;
      if (r_step_resp) begin
        r_pend <= 1'b0;
        if (r_idx_e + 2'd1 == steps(state)) r_fin <= 1'b1;
        else r_idx <= r_idx_e + 2'd1;
      end
      st_age <= st_age_e == 2'd3 ? st_age_e : st_age_e + 2'd1;
      l_age <= req_fire ? 2'd0 : l_age == 2'd3 ? l_age : l_age + 2'd1;
      r_age <= resp_fire ? 2'd0 : r_age == 2'd3 ? r_age : r_age + 2'd1;
      got_age <= rx_l_resp ? 2'd0 : got_age == 2'd3 ? got_age
                                                     : got_age + 2'd1;
      pend_age <= !r_pend_e || rx_r_req ? 2'd0
                : pend_age == 2'd3 ? pend_age : pend_age + 2'd1;
      fin_age <= !(l_fin_e && r_fin_e) ? 2'd0
               : fin_age == 2'd3 ? fin_age : fin_age + 2'd1;
    end

  // ==========================================================================
  // LINKSPEED
  // ==========================================================================
  // Our point test results, and what they call for
  logic [15:0] ls_pass;
  logic ls_res, ls_tested, ls_started;
  logic [15:0] pass_now;
  assign pass_now = ls_pass;
  logic ls_err, ls_can_degrade;
  assign ls_err = degrade_to(local_lanes, by8, pass_now) != local_lanes;
  assign ls_can_degrade = degrade_to(local_lanes, by8, pass_now) != 3'b000;

  // Ours sent and answered, and the remote's received and answered
  logic [4:0] l_sent, l_got, r_got, r_ans;
  localparam int E = 0, RP = 1, SD = 2, DN = 3, RT = 4;
  function automatic logic [4:0] ls_bit(logic [7:0] sub);
    case (sub)
      LS_ERROR: return 5'b00001;
      LS_REPAIR: return 5'b00010;
      LS_SPEED: return 5'b00100;
      LS_DONE: return 5'b01000;
      LS_RETRAIN: return 5'b10000;
      default: return 5'b00000;
    endcase
  endfunction

  logic in_ls, ls_on;
  assign in_ls = state == LINKSPEED && !moved;
  // Our side past its start handshake, and the remote's side
  assign ls_on = in_ls && l_fin_e;
  logic ls_r_on;
  assign ls_r_on = in_ls && r_fin_e;
  logic resp_tested;

  logic [4:0] rx_req_bits, rx_resp_bits, tx_req_bits, tx_resp_bits;
  assign rx_req_bits = rx && rx_data[4:0] == 5'b10010 &&
                       rx_data[21:14] == REQ ? ls_bit(rx_data[39:32]) : '0;
  assign rx_resp_bits = rx && rx_data[4:0] == 5'b10010 &&
                        rx_data[21:14] == RESP ? ls_bit(rx_data[39:32]) : '0;
  assign tx_req_bits = req_fire && req_tx_data[21:14] == REQ ?
                       ls_bit(req_sub) : '0;
  assign tx_resp_bits = resp_fire && resp_tx_data[21:14] == RESP ?
                        ls_bit(resp_sub) : '0;

  // A Retimer's done resp with the stall MsgInfo, after which the done req
  // goes again
  logic stall;
  assign stall = rx_resp_bits[DN] && rx_data[55:40] == 16'hFFFF;

  logic [4:0] l_sent_e, l_got_e, r_got_e, r_ans_e;
  assign l_sent_e = in_ls ? l_sent : '0;
  assign l_got_e = in_ls ? l_got : '0;
  assign r_got_e = in_ls ? r_got : '0;
  assign r_ans_e = in_ls ? r_ans : '0;

  // PHY_IN_RETRAIN as LINKSPEED found it
  logic ls_retrain;

  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      ls_pass <= '0;
      ls_res <= 1'b0;
      ls_tested <= 1'b0;
      ls_started <= 1'b0;
      resp_tested <= 1'b0;
      l_sent <= '0;
      l_got <= '0;
      r_got <= '0;
      r_ans <= '0;
      ls_retrain <= 1'b0;
    end else begin
      l_sent <= (l_sent_e | (ls_on ? tx_req_bits : '0)) &
                ~(ls_on && stall ? 5'b01000 : '0);
      l_got <= l_got_e | (ls_on && !stall ? rx_resp_bits & l_sent_e : '0);
      r_got <= r_got_e | (ls_r_on ? rx_req_bits : '0);
      r_ans <= r_ans_e | (ls_r_on ? tx_resp_bits & r_got_e : '0);
      if (!in_ls) begin
        ls_res <= 1'b0;
        ls_tested <= 1'b0;
        ls_started <= 1'b0;
        resp_tested <= 1'b0;
        ls_retrain <= phy_in_retrain;
      end else begin
        if (ls_on && tx_pt_req_start) ls_started <= 1'b1;
        if (ls_started && tx_pt_req_ptTestResults_valid) begin
          ls_pass <= tx_pt_results;
          ls_res <= 1'b1;
        end
        if (ls_started && tx_pt_req_done) ls_tested <= 1'b1;
        if (tx_pt_resp_start && tx_pt_resp_done) resp_tested <= 1'b1;
      end
    end

  logic ls_tested_e;
  assign ls_tested_e = ls_tested || ls_started && tx_pt_req_done;

  // LINKSPEED compares Runtime Link Test Control with its value at
  // PHYRETRAIN entry once, after its point test. Software may write it
  // meanwhile, so either value seen since the test ended will do.
  logic rc_hi, rc_lo, saw_change, saw_same;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      rc_hi <= 1'b0;
      rc_lo <= 1'b0;
    end else if (!in_ls || !ls_tested_e) begin
      rc_hi <= 1'b0;
      rc_lo <= 1'b0;
    end else begin
      if (reg_change) rc_hi <= 1'b1;
      else rc_lo <= 1'b1;
    end
  assign saw_change = rc_hi || ls_tested_e && reg_change;
  assign saw_same = rc_lo || ls_tested_e && !reg_change;

  // The remote's first req after its test, and whether it is one
  logic r_first;
  assign r_first = (r_got_e & 5'b11001) != '0;

  // ==========================================================================
  // SPEEDIDLE and the data rate
  // ==========================================================================
  // MBTRAIN starts at 4 GT/s, and each SPEEDIDLE sets the rate it picked
  logic [3:0] rate, picked;
  logic [3:0] came_from;
  logic locked;
  logic [3:0] from_e;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      rate <= '0;
      picked <= '0;
      came_from <= VALVREF;
      locked <= 1'b0;
    end else begin
      came_from <= from_e;
      locked <= !moved && locked;
      if (state == SPEEDIDLE && freq_valid) begin
        picked <= freq;
        // Locked at the rate picked, either one already in use or one
        // asked for since the cycle before
        if (pll_lock && (freq == rate || $past(freq_valid) &&
                         $past(freq) == freq)) locked <= 1'b1;
      end
      if (moved && state_q == SPEEDIDLE) rate <= picked;
    end

  assign from_e = moved ? state_q : came_from;
  logic degrade_entry;
  assign degrade_entry = from_e == LINKSPEED || from_e == TO_PHYRETRAIN ||
                         from_e == TO_LINKINIT;
  logic [3:0] want_rate;
  assign want_rate = from_e == DATAVREF ? max_rate : rate - 4'd1;

  // ==========================================================================
  // Assume, the remote and the LTSM
  // ==========================================================================
  // The remote follows the same handshakes. A req comes once the remote is
  // in the substate and its last req was answered, a resp only to our req,
  // and either takes at least 64 UI after what caused it.
  logic gen_ok;
  assign gen_ok =
    rx_r_req && r_age >= 2'd2 && st_age_e >= 2'd2 ||
    rx_l_resp && l_age >= 2'd2;

  // In LINKSPEED, after the start handshakes
  logic ls_req_ok, ls_resp_ok;
  logic [4:0] rq, rs;
  assign rq = rx_req_bits;
  assign rs = rx_resp_bits;
  // The remote asks for PHYRETRAIN only if it did not answer our error req,
  // and degrades speed only if it did not answer our exit to repair req
  assign ls_req_ok = ls_r_on && rq != '0 && r_age >= 2'd2 && resp_tested &&
    ((rq & 5'b11001) != '0 && !r_first ||
     (rq & 5'b00110) != '0 && r_got_e[E] && r_ans_e[E] &&
     (r_got_e & 5'b00110) == '0) &&
    !(rq[RT] && l_got_e[E]) && !(rq[SD] && l_got_e[RP]);
  assign ls_resp_ok = in_ls && rs != '0 && l_age >= 2'd2 &&
    (rs & l_sent_e & ~l_got_e) != '0 &&
    // The remote answers error only if not going to PHYRETRAIN, done only
    // when done itself, and repair only if not degrading speed
    !(rs[E] && r_got_e[RT]) &&
    !(rs[DN] && !r_got_e[DN]) &&
    !(rs[RP] && r_got_e[SD]) &&
    // Only a done resp may carry a MsgInfo, the Retimer stall
    (rs[DN] ? rx_data[55:40] inside {16'h0000, 16'hFFFF}
            : rx_data[55:40] == '0);

  assume_mbt_remote: assume property (
    rx && !dead |-> gen_ok || ls_req_ok || ls_resp_ok);

  // In LINKSPEED the point test gives its results to that state's test
  assume_mbt_results: assume property (
    in_ls && (tx_pt_req_done || tx_pt_req_ptTestResults_valid) |->
    ls_started && !ls_tested);
  assume_mbt_results_first: assume property (
    in_ls && tx_pt_req_done |-> ls_res && !tx_pt_req_ptTestResults_valid);

  // The eight Data to Clock engines, as d2c_engines proves them. MBTrainSM
  // promises them its side of the handshake.
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1), .RES_BEFORE(1'b1))
  u_d2c_tx_pt_req (
    .clk, .rst, .stop(off),
    .start(tx_pt_req_start), .pattern(tx_pt_req_patternType),
    .done(tx_pt_req_done), .res_valid(tx_pt_req_ptTestResults_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1), .RES_BEFORE(1'b1))
  u_d2c_tx_ew_req (
    .clk, .rst, .stop(off),
    .start(tx_ew_req_start), .pattern(tx_ew_req_patternType),
    .done(tx_ew_req_done), .res_valid(tx_ew_req_eyeSweepTestResults_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1))
  u_d2c_rx_pt_req (
    .clk, .rst, .stop(off),
    .start(rx_pt_req_start), .pattern(rx_pt_req_patternType),
    .done(rx_pt_req_done), .res_valid(rx_pt_req_ptTestResults_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1))
  u_d2c_rx_ew_req (
    .clk, .rst, .stop(off),
    .start(rx_ew_req_start), .pattern(rx_ew_req_patternType),
    .done(rx_ew_req_done), .res_valid(rx_ew_req_eyeSweepTestResults_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b0),
    .RESPONDER(1'b1))
  u_d2c_tx_pt_resp (
    .clk, .rst, .stop(off),
    .start(tx_pt_resp_start), .pattern(tx_pt_resp_patternType),
    .done(tx_pt_resp_done), .res_valid(1'b0));
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b0),
    .RESPONDER(1'b1))
  u_d2c_tx_ew_resp (
    .clk, .rst, .stop(off),
    .start(tx_ew_resp_start), .pattern(tx_ew_resp_patternType),
    .done(tx_ew_resp_done), .res_valid(1'b0));
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b0),
    .RESPONDER(1'b1))
  u_d2c_rx_pt_resp (
    .clk, .rst, .stop(off),
    .start(rx_pt_resp_start), .pattern(rx_pt_resp_patternType),
    .done(rx_pt_resp_done), .res_valid(1'b0));
  D2CHost_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1),
    .RESPONDER(1'b1))
  u_d2c_rx_ew_resp (
    .clk, .rst, .stop(off),
    .start(rx_ew_resp_start), .pattern(rx_ew_resp_patternType),
    .done(rx_ew_resp_done),
    .res_valid(rx_ew_resp_remoteEyeSweepTestResults_valid));
  // What the LTSM promises, as link_training_sm proves it. That covers the rate
  // within scope, the widths MBINIT leaves and the software target. After that
  // comes MBTrainSM's share of what the Trainer needs, on its own training
  // port. The Trainer sees the LTSM's code for our sub-state, with TOPHYRETRAIN
  // and TOLINKINIT shown as LINKSPEED, and the LTSM cuts the port outside
  // MBTRAIN and once it gives us up, until a hand over.
  logic [4:0] trn_state;
  assign trn_state = !in_mbtrain ? 5'h18 :
                     state <= 4'd12 ? 5'(state) + 5'h08 : 5'h13;
  TrainerIntf_props #(.LTSM_IS_DUT(1'b1), .PART(1)) u_trainer (
    .clk, .rst, .in_part(in_mbtrain && !u_ltsm_view.off),
    .state(trn_state),
    .action_valid(training_action_valid),
    .action_ready(training_action_ready),
    .action_kind(training_action_bits_kind),
    .action_test(training_action_bits_testKind),
    .result_valid(training_result_valid),
    .result_ready(training_result_ready), .init_cal_done(1'b0),
    .tx_dec_fire(1'b0), .tx_dec_finish(1'b0),
    .eng_start(tx_pt_req_start || tx_ew_req_start || rx_pt_req_start ||
               rx_ew_req_start),
    .eng_sweep(tx_ew_req_start || rx_ew_req_start),
    .eng_done(tx_pt_req_done || tx_ew_req_done || rx_pt_req_done ||
              rx_ew_req_done),
    .eng_res(tx_pt_req_ptTestResults_valid ||
             tx_ew_req_eyeSweepTestResults_valid ||
             rx_pt_req_ptTestResults_valid ||
             rx_ew_req_eyeSweepTestResults_valid));

  LtsmToMBTrain_props #(.LTSM_IS_DUT(1'b0)) u_ltsm (
    .clk, .rst, .in_mbtrain, .start, .live(ltsm_live), .done, .state,
    .goto_valid, .goto(retrain_target), .phy_in_retrain, .clear_retrain, .pause,
    .pause_resume, .local_lanes, .remote_lanes,
    .tx_width(tx_width_changed), .new_local(new_local_lanes),
    .rx_width(rx_width_changed), .new_remote(new_remote_lanes), .max_rate,
    .by8, .sw_valid(sw_degrade_valid), .sw_degrade, .sb_rx_valid(rx_valid),
    .sb_tx_ready(req_tx_ready || resp_tx_ready));
  // What the module promises the LTSM, which link_training_sm assumes
  MBTrainToLtsm_props #(.MBTRAIN_IS_DUT(1'b1)) u_ltsm_view (
    .clk, .rst, .in_mbtrain, .start, .live(ltsm_live), .done, .goto_valid,
    .goto(retrain_target),
    .step, .stall(stall_rcvd), .paused, .freq_valid, .clear_retrain,
    .tx_width(tx_width_changed), .rx_width(rx_width_changed), .error, .state,
    .phy_in_retrain, .fwclk, .trk, .local_lanes, .remote_lanes,
    .new_local(new_local_lanes), .new_remote(new_remote_lanes), .by8,
    .req_start({rx_ew_req_start, rx_pt_req_start, tx_ew_req_start,
                tx_pt_req_start}),
    .req_done({rx_ew_req_done, rx_pt_req_done, tx_ew_req_done,
               tx_pt_req_done}),
    .rsp_start({rx_ew_resp_start, rx_pt_resp_start, tx_ew_resp_start,
                tx_pt_resp_start}),
    .sb_rx_valid(rx_valid), .sb_rx_data(rx_data), .req_rx_ready,
    .rsp_rx_ready(resp_rx_ready));

  // ==========================================================================
  // Assert, the substate order
  // ==========================================================================
  // Each fixed substate goes to the next once both its last handshakes are
  // done, and nowhere else
  assert_mbt_next: assert property (
    moved && fixed(state_q) |-> state == next_of(state_q) && l_fin && r_fin);
  assert_mbt_exit: assert property (
    fixed(state) && fin_age == 2'd2 |-> 1'b0);

  // LINKINIT and PHYRETRAIN are reached only from LINKSPEED, and PHYRETRAIN
  // brings the module back to the resolved substate
  assert_mbt_leave: assert property (
    moved && (state == TO_LINKINIT || state == TO_PHYRETRAIN) |->
    state_q == LINKSPEED);
  assert_mbt_back: assert property (
    moved && (state_q == TO_LINKINIT || state_q == TO_PHYRETRAIN) |->
    $past(goto_valid && !in_mbtrain && !dead) &&
    state == ($past(retrain_target) == 2'd0 ? SPEEDIDLE :
              $past(retrain_target) == 2'd1 ? TXSELFCAL : REPAIR));
  assert_mbt_done: assert property (done == (state == TO_LINKINIT));
  // The requester and responder halves are always in the same substate
  // (helper)
  assert_mbt_halves: assert property (!dead |-> req_state == resp_state);

  // ==========================================================================
  // Assert, the handshakes
  // ==========================================================================
  // Our reqs go in order, one at a time, each well formed
  assert_mbt_req_word: assert property (
    req_fire && !dead && (fixed(state) || state == LINKSPEED && !l_fin_e)
    |-> l_step_req && !l_wait_e &&
        sent_ok(req_tx_data, REQ, l_sub,
                l_sub == APPLY_DEGRADE ? {13'b0, req_tx_data[42:40]} : '0));
  // The first req of a substate goes out at once
  assert_mbt_req_first: assert property (
    in_mbtrain && start && st_age_e >= 2'd1 && l_idx_e == 0 &&
    !l_wait_e && !l_fin_e && state != SPEEDIDLE && state != TXSELFCAL &&
    fixed(state) |-> req_tx_valid);

  // Each resp answers the remote's req, well formed, offered at once
  assert_mbt_resp_word: assert property (
    resp_fire && !dead && (fixed(state) || state == LINKSPEED && !r_fin_e)
    |-> r_step_resp && sent_ok(resp_tx_data, RESP, r_sub, '0));
  assert_mbt_resp_sent: assert property (
    r_pend_e && pend_age == 2'd2 && start && fixed(state) &&
    !(state == REPAIR && r_idx_e == 1) |-> resp_tx_valid);

  // A req or resp of the substate is always claimed, except a req on the
  // cycle the module raises its error, which ends the training anyway
  assert_mbt_claim: assert property (
    rx_l_resp && start |-> req_rx_ready);
  assert_mbt_claim_req: assert property (
    rx_r_req && start && !error |-> resp_rx_ready);

  // ==========================================================================
  // Assert, the Data to Clock tests of each substate
  // ==========================================================================
  // VALTRAIN trains Valid, LFSR the data (PatternSelect)
  localparam logic [1:0] P_VALTRAIN = 2'd1, P_LFSR = 2'd3;
  function automatic logic [1:0] want_pat(logic [3:0] s);
    return s inside {VALVREF, VALTRAINCENTER, VALTRAINVREF} ? P_VALTRAIN
                                                            : P_LFSR;
  endfunction
  // The substates whose tests the Transmitter or the Receiver starts
  function automatic logic tx_test(logic [3:0] s);
    return s inside {VALTRAINCENTER, DATATRAINCENTER1, DATATRAINCENTER2,
                     LINKSPEED};
  endfunction
  function automatic logic rx_test(logic [3:0] s);
    return s inside {VALVREF, DATAVREF, VALTRAINVREF, DATATRAINVREF,
                     RXDESKEW};
  endfunction

  // Each substate runs only its kind of test, with its pattern
  assert_mbt_test_tx: assert property (
    in_mbtrain && (tx_pt_req_start || tx_ew_req_start) |->
    tx_test(state) &&
    (!tx_pt_req_start || tx_pt_req_patternType == want_pat(state)) &&
    (!tx_ew_req_start || tx_ew_req_patternType == want_pat(state) &&
                         state != LINKSPEED));
  assert_mbt_test_rx: assert property (
    in_mbtrain && (rx_pt_req_start || rx_ew_req_start) |->
    rx_test(state) &&
    (!rx_pt_req_start || rx_pt_req_patternType == want_pat(state)) &&
    (!rx_ew_req_start || rx_ew_req_patternType == want_pat(state)));
  // Each kind of test is started in MBTRAIN
  cover_mbt_test_tx_pt: cover property (in_mbtrain && tx_pt_req_start);
  cover_mbt_test_tx_ew: cover property (in_mbtrain && tx_ew_req_start);
  cover_mbt_test_rx_pt: cover property (in_mbtrain && rx_pt_req_start);
  cover_mbt_test_rx_ew: cover property (in_mbtrain && rx_ew_req_start);
  // Our side of the remote's tests sends or checks the same pattern
  assert_mbt_test_resp: assert property (
    in_mbtrain |->
    (!(tx_pt_resp_start || tx_ew_resp_start) || tx_test(state)) &&
    (!(rx_pt_resp_start || rx_ew_resp_start) || rx_test(state)) &&
    (!tx_pt_resp_start || tx_pt_resp_patternType == want_pat(state)) &&
    (!tx_ew_resp_start || tx_ew_resp_patternType == want_pat(state)) &&
    (!rx_pt_resp_start || rx_pt_resp_patternType == want_pat(state)) &&
    (!rx_ew_resp_start || rx_ew_resp_patternType == want_pat(state)));
  // LINKSPEED always runs its point test
  cover_mbt_ls_test: cover property (state == LINKSPEED && tx_pt_req_start);

  // Our forwarded clock and Track run for the remote's RXCLKCAL, from
  // before its start resp to before its done resp
  assert_mbt_clk_start: assert property (
    state == RXCLKCAL && resp_fire && resp_sub == 8'h06 |-> fwclk && trk);
  assert_mbt_clk_done: assert property (
    state == RXCLKCAL && resp_fire && resp_sub == 8'h07 |-> !fwclk && !trk);
  assert_mbt_clk_only: assert property (
    in_mbtrain && state != RXCLKCAL |-> !fwclk && !trk);

  // Only REPAIR changes the width, so SPEEDIDLE keeps the last one
  assert_mbt_width_only: assert property (
    tx_width_changed || rx_width_changed |-> state == REPAIR);
  // Our Transmitter width changes, and our Receiver width changes
  cover_mbt_width_tx: cover property (tx_width_changed);
  cover_mbt_width_rx: cover property (rx_width_changed);

  // ==========================================================================
  // Assert, SPEEDIDLE
  // ==========================================================================
  // The rate is the highest common one after DATAVREF, else the next lower
  assert_mbt_rate: assert property (
    state == SPEEDIDLE && freq_valid && !dead && !(degrade_entry && rate == 0)
    |-> freq == want_rate);
  // At 4 GT/s a speed degrade goes to TRAINERROR instead
  assert_mbt_rate_floor: assert property (
    state == SPEEDIDLE && degrade_entry && rate == 4'd0 && st_age_e == 2'd0
    |-> ##[0:2] error);
  // The done req goes out only once the PHY is at the new rate
  assert_mbt_rate_done: assert property (
    state == SPEEDIDLE && req_fire |-> locked && !error);

  // ==========================================================================
  // Assert, LINKSPEED
  // ==========================================================================
  // After its point test the module sends error req on errors, else exit
  // to PHY retrain req on a register change in a retrain, else done req
  assert_mbt_ls_first: assert property (
    ls_on && (tx_req_bits & 5'b11001) != '0 |->
    ls_tested_e && (l_sent_e & 5'b11001) == '0 &&
    (ls_err ? tx_req_bits[E] :
     tx_req_bits[RT] ? ls_retrain && saw_change :
     tx_req_bits[DN] && (!ls_retrain || saw_same)));
  // After error resp, exit to repair if the width can degrade, else to
  // speed degrade
  assert_mbt_ls_exit_req: assert property (
    ls_on && (tx_req_bits & 5'b00110) != '0 |->
    l_got_e[E] && (l_sent_e & 5'b00110) == '0 &&
    (ls_can_degrade ? tx_req_bits[RP] : tx_req_bits[SD]));
  assert_mbt_ls_req_word: assert property (
    ls_on && req_fire |-> tx_req_bits != '0 &&
    sent_ok(req_tx_data, REQ, req_sub, '0));

  // The error resp goes out only after our own test and decision, and not
  // when going to PHY retrain
  assert_mbt_ls_err_resp: assert property (
    ls_r_on && tx_resp_bits[E] |->
    r_got_e[E] && !r_ans_e[E] && ls_tested_e && !l_sent_e[RT] &&
    (l_sent_e[E] || l_sent_e[DN]));
  assert_mbt_ls_err_sent: assert property (
    start && ls_r_on && r_got_e[E] && !r_ans_e[E] && $past(r_got_e[E]) &&
    $past(l_sent_e[E] || l_sent_e[DN], 2) && !l_sent_e[RT] &&
    r_age >= 2'd2 && !l_got_e[RT] && !r_got_e[RT] |-> resp_tx_valid);
  // The remote's error req is answered after our own error req, and after
  // our done req
  cover_mbt_ls_err_after_err: cover property (
    ls_r_on && tx_resp_bits[E] && l_sent_e[E]);
  cover_mbt_ls_err_after_done: cover property (
    ls_r_on && tx_resp_bits[E] && l_sent_e[DN]);
  // Exit to repair is answered only when not degrading speed
  assert_mbt_ls_rep_resp: assert property (
    ls_r_on && tx_resp_bits[RP] |->
    r_got_e[RP] && !r_ans_e[RP] && !l_sent_e[SD]);
  // Speed degrade and PHY retrain are always answered
  assert_mbt_ls_spd_resp: assert property (
    ls_r_on && tx_resp_bits[SD] |-> r_got_e[SD] && !r_ans_e[SD]);
  assert_mbt_ls_rt_resp: assert property (
    ls_r_on && tx_resp_bits[RT] |-> r_got_e[RT] && !r_ans_e[RT]);
  assert_mbt_ls_spd_sent: assert property (
    start && ls_r_on && r_got_e[SD] && !r_ans_e[SD] && r_age >= 2'd2 |->
    resp_tx_valid);
  assert_mbt_ls_rt_sent: assert property (
    start && ls_r_on && r_got_e[RT] && !r_ans_e[RT] && r_age >= 2'd2 |->
    resp_tx_valid);
  // Done is answered only to a done req, and never after our error req
  assert_mbt_ls_done_resp: assert property (
    ls_r_on && tx_resp_bits[DN] |->
    r_got_e[DN] && !r_ans_e[DN] && !l_sent_e[E]);
  assert_mbt_ls_resp_word: assert property (
    ls_r_on && resp_fire |-> tx_resp_bits != '0 &&
    sent_ok(resp_tx_data, RESP, resp_sub, '0));

  // A Retimer stall goes to the LTSM, and the done req goes again soon after,
  // for as many stalls as come. The Retimer bounds them, not us.
  assert_mbt_ls_stall_report: assert property (stall_rcvd == (ls_on && stall));
  assert_mbt_ls_stall_resend: assert property (
    ls_on && stall |-> ##[1:4] (req_tx_valid && req_sub == LS_DONE &&
                                req_tx_data[21:14] == REQ ||
                                !in_ls || !in_mbtrain));

  // The remote's exit to phy retrain req leaves our first req to go out, as
  // the remote's responder waits for it, and nothing after that. Then we
  // leave for PHYRETRAIN.
  assert_mbt_ls_quiet: assert property (
    ls_on && tx_req_bits != '0 && r_got_e[RT] |->
    (tx_req_bits & 5'b11001) != '0);
  assert_mbt_ls_rt_exit: assert property (
    moved && state_q == LINKSPEED && r_got[RT] |-> state == TO_PHYRETRAIN);
  // Our first req, error, done or exit to phy retrain, went out in this
  // LINKSPEED. A stall's resend counts too.
  logic ls_first_out;
  always_ff @(posedge clk or posedge rst)
    if (rst) ls_first_out <= 1'b0;
    else if (!in_ls) ls_first_out <= 1'b0;
    else if (ls_on && (tx_req_bits & 5'b11001) != '0) ls_first_out <= 1'b1;
  // So LINKSPEED never ends with it unsent, whatever the remote asked
  assert_mbt_ls_first_out: assert property (
    moved && state_q == LINKSPEED |-> ls_first_out);
  // Our first req goes out after the remote's exit to phy retrain req
  cover_mbt_ls_first_after_rt: cover property (
    ls_on && (tx_req_bits & 5'b11001) != '0 && r_got_e[RT]);
  // Likewise once the remote answered our error req its responder waits for
  // our exit req, so LINKSPEED never ends with it unsent, even when the
  // remote's speed degrade comes first
  assert_mbt_ls_exit_out: assert property (
    moved && state_q == LINKSPEED && l_got[E] |-> (l_sent & 5'b00110) != '0);
  // Our exit to repair req goes out after we answered the remote's speed
  // degrade req
  cover_mbt_ls_repair_after_spd: cover property (
    ls_on && tx_req_bits[RP] && r_ans_e[SD]);

  // Where LINKSPEED goes
  assert_mbt_ls_to_linkinit: assert property (
    moved && state_q == LINKSPEED && state == TO_LINKINIT |->
    l_got[DN] && r_ans[DN] && l_got[DN] && r_got[DN] &&
    !l_sent[E] && !r_got[E]);
  assert_mbt_ls_to_retrain: assert property (
    moved && state_q == LINKSPEED && state == TO_PHYRETRAIN |->
    l_got[RT] || r_ans[RT]);
  assert_mbt_ls_to_repair: assert property (
    moved && state_q == LINKSPEED && state == REPAIR |->
    (l_got[RP] || r_ans[RP]) && !l_got[SD] && !r_ans[SD]);
  assert_mbt_ls_to_speed: assert property (
    moved && state_q == LINKSPEED && state == SPEEDIDLE |->
    l_got[SD] || r_ans[SD]);
  assert_mbt_ls_only: assert property (
    moved && state_q == LINKSPEED |->
    state inside {TO_LINKINIT, TO_PHYRETRAIN, REPAIR, SPEEDIDLE});

  // Electrical idle on our Transmitters from the error req, and on our
  // Receivers from the error resp
  assert_mbt_ls_idle_tx: assert property (
    start && in_ls && (l_sent_e[E] || tx_req_bits[E]) && !l_got_e[RT] &&
    !r_ans_e[RT] && !r_got_e[RT] |-> idle_tx);
  assert_mbt_ls_idle_rx: assert property (
    start && in_ls && (r_ans_e[E] || tx_resp_bits[E]) && !r_ans_e[RT] &&
    !l_got_e[RT] |-> idle_rx);

  // PHY_IN_RETRAIN is clear by the exit req after an error, and Busy and
  // PHY_IN_RETRAIN by the done req of a retrain with no change
  assert_mbt_ls_retrain_err: assert property (
    ls_on && (tx_req_bits & 5'b00110) != '0 |-> !phy_in_retrain);
  assert_mbt_ls_retrain_done: assert property (
    ls_on && tx_req_bits[DN] |-> !phy_in_retrain);
  // Once the exit to PHY retrain req is out the comparison is made, so a
  // later write leaves Busy and PHY_IN_RETRAIN set
  assert_mbt_ls_decided: assert property (
    in_ls && (clear_busy || clear_retrain) |-> !l_sent_e[RT]);
  // Software writes the register back while the exit req is out
  cover_mbt_ls_decided: cover property (
    in_ls && l_sent_e[RT] && saw_change && !reg_change && !l_got_e[RT]);
  assert_mbt_ls_busy: assert property (
    clear_busy && in_mbtrain |->
    in_ls && ls_tested_e && !ls_err && phy_in_retrain && !reg_change);
  assert_mbt_ls_clear: assert property (
    clear_retrain && in_mbtrain |->
    in_ls && (l_got_e[E] || rx_resp_bits[E] ||
              ls_tested_e && !ls_err && !reg_change));

  // ==========================================================================
  // Assert, REPAIR
  // ==========================================================================
  // The apply degrade req names the Transmitter Lanes left after the last
  // LINKSPEED's errors, or the software target, whether REPAIR came from
  // LINKSPEED or back from PHYRETRAIN
  logic rep_from_ls;
  always_ff @(posedge clk or posedge rst)
    if (rst) rep_from_ls <= 1'b0;
    else if (moved) rep_from_ls <= state_q == LINKSPEED;

  // Software may write Runtime Link Test Control at any time, and the LTSM
  // works the software target out from the current width. Once either moves
  // in REPAIR the code is any width of the package, or 000b.
  logic [3:0] rep_ref;
  logic rep_ref_moved;
  assign rep_ref = {sw_degrade_valid, sw_degrade_valid ? sw_degrade
                                      : degrade_to(local_lanes, by8, ls_pass)};
  always_ff @(posedge clk or posedge rst)
    if (rst) rep_ref_moved <= 1'b0;
    else if (state != REPAIR) rep_ref_moved <= 1'b0;
    else if (!moved && $changed(rep_ref)) rep_ref_moved <= 1'b1;
  assert_mbt_rep_code: assert property (
    state == REPAIR && req_fire && l_sub == APPLY_DEGRADE && !rep_ref_moved &&
    !(!moved && $changed(rep_ref)) |->
    req_tx_data[42:40] == rep_ref[2:0]);
  cover_mbt_rep_ref_moved: cover property (
    state == REPAIR && req_fire && l_sub == APPLY_DEGRADE && rep_ref_moved);
  // The Transmitter Lanes REPAIR leaves are the ones its apply degrade req
  // named, whatever software writes meanwhile
  logic rep_sent;
  logic [2:0] rep_sent_code;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      rep_sent <= 1'b0;
      rep_sent_code <= '0;
    end else if (state != REPAIR) rep_sent <= 1'b0;
    else if (req_fire && l_sub == APPLY_DEGRADE) begin
      rep_sent <= 1'b1;
      rep_sent_code <= req_tx_data[42:40];
    end
  assert_mbt_rep_applied: assert property (
    moved && state_q == REPAIR && rep_sent && !off |->
    local_lanes == rep_sent_code);
  assert_mbt_rep_valid_code: assert property (
    state == REPAIR && req_fire && l_sub == APPLY_DEGRADE |->
    req_tx_data[42:40] == 3'b000 || pkg_code(req_tx_data[42:40], by8));
  // Sending degrade not possible goes to TRAINERROR too
  assert_mbt_rep_none_sent: assert property (
    state == REPAIR && req_fire && l_sub == APPLY_DEGRADE &&
    req_tx_data[42:40] == 3'b000 |=> ##1 error || dead);

  // The remote's code sets our Receiver, and 011b keeps our Transmitter's
  logic rx_degrade;
  assign rx_degrade = rx_r_req && state == REPAIR && r_idx_e == 1;
  // Owed by the remote. Its degrade req names a width of the package, or
  // 000b when none is possible.
  assume_mbt_remote_code: assume property (
    rx_degrade |-> rx_data[42:40] == 3'b000 || pkg_code(rx_data[42:40], by8));
  logic [2:0] want_rx;
  assign want_rx = rx_data[42:40] == 3'b011 ? new_local_lanes
                                            : rx_data[42:40];
  assert_mbt_rep_rx: assert property (
    rx_degrade && rx_data[42:40] != 3'b000 && !error |->
    new_remote_lanes == want_rx &&
    rx_width_changed == (want_rx != remote_lanes));
  // When the remote names all its Lanes our Receiver takes the code our own
  // req named, the one REPAIR leaves on our Transmitter
  logic rep_got_all;
  always_ff @(posedge clk or posedge rst)
    if (rst) rep_got_all <= 1'b0;
    else if (state != REPAIR) rep_got_all <= 1'b0;
    else if (rx_degrade && rx_data[42:40] == 3'b011) rep_got_all <= 1'b1;
  assert_mbt_rep_rx_named: assert property (
    moved && state_q == REPAIR && rep_sent && rep_got_all && !off |->
    remote_lanes == rep_sent_code);
  cover_mbt_rep_rx_named: cover property (
    moved && state_q == REPAIR && rep_sent && rep_got_all &&
    rep_sent_code != 3'b011);
  // Degrade not possible from the remote goes to TRAINERROR, unanswered
  assert_mbt_rep_none: assert property (
    rx_degrade && rx_data[42:40] == 3'b000 |=> error);
  logic none_rx;
  always_ff @(posedge clk or posedge rst)
    if (rst) none_rx <= 1'b0;
    else none_rx <= !moved && (none_rx || rx_degrade &&
                                          rx_data[42:40] == 3'b000);
  assert_mbt_rep_none_resp: assert property (
    state == REPAIR && none_rx && !moved |-> !resp_fire);

  // The remote's Receiver Lane map. MBINIT leaves it as our Transmitter's, as
  // mbinit proves (`assert_mbi_remote_rx`). A return to REPAIR restores both to
  // every Lane, and REPAIR sets it as the remote must, to our code or, when we
  // name every Lane, to its own.
  function automatic logic [4:0] width_of(logic [2:0] code, logic x8);
    return 5'($countones(kept(code, x8)));
  endfunction
  logic [2:0] r_rx, rep_rcv_code;
  logic rep_rcv, restore_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      r_rx <= 3'b011;
      rep_rcv <= 1'b0;
      rep_rcv_code <= '0;
      restore_q <= 1'b0;
    end else begin
      restore_q <= goto_valid && retrain_target == 2'd2;
      if (state != REPAIR) rep_rcv <= 1'b0;
      else if (rx_degrade) begin
        rep_rcv <= 1'b1;
        rep_rcv_code <= rx_data[42:40];
      end
      if (!ran || restore_q) r_rx <= local_lanes;
      else if (moved && state_q == REPAIR && rep_sent && rep_rcv)
        r_rx <= rep_sent_code == 3'b011 ? rep_rcv_code : rep_sent_code;
    end
  // A Receiver Lane that is off detects no pattern, so the remote reports it
  // failed, as tx_d2c_responder proves (`assert_d2c_result_lanes`)
  assume_mbt_remote_rx_off: assume property (
    in_ls && tx_pt_req_ptTestResults_valid |->
      (tx_pt_results & ~kept(r_rx, by8)) == '0);
  // A one-sided degrade in REPAIR leaves our Transmitter wider than our
  // Receiver until LINKSPEED finds the Lanes the remote turned off, so both
  // Lane maps give one width when MBTRAIN ends, as LogicalPhy requires
  assert_mbt_width_match: assert property (
    state == TO_LINKINIT |->
      width_of(local_lanes, by8) == width_of(remote_lanes, by8));
  assert_mbt_remote_rx: assert property (
    state == TO_LINKINIT |-> kept(r_rx, by8) == kept(local_lanes, by8));
  cover_mbt_width_degraded: cover property (
    state == TO_LINKINIT && local_lanes != 3'b011 &&
    local_lanes != remote_lanes);
  cover_mbt_width_one_sided: cover property (
    moved && state_q == REPAIR && rep_sent_code == 3'b011 && rep_rcv &&
    rep_rcv_code != 3'b011);

  // TRAINERROR only for a speed degrade at 4 GT/s or no possible degrade
  assert_mbt_error_only: assert property (
    $rose(error) |-> $past(state == SPEEDIDLE && degrade_entry && rate == 0 ||
                           state == REPAIR));

  // ==========================================================================
  // Cover
  // ==========================================================================
  // Training reaches LINKINIT
  cover_mbt_linkinit: cover property (state == TO_LINKINIT);
  // LINKSPEED exits each way
  cover_mbt_repair: cover property (moved && state_q == LINKSPEED &&
                                 state == REPAIR);
  cover_mbt_speed: cover property (moved && state_q == LINKSPEED &&
                                state == SPEEDIDLE);
  cover_mbt_retrain: cover property (moved && state_q == LINKSPEED &&
                                  state == TO_PHYRETRAIN);
  // Back from PHYRETRAIN after ACTIVE
  cover_mbt_back: cover property (moved && state_q == TO_LINKINIT);
  // A speed degrade at 4 GT/s ends in TRAINERROR
  cover_mbt_floor: cover property ($rose(error) && state == SPEEDIDLE);
  // A Retimer stalls our done req
  cover_mbt_stall: cover property (ls_on && stall);
  // A Retimer stalls our done req again after the resend
  cover_mbt_stall_twice: cover property (
    ls_on && stall ##1 in_ls [*1:$] ##0 ls_on && stall);
  // REPAIR ends in TXSELFCAL
  cover_mbt_repair_done: cover property (moved && state_q == REPAIR);
  // Back from PHYRETRAIN, REPAIR names its Lanes from the last LINKSPEED and
  // from the software target
  cover_mbt_rep_retrain: cover property (
    state == REPAIR && req_fire && l_sub == APPLY_DEGRADE && !rep_from_ls &&
    !sw_degrade_valid);
  cover_mbt_rep_retrain_sw: cover property (
    state == REPAIR && req_fire && l_sub == APPLY_DEGRADE && !rep_from_ls &&
    sw_degrade_valid);

  // ==========================================================================
  // Pause, Initialization control 010b
  // ==========================================================================
  // VALVREF step 1 is done once both start handshakes are, ours answered
  // and the remote's answered
  logic vv_step1;
  assign vv_step1 = state == VALVREF && l_idx_e == 2'd1 && r_idx_e == 2'd1;
  // While the LTSM is in MBTRAIN training pauses only in VALVREF, after
  // step 1
  assert_mbt_pause_where: assert property (
    in_mbtrain && !dead && paused |-> vv_step1);
  // The pause point is our start resp. A pause asked then, and still asked,
  // holds training there. One asked after the point has passed need not.
  logic vv_pend;
  always_ff @(posedge clk or posedge rst)
    if (rst) vv_pend <= 1'b0;
    else if (state == VALVREF && rx_l_resp && l_idx_e == 2'd0 && pause)
      vv_pend <= 1'b1;
    else if (!pause || state != VALVREF) vv_pend <= 1'b0;
  // With the pause pending, VALVREF's end req waits
  assert_mbt_pause_hold: assert property (
    l_step_req && state == VALVREF && l_idx_e == 2'd1 |->
      !(vv_pend && pause));
  // and once step 1 is done the pause is reported, which turns the state
  // timeouts off
  assert_mbt_pause_taken: assert property (
    in_mbtrain && !dead && vv_pend && pause && vv_step1 && $past(vv_step1)
      |-> paused);
  // The remote's VALVREF end req resumes it
  cover_mbt_pause_resume: cover property (paused && pause_resume);
  cover_mbt_paused: cover property (paused);

  // ==========================================================================
  // Assert, how each sub-state drives the lanes
  // ==========================================================================
  wire running = in_mbtrain && start;
  // TXSELFCAL tri-states every Transmitter
  assert_mbt_drive_selfcal: assert property (
    running && state == TXSELFCAL |->
      tx_data_en == '0 && !lane_ctrl_txClkEn && !lane_ctrl_txValidEn &&
      !lane_ctrl_txTrackEn);
  // Every other sub-state drives them, held low outside its patterns
  assert_mbt_drive_on: assert property (
    running && state <= REPAIR && state != TXSELFCAL |->
      &tx_data_en && lane_ctrl_txClkEn && lane_ctrl_txValidEn &&
      lane_ctrl_txTrackEn);
  // Track and the clock come from the pattern words in training, and in
  // RXCLKCAL from what we send for the remote (`assert_mbt_clk_start`). The
  // clock is held low even in free running mode where the sub-state has no free
  // running clause.
  assert_mbt_drive_clk_low: assert property (
    running && state inside {VALVREF, DATAVREF, SPEEDIDLE, REPAIR} |->
      lane_ctrl_txClkHeldLow);
  // Clock Receivers are on from VALVREF to LINKSPEED outside TXSELFCAL,
  // Valid's wherever Valid or data is trained, and the data Receivers
  // wherever data is
  assert_mbt_drive_rx_clk: assert property (
    running && state <= LINKSPEED && state != TXSELFCAL |->
      lane_ctrl_rxClkEn);
  assert_mbt_drive_rx_valid: assert property (
    running && state inside {VALVREF, VALTRAINCENTER, VALTRAINVREF,
                             DATAVREF, DATATRAINCENTER1, DATATRAINVREF,
                             RXDESKEW, DATATRAINCENTER2, LINKSPEED} |->
      lane_ctrl_rxValidEn);
  assert_mbt_drive_rx_data: assert property (
    running && state inside {DATAVREF, DATATRAINCENTER1, DATATRAINVREF,
                             RXDESKEW, DATATRAINCENTER2, LINKSPEED} |->
      &rx_data_en);
  cover_mbt_drive_selfcal: cover property (running && state == TXSELFCAL);

  // ==========================================================================
  // Assert, the results the Trainer reads
  // ==========================================================================
  // Each result of a test the Trainer ran reaches it once, held until taken,
  // a slot per data Lane and one for Valid. LINKSPEED's point test is this
  // module's own. A Valid Lane test reports Valid in bit 0, and leaves the
  // data slots passing since it tests no data Lane.
  function automatic logic [16:0] to_slots(logic [3:0] st, logic [15:0] r);
    if (st inside {VALVREF, VALTRAINCENTER, VALTRAINVREF})
      return {r[0], 16'hffff};
    return {1'b1, r};
  endfunction

  wire own_res = tx_pt_req_ptTestResults_valid ||
                 tx_ew_req_eyeSweepTestResults_valid ||
                 rx_pt_req_ptTestResults_valid ||
                 rx_ew_req_eyeSweepTestResults_valid;
  wire [15:0] own_bits =
    tx_pt_req_ptTestResults_valid ? tx_pt_results :
    tx_ew_req_eyeSweepTestResults_valid ? tx_ew_results :
    rx_pt_req_ptTestResults_valid ? rx_pt_results : rx_ew_results;
  wire peer_res = rx_ew_resp_remoteEyeSweepTestResults_valid;
  logic own_res_q, peer_res_q, own_pend, peer_pend;
  logic [16:0] own_exp, peer_exp;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      own_res_q <= 1'b0;
      peer_res_q <= 1'b0;
      own_pend <= 1'b0;
      peer_pend <= 1'b0;
      own_exp <= '0;
      peer_exp <= '0;
    end else begin
      own_res_q <= own_res;
      peer_res_q <= peer_res;
      if (own_res && !own_res_q && state != LINKSPEED) begin
        own_pend <= 1'b1;
        own_exp <= to_slots(state, own_bits);
      end else if (training_result_valid && training_result_ready)
        own_pend <= 1'b0;
      if (peer_res && !peer_res_q) begin
        peer_pend <= 1'b1;
        peer_exp <= to_slots(state, peer_results);
      end else if (training_remoteResult_valid && training_remoteResult_ready)
        peer_pend <= 1'b0;
    end
  // The engines' share, as d2c_engines proves it. A point test and an Rx
  // eye sweep give results once a test.
  D2CStep_props #(.ENGINE_IS_DUT(1'b0)) u_step_txpt (
    .clk, .rst, .start(tx_pt_req_start), .done(tx_pt_req_done),
    .res_valid(tx_pt_req_ptTestResults_valid), .dec_fire(1'b0),
    .dec_finish(1'b0));
  D2CStep_props #(.ENGINE_IS_DUT(1'b0)) u_step_rxpt (
    .clk, .rst, .start(rx_pt_req_start), .done(rx_pt_req_done),
    .res_valid(rx_pt_req_ptTestResults_valid), .dec_fire(1'b0),
    .dec_finish(1'b0));
  D2CStep_props #(.ENGINE_IS_DUT(1'b0)) u_step_rxew (
    .clk, .rst, .start(rx_ew_req_start), .done(rx_ew_req_done),
    .res_valid(rx_ew_req_eyeSweepTestResults_valid), .dec_fire(1'b0),
    .dec_finish(1'b0));
  // Our Tx eye sweep and the remote's Rx eye sweep step on only at the
  // Trainer's Repeat, which it gives once it took the last step's result.
  // The decisions bypass this module, so the two shares meet here.
  logic txew_res_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) txew_res_q <= 1'b0;
    else txew_res_q <= tx_ew_req_eyeSweepTestResults_valid;
  // The remote sends a step's results inside its Rx eye sweep, and its end
  // req only after our decision on the last step, so they show only while
  // we still wait for that end req
  assume_mbt_remote_res_in_test: assume property (
    peer_res |-> rx_ew_resp_start);
  assume_mbt_step_taken: assume property (
    (tx_ew_req_eyeSweepTestResults_valid && !txew_res_q |-> !own_pend) and
    (peer_res && !peer_res_q |-> !peer_pend));

  assert_mbt_result_bits: assert property (
    training_result_valid == own_pend &&
    (own_pend -> {result_vpass, result_pass} == own_exp));
  assert_mbt_remote_result_bits: assert property (
    training_remoteResult_valid == peer_pend &&
    (peer_pend -> {remote_vpass, remote_pass} == peer_exp));
  cover_mbt_result_valtrain: cover property (
    training_result_valid && state == VALTRAINCENTER && !result_vpass);
  cover_mbt_result_lane: cover property (
    training_result_valid && state == DATATRAINCENTER1 &&
    result_pass != '1 && result_pass != '0);
  cover_mbt_remote_result: cover property (
    training_remoteResult_valid && remote_pass != '1 && remote_pass != '0);
  cover_mbt_remote_result_held: cover property (
    training_remoteResult_valid && !training_remoteResult_ready ##1
    training_remoteResult_valid);

endmodule

bind MBTrainView MBTrainSM_checker u_checker (
  .*,
  .tx_data_en({lane_ctrl_txDataEn_15, lane_ctrl_txDataEn_14,
    lane_ctrl_txDataEn_13, lane_ctrl_txDataEn_12, lane_ctrl_txDataEn_11,
    lane_ctrl_txDataEn_10, lane_ctrl_txDataEn_9, lane_ctrl_txDataEn_8,
    lane_ctrl_txDataEn_7, lane_ctrl_txDataEn_6, lane_ctrl_txDataEn_5,
    lane_ctrl_txDataEn_4, lane_ctrl_txDataEn_3, lane_ctrl_txDataEn_2,
    lane_ctrl_txDataEn_1, lane_ctrl_txDataEn_0}),
  .rx_data_en({lane_ctrl_rxDataEn_15, lane_ctrl_rxDataEn_14,
    lane_ctrl_rxDataEn_13, lane_ctrl_rxDataEn_12, lane_ctrl_rxDataEn_11,
    lane_ctrl_rxDataEn_10, lane_ctrl_rxDataEn_9, lane_ctrl_rxDataEn_8,
    lane_ctrl_rxDataEn_7, lane_ctrl_rxDataEn_6, lane_ctrl_rxDataEn_5,
    lane_ctrl_rxDataEn_4, lane_ctrl_rxDataEn_3, lane_ctrl_rxDataEn_2,
    lane_ctrl_rxDataEn_1, lane_ctrl_rxDataEn_0}),
  .req_state(dut.requester.currentState),
  .resp_state(dut.responder.currentState),
  .tx_ew_results(
    {tx_ew_req_eyeSweepTestResults_bits_15,
    tx_ew_req_eyeSweepTestResults_bits_14,
    tx_ew_req_eyeSweepTestResults_bits_13,
    tx_ew_req_eyeSweepTestResults_bits_12,
    tx_ew_req_eyeSweepTestResults_bits_11,
    tx_ew_req_eyeSweepTestResults_bits_10,
    tx_ew_req_eyeSweepTestResults_bits_9,
    tx_ew_req_eyeSweepTestResults_bits_8,
    tx_ew_req_eyeSweepTestResults_bits_7,
    tx_ew_req_eyeSweepTestResults_bits_6,
    tx_ew_req_eyeSweepTestResults_bits_5,
    tx_ew_req_eyeSweepTestResults_bits_4,
    tx_ew_req_eyeSweepTestResults_bits_3,
    tx_ew_req_eyeSweepTestResults_bits_2,
    tx_ew_req_eyeSweepTestResults_bits_1,
    tx_ew_req_eyeSweepTestResults_bits_0}),
  .rx_pt_results(
    {rx_pt_req_ptTestResults_bits_15, rx_pt_req_ptTestResults_bits_14,
    rx_pt_req_ptTestResults_bits_13, rx_pt_req_ptTestResults_bits_12,
    rx_pt_req_ptTestResults_bits_11, rx_pt_req_ptTestResults_bits_10,
    rx_pt_req_ptTestResults_bits_9, rx_pt_req_ptTestResults_bits_8,
    rx_pt_req_ptTestResults_bits_7, rx_pt_req_ptTestResults_bits_6,
    rx_pt_req_ptTestResults_bits_5, rx_pt_req_ptTestResults_bits_4,
    rx_pt_req_ptTestResults_bits_3, rx_pt_req_ptTestResults_bits_2,
    rx_pt_req_ptTestResults_bits_1, rx_pt_req_ptTestResults_bits_0}),
  .rx_ew_results(
    {rx_ew_req_eyeSweepTestResults_bits_15,
    rx_ew_req_eyeSweepTestResults_bits_14,
    rx_ew_req_eyeSweepTestResults_bits_13,
    rx_ew_req_eyeSweepTestResults_bits_12,
    rx_ew_req_eyeSweepTestResults_bits_11,
    rx_ew_req_eyeSweepTestResults_bits_10,
    rx_ew_req_eyeSweepTestResults_bits_9,
    rx_ew_req_eyeSweepTestResults_bits_8,
    rx_ew_req_eyeSweepTestResults_bits_7,
    rx_ew_req_eyeSweepTestResults_bits_6,
    rx_ew_req_eyeSweepTestResults_bits_5,
    rx_ew_req_eyeSweepTestResults_bits_4,
    rx_ew_req_eyeSweepTestResults_bits_3,
    rx_ew_req_eyeSweepTestResults_bits_2,
    rx_ew_req_eyeSweepTestResults_bits_1,
    rx_ew_req_eyeSweepTestResults_bits_0}),
  .peer_results(
    {rx_ew_resp_remoteEyeSweepTestResults_bits_15,
    rx_ew_resp_remoteEyeSweepTestResults_bits_14,
    rx_ew_resp_remoteEyeSweepTestResults_bits_13,
    rx_ew_resp_remoteEyeSweepTestResults_bits_12,
    rx_ew_resp_remoteEyeSweepTestResults_bits_11,
    rx_ew_resp_remoteEyeSweepTestResults_bits_10,
    rx_ew_resp_remoteEyeSweepTestResults_bits_9,
    rx_ew_resp_remoteEyeSweepTestResults_bits_8,
    rx_ew_resp_remoteEyeSweepTestResults_bits_7,
    rx_ew_resp_remoteEyeSweepTestResults_bits_6,
    rx_ew_resp_remoteEyeSweepTestResults_bits_5,
    rx_ew_resp_remoteEyeSweepTestResults_bits_4,
    rx_ew_resp_remoteEyeSweepTestResults_bits_3,
    rx_ew_resp_remoteEyeSweepTestResults_bits_2,
    rx_ew_resp_remoteEyeSweepTestResults_bits_1,
    rx_ew_resp_remoteEyeSweepTestResults_bits_0}),
  .result_pass(
    {training_result_bits_pass_15, training_result_bits_pass_14,
    training_result_bits_pass_13, training_result_bits_pass_12,
    training_result_bits_pass_11, training_result_bits_pass_10,
    training_result_bits_pass_9, training_result_bits_pass_8,
    training_result_bits_pass_7, training_result_bits_pass_6,
    training_result_bits_pass_5, training_result_bits_pass_4,
    training_result_bits_pass_3, training_result_bits_pass_2,
    training_result_bits_pass_1, training_result_bits_pass_0}),
  .remote_pass(
    {training_remoteResult_bits_pass_15, training_remoteResult_bits_pass_14,
    training_remoteResult_bits_pass_13, training_remoteResult_bits_pass_12,
    training_remoteResult_bits_pass_11, training_remoteResult_bits_pass_10,
    training_remoteResult_bits_pass_9, training_remoteResult_bits_pass_8,
    training_remoteResult_bits_pass_7, training_remoteResult_bits_pass_6,
    training_remoteResult_bits_pass_5, training_remoteResult_bits_pass_4,
    training_remoteResult_bits_pass_3, training_remoteResult_bits_pass_2,
    training_remoteResult_bits_pass_1, training_remoteResult_bits_pass_0}),
  .result_vpass(training_result_bits_validPass),
  .remote_vpass(training_remoteResult_bits_validPass),
  .tx_pt_results({tx_pt_req_ptTestResults_bits_15,
                  tx_pt_req_ptTestResults_bits_14,
                  tx_pt_req_ptTestResults_bits_13,
                  tx_pt_req_ptTestResults_bits_12,
                  tx_pt_req_ptTestResults_bits_11,
                  tx_pt_req_ptTestResults_bits_10,
                  tx_pt_req_ptTestResults_bits_9,
                  tx_pt_req_ptTestResults_bits_8,
                  tx_pt_req_ptTestResults_bits_7,
                  tx_pt_req_ptTestResults_bits_6,
                  tx_pt_req_ptTestResults_bits_5,
                  tx_pt_req_ptTestResults_bits_4,
                  tx_pt_req_ptTestResults_bits_3,
                  tx_pt_req_ptTestResults_bits_2,
                  tx_pt_req_ptTestResults_bits_1,
                  tx_pt_req_ptTestResults_bits_0})
);

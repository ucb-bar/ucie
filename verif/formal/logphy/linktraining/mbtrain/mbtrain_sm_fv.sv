// Checks MBTRAIN for a Standard Package up to 32 GT/s, from the sub-state order
// to each handshake and the LINKSPEED and REPAIR exits

module mbtrain_sm_fv (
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

  // High if the new Lanes come from software and not from Lane errors
  input logic new_lanes_asked,
  input logic rx_width_changed,

  // Remote die names every Lane, so the local Receiver has the Lanes of the
  // local Transmitter
  input logic rx_follows_tx,
  input logic [2:0] new_remote_lanes,
  input logic tx_pt_req_done,
  input logic tx_ew_req_done,
  input logic tx_ew_req_eyeSweepTestResults_valid,
  input logic tx_ew_req_eyeSweepTestResults_bits_validPass,
  input logic tx_ew_req_eyeSweepTestResults_bits_cumulative_valid,
  input logic tx_ew_req_eyeSweepTestResults_bits_cumulative_bits,
  input logic rx_pt_req_done,
  input logic rx_pt_req_ptTestResults_valid,
  input logic rx_pt_req_ptTestResults_bits_validPass,
  input logic rx_pt_req_ptTestResults_bits_cumulative_valid,
  input logic rx_pt_req_ptTestResults_bits_cumulative_bits,
  input logic rx_ew_req_done,
  input logic rx_ew_req_eyeSweepTestResults_valid,
  input logic rx_ew_req_eyeSweepTestResults_bits_validPass,
  input logic rx_ew_req_eyeSweepTestResults_bits_cumulative_valid,
  input logic rx_ew_req_eyeSweepTestResults_bits_cumulative_bits,
  input logic rx_ew_resp_remoteEyeSweepTestResults_valid,
  input logic rx_ew_resp_remoteEyeSweepTestResults_bits_validPass,
  input logic rx_ew_resp_remoteEyeSweepTestResults_bits_cumulative_valid,
  input logic rx_ew_resp_remoteEyeSweepTestResults_bits_cumulative_bits,
  input logic tx_pt_req_start,
  input logic tx_pt_resp_detectIterations,
  input logic tx_pt_req_ptTestResults_valid,
  input logic tx_pt_req_ptTestResults_bits_validPass,
  input logic tx_pt_req_ptTestResults_bits_cumulative_valid,
  input logic tx_pt_req_ptTestResults_bits_cumulative_bits,
  input logic [15:0] tx_pt_results,
  input logic [15:0] tx_ew_results,
  input logic [15:0] rx_pt_results,
  input logic [15:0] rx_ew_results,
  input logic [15:0] peer_results,
  input logic [15:0] result_pass,
  input logic result_vpass,
  input logic [1:0] result_cum,
  input logic [15:0] result_used,
  input logic training_remoteResult_valid,
  input logic training_remoteResult_ready,
  input logic [15:0] remote_pass,
  input logic remote_vpass,
  input logic [1:0] remote_cum,
  input logic [15:0] remote_used,
  input logic [1:0] tx_pt_req_patternType,
  input logic tx_ew_req_start,
  input logic [1:0] tx_ew_req_patternType,
  input logic rx_pt_req_start,
  input logic [1:0] rx_pt_req_patternType,
  input logic rx_ew_req_start,
  input logic [1:0] rx_ew_req_patternType,
  input logic [1:0] training_action_bits_clockPhase,
  input logic [3:0] tx_pt_req_linkTrainingParameters_clockPhase,
  input logic [2:0] tx_pt_req_linkTrainingParameters_dataPattern,
  input logic [2:0] tx_pt_req_linkTrainingParameters_validPattern,
  input logic tx_pt_req_linkTrainingParameters_patternMode,
  input logic [15:0] tx_pt_req_linkTrainingParameters_iterationCount,
  input logic [15:0] tx_pt_req_linkTrainingParameters_idleCount,
  input logic [15:0] tx_pt_req_linkTrainingParameters_burstCount,
  input logic tx_pt_req_linkTrainingParameters_comparisonMode,
  input logic [3:0] tx_ew_req_linkTrainingParameters_clockPhase,
  input logic [2:0] tx_ew_req_linkTrainingParameters_dataPattern,
  input logic [2:0] tx_ew_req_linkTrainingParameters_validPattern,
  input logic tx_ew_req_linkTrainingParameters_patternMode,
  input logic [15:0] tx_ew_req_linkTrainingParameters_iterationCount,
  input logic [15:0] tx_ew_req_linkTrainingParameters_idleCount,
  input logic [15:0] tx_ew_req_linkTrainingParameters_burstCount,
  input logic tx_ew_req_linkTrainingParameters_comparisonMode,
  input logic [3:0] rx_pt_req_linkTrainingParameters_clockPhase,
  input logic [2:0] rx_pt_req_linkTrainingParameters_dataPattern,
  input logic [2:0] rx_pt_req_linkTrainingParameters_validPattern,
  input logic rx_pt_req_linkTrainingParameters_patternMode,
  input logic [15:0] rx_pt_req_linkTrainingParameters_iterationCount,
  input logic [15:0] rx_pt_req_linkTrainingParameters_idleCount,
  input logic [15:0] rx_pt_req_linkTrainingParameters_burstCount,
  input logic rx_pt_req_linkTrainingParameters_comparisonMode,
  input logic [3:0] rx_ew_req_linkTrainingParameters_clockPhase,
  input logic [2:0] rx_ew_req_linkTrainingParameters_dataPattern,
  input logic [2:0] rx_ew_req_linkTrainingParameters_validPattern,
  input logic rx_ew_req_linkTrainingParameters_patternMode,
  input logic [15:0] rx_ew_req_linkTrainingParameters_iterationCount,
  input logic [15:0] rx_ew_req_linkTrainingParameters_idleCount,
  input logic [15:0] rx_ew_req_linkTrainingParameters_burstCount,
  input logic rx_ew_req_linkTrainingParameters_comparisonMode,
  input logic [1:0] tx_pt_resp_patternType,
  input logic tx_ew_resp_start,
  input logic [1:0] tx_ew_resp_patternType,
  input logic rx_pt_resp_start,
  input logic [1:0] rx_pt_resp_patternType,
  input logic rx_ew_resp_start,
  input logic [1:0] rx_ew_resp_patternType,
  input logic fwclk,
  input logic trk,
  input logic clock_runs,
  input logic tx_pt_resp_start,
  input logic tx_pt_resp_done,
  input logic [3:0] req_state,
  input logic [3:0] resp_state,
  input logic [15:0] tx_data_en,
  input logic [15:0] rx_data_en,
  input logic lane_ctrl_txClkEn,
  input logic lane_ctrl_txValidEn,
  input logic lane_ctrl_txTrackEn,
  input logic lane_ctrl_txTrackPattern,
  input logic rx_clk_cal_start,
  input logic lane_ctrl_rxClkEn,
  input logic lane_ctrl_rxTrackEn,
  input logic lane_ctrl_rxValidEn
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst || checking_off);

  /////////////////////
  // End of checking //
  /////////////////////
  // Set after MBTRAIN has started and the LTSM has stopped it without a
  // handover, on a timeout, an error or a TRAINERROR, and held until reset. The
  // module continues to run unobserved, so nothing is checked after the cycle
  // in which the LTSM gave up. checking_ended also includes the module's own
  // error, and checking_off is one cycle later, so the error cycle itself is
  // still checked.
  logic mbtrain_start_seen, given_up_q, in_mbtrain_q, giving_up, checking_ended,
      checking_off;
  logic [3:0] state_prev_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      mbtrain_start_seen <= 1'b0;
      given_up_q <= 1'b0;
      in_mbtrain_q <= 1'b0;
      state_prev_q <= '0;
    end else begin
      if (start) mbtrain_start_seen <= 1'b1;
      if (checking_ended) given_up_q <= 1'b1;
      in_mbtrain_q <= in_mbtrain;
      state_prev_q <= state;
    end
  end
  assign giving_up = in_mbtrain && (!start && !done || !ltsm_live) ||
    in_mbtrain_q && !in_mbtrain && !(state_prev_q inside {4'd13, 4'd14});
  assign checking_ended = given_up_q || giving_up || in_mbtrain && error;
  assign checking_off = given_up_q || giving_up;

  ////////////////////////////
  // Substates and messages //
  ////////////////////////////
  localparam logic [3:0] VALVREF = 4'd0, DATAVREF = 4'd1, SPEEDIDLE = 4'd2,
    TXSELFCAL = 4'd3, RXCLKCAL = 4'd4, VALTRAINCENTER = 4'd5,
    VALTRAINVREF = 4'd6, DATATRAINCENTER1 = 4'd7, DATATRAINVREF = 4'd8,
    RXDESKEW = 4'd9, DATATRAINCENTER2 = 4'd10, LINKSPEED = 4'd11,
    REPAIR = 4'd12, TO_PHYRETRAIN = 4'd13, TO_LINKINIT = 4'd14;

  localparam logic [7:0] REQ = 8'hB5, RESP = 8'hBA;
  localparam logic [7:0] LINKSPEED_ERROR = 8'h16, LINKSPEED_REPAIR = 8'h17,
    LINKSPEED_SPEED_DEGRADE = 8'h18, LINKSPEED_DONE = 8'h19,
        LINKSPEED_PHYRETRAIN = 8'h1F;
  localparam logic [7:0] APPLY_DEGRADE = 8'h1E;

  // LINKSPEED lists only the start handshake, because the others depend on the
  // results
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

  function automatic logic fixed(logic [3:0] s);
    return s <= DATATRAINCENTER2 || s == REPAIR;
  endfunction

  function automatic logic is_msg(
      logic [127:0] packet_bits, logic [7:0] code, logic [7:0] subcode);
    return packet_bits[4:0] == 5'b10010 && packet_bits[21:14] == code &&
        packet_bits[39:32] == subcode;
  endfunction

  // Matches every header field except CP and DP, with MsgInfo msg_info
  function automatic logic is_well_formed(
      logic [127:0] packet_bits, logic [7:0] code, logic [7:0] subcode,
      logic [15:0] msg_info);
    return is_msg(packet_bits, code, subcode) && packet_bits[13:5] == '0 &&
        packet_bits[28:22] == '0 &&
           packet_bits[31:29] == 3'b010 && packet_bits[55:40] == msg_info &&
               packet_bits[58:56] == 3'b110 &&
           packet_bits[61:59] == '0;
  endfunction

  // Lanes in use for a Logical Lane Map code. 011b selects every Lane of the
  // module.
  function automatic logic [15:0] lanes_of_code(logic [2:0] code, logic x8);
    case (code)
      3'b001: return 16'h00FF;
      3'b010: return 16'hFF00;
      3'b011: return x8 ? 16'h00FF : 16'hFFFF;
      3'b100: return 16'h000F;
      3'b101: return 16'h00F0;
      default: return 16'h0000;
    endcase
  endfunction

  // x8 uses the code 011b for all Lanes
  function automatic logic is_package_code(logic [2:0] code, logic x8);
    return x8 ? code inside {3'b011, 3'b100, 3'b101}
              : code inside {3'b001, 3'b010, 3'b011};
  endfunction

  // Width after errors, as REPAIR selects it. x16 keeps the half without
  // errors, x8 likewise in halves of 4, and a half-width code with errors
  // cannot degrade.
  function automatic logic [2:0] degraded_lane_code(
      logic [2:0] code, logic x8, logic [15:0] lanes_passed);
    logic [15:0] fail;
    logic lo, hi;
    fail = lanes_of_code(code, x8) & ~lanes_passed;
    lo = x8 ? |fail[3:0] : |fail[7:0];
    hi = x8 ? |fail[7:4] : |fail[15:8];
    if (fail == '0) return code;
    if (code != 3'b011 || lo && hi) return 3'b000;
    if (x8) return lo ? 3'b101 : 3'b100;
    return lo ? 3'b010 : 3'b001;
  endfunction

  logic req_accepted, resp_fire;
  assign req_accepted = req_tx_valid && req_tx_ready;
  assign resp_fire = resp_tx_valid && resp_tx_ready;
  logic [7:0] req_subcode, resp_subcode;
  assign req_subcode = req_tx_data[39:32];
  assign resp_subcode = resp_tx_data[39:32];

  logic rx_accepted;
  assign rx_accepted = rx_valid && in_mbtrain;

  ////////////////////////////////
  // Handshakes of the substate //
  ////////////////////////////////
  // The model restarts on every sub-state change of the module, and assertions
  // below check that each change is permitted by the spec
  logic [3:0] state_q;
  logic substate_changed;
  assign substate_changed = state != state_q;

  // Local reqs, each answered before the next is sent
  logic [1:0] local_req_index_q, remote_req_index_q;
  logic local_req_pending_q, local_reqs_done_q, remote_req_pending_q,
      remote_reqs_done_q;
  logic [1:0] local_req_index, remote_req_index;
  logic local_req_pending, local_reqs_done, remote_req_pending,
      remote_reqs_done;
  assign local_req_index = substate_changed ? '0 : local_req_index_q;
  assign local_req_pending = !substate_changed && local_req_pending_q;
  assign local_reqs_done = !substate_changed && local_reqs_done_q;
  assign remote_req_index = substate_changed ? '0 : remote_req_index_q;
  assign remote_req_pending = !substate_changed && remote_req_pending_q;
  assign remote_reqs_done = !substate_changed && remote_reqs_done_q;

  logic [7:0] local_subcode, remote_subcode;
  assign local_subcode = step_sub(state, local_req_index);
  assign remote_subcode = step_sub(state, remote_req_index);

  // rx_data is passed as an argument, because a continuous assignment is
  // sensitive only to its operands
  logic rx_resp_to_local, rx_remote_req;
  assign rx_resp_to_local = rx_accepted && local_req_pending &&
      is_msg(rx_data, RESP, local_subcode);
  assign rx_remote_req = rx_accepted && !remote_req_pending &&
      !remote_reqs_done && steps(state) != 0 &&
                         is_msg(rx_data, REQ, remote_subcode);
  logic local_req_sent_now, remote_resp_sent_now;
  assign local_req_sent_now = req_accepted && !local_reqs_done &&
      req_subcode == local_subcode;
  assign remote_resp_sent_now = resp_fire && remote_req_pending &&
      resp_subcode == remote_subcode;

  // Each counter saturates at 3
  logic [1:0] cycles_in_substate_q, cycles_since_local_req,
      cycles_since_local_resp, cycles_since_remote_req,
      cycles_since_handshakes_done, cycles_since_local_resp_rx;
  logic [1:0] cycles_in_substate;
  assign cycles_in_substate = substate_changed ? 2'd0 : cycles_in_substate_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      state_q <= VALVREF;
      local_req_index_q <= '0;
      remote_req_index_q <= '0;
      local_req_pending_q <= 1'b0;
      local_reqs_done_q <= 1'b0;
      remote_req_pending_q <= 1'b0;
      remote_reqs_done_q <= 1'b0;
      cycles_in_substate_q <= '0;
      cycles_since_local_req <= 2'd3;
      cycles_since_local_resp <= 2'd3;
      cycles_since_remote_req <= '0;
      cycles_since_handshakes_done <= '0;
      cycles_since_local_resp_rx <= 2'd3;
    end else begin
      state_q <= state;
      local_req_index_q <= local_req_index;
      remote_req_index_q <= remote_req_index;
      local_req_pending_q <= local_req_pending;
      local_reqs_done_q <= local_reqs_done;
      remote_req_pending_q <= remote_req_pending;
      remote_reqs_done_q <= remote_reqs_done;
      if (local_req_sent_now) local_req_pending_q <= 1'b1;
      if (rx_resp_to_local) begin
        local_req_pending_q <= 1'b0;
        if (local_req_index + 2'd1 == steps(state)) local_reqs_done_q <= 1'b1;
        else local_req_index_q <= local_req_index + 2'd1;
      end
      if (rx_remote_req) remote_req_pending_q <= 1'b1;
      if (remote_resp_sent_now) begin
        remote_req_pending_q <= 1'b0;
        if (remote_req_index + 2'd1 == steps(state)) remote_reqs_done_q <= 1'b1;
        else remote_req_index_q <= remote_req_index + 2'd1;
      end
      cycles_in_substate_q <= cycles_in_substate == 2'd3 ?
          cycles_in_substate : cycles_in_substate + 2'd1;
      cycles_since_local_req <= req_accepted ? 2'd0 :
          cycles_since_local_req == 2'd3 ? cycles_since_local_req :
          cycles_since_local_req + 2'd1;
      cycles_since_local_resp <= resp_fire ? 2'd0 :
          cycles_since_local_resp == 2'd3 ? cycles_since_local_resp :
          cycles_since_local_resp + 2'd1;
      cycles_since_local_resp_rx <= rx_resp_to_local ? 2'd0 :
          cycles_since_local_resp_rx == 2'd3 ? cycles_since_local_resp_rx :
          cycles_since_local_resp_rx + 2'd1;
      cycles_since_remote_req <= !remote_req_pending || rx_remote_req ? 2'd0 :
          cycles_since_remote_req == 2'd3 ? cycles_since_remote_req :
          cycles_since_remote_req + 2'd1;
      cycles_since_handshakes_done <=
          !(local_reqs_done && remote_reqs_done) ? 2'd0 :
          cycles_since_handshakes_done == 2'd3 ? cycles_since_handshakes_done :
          cycles_since_handshakes_done + 2'd1;
    end
  end

  ///////////////
  // LINKSPEED //
  ///////////////
  logic [2:0] remote_rx_lane_code;
  logic [15:0] linkspeed_lanes_passed;
  logic linkspeed_result_seen, linkspeed_test_done_q, linkspeed_test_started;
  logic [15:0] lanes_passed_now;
  assign lanes_passed_now = linkspeed_lanes_passed;
  logic linkspeed_has_errors, linkspeed_can_degrade;
  assign linkspeed_has_errors = degraded_lane_code(local_lanes, by8,
      lanes_passed_now) != local_lanes;
  assign linkspeed_can_degrade = degraded_lane_code(local_lanes, by8,
      lanes_passed_now) != 3'b000;

  logic [4:0] linkspeed_req_sent_q, linkspeed_resp_received_q,
      linkspeed_req_received_q, linkspeed_resp_sent_q;
  localparam int MSG_ERROR = 0, MSG_REPAIR = 1, MSG_SPEED_DEGRADE = 2,
      MSG_DONE = 3, MSG_PHYRETRAIN = 4;
  function automatic logic [4:0] linkspeed_msg_bit(logic [7:0] subcode);
    case (subcode)
      LINKSPEED_ERROR: return 5'b00001;
      LINKSPEED_REPAIR: return 5'b00010;
      LINKSPEED_SPEED_DEGRADE: return 5'b00100;
      LINKSPEED_DONE: return 5'b01000;
      LINKSPEED_PHYRETRAIN: return 5'b10000;
      default: return 5'b00000;
    endcase
  endfunction

  logic in_linkspeed, linkspeed_started;
  assign in_linkspeed = state == LINKSPEED && !substate_changed;
  assign linkspeed_started = in_linkspeed && local_reqs_done;
  logic linkspeed_responding;
  assign linkspeed_responding = in_linkspeed && remote_reqs_done;
  logic responder_test_done;

  logic [4:0] rx_req_msg, rx_resp_msg, tx_req_msg, tx_resp_msg;
  assign rx_req_msg = rx_accepted && rx_data[4:0] == 5'b10010 &&
                      rx_data[21:14] == REQ ?
                          linkspeed_msg_bit(rx_data[39:32]) : '0;
  assign rx_resp_msg = rx_accepted && rx_data[4:0] == 5'b10010 &&
                       rx_data[21:14] == RESP ?
                           linkspeed_msg_bit(rx_data[39:32]) : '0;
  assign tx_req_msg = req_accepted && req_tx_data[21:14] == REQ ?
                      linkspeed_msg_bit(req_subcode) : '0;
  assign tx_resp_msg = resp_fire && resp_tx_data[21:14] == RESP ?
                       linkspeed_msg_bit(resp_subcode) : '0;

  // Done resp with the stall MsgInfo from a Retimer leaves the done req
  // pending
  logic stall;
  assign stall = rx_resp_msg[MSG_DONE] && rx_data[55:40] == 16'hFFFF;

  logic [4:0] linkspeed_req_sent, linkspeed_resp_received,
      linkspeed_req_received, linkspeed_resp_sent;
  assign linkspeed_req_sent = in_linkspeed ? linkspeed_req_sent_q : '0;
  assign linkspeed_resp_received = in_linkspeed ?
      linkspeed_resp_received_q : '0;
  assign linkspeed_req_received = in_linkspeed ? linkspeed_req_received_q : '0;
  assign linkspeed_resp_sent = in_linkspeed ? linkspeed_resp_sent_q : '0;

  logic retrain_at_linkspeed_entry;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      linkspeed_lanes_passed <= '0;
      linkspeed_result_seen <= 1'b0;
      linkspeed_test_done_q <= 1'b0;
      linkspeed_test_started <= 1'b0;
      responder_test_done <= 1'b0;
      linkspeed_req_sent_q <= '0;
      linkspeed_resp_received_q <= '0;
      linkspeed_req_received_q <= '0;
      linkspeed_resp_sent_q <= '0;
      retrain_at_linkspeed_entry <= 1'b0;
    end else begin
      linkspeed_req_sent_q <= linkspeed_req_sent | (linkspeed_started ?
          tx_req_msg : '0);
      linkspeed_resp_received_q <=
          linkspeed_resp_received | (linkspeed_started &&
          !stall ? rx_resp_msg & linkspeed_req_sent : '0);
      linkspeed_req_received_q <=
          linkspeed_req_received | (linkspeed_responding ? rx_req_msg : '0);
      linkspeed_resp_sent_q <= linkspeed_resp_sent | (linkspeed_responding ?
          tx_resp_msg & linkspeed_req_received : '0);
      if (!in_linkspeed) begin
        linkspeed_result_seen <= 1'b0;
        linkspeed_test_done_q <= 1'b0;
        linkspeed_test_started <= 1'b0;
        responder_test_done <= 1'b0;
        retrain_at_linkspeed_entry <= phy_in_retrain;
      end else begin
        if (linkspeed_started && tx_pt_req_start) begin
          linkspeed_test_started <= 1'b1;
        end
        if (linkspeed_test_started && tx_pt_req_ptTestResults_valid) begin
          // Remote report for a disabled Lane is meaningless, and that Lane
          // is unusable. Valid frames every Lane, so without Valid no Lane is
          // usable, and no narrower width recovers the Link.
          linkspeed_lanes_passed <= tx_pt_req_ptTestResults_bits_validPass ?
            tx_pt_results & lanes_of_code(remote_rx_lane_code, by8) : '0;
          linkspeed_result_seen <= 1'b1;
        end
        if (linkspeed_test_started && tx_pt_req_done) begin
          linkspeed_test_done_q <= 1'b1;
        end
        if (tx_pt_resp_start && tx_pt_resp_done) responder_test_done <= 1'b1;
      end
    end
  end

  logic linkspeed_test_done;
  assign linkspeed_test_done = linkspeed_test_done_q ||
      linkspeed_test_started && tx_pt_req_done;

  // LINKSPEED compares Runtime Link Test Control with its value at PHYRETRAIN
  // entry once, after the point test. Software may write the register
  // meanwhile, so either value observed since the test ended is permitted.
  logic reg_change_seen, reg_unchanged_seen, change_since_test,
      no_change_since_test;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      reg_change_seen <= 1'b0;
      reg_unchanged_seen <= 1'b0;
    end else if (!in_linkspeed || !linkspeed_test_done) begin
      reg_change_seen <= 1'b0;
      reg_unchanged_seen <= 1'b0;
    end else begin
      if (reg_change) reg_change_seen <= 1'b1;
      else reg_unchanged_seen <= 1'b1;
    end
  end
  assign change_since_test = reg_change_seen ||
      linkspeed_test_done && reg_change;
  assign no_change_since_test = reg_unchanged_seen ||
      linkspeed_test_done && !reg_change;

  logic remote_req_after_test;
  assign remote_req_after_test = (linkspeed_req_received & 5'b11001) != '0;

  /////////////////////////////////
  // SPEEDIDLE and the data rate //
  /////////////////////////////////
  // MBTRAIN starts at 4 GT/s, and each SPEEDIDLE sets the rate that it selected
  logic [3:0] current_rate, picked_rate;
  logic [3:0] previous_substate_q;
  logic rate_locked;
  logic [3:0] previous_substate;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      current_rate <= '0;
      picked_rate <= '0;
      previous_substate_q <= VALVREF;
      rate_locked <= 1'b0;
    end else begin
      previous_substate_q <= previous_substate;
      rate_locked <= !substate_changed && rate_locked;
      if (state == SPEEDIDLE && freq_valid) begin
        picked_rate <= freq;

        // Lock is at the selected rate, either a rate already in use or one
        // requested since the previous cycle
        if (pll_lock && (freq == current_rate || $past(freq_valid) &&
                         $past(freq) == freq)) rate_locked <= 1'b1;
      end
      if (substate_changed && state_q == SPEEDIDLE) current_rate <= picked_rate;
    end
  end

  assign previous_substate = substate_changed ? state_q : previous_substate_q;
  logic degrade_entry;
  assign degrade_entry = previous_substate == LINKSPEED ||
      previous_substate == TO_PHYRETRAIN ||
                         previous_substate == TO_LINKINIT;
  logic [3:0] expected_rate;
  assign expected_rate = previous_substate == DATAVREF ?
      max_rate : current_rate - 4'd1;

  /////////////////
  // Assumptions //
  /////////////////
  // The remote die follows the same handshakes. A req arrives after the remote
  // die has entered the sub-state and its previous req was answered, a resp
  // arrives only for a local req, and either arrives at least 64 UI after its
  // cause.
  logic remote_msg_legal;
  assign remote_msg_legal =
    rx_remote_req && cycles_since_local_resp >= 2'd2 &&
        cycles_in_substate >= 2'd2 ||
    rx_resp_to_local && cycles_since_local_req >= 2'd2;

  logic linkspeed_req_legal, linkspeed_resp_legal;
  logic [4:0] rx_req_msg_short, rx_resp_msg_short;
  assign rx_req_msg_short = rx_req_msg;
  assign rx_resp_msg_short = rx_resp_msg;

  // Remote die requests PHYRETRAIN only if it did not answer the local
  // error req, and degrades speed only if it did not answer the local exit to
  // repair req. The remote done resp follows a result without errors, so only
  // its done req can follow.
  assign linkspeed_req_legal = linkspeed_responding && rx_req_msg_short != '0 &&
      cycles_since_local_resp >= 2'd2 && responder_test_done &&
    ((rx_req_msg_short & 5'b11001) != '0 && !remote_req_after_test ||
     (rx_req_msg_short & 5'b00110) != '0 && linkspeed_req_received[MSG_ERROR] &&
         linkspeed_resp_sent[MSG_ERROR] &&
     (linkspeed_req_received & 5'b00110) == '0) &&
    !(rx_req_msg_short[MSG_PHYRETRAIN] && linkspeed_resp_received[MSG_ERROR]) &&
        !(rx_req_msg_short[MSG_SPEED_DEGRADE] &&
        linkspeed_resp_received[MSG_REPAIR]) &&
    !((rx_req_msg_short & 5'b10001) != '0 && linkspeed_resp_received[MSG_DONE]);
  assign linkspeed_resp_legal = in_linkspeed && rx_resp_msg_short != '0 &&
      cycles_since_local_req >= 2'd2 &&
    (rx_resp_msg_short & linkspeed_req_sent & ~linkspeed_resp_received) != '0 &&

    // Remote die answers error only if not going to PHYRETRAIN, done after
    // its own test completes without errors, whether or not its done req has
    // been sent, and repair only if not degrading speed
    !(rx_resp_msg_short[MSG_ERROR] && linkspeed_req_received[MSG_PHYRETRAIN]) &&
    !(rx_resp_msg_short[MSG_DONE] && (!responder_test_done ||
        linkspeed_req_received[MSG_ERROR] ||
        linkspeed_req_received[MSG_PHYRETRAIN])) &&
    !(rx_resp_msg_short[MSG_REPAIR] &&
        linkspeed_req_received[MSG_SPEED_DEGRADE]) &&

    // Only a done resp may carry a MsgInfo, the Retimer stall
    (rx_resp_msg_short[MSG_DONE] ? rx_data[55:40] inside {16'h0000, 16'hFFFF}
            : rx_data[55:40] == '0);

  // Traffic for other blocks, such as the messages of the D2C tests, the
  // TRAINERROR handshake and a late runtime recalibration answer. The LTSM
  // offers every packet to every client, and the subcodes of MBTRAIN end at
  // MBTRAIN_LAST_SUBCODE.
  localparam logic [7:0] MBTRAIN_LAST_SUBCODE = 8'h21;
  logic rx_other_block;
  assign rx_other_block = !(rx_data[21:14] inside {REQ, RESP} &&
                            rx_data[39:32] <= MBTRAIN_LAST_SUBCODE);

  assume_mbtrain_remote_sends_legal_messages: assume property (
      rx_accepted && !checking_ended |->
          rx_other_block || remote_msg_legal || linkspeed_req_legal ||
          linkspeed_resp_legal
  );

  cover_mbtrain_foreign_message_while_req_waits: cover property (
      rx_accepted && rx_other_block && local_req_pending
  );

  cover_mbtrain_foreign_message_during_test: cover property (
      rx_accepted && rx_other_block && in_linkspeed && linkspeed_test_started &&
          !linkspeed_test_done_q
  );

  cover_mbtrain_foreign_message_while_resp_pending: cover property (
      rx_accepted && rx_other_block && remote_req_pending
  );

  cover_mbtrain_foreign_message_in_linkspeed: cover property (
      rx_accepted && rx_other_block && state == LINKSPEED
          ##[1:$] state == TO_LINKINIT
  );

  // In LINKSPEED the point test reports its results to the test of that state
  assume_mbtrain_engine_results_as_proven: assume property (
      in_linkspeed && (tx_pt_req_done || tx_pt_req_ptTestResults_valid) |->
      linkspeed_test_started && !linkspeed_test_done_q
  );

  assume_mbtrain_engine_results_once_per_test: assume property (
      in_linkspeed && tx_pt_req_done |->
          linkspeed_result_seen && !tx_pt_req_ptTestResults_valid
  );

  // The eight Data to Clock engines, as d2c_engines proves them. MBTrainSM
  // guarantees its side of the handshake to the engines.
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1),
      .RESULTS_BEFORE_DONE(1'b1))
  u_d2c_tx_pt_req (
    .clk, .rst, .stop(checking_off),
    .start(tx_pt_req_start), .pattern(tx_pt_req_patternType),
    .done(tx_pt_req_done), .results_valid(tx_pt_req_ptTestResults_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1),
      .RESULTS_BEFORE_DONE(1'b1))
  u_d2c_tx_ew_req (
    .clk, .rst, .stop(checking_off),
    .start(tx_ew_req_start), .pattern(tx_ew_req_patternType),
    .done(tx_ew_req_done), .results_valid(tx_ew_req_eyeSweepTestResults_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1))
  u_d2c_rx_pt_req (
    .clk, .rst, .stop(checking_off),
    .start(rx_pt_req_start), .pattern(rx_pt_req_patternType),
    .done(rx_pt_req_done), .results_valid(rx_pt_req_ptTestResults_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1))
  u_d2c_rx_ew_req (
    .clk, .rst, .stop(checking_off),
    .start(rx_ew_req_start), .pattern(rx_ew_req_patternType),
    .done(rx_ew_req_done), .results_valid(rx_ew_req_eyeSweepTestResults_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b0),
    .IS_RESPONDER(1'b1), .MAY_ABANDON_TEST(1'b1))
  u_d2c_tx_pt_resp (
    .clk, .rst, .stop(checking_off),
    .start(tx_pt_resp_start), .pattern(tx_pt_resp_patternType),
    .done(tx_pt_resp_done), .results_valid(1'b0));

  // Step ends on the message of the remote die, not on these three engines,
  // so their done flags are not connected here
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b0),
    .IS_RESPONDER(1'b1), .HAS_DONE(1'b0))
  u_d2c_tx_ew_resp (
    .clk, .rst, .stop(checking_off),
    .start(tx_ew_resp_start), .pattern(tx_ew_resp_patternType),
    .done(1'b0), .results_valid(1'b0));
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b0),
    .IS_RESPONDER(1'b1), .HAS_DONE(1'b0))
  u_d2c_rx_pt_resp (
    .clk, .rst, .stop(checking_off),
    .start(rx_pt_resp_start), .pattern(rx_pt_resp_patternType),
    .done(1'b0), .results_valid(1'b0));
  d2c_host_props #(.HOST_IS_DUT(1'b1), .HAS_RESULTS(1'b1),
    .IS_RESPONDER(1'b1), .HAS_DONE(1'b0))
  u_d2c_rx_ew_resp (
    .clk, .rst, .stop(checking_off),
    .start(rx_ew_resp_start), .pattern(rx_ew_resp_patternType),
    .done(1'b0),
    .results_valid(rx_ew_resp_remoteEyeSweepTestResults_valid));

  // MBTrainSM part of the Trainer's assumptions, on the training port of
  // MBTRAIN, and the guarantees of the LTSM as link_training_sm proves them.
  // These are the rate within scope, the widths left by MBINIT and the software
  // target.
  //
  // Trainer observes the LTSM code of the sub-state, with TOPHYRETRAIN and
  // TOLINKINIT reported as LINKSPEED. The LTSM disconnects the port outside
  // MBTRAIN, and from giving up MBTRAIN until a handover.
  logic [4:0] trainer_state_code;
  assign trainer_state_code = !in_mbtrain ? 5'h18 :
                              state <= 4'd12 ? 5'(state) + 5'h08 : 5'h13;

  // MBTRAIN has no pattern reader of its own, so neither half answers a clear
  // req
  pattern_reader_ask_props #(.CLIENT_IS_DUT(1'b1), .HAS_READER(1'b0)) u_req_ask (
    .clk, .rst, .rx_valid(1'b0), .rx_ready(1'b0), .rx_data,
    .tx_valid(req_tx_valid), .tx_ready(req_tx_ready), .tx_data(req_tx_data),
    .req_valid(1'b0), .req_accepted(1'b0), .req_done(1'b0), .let_go(1'b0));
  pattern_reader_ask_props #(.CLIENT_IS_DUT(1'b1), .HAS_READER(1'b0)) u_resp_ask (
    .clk, .rst, .rx_valid(1'b0), .rx_ready(1'b0), .rx_data,
    .tx_valid(resp_tx_valid), .tx_ready(resp_tx_ready), .tx_data(resp_tx_data),
    .req_valid(1'b0), .req_accepted(1'b0), .req_done(1'b0), .let_go(1'b0));
  trainer_intf_props #(.LTSM_IS_DUT(1'b1), .PART(1)) u_trainer (
    .clk, .rst, .in_part(in_mbtrain && !u_ltsm_view.abandoned),
    .state(trainer_state_code),
    .action_valid(training_action_valid),
    .action_ready(training_action_ready),
    .action_kind(training_action_bits_kind),
    .action_test(training_action_bits_testKind),
    .result_valid(training_result_valid),
    .result_ready(training_result_ready), .init_cal_done(1'b0),
    .tx_sweep_decision_accepted(1'b0), .tx_sweep_decision_is_finish(1'b0),
    .engine_start(tx_pt_req_start || tx_ew_req_start || rx_pt_req_start ||
                  rx_ew_req_start),
    .engine_is_sweep(tx_ew_req_start || rx_ew_req_start),
    .engine_done(tx_pt_req_done || tx_ew_req_done || rx_pt_req_done ||
                 rx_ew_req_done),
    .engine_results_valid(tx_pt_req_ptTestResults_valid ||
                          tx_ew_req_eyeSweepTestResults_valid ||
                          rx_pt_req_ptTestResults_valid ||
                          rx_ew_req_eyeSweepTestResults_valid));

  ltsm_to_mbtrain_props #(.LTSM_IS_DUT(1'b0)) u_ltsm (
    .clk, .rst, .in_mbtrain, .start, .live(ltsm_live), .done, .state,
    .goto_valid, .goto(retrain_target), .phy_in_retrain, .clear_retrain, .pause,
    .pause_resume, .local_lanes, .remote_lanes,
    .tx_width_valid(tx_width_changed), .new_local_map(new_local_lanes),
    .rx_width_valid(rx_width_changed), .new_remote_map(new_remote_lanes),
        .max_rate,
    .x8_negotiated(by8), .degrade_target_valid(sw_degrade_valid), .sw_degrade,
        .sideband_rx_valid(rx_valid),
    .sideband_tx_ready(req_tx_ready || resp_tx_ready));

  // Guarantees of the module towards the LTSM, which link_training_sm
  // assumes
  mbtrain_to_ltsm_props #(.MBTRAIN_IS_DUT(1'b1)) u_ltsm_view (
    .clk, .rst, .in_mbtrain, .start, .live(ltsm_live), .done, .goto_valid,
    .goto(retrain_target),
    .step, .stall(stall_rcvd), .substate_paused(paused), .freq_valid,
    .freq, .pll_lock, .max_rate, .clear_retrain, .clear_busy,
    .tx_width_valid(tx_width_changed), .rx_width_valid(rx_width_changed),
        .error, .state,
    .phy_in_retrain, .fwclk, .trk,
    .local_lanes, .remote_lanes,
    .new_local_map(new_local_lanes), .new_remote_map(new_remote_lanes), .x8_negotiated(by8),
    .req_start({rx_ew_req_start, rx_pt_req_start, tx_ew_req_start,
                tx_pt_req_start}),
    .req_done({rx_ew_req_done, rx_pt_req_done, tx_ew_req_done,
               tx_pt_req_done}),
    .responder_start({rx_ew_resp_start, rx_pt_resp_start, tx_ew_resp_start,
                      tx_pt_resp_start}),
    .responder_pattern({rx_ew_resp_patternType, rx_pt_resp_patternType,
                        tx_ew_resp_patternType, tx_pt_resp_patternType}),
    .sideband_rx_valid(rx_valid), .sideband_rx_data(rx_data), .req_rx_ready,
    .rsp_rx_ready(resp_rx_ready));

  ///////////////////////////////
  // Substate order assertions //
  ///////////////////////////////
  assert_mbtrain_substates_in_order: assert property (
      substate_changed && fixed(state_q) |->
          state == next_of(state_q) && local_reqs_done_q && remote_reqs_done_q
  );

  assert_mbtrain_substate_left_after_handshakes: assert property (
      fixed(state) && cycles_since_handshakes_done == 2'd2 |-> 1'b0
  );

  assert_mbtrain_linkinit_phyretrain_only_from_linkspeed: assert property (
      substate_changed && (state == TO_LINKINIT || state == TO_PHYRETRAIN) |->
      state_q == LINKSPEED
  );

  assert_mbtrain_phyretrain_returns_to_target: assert property (
      substate_changed && (state_q == TO_LINKINIT || state_q == TO_PHYRETRAIN) |->
      $past(goto_valid && !in_mbtrain && !checking_ended) &&
      state == ($past(retrain_target) == 2'd0 ? SPEEDIDLE :
                $past(retrain_target) == 2'd1 ? TXSELFCAL : REPAIR)
  );

  assert_mbtrain_done_in_linkinit: assert property (
      done == (state == TO_LINKINIT)
  );

  // Helper invariant
  assert_mbtrain_requester_responder_same_substate: assert property (
      !checking_ended |-> req_state == resp_state
  );

  //////////////////////////
  // Handshake assertions //
  //////////////////////////
  assert_mbtrain_req_well_formed: assert property (
      req_accepted && !checking_ended && (fixed(state) ||
          state == LINKSPEED && !local_reqs_done)
      |-> local_req_sent_now && !local_req_pending &&
          is_well_formed(req_tx_data, REQ, local_subcode,
                         local_subcode == APPLY_DEGRADE ?
                             {13'b0, req_tx_data[42:40]} : '0)
  );

  assert_mbtrain_first_req_without_delay: assert property (
      in_mbtrain && start && cycles_in_substate >= 2'd1 && local_req_index == 0 &&
      !local_req_pending && !local_reqs_done && state != SPEEDIDLE &&
          state != TXSELFCAL &&
      fixed(state) |-> req_tx_valid
  );

  assert_mbtrain_resp_well_formed: assert property (
      resp_fire && !checking_ended && (fixed(state) ||
          state == LINKSPEED && !remote_reqs_done)
      |-> remote_resp_sent_now &&
          is_well_formed(resp_tx_data, RESP, remote_subcode, '0)
  );
  phy_message_props #(.HAS_RAW(1'b0)) u_req_message (
    .clk, .rst, .packet_mode(1'b1), .valid(req_tx_valid), .word(req_tx_data));
  phy_message_props #(.HAS_RAW(1'b0)) u_resp_message (
    .clk, .rst, .packet_mode(1'b1), .valid(resp_tx_valid),
    .word(resp_tx_data));
  logic clock_change_pending;
  assign clock_change_pending = state == RXCLKCAL &&
      clock_runs != (remote_req_index == 2'd0);

  assert_mbtrain_resp_offered_at_once: assert property (
      remote_req_pending && cycles_since_remote_req == 2'd2 && start &&
          fixed(state) && !clock_change_pending &&
      !(state == REPAIR && remote_req_index == 1) |-> resp_tx_valid
  );

  // Every resp and req is accepted, except for two kinds of req. One is a req
  // in the cycle in which the module raises its error, which ends training. The
  // other is a req from a remote die whose answer to the local exit shows that
  // it has left.
  assert_mbtrain_resp_claimed: assert property (
      rx_resp_to_local && start |-> req_rx_ready
  );

  assert_mbtrain_req_claimed: assert property (
      rx_remote_req && start && !error &&
          (linkspeed_resp_received & 5'b10110) == '0 |->
      resp_rx_ready
  );

  ///////////////////////////////////
  // Data to Clock test assertions //
  ///////////////////////////////////
  // VALTRAIN trains Valid, LFSR trains the data (PatternSelect)
  localparam logic [1:0] PATTERN_VALTRAIN = 2'd1, PATTERN_LFSR = 2'd3;
  function automatic logic [1:0] expected_pattern(logic [3:0] s);
    return s inside {VALVREF, VALTRAINCENTER, VALTRAINVREF} ? PATTERN_VALTRAIN
                                                            : PATTERN_LFSR;
  endfunction
  function automatic logic is_tx_test_substate(logic [3:0] s);
    return s inside {VALTRAINCENTER, DATATRAINCENTER1, DATATRAINCENTER2,
                     LINKSPEED};
  endfunction
  function automatic logic is_rx_test_substate(logic [3:0] s);
    return s inside {VALVREF, DATAVREF, VALTRAINVREF, DATATRAINVREF,
                     RXDESKEW};
  endfunction

  assert_mbtrain_tx_tests_in_substate: assert property (
      in_mbtrain && (tx_pt_req_start || tx_ew_req_start) |->
      is_tx_test_substate(state) &&
      (!tx_pt_req_start || tx_pt_req_patternType == expected_pattern(state)) &&
      (!tx_ew_req_start || tx_ew_req_patternType == expected_pattern(state) &&
                           state != LINKSPEED)
  );

  assert_mbtrain_rx_tests_in_substate: assert property (
      in_mbtrain && (rx_pt_req_start || rx_ew_req_start) |->
      is_rx_test_substate(state) &&
      (!rx_pt_req_start || rx_pt_req_patternType == expected_pattern(state)) &&
      (!rx_ew_req_start || rx_ew_req_patternType == expected_pattern(state))
  );

  cover_mbtrain_tx_point_test: cover property (in_mbtrain && tx_pt_req_start);

  cover_mbtrain_tx_eye_sweep: cover property (in_mbtrain && tx_ew_req_start);

  cover_mbtrain_rx_point_test: cover property (in_mbtrain && rx_pt_req_start);

  cover_mbtrain_rx_eye_sweep: cover property (in_mbtrain && rx_ew_req_start);

  assert_mbtrain_responder_test_in_substate: assert property (
      in_mbtrain |->
      (!(tx_pt_resp_start || tx_ew_resp_start) || is_tx_test_substate(state)) &&
      (!(rx_pt_resp_start || rx_ew_resp_start) || is_rx_test_substate(state)) &&
      (!tx_pt_resp_start || tx_pt_resp_patternType == expected_pattern(state)) &&
      (!tx_ew_resp_start || tx_ew_resp_patternType == expected_pattern(state)) &&
      (!rx_pt_resp_start || rx_pt_resp_patternType == expected_pattern(state)) &&
      (!rx_ew_resp_start || rx_ew_resp_patternType == expected_pattern(state))
  );

  cover_mbtrain_linkspeed_point_test: cover property (
      state == LINKSPEED && tx_pt_req_start
  );

  // Every test sends its pattern continuously, VALTRAIN for 128 iterations and
  // LFSR for 4K UI with a per Lane comparison. Training does not use burst
  // mode.
  function automatic logic is_test_setup_correct(
      logic [1:0] pat, logic [3:0] phase, logic [2:0] data, logic [2:0] valid,
      logic is_burst_mode, logic [15:0] iteration_count,
      logic [15:0] idle_count, logic [15:0] burst_count, logic is_aggregate);
    if (is_burst_mode || iteration_count != 16'd1 || idle_count != '0 ||
        valid != '0 ||
        phase > 4'h2) return 1'b0;
    return pat == PATTERN_VALTRAIN ? burst_count == 16'd1024
                             : burst_count == 16'd4096 && data == '0 &&
                                 !is_aggregate;
  endfunction
  `define MBT_SETUP_OK(i) is_test_setup_correct(i``_patternType, \
    i``_linkTrainingParameters_clockPhase, \
    i``_linkTrainingParameters_dataPattern, \
    i``_linkTrainingParameters_validPattern, \
    i``_linkTrainingParameters_patternMode, \
    i``_linkTrainingParameters_iterationCount, \
    i``_linkTrainingParameters_idleCount, \
    i``_linkTrainingParameters_burstCount, \
    i``_linkTrainingParameters_comparisonMode)

  assert_mbtrain_tx_point_test_setup: assert property (
      in_mbtrain && tx_pt_req_start |-> `MBT_SETUP_OK(tx_pt_req)
  );

  assert_mbtrain_tx_eye_sweep_setup: assert property (
      in_mbtrain && tx_ew_req_start |-> `MBT_SETUP_OK(tx_ew_req)
  );

  assert_mbtrain_rx_point_test_setup: assert property (
      in_mbtrain && rx_pt_req_start |-> `MBT_SETUP_OK(rx_pt_req)
  );

  assert_mbtrain_rx_eye_sweep_setup: assert property (
      in_mbtrain && rx_ew_req_start |-> `MBT_SETUP_OK(rx_ew_req)
  );
  `undef MBT_SETUP_OK

  // The Trainer requests only a phase that has a code, as trainer proves
  // (`assert_trainer_action_clock_phase_legal`)
  assume_mbtrain_trainer_action_phase_legal: assume property (
      training_action_valid |-> training_action_bits_clockPhase != 2'd3
  );
  logic action_accepted;
  logic [1:0] action_phase, action_phase_q;
  assign action_accepted = training_action_valid && training_action_ready;
  assign action_phase = action_accepted ?
      training_action_bits_clockPhase : action_phase_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) action_phase_q <= '0;
    else action_phase_q <= action_phase;
  end

  assert_mbtrain_rx_point_test_phase: assert property (
      in_mbtrain && rx_pt_req_start |->
      rx_pt_req_linkTrainingParameters_clockPhase == {2'b0, action_phase}
  );

  cover_mbtrain_rx_point_test_at_edge: cover property (
      in_mbtrain && rx_pt_req_start &&
      rx_pt_req_linkTrainingParameters_clockPhase != '0
  );

  // Clock and Track for the remote RXCLKCAL start before the local start
  // resp is sent, and Track is idle again before the done resp. The local
  // request shows only the intent, so the words accepted by the PHY must
  // confirm it. In strobe mode the clock stops with Track, and with continuous
  // clocking the clock runs without a request (logical_phy
  // `assert_logical_phy_continuous_clock_mode`).
  assert_mbtrain_clock_cal_before_start_resp: assert property (
      state == RXCLKCAL && resp_tx_valid && resp_subcode == 8'h06 |->
        fwclk && trk && clock_runs
  );

  assert_mbtrain_clock_cal_stopped_before_done_resp: assert property (
      state == RXCLKCAL && resp_tx_valid && resp_subcode == 8'h07 |->
        !fwclk && !trk && !clock_runs
  );

  // PHY words follow the request and do not change without it, by
  // `assert_mainband_tx_training_rx_clock_cal_clock_and_track` of
  // mainband_tx_domain_training and its rule that Track is otherwise low
  assume_mbtrain_phy_words_follow_request: assume property (
      state == RXCLKCAL && clock_runs == fwclk |=>
        clock_runs == $past(clock_runs) || state != RXCLKCAL
  );

  // Clock request and the resp cannot block each other. The request changes
  // independently of the clock, and the resp is sent after the clock has
  // changed.
  logic clock_cal_requested;
  assign clock_cal_requested = start && !checking_ended && state == RXCLKCAL &&
      remote_req_pending;

  assert_mbtrain_clock_and_track_requested: assert property (
      clock_cal_requested [*3] |->
          fwclk == (remote_req_index == 2'd0) && trk == fwclk
  );

  assert_mbtrain_resp_sent_after_clock_moves: assert property (
      (clock_cal_requested && clock_runs == (remote_req_index == 2'd0)) [*4] |->
          resp_tx_valid
  );

  cover_mbtrain_clock_moves_late: cover property (
      (clock_cal_requested && remote_req_index == 2'd0 && !clock_runs) [*8]
          ##1 clock_runs ##[1:8]
        resp_fire && resp_subcode == 8'h06
  );

  cover_mbtrain_clock_stops_late: cover property (
      (clock_cal_requested && remote_req_index == 2'd1 && clock_runs) [*8]
          ##1 !clock_runs ##[1:8]
        resp_fire && resp_subcode == 8'h07
  );

  assert_mbtrain_clock_request_only_in_rxclkcal: assert property (
      in_mbtrain && state != RXCLKCAL |-> !fwclk && !trk
  );

  cover_mbtrain_tx_width_changed: cover property (tx_width_changed);

  cover_mbtrain_rx_width_changed: cover property (rx_width_changed);

  //////////////////////////
  // SPEEDIDLE assertions //
  //////////////////////////
  assert_mbtrain_next_rate_selected: assert property (
      state == SPEEDIDLE && freq_valid && !checking_ended &&
          !(degrade_entry && current_rate == 0)
      |-> freq == expected_rate
  );

  // At 4 GT/s a speed degrade leads to TRAINERROR instead
  assert_mbtrain_lowest_rate_degrade_is_error: assert property (
      state == SPEEDIDLE && degrade_entry && current_rate == 4'd0 &&
          cycles_in_substate == 2'd0
      |-> ##[0:2] error
  );

  assert_mbtrain_speedidle_done_req_after_lock: assert property (
      state == SPEEDIDLE && req_accepted |-> rate_locked && !error
  );

  //////////////////////////
  // LINKSPEED assertions //
  //////////////////////////
  assert_mbtrain_linkspeed_first_req_after_test: assert property (
      linkspeed_started && (tx_req_msg & 5'b11001) != '0 |->
      linkspeed_test_done && (linkspeed_req_sent & 5'b11001) == '0 &&
      (linkspeed_has_errors ? tx_req_msg[MSG_ERROR] :
       tx_req_msg[MSG_PHYRETRAIN] ? retrain_at_linkspeed_entry &&
           change_since_test :
       tx_req_msg[MSG_DONE] && (!retrain_at_linkspeed_entry ||
           no_change_since_test))
  );

  assert_mbtrain_linkspeed_exit_req_after_error_resp: assert property (
      linkspeed_started && (tx_req_msg & 5'b00110) != '0 |->
      linkspeed_resp_received[MSG_ERROR] &&
          (linkspeed_req_sent & 5'b00110) == '0 &&
      (linkspeed_can_degrade ?
          tx_req_msg[MSG_REPAIR] : tx_req_msg[MSG_SPEED_DEGRADE])
  );

  assert_mbtrain_linkspeed_req_selection: assert property (
      linkspeed_started && req_accepted |-> tx_req_msg != '0 &&
      is_well_formed(req_tx_data, REQ, req_subcode, '0)
  );

  assert_mbtrain_linkspeed_error_resp_after_own_test: assert property (
      linkspeed_responding && tx_resp_msg[MSG_ERROR] |->
      linkspeed_req_received[MSG_ERROR] && !linkspeed_resp_sent[MSG_ERROR] &&
          linkspeed_test_done && !linkspeed_req_sent[MSG_PHYRETRAIN] &&
      (linkspeed_req_sent[MSG_ERROR] || linkspeed_req_sent[MSG_DONE])
  );

  assert_mbtrain_linkspeed_error_resp_after_own_req: assert property (
      start && linkspeed_responding && linkspeed_req_received[MSG_ERROR] &&
          !linkspeed_resp_sent[MSG_ERROR] &&
          $past(linkspeed_req_received[MSG_ERROR]) &&
      $past(linkspeed_req_sent[MSG_ERROR] ||
          linkspeed_req_sent[MSG_DONE], 2) &&
          !linkspeed_req_sent[MSG_PHYRETRAIN] &&
      cycles_since_local_resp >= 2'd2 &&
          (linkspeed_resp_received & 5'b10110) == '0 &&
          !linkspeed_req_received[MSG_PHYRETRAIN] |->
      resp_tx_valid
  );

  cover_mbtrain_remote_error_after_local_error: cover property (
      linkspeed_responding && tx_resp_msg[MSG_ERROR] &&
          linkspeed_req_sent[MSG_ERROR]
  );

  cover_mbtrain_remote_error_after_local_done: cover property (
      linkspeed_responding && tx_resp_msg[MSG_ERROR] &&
          linkspeed_req_sent[MSG_DONE]
  );

  assert_mbtrain_linkspeed_repair_resp: assert property (
      linkspeed_responding && tx_resp_msg[MSG_REPAIR] |->
      linkspeed_req_received[MSG_REPAIR] && !linkspeed_resp_sent[MSG_REPAIR] &&
          !linkspeed_req_sent[MSG_SPEED_DEGRADE]
  );

  // Speed degrade and PHY retrain are always answered. The steps execute
  // sequentially, so the local test, an earlier step, is complete before a PHY
  // retrain req is handled. The req abandons only the later steps.
  assert_mbtrain_linkspeed_speed_degrade_resp: assert property (
      linkspeed_responding && tx_resp_msg[MSG_SPEED_DEGRADE] |->
          linkspeed_req_received[MSG_SPEED_DEGRADE] &&
          !linkspeed_resp_sent[MSG_SPEED_DEGRADE]
  );

  assert_mbtrain_linkspeed_phyretrain_resp: assert property (
      linkspeed_responding && tx_resp_msg[MSG_PHYRETRAIN] |->
      linkspeed_req_received[MSG_PHYRETRAIN] &&
          !linkspeed_resp_sent[MSG_PHYRETRAIN] && linkspeed_test_done
  );

  assert_mbtrain_linkspeed_speed_degrade_resp_sent: assert property (
      start && linkspeed_responding &&
          linkspeed_req_received[MSG_SPEED_DEGRADE] &&
          !linkspeed_resp_sent[MSG_SPEED_DEGRADE] &&
          cycles_since_local_resp >= 2'd2 |->
      resp_tx_valid
  );

  assert_mbtrain_linkspeed_phyretrain_resp_sent: assert property (
      start && linkspeed_responding && linkspeed_req_received[MSG_PHYRETRAIN] &&
          !linkspeed_resp_sent[MSG_PHYRETRAIN] &&
          cycles_since_local_resp >= 2'd2 &&
      $past(linkspeed_test_done_q) |-> resp_tx_valid
  );

  // Remote req may arrive while the local test is running. Such reqs are
  // accepted immediately, because the answers of the local test are queued
  // behind them, and the exit follows after the test completes.
  assert_mbtrain_linkspeed_req_claimed_during_test: assert property (
      linkspeed_responding && rx_req_msg != '0 && start && !error &&
      (linkspeed_resp_received & 5'b10110) == '0 |->
          resp_rx_ready && !req_rx_ready
  );

  cover_mbtrain_phyretrain_req_during_test: cover property (
      linkspeed_responding && rx_req_msg[MSG_PHYRETRAIN] && resp_rx_ready &&
          !linkspeed_test_done ##[1:$]
      substate_changed && state_q == LINKSPEED && state == TO_PHYRETRAIN
  );

  cover_mbtrain_phyretrain_req_with_error_req_open: cover property (
      linkspeed_responding && tx_resp_msg[MSG_PHYRETRAIN] &&
          linkspeed_req_sent[MSG_ERROR] && !linkspeed_resp_received[MSG_ERROR]
  );

  cover_mbtrain_phyretrain_req_with_done_req_open: cover property (
      linkspeed_responding && tx_resp_msg[MSG_PHYRETRAIN] &&
          linkspeed_req_sent[MSG_DONE] && !linkspeed_resp_received[MSG_DONE]
  );

  // Done is answered only for a done req, and never after the local error req
  assert_mbtrain_linkspeed_done_resp: assert property (
      linkspeed_responding && tx_resp_msg[MSG_DONE] |->
      linkspeed_req_received[MSG_DONE] && !linkspeed_resp_sent[MSG_DONE] &&
          !linkspeed_req_sent[MSG_ERROR]
  );

  assert_mbtrain_linkspeed_resp_selection: assert property (
      linkspeed_responding && resp_fire |-> tx_resp_msg != '0 &&
      is_well_formed(resp_tx_data, RESP, resp_subcode, '0)
  );

  // Retimer stall is reported to the LTSM, for any number of stalls, which
  // the Retimer bounds. A stall only restarts the timers, so the answered done
  // req remains pending, and a module may have only one req pending. No req is
  // sent twice in one visit.
  assert_mbtrain_retimer_stall_reported: assert property (
      stall_rcvd == (linkspeed_started && stall)
  );

  assert_mbtrain_linkspeed_req_sent_once: assert property (
      linkspeed_started |-> (tx_req_msg & linkspeed_req_sent) == '0
  );

  // Remote exit to PHY retrain req abandons the local exit, so no further
  // req is sent and the module leaves for PHYRETRAIN
  assert_mbtrain_no_req_after_phyretrain_req: assert property (
      linkspeed_started && tx_req_msg != '0 |->
          !linkspeed_req_received[MSG_PHYRETRAIN]
  );

  // Remote die also leaves on the local answer to its exit to repair or
  // speed degrade, so a later local req would get no answer. A remote speed
  // degrade req also cancels a local exit that has not been sent.
  assert_mbtrain_no_req_after_exit_resp: assert property (
      linkspeed_started && tx_req_msg != '0 |->
          (linkspeed_resp_sent & 5'b10110) == '0
  );

  assert_mbtrain_no_exit_req_after_speed_degrade_req: assert property (
      linkspeed_started && (tx_req_msg & 5'b00110) != '0 |->
          !linkspeed_req_received[MSG_SPEED_DEGRADE]
  );

  cover_mbtrain_speed_degrade_req_before_local_req: cover property (
      linkspeed_started && linkspeed_req_received[MSG_SPEED_DEGRADE] &&
          linkspeed_resp_received[MSG_ERROR] &&
          (linkspeed_req_sent & 5'b00110) == '0
  );

  cover_mbtrain_speed_degrade_reqs_cross: cover property (
      linkspeed_started && linkspeed_req_received[MSG_SPEED_DEGRADE] &&
          linkspeed_req_sent[MSG_SPEED_DEGRADE] &&
          !linkspeed_resp_received[MSG_SPEED_DEGRADE]
  );

  assert_mbtrain_phyretrain_exit: assert property (
      substate_changed && state_q == LINKSPEED &&
          linkspeed_req_received_q[MSG_PHYRETRAIN] |-> state == TO_PHYRETRAIN
  );

  // Exits from LINKSPEED, each with the messages that it requires
  assert_mbtrain_linkspeed_to_linkinit_conditions: assert property (
      substate_changed && state_q == LINKSPEED && state == TO_LINKINIT |->
      linkspeed_resp_received_q[MSG_DONE] && linkspeed_resp_sent_q[MSG_DONE] &&
          linkspeed_resp_received_q[MSG_DONE] &&
          linkspeed_req_received_q[MSG_DONE] &&
      !linkspeed_req_sent_q[MSG_ERROR] && !linkspeed_req_received_q[MSG_ERROR]
  );

  // Remote die has tested the local Receiver before it sends its done req,
  // which reports that there was no error
  assert_mbtrain_linkspeed_leaves_after_test: assert property (
      substate_changed && state_q == LINKSPEED && state == TO_LINKINIT |->
          responder_test_done
  );

  assert_mbtrain_linkspeed_to_phyretrain_conditions: assert property (
      substate_changed && state_q == LINKSPEED && state == TO_PHYRETRAIN |->
      linkspeed_resp_received_q[MSG_PHYRETRAIN] ||
          linkspeed_resp_sent_q[MSG_PHYRETRAIN]
  );

  assert_mbtrain_linkspeed_to_repair_conditions: assert property (
      substate_changed && state_q == LINKSPEED && state == REPAIR |->
      (linkspeed_resp_received_q[MSG_REPAIR] ||
          linkspeed_resp_sent_q[MSG_REPAIR]) &&
          !linkspeed_resp_received_q[MSG_SPEED_DEGRADE] &&
          !linkspeed_resp_sent_q[MSG_SPEED_DEGRADE]
  );

  assert_mbtrain_linkspeed_to_speedidle_conditions: assert property (
      substate_changed && state_q == LINKSPEED && state == SPEEDIDLE |->
      linkspeed_resp_received_q[MSG_SPEED_DEGRADE] ||
          linkspeed_resp_sent_q[MSG_SPEED_DEGRADE]
  );

  assert_mbtrain_linkspeed_legal_exits: assert property (
      substate_changed && state_q == LINKSPEED |->
      state inside {TO_LINKINIT, TO_PHYRETRAIN, REPAIR, SPEEDIDLE}
  );

  // Transmitters are in electrical idle from the error req, and Receivers from
  // the error resp
  assert_mbtrain_linkspeed_tx_electrical_idle: assert property (
      start && in_linkspeed && (linkspeed_req_sent[MSG_ERROR] ||
          tx_req_msg[MSG_ERROR]) && !linkspeed_resp_received[MSG_PHYRETRAIN] &&
      !linkspeed_resp_sent[MSG_PHYRETRAIN] &&
          !linkspeed_req_received[MSG_PHYRETRAIN] |-> idle_tx
  );

  assert_mbtrain_linkspeed_rx_electrical_idle: assert property (
      start && in_linkspeed && (linkspeed_resp_sent[MSG_ERROR] ||
          tx_resp_msg[MSG_ERROR]) && !linkspeed_resp_sent[MSG_PHYRETRAIN] &&
      !linkspeed_resp_received[MSG_PHYRETRAIN] |-> idle_rx
  );

  // PHY_IN_RETRAIN is cleared by the time of the exit req after an error, and
  // Busy and PHY_IN_RETRAIN by the done req of a retrain without changes
  assert_mbtrain_retrain_flag_cleared_after_error: assert property (
      linkspeed_started && (tx_req_msg & 5'b00110) != '0 |-> !phy_in_retrain
  );

  assert_mbtrain_retrain_flags_cleared_when_unchanged: assert property (
      linkspeed_started && tx_req_msg[MSG_DONE] |-> !phy_in_retrain
  );

  // Comparison is made when the exit to PHY retrain req is sent, so a later
  // write leaves Busy and PHY_IN_RETRAIN set
  assert_mbtrain_no_clear_before_comparison: assert property (
      in_linkspeed && (clear_busy || clear_retrain) |->
          !linkspeed_req_sent[MSG_PHYRETRAIN]
  );

  cover_mbtrain_register_restored_during_exit_req: cover property (
      in_linkspeed && linkspeed_req_sent[MSG_PHYRETRAIN] && change_since_test &&
          !reg_change && !linkspeed_resp_received[MSG_PHYRETRAIN]
  );

  assert_mbtrain_busy_cleared_only_if_unchanged: assert property (
      clear_busy && in_mbtrain |->
      in_linkspeed && linkspeed_test_done && !linkspeed_has_errors &&
          phy_in_retrain && !reg_change
  );

  assert_mbtrain_retrain_flag_clear_conditions: assert property (
      clear_retrain && in_mbtrain |->
      in_linkspeed && (linkspeed_resp_received[MSG_ERROR] ||
          rx_resp_msg[MSG_ERROR] ||
                       linkspeed_test_done && !linkspeed_has_errors &&
                           !reg_change)
  );

  /////////////////////////
  // Progress assertions //
  /////////////////////////
  // The 8 ms timeout of the LTSM would hide a hang as a failed training. Each
  // step must therefore occur within a few cycles of the event that the spec
  // makes it wait for, with the sideband free. Those events are remote
  // messages, engine results, the PHY lock on a new rate, the Trainer and a
  // pause.
  localparam logic [3:0] PROMPT_CYCLES = 4'd4;
  function automatic logic [3:0] saturating_increment(logic [3:0] a);
    return a == '1 ? a : a + 4'd1;
  endfunction
  logic live;
  assign live = in_mbtrain && start && !checking_ended && !paused && !pause;

  logic finish_seen_q, trainer_finished;
  assign trainer_finished = !substate_changed && finish_seen_q ||
      action_accepted && training_action_bits_kind;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) finish_seen_q <= 1'b0;
    else finish_seen_q <= trainer_finished;
  end
  logic is_trained_substate;
  assign is_trained_substate = is_tx_test_substate(state) &&
      state != LINKSPEED || is_rx_test_substate(state);

  // Local apply degrade resp is sent, which ends step 2 of REPAIR on the
  // local side
  logic degrade_resp_sent_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) degrade_resp_sent_seen <= 1'b0;
    else if (state != REPAIR) degrade_resp_sent_seen <= 1'b0;
    else if (resp_fire && resp_tx_data[21:14] == RESP &&
             resp_subcode == APPLY_DEGRADE) begin
      degrade_resp_sent_seen <= 1'b1;
    end
  end

  // First req is sent on entry, and the last after the Trainer has finished
  // or the PHY has locked. In REPAIR only the end req waits, for the local
  // apply degrade resp.
  logic trainer_step_ready, req_due;
  always_comb begin
    if (state == SPEEDIDLE) trainer_step_ready = rate_locked;
    else if (state == TXSELFCAL) trainer_step_ready = trainer_finished;
    else if (state == REPAIR) begin
      trainer_step_ready = local_req_index != 2'd2 || degrade_resp_sent_seen;
    end else if (local_req_index == '0) trainer_step_ready = 1'b1;
    else trainer_step_ready = trainer_finished;
  end
  assign req_due = live && (fixed(state) ||
      state == LINKSPEED) && !local_req_pending &&
                   !local_reqs_done && trainer_step_ready;

  // REPAIR degrade resp has a separate assertion below
  logic resp_due;
  assign resp_due = live && (fixed(state) ||
      state == LINKSPEED) && remote_req_pending &&
                    !(state == REPAIR && remote_req_index == 2'd1);

  logic action_due, result_due;
  assign action_due = live && training_action_valid && !trainer_finished &&
                      (is_trained_substate ||
                          state == RXCLKCAL ? local_req_index == 2'd1
                                                 : state == TXSELFCAL) &&
                      !u_trainer.engine_test_active && !training_result_valid &&
                      u_trainer.new_engine_results == '0;
  assign result_due = live && is_trained_substate && u_trainer.run_test_active &&
                      u_trainer.new_engine_results != '0;

  assert_mbtrain_trainer_run_starts_engine: assert property (
      live && is_trained_substate && action_accepted &&
          !training_action_bits_kind |->
        (training_action_bits_testKind ?
          (is_tx_test_substate(state) ? tx_ew_req_start : rx_ew_req_start) :
          (is_tx_test_substate(state) ? tx_pt_req_start : rx_pt_req_start))
  );

  // Both local ends of a remote test listen from the start resp to the last
  // req, and those of LINKSPEED until its single test is over
  logic listen_due, responder_listening;
  assign listen_due = live && (is_trained_substate &&
      remote_req_index == 2'd1 && !remote_req_pending &&
                               !remote_reqs_done ||
                                   linkspeed_responding &&
                                   !responder_test_done);
  assign responder_listening = state == LINKSPEED ? tx_pt_resp_start :
                               is_tx_test_substate(state) ? tx_pt_resp_start &&
                                   tx_ew_resp_start :
                                    rx_pt_resp_start && rx_ew_resp_start;

  // Local steps are the LINKSPEED test, then the req that the result
  // requires, and after an error the exit that corrects it. A remote exit to
  // PHY retrain ends that sequence, and a remote speed degrade moves both dies
  // to SPEEDIDLE without a local exit.
  logic linkspeed_test_due, linkspeed_first_req_due, linkspeed_exit_req_due,
      linkspeed_req_due;
  assign linkspeed_test_due = live && linkspeed_started &&
      !linkspeed_test_started && !tx_pt_req_start;
  assign linkspeed_first_req_due = linkspeed_test_done &&
      (linkspeed_req_sent & 5'b11001) == '0;
  assign linkspeed_exit_req_due = linkspeed_resp_received[MSG_ERROR] &&
      (linkspeed_req_sent & 5'b00110) == '0 &&
                                  !linkspeed_req_received[MSG_SPEED_DEGRADE] &&
                                      !linkspeed_resp_sent[MSG_REPAIR];
  assign linkspeed_req_due = live && linkspeed_started &&
      !linkspeed_req_received[MSG_PHYRETRAIN] &&
                             (linkspeed_first_req_due ||
                                 linkspeed_exit_req_due);

  // Done req is answered after the local done req is sent, and an exit to
  // repair unless the local die requires a speed degrade. With a local error
  // that is known only after the local die also requests repair.
  logic linkspeed_resp_due;
  assign linkspeed_resp_due = live && linkspeed_responding &&
      !linkspeed_req_received[MSG_PHYRETRAIN] &&
    (linkspeed_req_received[MSG_DONE] && !linkspeed_resp_sent[MSG_DONE] &&
        linkspeed_req_sent[MSG_DONE] ||
     linkspeed_req_received[MSG_REPAIR] && !linkspeed_resp_sent[MSG_REPAIR] &&
         linkspeed_test_done &&
       (!linkspeed_has_errors || linkspeed_req_sent[MSG_REPAIR]));

  // Completed exit handshake in either direction ends the sub-state without a
  // further remote message. A handshake still pending in the other direction
  // completes first, as does a local error req unless it is abandoned.
  logic local_exit_pending, remote_exit_pending, linkspeed_exit_done;
  assign local_exit_pending =
      (linkspeed_req_sent & ~linkspeed_resp_received & 5'b10100) != '0 ||
                              linkspeed_req_sent[MSG_ERROR] &&
                                  !linkspeed_resp_received[MSG_ERROR] &&
                                  !linkspeed_req_received[MSG_PHYRETRAIN] ||
                              linkspeed_req_sent[MSG_REPAIR] &&
                                  !linkspeed_resp_received[MSG_REPAIR] &&
                                  !linkspeed_req_received[MSG_SPEED_DEGRADE];
  assign remote_exit_pending =
      (linkspeed_req_received & ~linkspeed_resp_sent & 5'b10100) != '0 ||
                               linkspeed_req_received[MSG_REPAIR] &&
                                   !linkspeed_resp_sent[MSG_REPAIR] &&
                                   !linkspeed_req_sent[MSG_SPEED_DEGRADE];
  assign linkspeed_exit_done = live && linkspeed_started &&
    (linkspeed_resp_received[MSG_DONE] && linkspeed_resp_sent[MSG_DONE] ||
     ((linkspeed_resp_received | linkspeed_resp_sent) & 5'b10110) != '0 &&
         !local_exit_pending && !remote_exit_pending);

  logic [3:0] req_wait_cycles, resp_wait_cycles, action_wait_cycles,
      result_wait_cycles, listen_wait_cycles, linkspeed_test_wait_cycles,
      linkspeed_req_wait_cycles;
  logic [3:0] linkspeed_resp_wait_cycles, linkspeed_exit_wait_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {req_wait_cycles, resp_wait_cycles, action_wait_cycles,
          result_wait_cycles, listen_wait_cycles} <= '0;
      {linkspeed_test_wait_cycles, linkspeed_req_wait_cycles,
          linkspeed_resp_wait_cycles, linkspeed_exit_wait_cycles} <= '0;
    end else begin
      req_wait_cycles <= req_due && req_tx_ready &&
          !req_accepted ? saturating_increment(req_wait_cycles) : '0;
      resp_wait_cycles <= resp_due && resp_tx_ready && !resp_fire &&
          !clock_change_pending ?
                   saturating_increment(resp_wait_cycles) : '0;
      action_wait_cycles <= action_due &&
          !training_action_ready ?
          saturating_increment(action_wait_cycles) : '0;
      result_wait_cycles <= result_due &&
          !training_result_valid ?
          saturating_increment(result_wait_cycles) : '0;
      listen_wait_cycles <= listen_due &&
          !responder_listening ? saturating_increment(listen_wait_cycles) : '0;
      linkspeed_test_wait_cycles <= linkspeed_test_due ?
          saturating_increment(linkspeed_test_wait_cycles) : '0;
      linkspeed_req_wait_cycles <= linkspeed_req_due && req_tx_ready &&
          !req_accepted ? saturating_increment(linkspeed_req_wait_cycles) : '0;
      linkspeed_resp_wait_cycles <= linkspeed_resp_due && resp_tx_ready &&
          !resp_fire ? saturating_increment(linkspeed_resp_wait_cycles)
                                                           : '0;
      linkspeed_exit_wait_cycles <= linkspeed_exit_done ?
          saturating_increment(linkspeed_exit_wait_cycles) : '0;
    end
  end

  assert_mbtrain_req_sent_in_time: assert property (
      req_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_resp_sent_in_time: assert property (
      resp_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_trainer_action_taken_in_time: assert property (
      action_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_result_passed_in_time: assert property (
      result_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_responder_listens_in_time: assert property (
      listen_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_linkspeed_test_starts_in_time: assert property (
      linkspeed_test_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_linkspeed_req_sent_in_time: assert property (
      linkspeed_req_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_linkspeed_resp_sent_in_time: assert property (
      linkspeed_resp_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_linkspeed_done_exit_completes: assert property (
      linkspeed_resp_received[MSG_DONE] && linkspeed_resp_sent[MSG_DONE] |->
          linkspeed_exit_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_linkspeed_repair_exit_completes: assert property (
      linkspeed_resp_received[MSG_REPAIR] || linkspeed_resp_sent[MSG_REPAIR] |->
          linkspeed_exit_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_linkspeed_speed_exit_completes: assert property (
      linkspeed_resp_received[MSG_SPEED_DEGRADE] ||
          linkspeed_resp_sent[MSG_SPEED_DEGRADE] |->
          linkspeed_exit_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_linkspeed_retrain_exit_completes: assert property (
      linkspeed_resp_received[MSG_PHYRETRAIN] |->
          linkspeed_exit_wait_cycles <= PROMPT_CYCLES
  );

  assert_mbtrain_linkspeed_retrain_completes_exit: assert property (
      linkspeed_resp_sent[MSG_PHYRETRAIN] |->
          linkspeed_exit_wait_cycles <= PROMPT_CYCLES
  );

  // Remote die answers the local done req before sending its own, and
  // training still completes
  cover_mbtrain_done_resp_before_local_done_req: cover property (
      linkspeed_started && rx_resp_msg[MSG_DONE] && !stall &&
          !linkspeed_req_received[MSG_DONE]
      ##[1:$] substate_changed && state_q == LINKSPEED && state == TO_LINKINIT
  );

  // Exit on the answer to the local req without any remote req, and to
  // PHYRETRAIN before the test of the remote die has finished
  cover_mbtrain_exit_without_local_req: cover property (
      linkspeed_exit_done && linkspeed_resp_received[MSG_REPAIR] &&
          linkspeed_req_received == '0
  );

  cover_mbtrain_speed_exit_without_local_req: cover property (
      linkspeed_exit_done && linkspeed_resp_received[MSG_SPEED_DEGRADE] &&
          linkspeed_req_received == '0
  );

  cover_mbtrain_phyretrain_with_unfinished_test: cover property (
      substate_changed && state_q == LINKSPEED && state == TO_PHYRETRAIN &&
          !responder_test_done
  );

  ///////////////////////
  // REPAIR assertions //
  ///////////////////////
  // The apply degrade req names the Transmitter Lanes that remain after the
  // errors of the last LINKSPEED, whether REPAIR was entered from LINKSPEED or
  // from PHYRETRAIN. The software target applies only without errors, because
  // the width must be the set of Lanes without errors.
  logic repair_from_linkspeed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) repair_from_linkspeed <= 1'b0;
    else if (substate_changed) repair_from_linkspeed <= state_q == LINKSPEED;
  end

  // Software may write Runtime Link Test Control at any time, and the LTSM
  // derives the software target from the current width. After either changes
  // during REPAIR, the code may be any width of the package, or 000b.
  logic [3:0] repair_software_ref;
  logic repair_software_ref_changed;
  logic repair_has_errors;
  assign repair_has_errors = (lanes_of_code(local_lanes,
      by8) & ~linkspeed_lanes_passed) != '0;
  assign repair_software_ref = {sw_degrade_valid, sw_degrade_valid &&
      !repair_has_errors ? sw_degrade
                                      : degraded_lane_code(local_lanes, by8,
                                          linkspeed_lanes_passed)};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) repair_software_ref_changed <= 1'b0;
    else if (state != REPAIR) repair_software_ref_changed <= 1'b0;
    else if (!substate_changed && $changed(repair_software_ref)) begin
      repair_software_ref_changed <= 1'b1;
    end
  end

  assert_mbtrain_repair_req_lane_code: assert property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
          !repair_software_ref_changed &&
      !(!substate_changed && $changed(repair_software_ref)) |->
      req_tx_data[42:40] == repair_software_ref[2:0]
  );

  // No Lane named by the code had an error, regardless of later software writes
  assert_mbtrain_repair_req_lanes_without_errors: assert property (
      state == REPAIR && repair_from_linkspeed && req_accepted &&
          local_subcode == APPLY_DEGRADE |->
        (lanes_of_code(req_tx_data[42:40], by8) & ~linkspeed_lanes_passed) == '0
  );

  // Lanes are reported as requested by software only if they match the
  // software target, which requires a Link without errors. link_training_sm
  // relies on this from the req onwards.
  assert_mbtrain_repair_software_target_reported: assert property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
          !repair_software_ref_changed &&
      !(!substate_changed && $changed(repair_software_ref)) |->
      new_lanes_asked == (sw_degrade_valid && !repair_has_errors)
  );

  assert_mbtrain_repair_software_target_without_errors: assert property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
          repair_has_errors |->
        !new_lanes_asked
  );
  logic repair_asked_by_software;
  always_ff @(posedge clk) begin
    if (state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE) begin
      repair_asked_by_software <= new_lanes_asked;
    end
  end

  assert_mbtrain_repair_software_target_held: assert property (
      state == REPAIR && repair_req_sent |->
          new_lanes_asked == repair_asked_by_software
  );

  cover_mbtrain_repair_by_software: cover property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
          new_lanes_asked
  );

  cover_mbtrain_repair_by_hardware: cover property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
          !new_lanes_asked &&
        sw_degrade_valid
  );

  cover_mbtrain_repair_against_software_target: cover property (
      state == REPAIR && repair_from_linkspeed && req_accepted &&
          local_subcode == APPLY_DEGRADE &&
      sw_degrade_valid && repair_has_errors && req_tx_data[42:40] != sw_degrade &&
      req_tx_data[42:40] != 3'b000
  );

  cover_mbtrain_repair_target_changed: cover property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
          repair_software_ref_changed
  );
  logic repair_req_sent;
  logic [2:0] repair_req_sent_code;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      repair_req_sent <= 1'b0;
      repair_req_sent_code <= '0;
    end else if (state != REPAIR) repair_req_sent <= 1'b0;
    else if (req_accepted && local_subcode == APPLY_DEGRADE) begin
      repair_req_sent <= 1'b1;
      repair_req_sent_code <= req_tx_data[42:40];
    end
  end

  assert_mbtrain_repair_tx_lanes_as_requested: assert property (
      substate_changed && state_q == REPAIR && repair_req_sent &&
          !checking_off |->
      local_lanes == repair_req_sent_code
  );

  assert_mbtrain_repair_req_code_valid: assert property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE |->
      req_tx_data[42:40] == 3'b000 || is_package_code(req_tx_data[42:40], by8)
  );

  // LINKSPEED requests a lower rate if no width is left, so REPAIR has one
  // after LINKSPEED. After PHYRETRAIN it may have none, as the remote die can
  // request REPAIR.
  wire degrade_names_a_width = state == REPAIR && req_accepted &&
    local_subcode == APPLY_DEGRADE && req_tx_data[42:40] != 3'b000;
  wire degrade_names_no_width = state == REPAIR && req_accepted &&
    local_subcode == APPLY_DEGRADE && req_tx_data[42:40] == 3'b000;

  assert_mbtrain_repair_width_left: assert property (
      repair_from_linkspeed |-> !degrade_names_no_width
  );

  cover_mbtrain_repair_width_left: cover property (
      repair_from_linkspeed && degrade_names_a_width
  );

  cover_mbtrain_repair_no_width_after_retrain: cover property (
      !repair_from_linkspeed && degrade_names_no_width
  );

  // Sending degrade not possible also leads to TRAINERROR
  assert_mbtrain_repair_degrade_not_possible_sent: assert property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
      req_tx_data[42:40] == 3'b000 |=> ##1 error || checking_ended
  );

  // Lanes 0 to 7 are every Lane of x8, so an x8 remote die may name them with
  // 001b or 011b. A code that the package does not define names no Lanes.
  logic [2:0] rx_lane_code;
  assign rx_lane_code =
    by8 && rx_data[42:40] == 3'b001 ? 3'b011 :
    is_package_code(rx_data[42:40], by8) ? rx_data[42:40] : 3'b000;

  // Remote code sets the Lanes of the local Receiver. With the code for all
  // Lanes it takes the Lanes of the local Transmitter.
  logic rx_apply_degrade_req;
  assign rx_apply_degrade_req = rx_remote_req && state == REPAIR &&
      remote_req_index == 1;
  logic [2:0] expected_rx_code;
  assign expected_rx_code = rx_lane_code == 3'b011 ?
      new_local_lanes : rx_lane_code;

  // End req follows the local apply degrade resp, and is never sent once
  // either side has named no Lanes. The steps continue until the LTSM has left,
  // so both rules also hold after the error. The remote code counts once it is
  // accepted. It always is, as it arrives at least two clocks after the local
  // init resp.
  logic no_width_left;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) no_width_left <= 1'b0;
    else if (state != REPAIR) no_width_left <= 1'b0;
    else if (degrade_names_no_width ||
             rx_apply_degrade_req && resp_rx_ready && rx_lane_code == 3'b000) begin
      no_width_left <= 1'b1;
    end
  end
  wire end_req_offered = state == REPAIR && req_tx_valid &&
    req_tx_data[21:14] == REQ && req_tx_data[39:32] == 8'h1D;

  assert_mbtrain_repair_no_end_req_after_no_lanes_named: assert property (disable iff (rst)
    !(no_width_left && end_req_offered));

  assert_mbtrain_repair_remote_lane_code_accepted_in_time: assert property (
      disable iff (rst)
      rx_apply_degrade_req && cycles_since_local_resp >= 2'd2 |-> resp_rx_ready
  );

  assert_mbtrain_repair_end_req_after_apply_degrade_resp: assert property (
      disable iff (rst)
      end_req_offered |-> degrade_resp_sent_seen
  );

  // End req is sent once both apply degrade resps have been exchanged, so
  // the Link can't wait forever
  assert_mbtrain_repair_end_req_offered_after_both_resps: assert property (
      (state == REPAIR && local_req_index == 2'd2 && !local_req_pending &&
       !local_reqs_done && degrade_resp_sent_seen && start && !error &&
       !checking_ended) [*3] |-> req_tx_valid
  );

  // Remote die answers the local req and sends its own req only later
  cover_mbtrain_repair_end_req_after_late_remote_degrade_req: cover property (
      disable iff (rst)
      state == REPAIR && local_req_index == 2'd2 && remote_req_index != 2'd2 &&
      !remote_req_pending [*4]
      ##[1:$] end_req_offered
  );

  cover_mbtrain_repair_no_lanes_named_by_late_remote_req: cover property (
      disable iff (rst)
      state == REPAIR && local_req_index == 2'd2 && remote_req_index != 2'd2 &&
      !remote_req_pending [*4]
      ##1 rx_apply_degrade_req && rx_lane_code == 3'b000
  );

  cover_mbtrain_repair_no_lanes_named_by_remote: cover property (disable iff (rst)
    rx_apply_degrade_req && rx_lane_code == 3'b000 && local_req_index == 2'd1 && !repair_req_sent);

  cover_mbtrain_repair_no_lanes_named_answered: cover property (disable iff (rst)
    no_width_left && repair_req_sent && rx_accepted && rx_data[21:14] == RESP &&
    rx_data[39:32] == APPLY_DEGRADE ##1 no_width_left [*4]);

  assert_mbtrain_repair_rx_lanes_from_remote_code: assert property (
      rx_apply_degrade_req && rx_lane_code != 3'b000 && !error |->
      new_remote_lanes == expected_rx_code &&
      rx_width_changed == (expected_rx_code != remote_lanes)
  );

  // When the remote die names all of its Lanes, the local Receiver takes the
  // code of the local req, which REPAIR leaves on the local Transmitter
  logic remote_named_all_lanes;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) remote_named_all_lanes <= 1'b0;
    else if (state != REPAIR) remote_named_all_lanes <= 1'b0;
    else if (rx_apply_degrade_req && rx_lane_code == 3'b011) begin
      remote_named_all_lanes <= 1'b1;
    end
  end

  assert_mbtrain_repair_rx_lanes_when_all_named: assert property (
      substate_changed && state_q == REPAIR && repair_req_sent &&
          remote_named_all_lanes && !checking_off |->
      remote_lanes == repair_req_sent_code
  );

  // Source of those Lanes, software or errors, also applies to the local
  // Receiver, and is already known if the remote req precedes the local req
  assert_mbtrain_repair_rx_follows_local_choice: assert property (
      rx_width_changed |-> rx_follows_tx == (rx_lane_code == 3'b011)
  );
  logic software_asked_at_remote_req;
  always_ff @(posedge clk) begin
    if (rx_apply_degrade_req) software_asked_at_remote_req <= new_lanes_asked;
  end

  assert_mbtrain_repair_software_target_at_remote_req: assert property (
      state == REPAIR && remote_named_all_lanes && req_accepted &&
          local_subcode == APPLY_DEGRADE |->
        new_lanes_asked == software_asked_at_remote_req
  );

  cover_mbtrain_repair_remote_req_first: cover property (
      rx_width_changed && rx_follows_tx ##[1:$] state == REPAIR &&
        tx_width_changed
  );

  cover_mbtrain_repair_remote_names_all_lanes: cover property (
      substate_changed && state_q == REPAIR && repair_req_sent &&
          remote_named_all_lanes &&
      repair_req_sent_code != 3'b011
  );

  cover_mbtrain_repair_x8_named_by_code_001: cover property (
      rx_apply_degrade_req && by8 && rx_data[42:40] == 3'b001 &&
          new_local_lanes == 3'b100
      ##[1:$] state == TO_LINKINIT
  );

  // Degrade not possible from the remote die leads to TRAINERROR without a
  // resp, as does an undefined code. The local Receiver keeps its Lanes.
  assert_mbtrain_repair_degrade_not_possible_is_error: assert property (
      rx_apply_degrade_req && rx_lane_code == 3'b000 |=> error
  );

  assert_mbtrain_repair_lanes_kept_without_degrade: assert property (
      rx_apply_degrade_req && rx_lane_code == 3'b000 |-> !rx_width_changed
  );

  cover_mbtrain_repair_undefined_code: cover property (
      rx_apply_degrade_req && rx_data[42:41] == 2'b11
  );

  cover_mbtrain_repair_code_of_other_package: cover property (
      rx_apply_degrade_req && rx_data[42:40] == (by8 ? 3'b010 : 3'b100)
  );
  logic degrade_not_possible_received;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      degrade_not_possible_received <= 1'b0;
    end else begin
      degrade_not_possible_received <= !substate_changed &&
          (degrade_not_possible_received || rx_apply_degrade_req &&
                                            rx_lane_code == 3'b000);
    end
  end

  assert_mbtrain_repair_no_resp_without_degrade: assert property (
      state == REPAIR && degrade_not_possible_received && !substate_changed |->
          !resp_fire
  );

  // No other condition is an error here, so a legal code is never rejected
  logic degrade_not_possible_sent;
  assign degrade_not_possible_sent = repair_req_sent &&
      repair_req_sent_code == 3'b000;

  assert_mbtrain_repair_error_only_without_degrade: assert property (
      $rose(error) && $past(state) == REPAIR |->
        degrade_not_possible_sent || $past(degrade_not_possible_sent) ||
        $past(rx_apply_degrade_req && rx_lane_code == 3'b000)
  );

  // Receiver lane map of the remote die. MBINIT leaves the map equal to
  // that of the local Transmitter, as mbinit proves
  // (`assert_mbinit_remote_rx_lanes_match_after_repairmb`). A return to REPAIR
  // restores both maps to every Lane. REPAIR then sets the map as the remote
  // die has to, which is the local code, or its own code if the local die names
  // every Lane.
  function automatic logic [4:0] width_of_code(logic [2:0] code, logic x8);
    return 5'($countones(lanes_of_code(code, x8)));
  endfunction
  logic [2:0] repair_rx_code;
  logic repair_rx_code_seen, restore_requested_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      remote_rx_lane_code <= 3'b011;
      repair_rx_code_seen <= 1'b0;
      repair_rx_code <= '0;
      restore_requested_q <= 1'b0;
    end else begin
      restore_requested_q <= goto_valid && retrain_target == 2'd2;
      if (state != REPAIR) repair_rx_code_seen <= 1'b0;
      else if (rx_apply_degrade_req) begin
        repair_rx_code_seen <= 1'b1;
        repair_rx_code <= rx_lane_code;
      end
      if (!mbtrain_start_seen || restore_requested_q) begin
        remote_rx_lane_code <= local_lanes;
      end else if (substate_changed && state_q == REPAIR && repair_req_sent &&
          repair_rx_code_seen) begin
        remote_rx_lane_code <= repair_req_sent_code == 3'b011 ?
            repair_rx_code : repair_req_sent_code;
      end
    end
  end

  // Local apply degrade resp states that both local Lane maps are set. The
  // Transmitter map is the code named by the local req, which may still wait
  // for its init resp when the remote req arrives.
  logic repair_req_offered;
  logic [2:0] repair_req_code;
  assign repair_req_offered = state == REPAIR && req_tx_valid &&
                              local_subcode == APPLY_DEGRADE;
  assign repair_req_code = repair_req_sent ?
      repair_req_sent_code : req_tx_data[42:40];

  assert_mbtrain_repair_resp_after_lane_maps_set: assert property (
      state == REPAIR && resp_fire && resp_subcode == APPLY_DEGRADE &&
          !checking_ended |->
        (repair_req_sent ||
            repair_req_offered) && local_lanes == repair_req_code &&
            repair_rx_code_seen &&
        remote_lanes == (repair_rx_code == 3'b011 ?
            repair_req_code : repair_rx_code)
  );

  cover_mbtrain_repair_resp_waits_for_init_resp: cover property (
      state == REPAIR && repair_rx_code_seen && !repair_req_sent &&
          !repair_req_offered ##[1:$]
      state == REPAIR && resp_fire && resp_subcode == APPLY_DEGRADE
  );

  // Resp is sent without delay, so the remote die never waits indefinitely
  logic [1:0] cycles_since_lane_maps_set;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_lane_maps_set <= 2'd0;
    else if (state != REPAIR || !repair_rx_code_seen ||
        !(repair_req_sent || repair_req_offered)) begin
      cycles_since_lane_maps_set <= 2'd0;
    end else if (cycles_since_lane_maps_set != 2'd3) begin
      cycles_since_lane_maps_set <= cycles_since_lane_maps_set + 2'd1;
    end
  end

  assert_mbtrain_repair_resp_sent_without_delay: assert property (
      state == REPAIR && remote_req_index == 1 && remote_req_pending &&
          cycles_since_lane_maps_set == 2'd3 &&
      start && !checking_ended && !error && repair_req_code != 3'b000 &&
      repair_rx_code != 3'b000 |-> resp_tx_valid
  );

  // One-sided degrade in REPAIR leaves the local Transmitter wider than the
  // local Receiver until LINKSPEED finds the Lanes that the remote die
  // disabled, so both Lane maps give one width when MBTRAIN ends, as LogicalPhy
  // requires. This must not depend on the remote die failing those Lanes, which
  // the spec does not require.
  assert_mbtrain_widths_match_at_linkinit: assert property (
      state == TO_LINKINIT |->
        width_of_code(local_lanes, by8) == width_of_code(remote_lanes, by8)
  );

  assert_mbtrain_remote_rx_lanes_match_at_linkinit: assert property (
      state == TO_LINKINIT |->
          lanes_of_code(remote_rx_lane_code, by8) == lanes_of_code(local_lanes,
          by8)
  );

  cover_mbtrain_degraded_width_at_linkinit: cover property (
      state == TO_LINKINIT && local_lanes != 3'b011 &&
      local_lanes != remote_lanes
  );
  wire lane_maps_differ = lanes_of_code(remote_rx_lane_code,
      by8) != lanes_of_code(local_lanes, by8);
  wire passes_with_lanes_off = in_linkspeed && linkspeed_test_started &&
      tx_pt_req_ptTestResults_valid &&
    &tx_pt_results && lane_maps_differ;
  logic passed_with_lanes_off;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      passed_with_lanes_off <= 1'b0;
    end else begin
      passed_with_lanes_off <= passed_with_lanes_off ||
          passes_with_lanes_off;
    end
  end

  cover_mbtrain_training_completes_after_lanes_off: cover property (
      passed_with_lanes_off && state == TO_LINKINIT
  );

  cover_mbtrain_one_direction_degraded: cover property (
      substate_changed && state_q == REPAIR && repair_req_sent_code == 3'b011 &&
          repair_rx_code_seen &&
      repair_rx_code != 3'b011
  );

  // TRAINERROR only for a speed degrade at 4 GT/s or for no possible degrade
  assert_mbtrain_error_only_for_listed_causes: assert property (
      $rose(error) |->
          $past(state == SPEEDIDLE && degrade_entry && current_rate == 0 ||
                             state == REPAIR)
  );

  ////////////
  // Covers //
  ////////////
  cover_mbtrain_linkinit_reached: cover property (state == TO_LINKINIT);

  cover_mbtrain_linkspeed_to_repair: cover property (
      substate_changed && state_q == LINKSPEED &&
                                   state == REPAIR
  );

  cover_mbtrain_linkspeed_to_speedidle: cover property (
      substate_changed && state_q == LINKSPEED &&
                                  state == SPEEDIDLE
  );

  cover_mbtrain_linkspeed_to_phyretrain: cover property (
      substate_changed && state_q == LINKSPEED &&
                                    state == TO_PHYRETRAIN
  );

  cover_mbtrain_back_from_linkinit: cover property (
      substate_changed && state_q == TO_LINKINIT
  );

  cover_mbtrain_speed_degrade_at_lowest_rate: cover property (
      $rose(error) && state == SPEEDIDLE
  );

  cover_mbtrain_retimer_stall: cover property (linkspeed_started && stall);

  cover_mbtrain_retimer_stall_twice: cover property (
      linkspeed_started && stall ##1 in_linkspeed [*1:$]
          ##0 linkspeed_started && stall
  );

  cover_mbtrain_retimer_stall_then_done: cover property (
      linkspeed_started && stall ##1 in_linkspeed [*1:$]
          ##0 linkspeed_started && rx_resp_msg[MSG_DONE] && !stall
      ##[1:$] state == TO_LINKINIT
  );

  cover_mbtrain_repair_completes: cover property (
      substate_changed && state_q == REPAIR
  );

  cover_mbtrain_repair_after_phyretrain: cover property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
          !repair_from_linkspeed &&
      !sw_degrade_valid
  );

  cover_mbtrain_repair_after_phyretrain_by_software: cover property (
      state == REPAIR && req_accepted && local_subcode == APPLY_DEGRADE &&
          !repair_from_linkspeed &&
      sw_degrade_valid
  );

  ///////////
  // Pause //
  ///////////
  // VALVREF step 1 is done after both start handshakes, the local one answered
  // and the remote one answered
  logic valvref_step1_done_q;
  assign valvref_step1_done_q = state == VALVREF && local_req_index == 2'd1 &&
      remote_req_index == 2'd1;

  // With Initialization control 010b, training pauses in MBTRAIN only in
  // VALVREF, after step 1
  assert_mbtrain_pause_only_in_valvref: assert property (
      in_mbtrain && !checking_ended && paused |-> valvref_step1_done_q
  );

  // Pause point is the local start resp. A pause requested at that time and
  // still requested holds training there. A pause requested later may have no
  // effect.
  logic valvref_step1_done;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) valvref_step1_done <= 1'b0;
    else if (state == VALVREF && rx_resp_to_local && local_req_index == 2'd0 &&
        pause) begin
      valvref_step1_done <= 1'b1;
    end else if (!pause || state != VALVREF) valvref_step1_done <= 1'b0;
  end

  assert_mbtrain_pause_holds_valvref: assert property (
      local_req_sent_now && state == VALVREF && local_req_index == 2'd1 |->
        !(valvref_step1_done && pause)
  );

  // Reported pause disables the state timeouts
  assert_mbtrain_pause_reported: assert property (
      in_mbtrain && !checking_ended && valvref_step1_done && pause &&
          valvref_step1_done_q && $past(valvref_step1_done_q)
        |-> paused
  );

  // Only the remote VALVREF end req resumes a pause
  assert_mbtrain_pause_resumed_by_remote_only: assert property (
      pause_resume == (paused && rx_valid && is_msg(rx_data, REQ, 8'h01))
  );

  cover_mbtrain_pause_and_resume: cover property (paused && pause_resume);

  cover_mbtrain_paused: cover property (paused);

  /////////////////////////////
  // Lane control assertions //
  /////////////////////////////
  wire clock_running = in_mbtrain && start;

  assert_mbtrain_drivers_off_in_txselfcal: assert property (
      clock_running && state == TXSELFCAL |->
        tx_data_en == '0 && !lane_ctrl_txClkEn && !lane_ctrl_txValidEn &&
        !lane_ctrl_txTrackEn
  );

  // Every other sub-state drives the Transmitters, held low outside patterns.
  // The handovers do too, because LINKINIT and PHYRETRAIN also hold the Lanes
  // low, and a running clock must not stop there.
  assert_mbtrain_drivers_on_outside_txselfcal: assert property (
      in_mbtrain && state != TXSELFCAL |->
        &tx_data_en && lane_ctrl_txClkEn && lane_ctrl_txValidEn &&
        lane_ctrl_txTrackEn
  );

  assert_mbtrain_track_low_outside_rxclkcal: assert property (
      clock_running && state != RXCLKCAL |-> !lane_ctrl_txTrackPattern
  );

  // In training, Track and the clock come from the pattern words, and in
  // RXCLKCAL from the request made for the remote die
  // (`assert_mbtrain_clock_cal_before_start_resp`). The clock is held low even
  // in free-running mode where the sub-state has no free-running clause. The
  // local die calibrates its clock path only after the remote start resp
  // reports its clock and Track as on, and requests that from one cycle later
  // until the local done req is sent.
  logic clock_cal_window;
  assign clock_cal_window = in_mbtrain && state == RXCLKCAL &&
      local_req_index == 2'd1 &&
                            !local_req_pending;

  assert_mbtrain_clock_cal_requested_after_start_resp: assert property (
      rx_clk_cal_start |-> state == RXCLKCAL && local_req_index != 2'd0
  );

  assert_mbtrain_clock_cal_requested_until_done_req: assert property (
      clock_cal_window && $past(clock_cal_window) |-> rx_clk_cal_start
  );

  cover_mbtrain_clock_cal: cover property (in_mbtrain && rx_clk_cal_start);

  // Clock Receivers are on from VALVREF to LINKSPEED except in TXSELFCAL, the
  // Valid Receiver wherever Valid or data is trained, and the data Receivers
  // wherever data is trained
  assert_mbtrain_rx_clock_enable_in_substates: assert property (
      in_mbtrain && state != TXSELFCAL && state != REPAIR |->
        lane_ctrl_rxClkEn
  );

  assert_mbtrain_rx_valid_enable_in_substates: assert property (
      clock_running && state inside {VALVREF, VALTRAINCENTER, VALTRAINVREF,
                                     DATAVREF, DATATRAINCENTER1, DATATRAINVREF,
                                     RXDESKEW, DATATRAINCENTER2, LINKSPEED} |->
        lane_ctrl_rxValidEn
  );

  assert_mbtrain_rx_data_enables_in_substates: assert property (
      clock_running && state inside {DATAVREF, DATATRAINCENTER1, DATATRAINVREF,
                                     RXDESKEW, DATATRAINCENTER2, LINKSPEED} |->
        &rx_data_en
  );

  // Remote die sends Track for the local calibration, and only the data and
  // Valid Receivers may be off then
  assert_mbtrain_rx_track_enable_in_rxclkcal: assert property (
      clock_running && state == RXCLKCAL |-> lane_ctrl_rxTrackEn
  );

  cover_mbtrain_txselfcal: cover property (clock_running && state == TXSELFCAL);

  ///////////////////////////////
  // Trainer result assertions //
  ///////////////////////////////
  // Each result of a test run by the Trainer reaches the Trainer once and is
  // held until accepted. It has one slot for each data Lane, one for Valid, and
  // one for the combined result of all Lanes if the test compared them
  // together. The LINKSPEED point test belongs to this module. Every test has a
  // separate Valid result, and a Valid Lane test leaves the data slots passing
  // because it tests no data Lane.
  function automatic logic [18:0] lanes_to_result_slots(
      logic [3:0] st, logic [15:0] r, logic [1:0] cumulative, logic v);
    if (st inside {VALVREF, VALTRAINCENTER, VALTRAINVREF}) begin
      return {2'b00, v, 16'hffff};
    end
    return {cumulative, v, r};
  endfunction

  // Combined result counts only with its valid flag
  function automatic logic is_result_correct(
      logic [1:0] cumulative, logic v, logic [15:0] r,
      logic [18:0] expected_result);
    return {v, r} == expected_result[16:0] &&
        cumulative[1] == expected_result[18] &&
           (!cumulative[1] || cumulative[0] == expected_result[17]);
  endfunction

  wire local_result = tx_pt_req_ptTestResults_valid ||
                      tx_ew_req_eyeSweepTestResults_valid ||
                      rx_pt_req_ptTestResults_valid ||
                      rx_ew_req_eyeSweepTestResults_valid;
  wire [15:0] local_result_bits =
    tx_pt_req_ptTestResults_valid ? tx_pt_results :
    tx_ew_req_eyeSweepTestResults_valid ? tx_ew_results :
    rx_pt_req_ptTestResults_valid ? rx_pt_results : rx_ew_results;
  wire local_result_valid =
    tx_pt_req_ptTestResults_valid ? tx_pt_req_ptTestResults_bits_validPass :
    tx_ew_req_eyeSweepTestResults_valid ?
      tx_ew_req_eyeSweepTestResults_bits_validPass :
    rx_pt_req_ptTestResults_valid ? rx_pt_req_ptTestResults_bits_validPass :
      rx_ew_req_eyeSweepTestResults_bits_validPass;
  wire [1:0] local_result_cumulative =
    tx_pt_req_ptTestResults_valid ?
      {tx_pt_req_ptTestResults_bits_cumulative_valid,
       tx_pt_req_ptTestResults_bits_cumulative_bits} :
    tx_ew_req_eyeSweepTestResults_valid ?
      {tx_ew_req_eyeSweepTestResults_bits_cumulative_valid,
       tx_ew_req_eyeSweepTestResults_bits_cumulative_bits} :
    rx_pt_req_ptTestResults_valid ?
      {rx_pt_req_ptTestResults_bits_cumulative_valid,
       rx_pt_req_ptTestResults_bits_cumulative_bits} :
      {rx_ew_req_eyeSweepTestResults_bits_cumulative_valid,
       rx_ew_req_eyeSweepTestResults_bits_cumulative_bits};
  wire remote_result_value = rx_ew_resp_remoteEyeSweepTestResults_valid;
  logic local_result_q, remote_result_q, local_result_pending,
      remote_result_pending;
  logic [18:0] local_result_expected, remote_result_expected;
  logic [15:0] local_result_lanes, remote_result_lanes;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      local_result_q <= 1'b0;
      remote_result_q <= 1'b0;
      local_result_pending <= 1'b0;
      remote_result_pending <= 1'b0;
      local_result_expected <= '0;
      remote_result_expected <= '0;
      local_result_lanes <= '0;
      remote_result_lanes <= '0;
    end else begin
      local_result_q <= local_result;
      remote_result_q <= remote_result_value;
      if (local_result && !local_result_q && state != LINKSPEED) begin
        local_result_pending <= 1'b1;
        local_result_expected <= lanes_to_result_slots(state, local_result_bits,
            local_result_cumulative, local_result_valid);

        // Remote Receiver measures the local Transmitter, and the local
        // Receiver measures the remote Transmitter
        local_result_lanes <= lanes_of_code(
            state inside {VALTRAINCENTER, DATATRAINCENTER1, DATATRAINCENTER2} ?
            remote_rx_lane_code : remote_lanes, by8);
      end else if (training_result_valid && training_result_ready) begin
        local_result_pending <= 1'b0;
      end
      if (remote_result_value && !remote_result_q) begin
        remote_result_pending <= 1'b1;
        remote_result_expected <= lanes_to_result_slots(state, peer_results,
          {rx_ew_resp_remoteEyeSweepTestResults_bits_cumulative_valid,
           rx_ew_resp_remoteEyeSweepTestResults_bits_cumulative_bits},
          rx_ew_resp_remoteEyeSweepTestResults_bits_validPass);
        remote_result_lanes <= lanes_of_code(remote_rx_lane_code, by8);
      end else if (training_remoteResult_valid && training_remoteResult_ready) begin
        remote_result_pending <= 1'b0;
      end
    end
  end

  assert_mbtrain_responder_threshold_from_req: assert property (
      tx_pt_resp_start |-> !tx_pt_resp_detectIterations
  );

  // Point test and an Rx eye sweep give results once per test, as d2c_engines
  // proves
  d2c_step_props #(.ENGINE_IS_DUT(1'b0)) u_step_txpt (
    .clk, .rst, .start(tx_pt_req_start), .done(tx_pt_req_done),
    .results_valid(tx_pt_req_ptTestResults_valid),
        .sweep_decision_accepted(1'b0),
    .sweep_decision_is_finish(1'b0));
  d2c_step_props #(.ENGINE_IS_DUT(1'b0)) u_step_rxpt (
    .clk, .rst, .start(rx_pt_req_start), .done(rx_pt_req_done),
    .results_valid(rx_pt_req_ptTestResults_valid),
        .sweep_decision_accepted(1'b0),
    .sweep_decision_is_finish(1'b0));
  d2c_step_props #(.ENGINE_IS_DUT(1'b0)) u_step_rxew (
    .clk, .rst, .start(rx_ew_req_start), .done(rx_ew_req_done),
    .results_valid(rx_ew_req_eyeSweepTestResults_valid),
        .sweep_decision_accepted(1'b0),
    .sweep_decision_is_finish(1'b0));

  // Local Tx eye sweep and the remote Rx eye sweep step only on the
  // Trainer's Repeat, which it gives after it has accepted the result of the
  // last step. The decisions bypass this module, so both parts are combined
  // here.
  logic tx_eye_sweep_result_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) tx_eye_sweep_result_q <= 1'b0;
    else tx_eye_sweep_result_q <= tx_ew_req_eyeSweepTestResults_valid;
  end

  // Remote die sends the results of a step within its Rx eye sweep, and its
  // end req only after the local decision on the last step, so results appear
  // only while that end req is pending
  assume_mbtrain_remote_results_only_in_test: assume property (
      remote_result_value |-> rx_ew_resp_start
  );

  assume_mbtrain_sweep_step_after_result_taken: assume property (
      (tx_ew_req_eyeSweepTestResults_valid && !tx_eye_sweep_result_q |->
          !local_result_pending) and
      (remote_result_value && !remote_result_q |-> !remote_result_pending)
  );

  assert_mbtrain_trainer_result_bits: assert property (
      training_result_valid == local_result_pending &&
      (local_result_pending -> is_result_correct(result_cum, result_vpass,
          result_pass, local_result_expected))
  );

  assert_mbtrain_trainer_remote_result_bits: assert property (
      training_remoteResult_valid == remote_result_pending &&
      (remote_result_pending -> is_result_correct(remote_cum, remote_vpass,
          remote_pass, remote_result_expected))
  );

  // Between repairs the two local Lane maps determine the remote Receiver map.
  // It has the Lanes on which the local die transmits, or those on which the
  // remote die transmits if the local die transmits on all Lanes.
  assert_mbtrain_remote_rx_lanes_tracked: assert property (
      mbtrain_start_seen && state != REPAIR && state_q != REPAIR &&
          !restore_requested_q |->
        lanes_of_code(remote_rx_lane_code, by8) ==
          lanes_of_code(local_lanes == 3'b011 ? remote_lanes : local_lanes, by8)
  );

  // Each result names the Lanes that the measuring Receiver had enabled,
  // because the spec requires both dies to ignore reports for disabled Lanes
  assert_mbtrain_result_lane_mask: assert property (
      local_result_pending |-> result_used == local_result_lanes
  );

  assert_mbtrain_remote_result_lane_mask: assert property (
      remote_result_pending |-> remote_used == remote_result_lanes
  );

  cover_mbtrain_result_of_degraded_width: cover property (
      training_result_valid && state == DATATRAINCENTER1 &&
      result_used == 16'hFF00
  );

  cover_mbtrain_remote_result_of_degraded_width: cover property (
      training_remoteResult_valid && remote_used == 16'h00FF
  );

  cover_mbtrain_valtrain_result: cover property (
      training_result_valid && state == VALTRAINCENTER && !result_vpass
  );

  cover_mbtrain_lane_result_failing: cover property (
      training_result_valid && state == DATATRAINCENTER1 &&
      result_pass != '1 && result_pass != '0
  );

  // Valid fails a data test while the Lanes pass
  cover_mbtrain_valid_result_failing: cover property (
      training_result_valid && state == DATATRAINCENTER1 && !result_vpass &&
      result_pass == '1
  );

  cover_mbtrain_remote_result: cover property (
      training_remoteResult_valid && remote_pass != '1 && remote_pass != '0
  );

  // Lanes pass individually while their combined errors exceed the
  // threshold
  cover_mbtrain_remote_result_cumulative_failing: cover property (
      training_remoteResult_valid && remote_cum == 2'b10 && remote_vpass &&
      remote_pass == '1
  );

  cover_mbtrain_remote_result_held: cover property (
      training_remoteResult_valid && !training_remoteResult_ready ##1
      training_remoteResult_valid
  );

endmodule

bind MBTrainView mbtrain_sm_fv u_fv (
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
    {tx_ew_req_eyeSweepTestResults_bits_lanes_15,
    tx_ew_req_eyeSweepTestResults_bits_lanes_14,
    tx_ew_req_eyeSweepTestResults_bits_lanes_13,
    tx_ew_req_eyeSweepTestResults_bits_lanes_12,
    tx_ew_req_eyeSweepTestResults_bits_lanes_11,
    tx_ew_req_eyeSweepTestResults_bits_lanes_10,
    tx_ew_req_eyeSweepTestResults_bits_lanes_9,
    tx_ew_req_eyeSweepTestResults_bits_lanes_8,
    tx_ew_req_eyeSweepTestResults_bits_lanes_7,
    tx_ew_req_eyeSweepTestResults_bits_lanes_6,
    tx_ew_req_eyeSweepTestResults_bits_lanes_5,
    tx_ew_req_eyeSweepTestResults_bits_lanes_4,
    tx_ew_req_eyeSweepTestResults_bits_lanes_3,
    tx_ew_req_eyeSweepTestResults_bits_lanes_2,
    tx_ew_req_eyeSweepTestResults_bits_lanes_1,
    tx_ew_req_eyeSweepTestResults_bits_lanes_0}),
  .rx_pt_results(
    {rx_pt_req_ptTestResults_bits_lanes_15,
    rx_pt_req_ptTestResults_bits_lanes_14,
    rx_pt_req_ptTestResults_bits_lanes_13,
    rx_pt_req_ptTestResults_bits_lanes_12,
    rx_pt_req_ptTestResults_bits_lanes_11,
    rx_pt_req_ptTestResults_bits_lanes_10,
    rx_pt_req_ptTestResults_bits_lanes_9,
    rx_pt_req_ptTestResults_bits_lanes_8,
    rx_pt_req_ptTestResults_bits_lanes_7,
    rx_pt_req_ptTestResults_bits_lanes_6,
    rx_pt_req_ptTestResults_bits_lanes_5,
    rx_pt_req_ptTestResults_bits_lanes_4,
    rx_pt_req_ptTestResults_bits_lanes_3,
    rx_pt_req_ptTestResults_bits_lanes_2,
    rx_pt_req_ptTestResults_bits_lanes_1,
    rx_pt_req_ptTestResults_bits_lanes_0}),
  .rx_ew_results(
    {rx_ew_req_eyeSweepTestResults_bits_lanes_15,
    rx_ew_req_eyeSweepTestResults_bits_lanes_14,
    rx_ew_req_eyeSweepTestResults_bits_lanes_13,
    rx_ew_req_eyeSweepTestResults_bits_lanes_12,
    rx_ew_req_eyeSweepTestResults_bits_lanes_11,
    rx_ew_req_eyeSweepTestResults_bits_lanes_10,
    rx_ew_req_eyeSweepTestResults_bits_lanes_9,
    rx_ew_req_eyeSweepTestResults_bits_lanes_8,
    rx_ew_req_eyeSweepTestResults_bits_lanes_7,
    rx_ew_req_eyeSweepTestResults_bits_lanes_6,
    rx_ew_req_eyeSweepTestResults_bits_lanes_5,
    rx_ew_req_eyeSweepTestResults_bits_lanes_4,
    rx_ew_req_eyeSweepTestResults_bits_lanes_3,
    rx_ew_req_eyeSweepTestResults_bits_lanes_2,
    rx_ew_req_eyeSweepTestResults_bits_lanes_1,
    rx_ew_req_eyeSweepTestResults_bits_lanes_0}),
  .peer_results(
    {rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_15,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_14,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_13,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_12,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_11,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_10,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_9,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_8,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_7,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_6,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_5,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_4,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_3,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_2,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_1,
    rx_ew_resp_remoteEyeSweepTestResults_bits_lanes_0}),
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
  .result_cum({training_result_bits_cumulative_valid,
               training_result_bits_cumulative_bits}),
  .remote_cum({training_remoteResult_bits_cumulative_valid,
               training_remoteResult_bits_cumulative_bits}),
  .result_used(training_result_bits_used),
  .remote_used(training_remoteResult_bits_used),
  .remote_vpass(training_remoteResult_bits_validPass),
  .tx_pt_results({tx_pt_req_ptTestResults_bits_lanes_15,
                  tx_pt_req_ptTestResults_bits_lanes_14,
                  tx_pt_req_ptTestResults_bits_lanes_13,
                  tx_pt_req_ptTestResults_bits_lanes_12,
                  tx_pt_req_ptTestResults_bits_lanes_11,
                  tx_pt_req_ptTestResults_bits_lanes_10,
                  tx_pt_req_ptTestResults_bits_lanes_9,
                  tx_pt_req_ptTestResults_bits_lanes_8,
                  tx_pt_req_ptTestResults_bits_lanes_7,
                  tx_pt_req_ptTestResults_bits_lanes_6,
                  tx_pt_req_ptTestResults_bits_lanes_5,
                  tx_pt_req_ptTestResults_bits_lanes_4,
                  tx_pt_req_ptTestResults_bits_lanes_3,
                  tx_pt_req_ptTestResults_bits_lanes_2,
                  tx_pt_req_ptTestResults_bits_lanes_1,
                  tx_pt_req_ptTestResults_bits_lanes_0})
);

// Checks the pattern reader's pass or fail verdict for each lane against a
// UI by UI model of how training patterns are compared and errors counted

module PatternReader_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic req_valid,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic req_aggregate,
  input logic [15:0] req_threshold,
  input logic req_consecutive,
  input logic done,
  input logic resp_valid,
  input logic resp_ready,
  input logic [N_LANES-1:0] resp_lanes,
  input logic resp_aggregate,
  input logic verdict_final,
  input logic [2:0] remote_func_lanes,
  input logic [N_LANES-1:0] lane_mask,
  input logic in_valid,
  input logic [N_LANES*SER_RATIO-1:0] in_data,
  input logic [SER_RATIO-1:0] in_vld,
  input logic [SER_RATIO-1:0] in_clkp,
  input logic [SER_RATIO-1:0] in_clkn,
  input logic [SER_RATIO-1:0] in_trk,
  input logic [N_LANES*SER_RATIO-1:0] lfsr_pattern,
  input logic lfsr_increment,
  input logic lfsr_reset
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int N = N_LANES;
  localparam int S = SER_RATIO;
  localparam logic [1:0] T_CLK = 2'd0, T_VAL = 2'd1, T_PLI = 2'd2,
                         T_LFSR = 2'd3;
  localparam logic [4:0] PASS_RUN = 5'd16;

  // The clock repair words below assume 32 UI per word
  if (S != 32) begin : g_ser_check
    initial $error("PatternReader_checker assumes 32 UI words");
  end

  localparam logic [S-1:0] VAL_WORD = {(S/8){8'h0F}};
  localparam logic [S-1:0] CLK_WORD [3] = '{32'h5555_5555, 32'h5555_0000,
                                            32'h0000_5555};
  // Where in the 48 UI clock repair pattern each word phase starts
  localparam logic [5:0] CLK_OFF [3] = '{6'd0, 6'd32, 6'd16};

  function automatic logic [15:0] per_lane_id(int lane);
    return {4'b1010, 8'(lane), 4'b1010};
  endfunction

  // Active lanes for each Logical Lane Map code
  function automatic logic [N-1:0] lane_map(logic [2:0] code);
    case (code)
      3'b001: return N'(16'h00FF);
      3'b010: return N'(16'hFF00);
      3'b011: return N'(16'hFFFF);
      3'b100: return N'(16'h000F);
      3'b101: return N'(16'h00F0);
      default: return '0;
    endcase
  endfunction

  // ==========================================================================
  // Window and handshake model
  // ==========================================================================
  logic start;
  assign start = req_valid;

  logic win, res, saw, agg, consec;
  logic [1:0] typ;
  logic [15:0] thr;
  logic data_pat, idle, word;
  assign data_pat = typ == T_PLI || typ == T_LFSR;
  // An all zero Valid word is idle, and nothing advances on it
  assign idle = typ != T_CLK && in_vld == '0;
  assign word = win && in_valid && !idle && !start;

  always_ff @(posedge clk)
    if (rst) begin
      win <= 1'b0;
      res <= 1'b0;
      saw <= 1'b0;
    end else if (start) begin
      win <= 1'b1;
      res <= 1'b0;
      saw <= 1'b0;
      typ <= req_type;
      agg <= req_aggregate;
      consec <= req_consecutive;
      thr <= req_consecutive ? 16'(PASS_RUN) : req_threshold;
    end else begin
      if (win && in_valid && !idle) saw <= 1'b1;
      if (win && done) begin
        win <= 1'b0;
        res <= 1'b1;
      end else if (res && resp_ready) begin
        res <= 1'b0;
      end
    end

  // A verdict is for the lane map and mask its window ran with, which the
  // LTSM is free to move once the window is over
  logic [2:0] win_lanes_q, win_lanes;
  logic [N-1:0] win_mask_q, win_mask;
  always_ff @(posedge clk)
    if (rst) begin
      win_lanes_q <= 3'b011;
      win_mask_q <= '0;
    end else if (start) begin
      win_lanes_q <= remote_func_lanes;
      win_mask_q <= lane_mask;
    end
  assign win_lanes = start ? remote_func_lanes : win_lanes_q;
  assign win_mask = start ? lane_mask : win_mask_q;

  logic [N-1:0] lmap, masked, active;
  assign lmap = lane_map(win_lanes);
  assign masked = data_pat ? win_mask : '0;
  always_comb
    for (int l = 0; l < N; l++)
      if (agg) active[l] = l == 0;
      else case (typ)
        T_CLK: active[l] = l < 3;
        T_VAL: active[l] = l == 0;
        default: active[l] = lmap[l] && !masked[l];
      endcase

  // ==========================================================================
  // Compare
  // ==========================================================================
  // The remote's first clock repair word can be at any phase, so lock on the
  // first word that matches one
  logic c_locked;
  logic [1:0] c_ph, c_hit_ph;
  logic c_found;
  always_comb begin
    c_found = 1'b0;
    c_hit_ph = '0;
    for (int p = 2; p >= 0; p--)
      if (in_clkp == CLK_WORD[p] || in_clkn == CLK_WORD[p] ||
          in_trk == CLK_WORD[p]) begin
        c_found = 1'b1;
        c_hit_ph = 2'(p);
      end
  end

  // Mismatches per lane slot. Clock repair puts clkP, clkN and Track in
  // slots 0 to 2, and VALTRAIN puts Valid in slot 0.
  logic [S-1:0] mis [N];
  logic [S-1:0] mis_any;
  logic framing_bad;
  always_comb begin
    mis_any = '0;
    for (int l = 0; l < N; l++) begin
      mis[l] = '0;
      case (typ)
        T_CLK:
          if (l == 0) mis[l] = in_clkp ^ CLK_WORD[c_ph];
          else if (l == 1) mis[l] = in_clkn ^ CLK_WORD[c_ph];
          else if (l == 2) mis[l] = in_trk ^ CLK_WORD[c_ph];
        T_VAL:
          if (l == 0) mis[l] = in_vld ^ VAL_WORD;
        T_PLI:
          if (lmap[l] && !masked[l])
            mis[l] = in_data[l*S +: S] ^ {(S/16){per_lane_id(l)}};
        default:
          if (lmap[l] && !masked[l])
            mis[l] = in_data[l*S +: S] ^ lfsr_pattern[l*S +: S];
      endcase
      mis_any |= mis[l];
    end
  end
  // Bad Valid is tracked apart, since a data lane counts only data UIs
  assign framing_bad = data_pat && in_vld != VAL_WORD;

  // Words are counted a cycle late, and a restart drops the one in flight
  logic p_valid, p_skip, p_lock_dirty, p_framing;
  logic [5:0] p_off;
  logic [S-1:0] p_mis [N];
  logic [S-1:0] p_mis_any;
  logic apply;
  assign apply = p_valid && !start;

  always_ff @(posedge clk)
    if (rst) begin
      p_valid <= 1'b0;
      c_locked <= 1'b0;
      c_ph <= '0;
    end else begin
      p_valid <= word && !done;
      p_mis <= mis;
      p_mis_any <= mis_any;
      p_framing <= framing_bad;
      p_skip <= typ == T_CLK && !c_locked;
      p_lock_dirty <= c_found && c_hit_ph != 2'd2;
      p_off <= typ == T_CLK ? CLK_OFF[c_ph] : '0;
      if (start) begin
        c_locked <= 1'b0;
        c_ph <= '0;
      end else if (word && typ == T_CLK) begin
        if (!c_locked && c_found) begin
          c_locked <= 1'b1;
          c_ph <= c_hit_ph == 2'd2 ? 2'd0 : c_hit_ph + 2'd1;
        end else if (c_locked) begin
          c_ph <= c_ph == 2'd2 ? 2'd0 : c_ph + 2'd1;
        end
      end
    end

  // ==========================================================================
  // Counts
  // ==========================================================================
  // Error count mode adds up every bad UI. Consecutive mode counts clean
  // iterations in a row, up to 16. The _s copies also count bad framing.
  logic [15:0] cnt [N], cnt_s [N];
  logic [4:0] run [N], run_s [N];
  logic run_dirty [N], run_dirty_s [N];
  logic fr_seen;

  for (genvar l = 0; l < N; l++) begin : g_lane
    logic [5:0] ones, ones_s;
    logic [16:0] sum, sum_s;
    logic [4:0] run_n, run_s_n;
    logic dirty_n, dirty_s_n;
    assign ones = agg ? 6'($countones(p_mis_any)) : 6'($countones(p_mis[l]));
    assign ones_s = ones + 6'(p_framing);
    assign sum = 17'(cnt[l]) + 17'(ones);
    assign sum_s = 17'(cnt_s[l]) + 17'(ones_s);

    always_comb begin
      logic [6:0] u;
      logic closes;
      run_n = run[l];
      dirty_n = run_dirty[l];
      run_s_n = run_s[l];
      dirty_s_n = run_dirty_s[l];
      if (p_skip) begin
        dirty_n = p_lock_dirty;
        dirty_s_n = p_lock_dirty;
      end else begin
        for (int i = 0; i < S; i++) begin
          u = 7'(p_off) + 7'(i);
          if (u >= 48) u = u - 7'd48;
          closes = typ == T_CLK ? u == 47 : typ == T_VAL ? u[2:0] == 7 :
                   u[3:0] == 15;
          dirty_n = dirty_n || p_mis[l][i];
          dirty_s_n = dirty_s_n || p_mis[l][i] || p_framing;
          if (closes) begin
            run_n = run_n == PASS_RUN ? PASS_RUN : dirty_n ? '0 : run_n + 1'b1;
            run_s_n = run_s_n == PASS_RUN ? PASS_RUN :
                      dirty_s_n ? '0 : run_s_n + 1'b1;
            dirty_n = 1'b0;
            dirty_s_n = 1'b0;
          end
        end
      end
    end

    always_ff @(posedge clk)
      if (rst || start) begin
        cnt[l] <= '0;
        cnt_s[l] <= '0;
        run[l] <= '0;
        run_s[l] <= '0;
        run_dirty[l] <= 1'b0;
        run_dirty_s[l] <= 1'b0;
      end else if (apply && active[l]) begin
        if (consec) begin
          run[l] <= run_n;
          run_s[l] <= run_s_n;
          run_dirty[l] <= dirty_n;
          run_dirty_s[l] <= dirty_s_n;
        end else begin
          cnt[l] <= sum[16] ? 16'hFFFF : sum[15:0];
          cnt_s[l] <= sum_s[16] ? 16'hFFFF : sum_s[15:0];
        end
      end
  end

  always_ff @(posedge clk)
    if (rst || start) fr_seen <= 1'b0;
    else if (apply && p_framing) fr_seen <= 1'b1;

  logic [N-1:0] meets;
  always_comb
    for (int l = 0; l < N; l++)
      meets[l] = saw && (consec ? run[l] == PASS_RUN : cnt[l] <= thr);

  // ==========================================================================
  // Assume
  // ==========================================================================
  // The LTSM holds the lane map while a window is open. The mask is
  // software's Training Setup 3, which may be written at any time, so the
  // window compares with the mask it started with.
  assume_pr_config_stable: assume property (
    win && !start |-> $stable(remote_func_lanes));
  // The kinds of window its clients ask for, as their targets prove
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b0)) u_req (
    .clk, .rst, .req_valid, .req_type, .req_aggregate, .req_consecutive);
  // The receive LFSR moves only when stepped or reset
  assume_pr_lfsr_held: assume property (
    !lfsr_increment && !lfsr_reset |=> $stable(lfsr_pattern));

  // ==========================================================================
  // Assert
  // ==========================================================================
  // The handshake, as the reader crossing assumes it
  PatternReaderEngine_props #(.ENGINE_IS_DUT(1'b1)) u_engine (
    .clk, .rst, .start, .done, .resp_ready, .req_ready, .resp_valid,
    .verdict_final);
  // Results hold once final, until the next request. The crossing relies on
  // this.
  assert_pr_frozen: assert property (
    verdict_final && !start |=>
      req_valid || $stable({resp_lanes, resp_aggregate}));
  // Results also hold with no word in flight, until the next request. A
  // parked crossing reads them early.
  assert_pr_settle: assert property (
    !start && !word && !p_valid |=>
      req_valid || $stable({resp_lanes, resp_aggregate}));

  for (genvar l = 0; l < N; l++) begin : g_verdict
    // A lane reported as passing really met the pass condition
    assert_pr_lane_sound: assert property (
      resp_valid && active[l] && resp_lanes[l] |-> meets[l]);
    // A lane that met the pass condition is reported as passing, given
    // clean framing
    assert_pr_lane_complete: assert property (
      resp_valid && active[l] && meets[l] && !fr_seen |-> resp_lanes[l]);
  end
  // A masked lane reports Pass, so REPAIRMB does not drop it
  assert_pr_masked_pass: assert property (
    resp_valid && !agg |-> (resp_lanes & masked) == masked);
  // The aggregate passes only if every compared lane did
  assert_pr_aggregate: assert property (
    resp_valid |-> resp_aggregate == &(resp_lanes | ~active));

  // The receive LFSR resets only on an LFSR request
  assert_pr_lfsr_reset: assert property (
    lfsr_reset == (start && req_type == T_LFSR));
  // It steps on every LFSR word, and only then
  assert_pr_lfsr_steps: assert property (
    lfsr_increment == (word && typ == T_LFSR));
  // so only in its window on a word with Valid, which the RX domain relies
  // on in LINKINIT
  assert_pr_lfsr_in_window: assert property (
    lfsr_increment |-> win && !start && in_valid && in_vld != '0);

  // Induction helpers tying the model to the reader's registers
  logic [15:0] dut_cnt [N];
  logic dut_dirty [N];
  logic [S-1:0] dut_xor [N];
  logic [5:0] dut_pop [N];
  assign dut_cnt[0] = dut.patternCounterReg_0;
  assign dut_cnt[1] = dut.patternCounterReg_1;
  assign dut_cnt[2] = dut.patternCounterReg_2;
  assign dut_cnt[3] = dut.patternCounterReg_3;
  assign dut_cnt[4] = dut.patternCounterReg_4;
  assign dut_cnt[5] = dut.patternCounterReg_5;
  assign dut_cnt[6] = dut.patternCounterReg_6;
  assign dut_cnt[7] = dut.patternCounterReg_7;
  assign dut_cnt[8] = dut.patternCounterReg_8;
  assign dut_cnt[9] = dut.patternCounterReg_9;
  assign dut_cnt[10] = dut.patternCounterReg_10;
  assign dut_cnt[11] = dut.patternCounterReg_11;
  assign dut_cnt[12] = dut.patternCounterReg_12;
  assign dut_cnt[13] = dut.patternCounterReg_13;
  assign dut_cnt[14] = dut.patternCounterReg_14;
  assign dut_cnt[15] = dut.patternCounterReg_15;
  assign dut_dirty[0] = dut.iterDirtyReg_0;
  assign dut_dirty[1] = dut.iterDirtyReg_1;
  assign dut_dirty[2] = dut.iterDirtyReg_2;
  assign dut_dirty[3] = dut.iterDirtyReg_3;
  assign dut_dirty[4] = dut.iterDirtyReg_4;
  assign dut_dirty[5] = dut.iterDirtyReg_5;
  assign dut_dirty[6] = dut.iterDirtyReg_6;
  assign dut_dirty[7] = dut.iterDirtyReg_7;
  assign dut_dirty[8] = dut.iterDirtyReg_8;
  assign dut_dirty[9] = dut.iterDirtyReg_9;
  assign dut_dirty[10] = dut.iterDirtyReg_10;
  assign dut_dirty[11] = dut.iterDirtyReg_11;
  assign dut_dirty[12] = dut.iterDirtyReg_12;
  assign dut_dirty[13] = dut.iterDirtyReg_13;
  assign dut_dirty[14] = dut.iterDirtyReg_14;
  assign dut_dirty[15] = dut.iterDirtyReg_15;
  assign dut_xor[0] = dut.xorPipe_0;
  assign dut_xor[1] = dut.xorPipe_1;
  assign dut_xor[2] = dut.xorPipe_2;
  assign dut_xor[3] = dut.xorPipe_3;
  assign dut_xor[4] = dut.xorPipe_4;
  assign dut_xor[5] = dut.xorPipe_5;
  assign dut_xor[6] = dut.xorPipe_6;
  assign dut_xor[7] = dut.xorPipe_7;
  assign dut_xor[8] = dut.xorPipe_8;
  assign dut_xor[9] = dut.xorPipe_9;
  assign dut_xor[10] = dut.xorPipe_10;
  assign dut_xor[11] = dut.xorPipe_11;
  assign dut_xor[12] = dut.xorPipe_12;
  assign dut_xor[13] = dut.xorPipe_13;
  assign dut_xor[14] = dut.xorPipe_14;
  assign dut_xor[15] = dut.xorPipe_15;
  assign dut_pop[0] = dut.popCountPipe_0;
  assign dut_pop[1] = dut.popCountPipe_1;
  assign dut_pop[2] = dut.popCountPipe_2;
  assign dut_pop[3] = dut.popCountPipe_3;
  assign dut_pop[4] = dut.popCountPipe_4;
  assign dut_pop[5] = dut.popCountPipe_5;
  assign dut_pop[6] = dut.popCountPipe_6;
  assign dut_pop[7] = dut.popCountPipe_7;
  assign dut_pop[8] = dut.popCountPipe_8;
  assign dut_pop[9] = dut.popCountPipe_9;
  assign dut_pop[10] = dut.popCountPipe_10;
  assign dut_pop[11] = dut.popCountPipe_11;
  assign dut_pop[12] = dut.popCountPipe_12;
  assign dut_pop[13] = dut.popCountPipe_13;
  assign dut_pop[14] = dut.popCountPipe_14;
  assign dut_pop[15] = dut.popCountPipe_15;

  // Window, lock, request and held lane map match the reader's (helper)
  assert_pr_inv_control: assert property (
    win == (dut.state == 2'd1) && res == (dut.state == 2'd2) &&
      dut.funcLanes_r == win_lanes_q && dut.laneMask_r == win_mask_q &&
      saw == dut.sawBurst && c_locked == dut.clkLocked &&
      c_ph == dut.clkPhaseReg && c_ph != 2'd3 &&
      p_valid == (dut.detectPipeValid && dut.state == 2'd1) &&
      (win || res -> typ == dut.patternTypeReg &&
        agg == dut.comparisonModeReg && consec == dut.doConsecutiveCountReg &&
        thr == dut.errorThresholdReg));
  // The word in flight matches the reader's pipeline (helper)
  assert_pr_inv_pipe: assert property (
    p_valid |-> p_skip == dut.clkUncountedPipe &&
      (p_skip -> p_lock_dirty == (c_ph != 2'd0)) &&
      (typ == T_CLK -> p_off == CLK_OFF[dut.clkPhasePipe]) &&
      (typ != T_CLK -> p_off == '0) && (p_framing -> data_pat));
  for (genvar l = 0; l < N; l++) begin : g_inv
    // Per lane mismatches match the reader's (helper)
    assert_pr_inv_word: assert property (
      apply && active[l] |-> p_mis[l] == dut_xor[l] &&
        g_lane[l].ones_s == dut_pop[l] &&
        (agg && l == 0 -> p_mis_any == dut_xor[0] | dut_xor[1] |
           dut_xor[2] | dut_xor[3] | dut_xor[4] | dut_xor[5] | dut_xor[6] |
           dut_xor[7] | dut_xor[8] | dut_xor[9] | dut_xor[10] |
           dut_xor[11] | dut_xor[12] | dut_xor[13] | dut_xor[14] |
           dut_xor[15]));
    // Error counts match the reader's up to the threshold (helper)
    assert_pr_inv_count: assert property (
      (win || res) && !consec && active[l] |->
        (cnt_s[l] <= thr ? dut_cnt[l] == cnt_s[l] : dut_cnt[l] > thr) &&
        cnt[l] <= cnt_s[l] && (!fr_seen -> cnt[l] == cnt_s[l]));
    // Consecutive runs match the reader's (helper)
    assert_pr_inv_run: assert property (
      (win || res) && consec && active[l] |->
        dut_cnt[l] == 16'(run_s[l]) && dut_dirty[l] == run_dirty_s[l] &&
        run_s[l] <= PASS_RUN && run[l] >= run_s[l] &&
        (run_dirty[l] -> run_dirty_s[l]) &&
        (!fr_seen -> run[l] == run_s[l] && run_dirty[l] == run_dirty_s[l]));
  end

  // ==========================================================================
  // Cover
  // ==========================================================================
  // Clock repair passes on all three clock lanes
  cover_pr_clk_pass: cover property (
    resp_valid && typ == T_CLK && resp_lanes[2:0] == 3'b111);
  // VALTRAIN passes
  cover_pr_val_pass: cover property (
    resp_valid && typ == T_VAL && resp_lanes[0]);
  // VALTRAIN passes in error count mode with some errors
  cover_pr_val_count_pass: cover property (
    resp_valid && typ == T_VAL && !consec && resp_lanes[0] && cnt[0] != 0);
  // Per Lane ID passes on the upper x8
  cover_pr_pli_x8_pass: cover property (
    resp_valid && typ == T_PLI && win_lanes == 3'b010 &&
      resp_lanes[15:8] == 8'hFF);
  // The LTSM moves the lane map while a verdict waits
  cover_pr_lanes_moved: cover property (
    res && !start && $changed(remote_func_lanes) && resp_lanes[3]);
  // An LFSR lane fails
  cover_pr_lfsr_fail: cover property (
    resp_valid && typ == T_LFSR && !resp_lanes[3] && active[3]);
  // The aggregate fails
  cover_pr_aggregate_fail: cover property (
    resp_valid && agg && !resp_aggregate);
  // A masked lane in Per Lane ID
  cover_pr_masked: cover property (resp_valid && typ == T_PLI && masked[5]);
  // A request restarts an open window
  cover_pr_restart: cover property (win && start);

endmodule

bind PatternReaderView PatternReader_checker u_checker (.*);

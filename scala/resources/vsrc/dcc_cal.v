// Public model of `dcc_cal`, the controller of the duty-cycle corrector `dcc` beside each lane tile.
// It behaves as the real controller does, cycle for cycle, so the lanes can be simulated with a
// working loop. A physical design swaps in the real one (`DccCalImpl` in `phy/macros/Dcc.scala`).
//
// `mode` goes through a flop, so a new mode acts a cycle of `clk` later:
//   0: bypass. `code` takes `code_in`, clamped to -79 to +83. The comparator stops, the filter
//      disconnects, the inputs go straight and the RDAC holds. Modes 5 to 7 act as 0.
//   1: a calibration from `code_in`, then the code holds with the comparator and filter off.
//   2: the calibration, then tracking rounds.
//   3: as 2, but no round runs while `vin_gated` is high.
//   4: override. As 0, but `rdac_code`, `cmp_swap`, `sense_en` and `cmp_clk` take `rdac_code_in`,
//      `ovr_cmp_swap`, `ovr_sense_en` and `ovr_cmp_clk`.
// Entering 1, 2 or 3 from 0 or 4, or leaving reset in one, starts a calibration, which reads
// `code_in` and its target, `rdac_code_in`, then. Modes 0 and 4 end it. Other moves choose what
// follows it; after it, mode 1 holds the code, dropping a round or a code step under way.
// `calibrating` falls on the edge where `code` takes the result. The enables and `cap_sel` follow
// `code` and `band` a cycle later.
//
// `cmp_clk` runs at half the rate of `clk` while the comparator is needed. `cmp_dec` takes `cmp_q`
// on each edge of `clk` while `cmp_clk` is high, and the controller acts on it at the next rising
// edge of `cmp_clk`. With the inputs straight, a high decision steps the value searched down;
// swapped, up.
//
// A calibration waits WARMUP comparator cycles, then runs five searches. A search of the code steps
// by COARSE every COARSE_EVERY comparator cycles until a step reverses or reaches the end of the
// range, then by one every FINE_EVERY until a step reverses (SETTLE_MAX steps at most). A search of
// the RDAC steps by one only. All but the first then add up the values of 2**AVG_LOG2 more steps.
//   0. The code, with the inputs straight and the RDAC at the target.
//   1, 2. The RDAC from the target with the code held, straight then swapped. Half the difference
//      of their sums is the comparator's offset; n is the nearest whole number of RDAC steps.
//   3, 4. The code, straight with the RDAC at the target + n, then swapped at the target - n.
// It holds the code nearest the mean of the sums of 3 and 4; halfway, the lower one.
//
// Tracking: every TRACK_EVERY cycles of `clk`, a round repeats searches 1 and 2. If the mean of
// their sums is more than DEADBAND sixteenths of an RDAC step from the target, the code steps by one
// to move the filter towards it, GUARD + 1 cycles after the round. In mode 3, a high `vin_gated`
// (through two flops) drops a round under way and a code step not yet made, and the next round
// waits until it has been low for 2 WARMUP cycles of `clk`.

module dcc_cal #(
    parameter integer COARSE       = 8,     // Coarse step of the code
    parameter integer COARSE_EVERY = 16,    // Comparator cycles per coarse step
    parameter integer FINE_EVERY   = 8,     // Comparator cycles per step of one
    parameter integer SETTLE_MAX   = 16,    // Most steps of one before a search adds up
    parameter integer AVG_LOG2     = 4,     // A search adds up 2**AVG_LOG2 values
    parameter integer WARMUP       = 32,    // Comparator cycles from the start to the first search
    parameter integer TRACK_EVERY  = 8192,  // Cycles of clk from a round to the next
    parameter integer DEADBAND     = 8,     // Tracking deadband, sixteenths of an RDAC step
    parameter integer GUARD        = 8      // A tracking step waits GUARD + 1 cycles of clk
) (
    input             clk,
    input             rst_n,
    input       [2:0] mode,
    input       [7:0] code_in,       // Signed
    input       [1:0] band,
    input       [6:0] rdac_code_in,
    input             vin_gated,
    input             ovr_sense_en,
    input             ovr_cmp_swap,
    input             ovr_cmp_clk,
    input             cmp_q,
    output reg        cmp_clk,
    output reg [82:0] en_n,
    output reg [78:0] en_p_b,
    output reg  [1:0] cap_sel,
    output reg  [1:0] cap_sel_b,
    output reg  [6:0] rdac_code,
    output reg        cmp_swap,
    output reg        cmp_swap_b,
    output reg        sense_en,
    output reg        sense_en_b,
    output reg  [7:0] code,          // Signed
    output reg        calibrating,
    output reg        tracking,
    output reg        cmp_dec
);

    localparam integer CODE_MIN = -79;
    localparam integer CODE_MAX = 83;
    localparam integer RDAC_MAX = 127;
    localparam integer AVG = 1 << AVG_LOG2;
    // While `vin_gated` is high, the wait for the next round stops 2 WARMUP cycles short of it.
    localparam integer QUIET_AT = TRACK_EVERY - 2 * WARMUP;

    // BYPASS is the state of modes 0 and 4.
    localparam [2:0] BYPASS = 3'd0, WARM = 3'd1, RUN = 3'd2, WAIT = 3'd3, HOLD = 3'd4;
    localparam [1:0] COARSE_STEPS = 2'd0, SETTLE = 2'd1, AVERAGE = 2'd2;

    reg [2:0] mode_q, state, state_n, search, search_n;
    reg [1:0] gated_sync, stage, stage_n;
    // The target: `rdac_code_in` at the start.
    reg [6:0] mid, mid_n, rdac_n;
    reg [7:0] code_n;
    // `seen`: `vin_gated` was high during the round under way.
    reg       seen, seen_n, swap_n, tracking_n, sense_n, cmp_clk_n, on_rdac, next;
    // `last`: the direction of the last step, 0 before the first. `pending`: the code step a round
    // called for, until it is made or dropped.
    integer   last, last_n, pending, pending_n, cnt, cnt_n, nstep, nstep_n, wait_cnt, wait_cnt_n;
    // `sum` adds up a search's values. `total` is `sum` plus the value searched, a cycle of `clk`
    // late, so on a step it is the sum that step reaches. `saved` keeps the sum of search 1 or 3.
    integer   sum, sum_n, total, total_n, saved, saved_n;
    integer   dir, val, lo, hi, from, rset, rset_lo, rset_hi, away;

    wire running = state == WARM || state == RUN;
    // A rising edge of `cmp_clk`.
    wire step = running && !cmp_clk;
    wire one_shot = mode_q == 3'd1;
    wire gated = mode_q == 3'd3 && gated_sync[1];
    wire override = mode_q == 3'd4;
    // `rdac_code` mirrored about `mid`: the RDAC is at the target + n in search 3 and - n in 4.
    wire [6:0] mirror = {mid[5:0], 1'b0} - rdac_code;
    // Sign- or zero-extended to an integer's width.
    wire signed [31:0] code_i = {{24{code[7]}}, code};
    wire signed [31:0] code_in_i = {{24{code_in[7]}}, code_in};
    wire signed [31:0] rdac_i = {25'd0, rdac_code};
    wire signed [31:0] target = {25'd0, mid};

    always @* begin
        state_n = state;
        stage_n = stage;
        search_n = search;
        cnt_n = cnt;
        nstep_n = nstep;
        last_n = last;
        sum_n = sum;
        saved_n = saved;
        mid_n = mid;
        code_n = code;
        rdac_n = rdac_code;
        swap_n = cmp_swap;
        tracking_n = tracking;
        wait_cnt_n = wait_cnt;
        pending_n = pending;
        seen_n = seen;

        on_rdac = search == 3'd1 || search == 3'd2;
        if (on_rdac) begin
            val = rdac_i;
            lo = 0;
            hi = RDAC_MAX;
        end else begin
            val = code_i;
            lo = CODE_MIN;
            hi = CODE_MAX;
        end
        // With the inputs straight, a high decision says the filter is above the reference.
        dir = cmp_dec != cmp_swap ? -1 : 1;
        next = 1'b0;
        from = code_in_i;
        if (from > CODE_MAX) from = CODE_MAX;
        if (from < CODE_MIN) from = CODE_MIN;
        rset = 0;
        rset_lo = 0;
        rset_hi = 0;
        away = 0;

        if (mode_q == 3'd0 || override) begin
            code_n = from[7:0];
            if (override) begin
                rdac_n = rdac_code_in;
                swap_n = ovr_cmp_swap;
            end else begin
                swap_n = 1'b0;
            end
            if (state != BYPASS) begin
                state_n = BYPASS;
                tracking_n = 1'b0;
                pending_n = 0;
                seen_n = 1'b0;
            end
        end else begin
            case (state)
                BYPASS: begin
                    // A calibration from `code_in`.
                    state_n = WARM;
                    stage_n = COARSE_STEPS;
                    search_n = 3'd0;
                    cnt_n = 0;
                    nstep_n = 0;
                    last_n = 0;
                    code_n = from[7:0];
                    rdac_n = rdac_code_in;
                    mid_n = rdac_code_in;
                    swap_n = 1'b0;
                end
                WARM: if (step) begin
                    cnt_n = cnt + 1;
                    if (cnt_n >= WARMUP) begin
                        cnt_n = 0;
                        state_n = RUN;
                    end
                end
                RUN: begin
                    if (gated) seen_n = 1'b1;
                    if (step && tracking && (one_shot || gated || seen)) begin
                        // Mode 1, or vin may have stopped during the round: drop it.
                        state_n = one_shot ? HOLD : WAIT;
                        tracking_n = !one_shot;
                        wait_cnt_n = QUIET_AT;
                        swap_n = 1'b0;
                    end else if (step) begin
                        cnt_n = cnt + 1;
                        if (stage == COARSE_STEPS && cnt_n >= COARSE_EVERY) begin
                            cnt_n = 0;
                            if (last != 0 && dir != last) begin
                                // The first reversal: on to steps of one.
                                val = val + dir;
                                stage_n = SETTLE;
                                nstep_n = 1;
                                last_n = dir;
                            end else begin
                                val = val + dir * COARSE;
                                last_n = dir;
                                if (val >= hi || val <= lo) begin
                                    // The end of the range: steps of one, back from it.
                                    stage_n = SETTLE;
                                    nstep_n = 0;
                                    last_n = -dir;
                                end
                            end
                        end else if (stage == SETTLE && cnt_n >= FINE_EVERY) begin
                            // On to adding up at the first reversal; search 0 ends there.
                            cnt_n = 0;
                            nstep_n = nstep + 1;
                            if ((last != 0 && dir != last) || nstep_n >= SETTLE_MAX) begin
                                stage_n = AVERAGE;
                                sum_n = 0;
                                nstep_n = 0;
                                next = search == 3'd0;
                            end
                            if (!next) val = val + dir;
                            last_n = dir;
                        end else if (stage == AVERAGE && cnt_n >= FINE_EVERY) begin
                            cnt_n = 0;
                            sum_n = total;
                            nstep_n = nstep + 1;
                            if (nstep_n < AVG) val = val + dir;
                            else next = 1'b1;
                        end
                        if (val > hi) val = hi;
                        if (val < lo) val = lo;
                        if (on_rdac) rdac_n = val[6:0];
                        else code_n = val[7:0];

                        if (next) begin
                            case (search)
                                3'd1: begin
                                    saved_n = total;
                                    swap_n = 1'b1;
                                end
                                3'd2: begin
                                    if (tracking) begin
                                        // The end of a round: the filter's distance below the
                                        // target, in 1 / (2 AVG) RDAC steps.
                                        away = saved + total - 2 * AVG * target;
                                        if (16 * away > 2 * AVG * DEADBAND) pending_n = 1;
                                        else if (16 * away < -2 * AVG * DEADBAND) pending_n = -1;
                                        else pending_n = 0;
                                        state_n = WAIT;
                                        wait_cnt_n = 0;
                                    end else begin
                                        // The target plus half the difference of the two mean
                                        // RDAC codes, to the nearest step, kept where its mirror
                                        // image about the target is a code.
                                        rset = (2 * AVG * target + saved - total + AVG) >>> (AVG_LOG2 + 1);
                                        rset_lo = target > 63 ? 2 * target - RDAC_MAX : 0;
                                        rset_hi = target < 64 ? 2 * target : RDAC_MAX;
                                        if (rset > rset_hi) rset = rset_hi;
                                        if (rset < rset_lo) rset = rset_lo;
                                        rdac_n = rset[6:0];
                                    end
                                    swap_n = 1'b0;
                                end
                                3'd3: begin
                                    saved_n = total;
                                    rdac_n = mirror;
                                    swap_n = 1'b1;
                                end
                                3'd4: begin
                                    // The mean of the two mean codes, halves down.
                                    val = (saved + total + AVG - 1) >>> (AVG_LOG2 + 1);
                                    code_n = val[7:0];
                                    rdac_n = mirror;
                                    swap_n = 1'b0;
                                    state_n = one_shot ? HOLD : WAIT;
                                    tracking_n = !one_shot;
                                    wait_cnt_n = 0;
                                end
                                default: ;
                            endcase
                            search_n = search + 3'd1;
                            // The RDAC's flips are a few steps from where it starts: no coarse steps.
                            stage_n = (search_n == 3'd1 || search_n == 3'd2) ? SETTLE : COARSE_STEPS;
                            nstep_n = 0;
                            cnt_n = 0;
                            last_n = 0;
                        end
                    end
                end
                WAIT: begin
                    if (one_shot) begin
                        state_n = HOLD;
                        tracking_n = 1'b0;
                        pending_n = 0;
                    end else begin
                        wait_cnt_n = wait_cnt + 1;
                        if (gated) begin
                            pending_n = 0;
                            if (wait_cnt_n > QUIET_AT) wait_cnt_n = QUIET_AT;
                        end else if (wait_cnt == GUARD && pending != 0) begin
                            val = code_i + pending;
                            if (val >= CODE_MIN && val <= CODE_MAX) code_n = val[7:0];
                            pending_n = 0;
                        end
                        if (wait_cnt_n >= TRACK_EVERY) begin
                            // A round: search 1 from the target, then search 2.
                            state_n = RUN;
                            seen_n = 1'b0;
                            search_n = 3'd1;
                            stage_n = SETTLE;
                            cnt_n = 0;
                            nstep_n = 0;
                            last_n = 0;
                            rdac_n = mid;
                            swap_n = 1'b0;
                        end
                    end
                end
                HOLD: if (!one_shot) begin
                    // Mode 2 or 3: tracking from the held code, a round's wait before the first.
                    state_n = WAIT;
                    tracking_n = 1'b1;
                    wait_cnt_n = 0;
                end
                default: ;
            endcase
        end

        if (!running) total_n = total;
        else if (on_rdac) total_n = sum + rdac_i;
        else total_n = sum + code_i;

        // The sensing path: from the inputs in mode 4; otherwise on while calibrating or tracking,
        // with `cmp_clk` toggling while the comparator runs. It rises as the comparator starts, or
        // stays high if mode 4 left it so.
        sense_n = override ? ovr_sense_en : state_n == WARM || state_n == RUN || state_n == WAIT;
        cmp_clk_n = override ? ovr_cmp_clk
                             : (state_n == WARM || state_n == RUN) && !(running && cmp_clk);
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mode_q <= 3'd0;
            gated_sync <= 2'b00;
            cmp_dec <= 1'b0;
            state <= BYPASS;
            stage <= COARSE_STEPS;
            search <= 3'd0;
            cnt <= 0;
            nstep <= 0;
            last <= 0;
            sum <= 0;
            total <= 0;
            saved <= 0;
            mid <= 7'd63;
            code <= 8'd0;
            rdac_code <= 7'd63;
            cmp_swap <= 1'b0;
            cmp_swap_b <= 1'b1;
            sense_en <= 1'b0;
            sense_en_b <= 1'b1;
            cmp_clk <= 1'b0;
            calibrating <= 1'b0;
            tracking <= 1'b0;
            wait_cnt <= 0;
            pending <= 0;
            seen <= 1'b0;
        end else begin
            mode_q <= mode > 3'd4 ? 3'd0 : mode;
            gated_sync <= {gated_sync[0], vin_gated};
            if (cmp_clk) cmp_dec <= cmp_q;
            state <= state_n;
            stage <= stage_n;
            search <= search_n;
            cnt <= cnt_n;
            nstep <= nstep_n;
            last <= last_n;
            sum <= sum_n;
            total <= total_n;
            saved <= saved_n;
            mid <= mid_n;
            code <= code_n;
            rdac_code <= rdac_n;
            cmp_swap <= swap_n;
            cmp_swap_b <= !swap_n;
            sense_en <= sense_n;
            sense_en_b <= !sense_n;
            cmp_clk <= cmp_clk_n;
            calibrating <= (state_n == WARM || state_n == RUN) && !tracking_n;
            tracking <= tracking_n;
            wait_cnt <= wait_cnt_n;
            pending <= pending_n;
            seen <= seen_n;
        end
    end

    // The enables, from `code` and `band` a cycle before. Code +k turns off pull-down switches 0 to
    // k-1, and code -k pull-up switches 0 to k-1.
    wire [6:0] mag = code[7] ? 7'd0 - code[6:0] : code[6:0];
    wire [82:0] dec_en_n;
    wire [78:0] dec_en_p_b;
    genvar i;
    generate
        for (i = 0; i < 79; i = i + 1) begin : g_p
            assign dec_en_p_b[i] = code[7] & (mag > i);
        end
        for (i = 0; i < 83; i = i + 1) begin : g_n
            assign dec_en_n[i] = ~(~code[7] & (mag > i));
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            en_n <= {83{1'b1}};
            en_p_b <= {79{1'b0}};
            cap_sel <= 2'b00;
            cap_sel_b <= 2'b11;
        end else begin
            en_n <= dec_en_n;
            en_p_b <= dec_en_p_b;
            cap_sel <= {band[1], |band};
            cap_sel_b <= ~{band[1], |band};
        end
    end

endmodule

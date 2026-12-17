// Public functional model of `dcc_cal`, the controller of the duty-cycle corrector `dcc` beside
// each lane tile. It has the controller's ports and modes, so the lanes can be simulated with a
// working loop. It is not the real controller, which a physical design swaps in
// (`DccCalImpl` in `phy/macros/Dcc.scala`).
//
// As in the real controller:
//   - Reset sets code 0, every switch on, the RDAC at 63, and the comparator and filter off.
//   - Mode 0: `code` takes `code_in`, clamped to -79 to +83, one cycle of `clk` later. The enables
//     take `code` and `band` one cycle after that. The comparator stops, the filter disconnects, the
//     inputs go straight, and the RDAC holds. Nothing else runs. Modes 5 to 7 act as 0.
//   - Mode 4, override: as mode 0, but `rdac_code`, `cmp_swap`, `sense_en` and `cmp_clk` take
//     `rdac_code_in`, `ovr_cmp_swap`, `ovr_sense_en` and `ovr_cmp_clk` one cycle later.
//   - `mode` goes through a flop. Entering mode 1, 2 or 3 from 0 or 4, or leaving reset in one,
//     starts a calibration from `code_in`, with the RDAC at `rdac_code_in`, the target. `calibrating`
//     rises two cycles after `mode` leaves 0 or 4. Modes 0 and 4 end the calibration at once. Other
//     moves only choose what follows it. A `cmp_clk` that mode 4 left high stays high into it.
//   - `calibrating` falls on the edge where `code` takes the result. Mode 1 then holds the code
//     with the comparator and filter off. Modes 2 and 3 track, with the filter on. A tracking
//     round moves only the RDAC and the swap; the code moves by one at most, after the round.
//   - Mode 3 runs no round while `vin_gated`, through two flops, is high, drops a round under way,
//     and drops a code step not yet made.
//   - `cmp_clk` runs at half the rate of `clk`. `cmp_dec` takes `cmp_q` on each edge of `clk` while
//     `cmp_clk` is high, so it holds the decision of the last pulse once `cmp_clk` falls. With the
//     inputs straight, a high decision steps the value searched down; swapped, up.
//
// Made up here, with no tie to the cell:
//   - A search steps its value by one until a step reverses or it reaches the end of its range.
//     There are no coarse steps and no averages.
//   - The calibration searches the code twice, with the inputs straight and then swapped. It holds
//     the mean of the two ends, the lower code on a tie, which cancels the comparator's offset.
//   - A tracking round searches the RDAC from the target the same two ways. If the mean of the two
//     ends is more than half an RDAC step from the target, the code moves by one towards it.
//   - Every interval is a few cycles. A step waits two comparator cycles after the last change to
//     the code, the RDAC or the swap, so its decision sees the change.

module dcc_cal (
    input             clk,
    input             rst_n,
    input       [2:0] mode,
    input       [7:0] code_in,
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
    output reg  [7:0] code,
    output reg        calibrating,
    output reg        tracking,
    output reg        cmp_dec
);

    localparam signed [8:0] CODE_MIN = -9'sd79;
    localparam signed [8:0] CODE_MAX = 9'sd83;
    localparam signed [8:0] RDAC_MAX = 9'sd127;
    // Comparator cycles from the filter's connection to the first step.
    localparam [7:0] WARMUP = 8'd4;
    // Comparator cycles from one step to the next.
    localparam [7:0] STEP_EVERY = 8'd2;
    // Cycles of `clk` from a round to the next, also after `vin_gated` falls.
    localparam [7:0] TRACK_EVERY = 8'd64;
    // Cycles of `clk` a round's code step waits for `vin_gated`.
    localparam [7:0] GUARD = 8'd8;

    localparam [2:0] BYPASS = 3'd0, WARM = 3'd1, SEARCH = 3'd2, HOLD = 3'd3, WAIT = 3'd4,
                     ROUND = 3'd5;
    // A code step a round called for.
    localparam [1:0] NONE = 2'd0, UP = 2'd1, DOWN = 2'd2;

    reg [2:0] state, state_n;
    reg [2:0] mode_q;
    reg [1:0] gated_sync;
    reg [7:0] cnt, cnt_n;
    // Whether the search has stepped yet, and whether its last step was down.
    reg       stepped, stepped_n, last_down, last_down_n;
    // Where the first of a pair of searches ended.
    reg [7:0] lock, lock_n;
    // `rdac_code_in` at the start of the calibration.
    reg [6:0] mid, mid_n;
    reg [1:0] pending, pending_n;
    reg [7:0] code_n;
    reg [6:0] rdac_n;
    reg       swap_n, tracking_n;

    wire signed [8:0] code_s = {code[7], code};
    wire signed [8:0] code_in_s = {code_in[7], code_in};
    wire [7:0] code_in_clamped = code_in_s > CODE_MAX ? CODE_MAX[7:0] :
                                 code_in_s < CODE_MIN ? CODE_MIN[7:0] : code_in;

    wire running = state == WARM || state == SEARCH || state == ROUND;
    // A rising edge of `cmp_clk`. `cmp_dec` holds the decision of the one before.
    wire step = running && !cmp_clk;
    wire gated = mode_q == 3'd3 && gated_sync[1];
    wire override = mode_q == 3'd4;
    // A high decision with the inputs straight says the filter is above the reference.
    wire down = cmp_dec != cmp_swap;
    // The value searched: the RDAC in a round, the code otherwise.
    wire on_rdac = state == ROUND;
    wire signed [8:0] val_s = on_rdac ? {2'b00, rdac_code} : code_s;
    wire signed [8:0] lo = on_rdac ? 9'sd0 : CODE_MIN;
    wire signed [8:0] hi = on_rdac ? RDAC_MAX : CODE_MAX;
    wire signed [8:0] next_s = down ? val_s - 9'sd1 : val_s + 9'sd1;
    wire ends = (stepped && down != last_down) || next_s < lo || next_s > hi;
    wire signed [8:0] lock_s = {lock[7], lock};
    // The sum of the two ends, and its mean, the lower on a tie.
    wire signed [8:0] sum_s = lock_s + val_s;
    wire signed [8:0] mean_s = sum_s >>> 1;
    wire signed [8:0] mid2_s = {1'b0, mid, 1'b0};

    always @* begin
        state_n = state;
        cnt_n = cnt;
        stepped_n = stepped;
        last_down_n = last_down;
        lock_n = lock;
        mid_n = mid;
        pending_n = pending;
        code_n = code;
        rdac_n = rdac_code;
        swap_n = cmp_swap;
        tracking_n = tracking;
        if (mode_q == 3'd0 || override) begin
            state_n = BYPASS;
            code_n = code_in_clamped;
            rdac_n = override ? rdac_code_in : rdac_code;
            swap_n = override && ovr_cmp_swap;
            tracking_n = 1'b0;
            pending_n = NONE;
        end else begin
            case (state)
                BYPASS: begin
                    state_n = WARM;
                    cnt_n = 8'd0;
                    stepped_n = 1'b0;
                    code_n = code_in_clamped;
                    mid_n = rdac_code_in;
                    rdac_n = rdac_code_in;
                    swap_n = 1'b0;
                end
                WARM: if (step) begin
                    cnt_n = cnt + 8'd1;
                    if (cnt_n == WARMUP) begin
                        state_n = SEARCH;
                        cnt_n = 8'd0;
                    end
                end
                SEARCH, ROUND: begin
                    if (state == ROUND && mode_q == 3'd1) begin
                        state_n = HOLD;
                        tracking_n = 1'b0;
                        rdac_n = mid;
                        swap_n = 1'b0;
                    end else if (state == ROUND && gated) begin
                        state_n = WAIT;
                        cnt_n = 8'd0;
                        rdac_n = mid;
                        swap_n = 1'b0;
                    end else if (step) begin
                        cnt_n = cnt + 8'd1;
                        if (cnt_n == STEP_EVERY) begin
                            cnt_n = 8'd0;
                            if (!ends) begin
                                if (on_rdac) rdac_n = next_s[6:0];
                                else code_n = next_s[7:0];
                                stepped_n = 1'b1;
                                last_down_n = down;
                            end else if (!cmp_swap) begin
                                // The first search ends; the second starts from here.
                                lock_n = val_s[7:0];
                                stepped_n = 1'b0;
                                swap_n = 1'b1;
                            end else begin
                                stepped_n = 1'b0;
                                swap_n = 1'b0;
                                if (!on_rdac) begin
                                    code_n = mean_s[7:0];
                                    if (mode_q == 3'd1) begin
                                        state_n = HOLD;
                                    end else begin
                                        state_n = WAIT;
                                        tracking_n = 1'b1;
                                    end
                                end else begin
                                    // A higher RDAC code is a lower reference, so a mean above
                                    // `mid` says the duty cycle is low.
                                    if (sum_s > mid2_s + 9'sd1) pending_n = UP;
                                    else if (sum_s < mid2_s - 9'sd1) pending_n = DOWN;
                                    else pending_n = NONE;
                                    rdac_n = mid;
                                    state_n = WAIT;
                                end
                            end
                        end
                    end
                end
                HOLD: if (mode_q != 3'd1) begin
                    state_n = WAIT;
                    tracking_n = 1'b1;
                    cnt_n = 8'd0;
                end
                WAIT: begin
                    if (mode_q == 3'd1) begin
                        state_n = HOLD;
                        tracking_n = 1'b0;
                        pending_n = NONE;
                    end else if (gated) begin
                        cnt_n = 8'd0;
                        pending_n = NONE;
                    end else begin
                        if (cnt == GUARD) begin
                            if (pending == UP && code_s < CODE_MAX) code_n = code + 8'd1;
                            if (pending == DOWN && code_s > CODE_MIN) code_n = code - 8'd1;
                            pending_n = NONE;
                        end
                        cnt_n = cnt + 8'd1;
                        if (cnt_n == TRACK_EVERY) begin
                            state_n = ROUND;
                            cnt_n = 8'd0;
                            stepped_n = 1'b0;
                        end
                    end
                end
                default: state_n = BYPASS;
            endcase
        end
    end

    // The sensing path: from the inputs in mode 4; otherwise on while calibrating or tracking, with
    // `cmp_clk` toggling while the comparator runs. It rises as the comparator starts, or stays high
    // if mode 4 left it so.
    wire running_n = state_n == WARM || state_n == SEARCH || state_n == ROUND;
    wire sense_n = override ? ovr_sense_en : state_n != BYPASS && state_n != HOLD;
    wire cmp_clk_n = override ? ovr_cmp_clk : running_n && !(running && cmp_clk);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= BYPASS;
            mode_q <= 3'd0;
            gated_sync <= 2'b00;
            cmp_dec <= 1'b0;
            cnt <= 8'd0;
            stepped <= 1'b0;
            last_down <= 1'b0;
            lock <= 8'd0;
            mid <= 7'd63;
            pending <= NONE;
            code <= 8'd0;
            rdac_code <= 7'd63;
            cmp_swap <= 1'b0;
            cmp_swap_b <= 1'b1;
            sense_en <= 1'b0;
            sense_en_b <= 1'b1;
            cmp_clk <= 1'b0;
            calibrating <= 1'b0;
            tracking <= 1'b0;
        end else begin
            mode_q <= mode > 3'd4 ? 3'd0 : mode;
            gated_sync <= {gated_sync[0], vin_gated};
            if (cmp_clk) cmp_dec <= cmp_q;
            state <= state_n;
            cnt <= cnt_n;
            stepped <= stepped_n;
            last_down <= last_down_n;
            lock <= lock_n;
            mid <= mid_n;
            pending <= pending_n;
            code <= code_n;
            rdac_code <= rdac_n;
            cmp_swap <= swap_n;
            cmp_swap_b <= !swap_n;
            sense_en <= sense_n;
            sense_en_b <= !sense_n;
            cmp_clk <= cmp_clk_n;
            calibrating <= state_n == WARM || state_n == SEARCH;
            tracking <= tracking_n;
        end
    end

    // The enables, from `code` and `band` a cycle before. Code +k turns off pull-down switches 0 to
    // k-1, and code -k pull-up switches 0 to k-1.
    wire [7:0] code_neg = -code;
    wire [6:0] mag = code[7] ? code_neg[6:0] : code[6:0];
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

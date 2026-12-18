// Functional model of the duty-cycle corrector `dcc`, which both lane tiles embed. It gives the hard macro's port list and lets a
// calibration controller be simulated against it. It is not a model of the cell's performance.
// The supplies `vdd` and `vss` are not ports here.
//
// vout follows vin. Verilog has no duty cycle, so the model keeps an estimate of the output's, in % of
// the period, for the sensing path to compare:
//
//   duty = DUTY_IN + STEP * (pull-down switches off - pull-up switches off)
//
// Each pull-down switch turned off (en_n low) raises it and each pull-up switch turned off (en_p_b
// high) lowers it, as in the cell. There every step is a different size (finer near the middle of the
// range), which a single STEP does not show.
//
// Sensing, as in the cell:
//   - While sense_en is high, the filter follows the duty cycle; when it goes low, the filter holds.
//     The filter's settling time is not modelled.
//   - The RDAC's reference is 100 * (127 - rdac_code) / 128 % of the supply: half at code 63.
//   - On each rising edge of cmp_clk, cmp_q goes high if the filter is above the reference (below it
//     while cmp_swap is high). OFFSET, in % of the supply, adds to the comparator's first input: to
//     the filter with the inputs straight, and to the reference with them swapped.
//   - The cell holds a high cmp_q for only about 1.5 ns after cmp_clk falls when hot; the model holds
//     it until the next rising edge.
// The band capacitors (cap_sel) change the size of the cell's steps and do nothing here.
//
// With +define+DCC_SHAPE (benches that study duty cycle) the output takes the duty cycle too: it
// rises with vin and falls when its duty cycle is the input's own, measured over the last period,
// plus DUTY_IN - 50, plus `duty_err` (an error a bench injects at run time), plus the switches'
// correction. The sensing path then sees that duty cycle. Until the input has run two periods within
// 10% of each other (after start-up, a clock stop or a rate change), vout follows vin. Without the
// define vout is vin, as above.

module dcc #(
    parameter real DUTY_IN = 50.0,  // Duty cycle of vin, % of the period
    parameter real STEP    = 0.15,  // Change of the output's duty cycle per switch, % of the period
    parameter real OFFSET  = 0.0    // Comparator offset, % of the supply
) (
    input         vin,         // Clock in
    output        vout,        // Corrected clock out
    input  [82:0] en_n,        // Pull-down switch enables, thermometer code (low = off)
    input  [78:0] en_p_b,      // Pull-up switch enables, thermometer code (high = off)
    input  [1:0]  cap_sel,     // Band capacitors: 00 at 16 GHz, 01 at 12 GHz, 11 at 8 GHz
    input  [1:0]  cap_sel_b,   // Complement of cap_sel
    input         sense_en,    // Connect the sense filter (only while calibrating)
    input         sense_en_b,  // Complement of sense_en
    input  [6:0]  rdac_code,   // Reference code; 63 is half the supply
    input         cmp_swap,    // Swap the comparator's inputs
    input         cmp_swap_b,  // Complement of cmp_swap
    input         cmp_clk,     // Comparator clock; it decides on the rising edge
    output reg    cmp_q        // Latched decision
);

`ifndef DCC_SHAPE
assign vout = vin;
`endif

`ifndef SYNTHESIS
real duty, filter, reference;
integer i;

`ifndef DCC_SHAPE
always @* begin
    duty = DUTY_IN;
    for (i = 0; i < 83; i = i + 1) if (!en_n[i]) duty = duty + STEP;
    for (i = 0; i < 79; i = i + 1) if (en_p_b[i]) duty = duty - STEP;
end
`else
real duty_err;  // % of the period; a bench sets it
real in_duty;   // the input's, measured
real corr, period, gap, t_rise, t_fall, hi;
reg  vout_r;
assign vout = vout_r;

always @* begin
    corr = 0.0;
    for (i = 0; i < 83; i = i + 1) if (!en_n[i]) corr = corr + STEP;
    for (i = 0; i < 79; i = i + 1) if (en_p_b[i]) corr = corr - STEP;
    duty = in_duty + (DUTY_IN - 50.0) + duty_err + corr;
end

initial begin
    duty_err = 0.0;
    in_duty = 50.0;
    vout_r = 1'b0;
    period = 0.0;
    gap = 0.0;
    t_rise = -1.0;
    t_fall = -1.0;
end

always @(posedge vin) begin
    if (t_rise >= 0.0) begin
        if (gap > 0.0 && $realtime - t_rise > 0.9 * gap && $realtime - t_rise < 1.1 * gap) begin
            period = $realtime - t_rise;
            if (t_fall > t_rise) in_duty = 100.0 * (t_fall - t_rise) / period;
        end else
            period = 0.0;
        gap = $realtime - t_rise;
    end
    t_rise = $realtime;
    vout_r = 1'b1;
    if (period > 0.0) begin
        hi = in_duty + (DUTY_IN - 50.0) + duty_err + corr;
        hi = (hi < 5.0 ? 5.0 : (hi > 95.0 ? 95.0 : hi)) * period / 100.0;
        vout_r <= #(hi) 1'b0;
    end
end

always @(negedge vin) begin
    t_fall = $realtime;
    if (period == 0.0) vout_r = 1'b0;
end
`endif

always @* if (sense_en) filter = duty;

always @* reference = 100.0 * (127 - rdac_code) / 128.0;

always @(posedge cmp_clk)
    cmp_q <= cmp_swap ? (reference + OFFSET > filter) : (filter + OFFSET > reference);
`endif

endmodule

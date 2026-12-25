// Functional model of hexadecture_gen_rst, a divide-by-16 with a selectable output phase, for
// digital integration. It follows the circuit's logic stage by stage. Analog behaviour (duty-cycle
// distortion, jitter, the synchronizers' metastability) is not modelled, and the one delay is an
// assumption, round and generic, not from silicon. The supplies VDD and VSS are not ports here.
//
// The circuit:
//   - A twisted-ring (Johnson) counter of eight flops divides a gated copy of Vin by 16. Its
//     fourth stage, buffered, is the cell's slow clock (Vin / 16).
//   - sel passes two flops on the slow clock and is decoded from Gray code to a binary n. The
//     upper four bits of n are the target of a 4-bit counter on the slow clock, which steps up by
//     one a slow-clock period, wrapping, until it equals them. Each step takes one Vin pulse out
//     of the ring's clock: the counter's lowest bit crosses to Vin through three flops, a fourth
//     flop drops the enable of a latch-and-AND clock gate for one Vin period when it changes.
//   - The ring's last stage leaves through a latch open while the gated clock is low (so it
//     changes on Vin's falling edge) and a second latch after it, open while the gated clock is
//     high (Vin's rising edge, half a period later). n's lowest bit, through one more flop on the
//     slow clock, picks one of the two through a mux, then an inverter drives clk_divided.
//
// Behaviour:
//   - Phase: with sel = n ^ (n >> 1), clk_divided is the n = 0 clock delayed by n half periods of
//     Vin, 32 phases over its 16 Vin periods. Even n change on Vin's falling edge, odd n on the
//     rising edge after it, so an odd n sits after the even one below it by Vin's low time: half
//     a period only at 50% duty.
//   - The counter counts every swallow since the reset and only counts up, so the delay is always
//     what sel decodes to, whatever path it took. One step up (n to n + 1, 31 to 0 included, one
//     Gray bit) settles within about three slow-clock periods: two to synchronize, one to swallow.
//     A step down from an even n (0 to 31 included) costs 15 swallows, one a slow-clock period;
//     from an odd n none: only the mux moves, Vin's low time earlier. A jump that a slow-clock
//     edge catches half written costs nothing more from a settled divider, but up to a full wrap
//     while it is still settling from an earlier change. Step up one code at a time.
//   - Glitch-free: a swallow only holds the ring's clock low for one Vin period more, so one high
//     or low phase of clk_divided lasts a Vin period longer. The mux's select changes on the slow
//     clock's rising edge, when both latches have held the same level for three Vin periods and
//     will for four more. An odd-to-even change with no swallow (a jump, or a down step) shortens
//     one high phase by Vin's low time; nothing is shorter than 7.5 Vin periods at 50% duty.
//   - rst: active high, asynchronous. It clears every flop except the swallow enable, so the
//     select decodes as 0 and clk_divided goes high once the latches pass the cleared ring (on
//     Vin's next low phase, and high phase for the second). After rst falls, the first Vin rising
//     edge clocks the ring; with n = 0, clk_divided first falls seven Vin periods and a high time
//     later (7.5 at 50% duty; 8.5 if the swallow enable came up 0, below), then runs at Vin / 16
//     with 50% duty. sel reaches the counter two slow-clock edges after that, then n takes n / 2
//     swallows (up to 15, about 280 Vin periods for n = 31).
//   - The swallow enable has no reset: it sets itself on every Vin rising edge with no swallow
//     pending, reset or not. If Vin has not run since power-up its state is unknown, and 0 drops
//     the first Vin pulse after the reset, a one-period later start. EN_INIT picks it here. The
//     latches have no reset either; they start at what the cleared ring gives them.
//
// Delay: T_OUT from the Vin edge that moves the output (falling for even n, rising for odd) to
// clk_divided. Everything inside acts at the edge, so the swallowed pulse is the fourth Vin pulse
// after the slow clock's edge; in the circuit it can be one later at a fast Vin, which changes
// only which pulse goes, not how many.

`timescale 1ps/1fs

module hexadecture_gen_rst #(
    parameter real T_OUT   = 50.0,  // Vin edge -> clk_divided edge (ps), assumed
    parameter bit  EN_INIT = 1'b1   // the swallow enable's state at power-up (it has no reset)
) (
    input        Vin,     // Clock in (full rate)
    input        rst,     // Active high, asynchronous
    input  [4:0] sel,     // Phase, Gray coded
    output       clk_divided
);

// The ring on the gated clock: q[0] takes ~q[7], each stage the one before. q[7] is the stage the
// output latches take.
reg [7:0] q = 8'd0;
// Swallow enable (no reset) and the clock gate's latch, open while Vin is low.
reg en = EN_INIT;
reg en_l = EN_INIT;
always @(*) begin
    if (!Vin) en_l = en;
end
wire gck = Vin & en_l;

always @(posedge gck or posedge rst)
    if (rst) q <= 8'd0;
    else q <= {q[6:0], ~q[7]};

wire sck = q[3];

// The slow clock's side: two flops on sel, the decode, the counter and the half-step select.
reg [4:0] a = 5'd0, b = 5'd0;
reg [3:0] c = 4'd0;
reg hsel = 1'b0;
wire [4:0] n = {b[4], b[4] ^ b[3], b[4] ^ b[3] ^ b[2], b[4] ^ b[3] ^ b[2] ^ b[1],
                b[4] ^ b[3] ^ b[2] ^ b[1] ^ b[0]};
always @(posedge sck or posedge rst)
    if (rst) begin
        a <= 5'd0;
        b <= 5'd0;
        c <= 4'd0;
        hsel <= 1'b0;
    end else begin
        a <= sel;
        b <= a;
        if (c != n[4:1]) c <= c + 4'd1;
        hsel <= n[0];
    end

// The counter's lowest bit to Vin, three flops, and the enable: low for the one Vin period in
// which the last two differ.
reg s1 = 1'b0, s2 = 1'b0, s3 = 1'b0;
always @(posedge Vin or posedge rst)
    if (rst) {s1, s2, s3} <= 3'b000;
    else {s1, s2, s3} <= {c[0], s1, s2};
always @(posedge Vin) en <= (s2 == s3);

// The output latches, the mux and the inverter.
reg fo = 1'b0, fp = 1'b0;
always @(*) begin
    if (!gck) fo = q[7];
end
always @(*) begin
    if (gck) fp = fo;
end
wire mo = hsel ? fp : fo;

// Transport delay (non-blocking assignment with intra-assignment delay), so no edge is lost.
reg out = 1'b1;
always @(mo) out <= #(T_OUT) ~mo;
assign clk_divided = out;

endmodule

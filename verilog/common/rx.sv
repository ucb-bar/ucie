`timescale 1ps/100fs

// Shims matching the `RX_EDIT_DCC`, `rx_clock_lane` and `rx_termination`
// blackboxes in `phy/macros/Rx.scala`, so a design emitted from Chisel can be simulated
// against the tile models below. The port widths are fixed here rather than
// taken from `constants.vams` because they have to track the Chisel side.
//
// VDD and VSS are pins on the tiles; these shims tie them off so the
// digital-only flow does not have to route supplies.

// The termination code the tile models take for `RES_ON`'s six legs to VSS:
// enabled with any leg on, and `zctl` thermometer coded from how many are on,
// so all six on is the nominal impedance. Which legs are on doesn't matter.
module rx_res_on (
  input [5:0] RES_ON,
  output zen,
  output [`TERMINATION_CTL_BITS-1:0] zctl
);
  assign zen = |RES_ON;
  for (genvar i = 0; i < `TERMINATION_CTL_BITS; i++) begin : leg
    assign zctl[i] = $countones(RES_ON) >= i + 2;
  end
endmodule

// The front end's own sampler handover, which the delivered tiles run
// internally: the same sequence as `phy_tb`'s, A then B, each live for a
// stretch with both on across the handover.
module rx_afe_sequencer (
  output logic a_en, a_pc, b_en, b_pc, sel_a
);
  initial begin
    a_pc = 1;
    b_pc = 1;
    a_en = 0;
    b_en = 0;
    sel_a = 1;
    #1000;
    forever begin
      a_pc = 0;
      #100;
      a_en = 1;
      #100;
      sel_a = 1;
      #100;
      b_en = 0;
      #100;
      b_pc = 1;
      #1000;
      b_pc = 0;
      #100;
      b_en = 1;
      #100;
      sel_a = 0;
      #100;
      a_en = 0;
      #100;
      a_pc = 1;
      #1000;
    end
  end
endmodule

// The RX data tile. The delivered tile hands over `O_ST5[k]` and `E_ST5[k]`,
// bits 2k and 2k+1 of the word in arrival order. `rxdata_tile` deserializes
// through a bit-reversing tree, so the shim puts its word back in arrival
// order with `shuffle`. `CLK16` is the tree's divided clock; the word changes
// on its falling edge, as the tile's does.
//
// `VREF` sets the reference the front end slices against, mid-scale at 128.
// The duty-cycle corrector is the delivered `dcc` model, on the clock ahead
// of the tile as in the delivered tile model. It passes the clock unchanged and gives
// `cmp_q` for the calibration controller.
module RX_EDIT_DCC (
  input D2D_RX,
  input CLK_IN_RX,
  input RESET,
  output CLK16,
  output [15:0] O_ST5,
  output [15:0] E_ST5,
  input [31:0] Dctrl,
  input [5:0] RES_ON,
  input [7:0] VREF,
  input [82:0] en_n,
  input [78:0] en_p_b,
  input [1:0] cap_sel,
  input [1:0] cap_sel_b,
  input sense_en,
  input sense_en_b,
  input [6:0] rdac_code,
  input cmp_swap,
  input cmp_swap_b,
  input cmp_clk,
  output cmp_q
);
  import ucie_serdes_order::shuffle;

  wire clk;
  dcc corrector (
    .vin(CLK_IN_RX),
    .vout(clk),
    .en_n(en_n),
    .en_p_b(en_p_b),
    .cap_sel(cap_sel),
    .cap_sel_b(cap_sel_b),
    .sense_en(sense_en),
    .sense_en_b(sense_en_b),
    .rdac_code(rdac_code),
    .cmp_swap(cmp_swap),
    .cmp_swap_b(cmp_swap_b),
    .cmp_clk(cmp_clk),
    .cmp_q(cmp_q)
  );

  rxdata_tile_intf intf();
  assign intf.Dctrl = Dctrl;
  assign intf.clk = clk;
  assign intf.rstb = ~RESET;
  rx_res_on term_code (
    .RES_ON(RES_ON),
    .zen(intf.zen),
    .zctl(intf.zctl)
  );
  assign intf.vref_sel = VREF;
  rx_afe_sequencer afe_seq (
    .a_en(intf.a_en),
    .a_pc(intf.a_pc),
    .b_en(intf.b_en),
    .b_pc(intf.b_pc),
    .sel_a(intf.sel_a)
  );
  assign intf.vdd = 1'b1;
  assign intf.vss = 1'b0;

  // The word in arrival order.
  wire [31:0] word = shuffle(intf.dout);
  for (genvar k = 0; k < 16; k++) begin : bits
    assign O_ST5[k] = word[2 * k];
    assign E_ST5[k] = word[2 * k + 1];
  end
  assign CLK16 = intf.divclk;

  // The replica in the tile stands in for the arm of the clock distribution
  // network in front of `CLK_IN_RX`, which here is `ucie_clk_dist_network.sv`:
  // a tree of `clocking_distribution_model`s under `UCIE_CLK_SKEW`, and a
  // plain fanout with no delay at all otherwise.
`ifdef UCIE_CLK_SKEW
  localparam real CLK_TREE_DELAY_MU = `CLK_DIST_DELAY_MU;
  localparam real CLK_TREE_DELAY_SIGMA = `CLK_DIST_DELAY_SIGMA;
`else
  localparam real CLK_TREE_DELAY_MU = 0;
  localparam real CLK_TREE_DELAY_SIGMA = 0;
`endif
  rxdata_tile #(
    .CLK_TREE_DELAY_MU(CLK_TREE_DELAY_MU),
    .CLK_TREE_DELAY_SIGMA(CLK_TREE_DELAY_SIGMA)
  ) tile(
    .intf(intf),
    .din(D2D_RX)
  );
endmodule

// The forwarded-clock RX tile, a stand-in on the Chisel side: the RX data
// tile, with a tap on its front end's output, ahead of the deserializer,
// leaving through a gate as `clkout`. The deserializer half is the data tile's
// shim above. The tap is `rxclk_tile`, a second front end on the same bump
// with its termination off, so the bump still sees one termination.
module rx_clock_lane (
  input D2D_RX,
  input CLK_IN_RX,
  input RESET,
  output CLK16,
  output [15:0] O_ST5,
  output [15:0] E_ST5,
  input [31:0] Dctrl,
  input [5:0] RES_ON,
  input [7:0] VREF,
  input [82:0] en_n,
  input [78:0] en_p_b,
  input [1:0] cap_sel,
  input [1:0] cap_sel_b,
  input sense_en,
  input sense_en_b,
  input [6:0] rdac_code,
  input cmp_swap,
  input cmp_swap_b,
  input cmp_clk,
  output cmp_q,
  output clkout,
  input clk_gate_en
);
  RX_EDIT_DCC lane (
    .D2D_RX(D2D_RX),
    .CLK_IN_RX(CLK_IN_RX),
    .RESET(RESET),
    .CLK16(CLK16),
    .O_ST5(O_ST5),
    .E_ST5(E_ST5),
    .Dctrl(Dctrl),
    .RES_ON(RES_ON),
    .VREF(VREF),
    .en_n(en_n),
    .en_p_b(en_p_b),
    .cap_sel(cap_sel),
    .cap_sel_b(cap_sel_b),
    .sense_en(sense_en),
    .sense_en_b(sense_en_b),
    .rdac_code(rdac_code),
    .cmp_swap(cmp_swap),
    .cmp_swap_b(cmp_swap_b),
    .cmp_clk(cmp_clk),
    .cmp_q(cmp_q)
  );

  rxclk_tile_intf intf();
  assign intf.clk_gate_en = clk_gate_en;
  assign clkout = intf.clkout;
  assign intf.zen = 1'b0;
  assign intf.zctl = '0;
  assign intf.vref_sel = VREF;
  rx_afe_sequencer afe_seq (
    .a_en(intf.a_en),
    .a_pc(intf.a_pc),
    .b_en(intf.b_en),
    .b_pc(intf.b_pc),
    .sel_a(intf.sel_a)
  );
  assign intf.vdd = 1'b1;
  assign intf.vss = 1'b0;
  rxclk_tile tile(
    .intf(intf),
    .clkin(D2D_RX)
  );
endmodule

// The N forwarded-clock bump's termination and ESD clamp, a stand-in on the
// Chisel side: the RX tiles' termination, with nothing behind it.
module rx_termination (
  input D2D_RX,
  input [5:0] RES_ON
);
  wire zen;
  wire [`TERMINATION_CTL_BITS-1:0] zctl;
  wire vss;
  assign vss = 1'b0;
  rx_res_on term_code (
    .RES_ON(RES_ON),
    .zen(zen),
    .zctl(zctl)
  );
  termination term(
    .vin(D2D_RX),
    .en(zen),
    .zctl(zctl),
    .vss(vss)
  );
endmodule

interface rxdata_tile_intf;
    logic clk;
    // Delay taps on the lane's clock, ahead of the deserializer, thermometer
    // coded as on the TX tile. More taps delay the clock and leave the data
    // where it is, so the clock samples later in the UI.
    logic [2**`SERDES_STAGES-1:0] Dctrl;
    logic divclk;
    logic rstb;
    logic [2**`SERDES_STAGES-1:0] dout;
    logic zen;
    logic [`TERMINATION_CTL_BITS-1:0] zctl;
    logic a_en, a_pc, b_en, b_pc, sel_a;
    logic [`RDAC_SEL_BITS-1:0] vref_sel;
    wire vdd, vss;
endinterface

// As on the TX side, the bump is a pin rather than a member of
// `rxdata_tile_intf`: a SystemVerilog interface cannot hold an electrical net,
// and a bump routed through one arrives at the termination and the front end
// through connect modules rather than as a shared analog node. See
// `verilog/README.md`.
//
// The lane's clock reaches it through an arm of the clock distribution
// network, after the clock lane's front end, while its data has only been
// through this lane's front end. So the data goes through a replica of an arm
// before it is sampled, and arrives at the deserializer as late as the clock
// does; `CLK_TREE_DELAY_MU` and `CLK_TREE_DELAY_SIGMA` are the arm's, so they
// follow whatever distribution network the clock actually comes through. The
// lane's delay line sits on the clock, between the tree and the deserializer,
// as on the delivered tile, and trims what the replica and the arm do not
// match.
module rxdata_tile #(
    parameter real CLK_TREE_DELAY_MU = `CLK_DIST_DELAY_MU,
    parameter real CLK_TREE_DELAY_SIGMA = `CLK_DIST_DELAY_SIGMA
)(
    rxdata_tile_intf intf,
    input din
);

wire vref;
wire dout_afe;

termination term(
    .vin(din),
    .en(intf.zen),
    .zctl(intf.zctl),
    .vss(intf.vss)
);

rdac rdac(
    .out(vref),
    .sel(intf.vref_sel),
    .vdd(intf.vdd),
    .vss(intf.vss)
);

rx_afe afe(
    .vref(vref),
    .din(din),
    .a_en(intf.a_en),
    .a_pc(intf.a_pc),
    .b_en(intf.b_en),
    .b_pc(intf.b_pc),
    .sel_a(intf.sel_a),
    .dout(dout_afe),
    .vdd(intf.vdd),
    .vss(intf.vss)
);

// Resolved to a logic level before the replica, as the clock lane's gate
// resolves the clock before the tree, so that wherever a level's front end
// hands over an analog output the two paths cross the same connect modules.
logic dout_afe_dig;
assign dout_afe_dig = dout_afe;

wire dout_replica;
clock_tree_replica #(
    .propagation_delay_mu(CLK_TREE_DELAY_MU),
    .propagation_delay_sigma(CLK_TREE_DELAY_SIGMA)
) replica(
    .din(dout_afe_dig),
    .dout(dout_replica)
);

// Local delay line on the clock, the RX counterpart of the TX tile's.
logic clk_delayed;
local_delayline rxdl(
    .clk_in(intf.clk),
    .dl_ctrl(intf.Dctrl),
    .clk_out(clk_delayed)
);

logic [`SERDES_STAGES-1:0] desclk;
assign desclk[0] = clk_delayed;
generate
    if (`SERDES_STAGES > 1) begin
        clkdiv clkdiv (
            .clkin(clk_delayed),
            .clkout(desclk[`SERDES_STAGES-1:1]),
            .rstb(intf.rstb)
        );
    end
endgenerate
assign intf.divclk = desclk[`SERDES_STAGES-1];

logic [2**`SERDES_STAGES-1:0] dout_tree;
tree_des des(
    .din(dout_replica),
    .clk(desclk),
    .dout(dout_tree)
);

// The tile puts its word out on the falling edge of its divided clock. The
// tree's last stage is latches that are transparent while that clock is high,
// so its word is only whole while the clock is low; these flops take it as the
// clock falls and hold it for a whole word period. `Phy` enqueues on the rising
// edge, half a word period after the update.
logic divclkb;
assign divclkb = ~desclk[`SERDES_STAGES-1];
generate
    for (genvar j = 0; j < 2**`SERDES_STAGES; j++) begin : out
        pos_dff ff (
            .clk(divclkb),
            .d(dout_tree[j]),
            .rstb(intf.rstb),
            .q(intf.dout[j])
        );
    end
endgenerate

endmodule

interface rxclk_tile_intf;
    logic clkout;
    // Active-high enable for the recovered clock leaving this lane. Low while
    // the RX is not expected to receive: the lane stops handing a clock out,
    // so the distribution tree behind it stops too and none of the data lanes
    // are clocked.
    logic clk_gate_en;
    logic zen;
    logic [`TERMINATION_CTL_BITS-1:0] zctl;
    logic a_en, a_pc, b_en, b_pc, sel_a;
    logic [`RDAC_SEL_BITS-1:0] vref_sel;
    wire vdd, vss;
endinterface

module rxclk_tile(
    rxclk_tile_intf intf,
    input clkin
);

// The recovered clock, before this lane's gate.
logic clkout_raw;

// The gate, as in the TX gate (`global_delayline_gate`): three flops on this
// clock synchronize the enable, and a clock gate cell (a latch open while the
// clock is low, then an AND) driven by the third flop gates the clock. So a
// change can't hand a runt to the tree and leave a lane's divider a count
// out. It takes effect on the fourth rising edge after it, and only while
// the clock runs.
logic [2:0] en_sync = 3'b0;
always @(posedge clkout_raw) en_sync <= {en_sync[1:0], intf.clk_gate_en};
logic gate_en_latched = 1'b0;
always @(*) begin
    if (!clkout_raw) gate_en_latched = en_sync[2];
end
assign intf.clkout = clkout_raw & gate_en_latched;

wire vref;

termination term(
    .vin(clkin),
    .en(intf.zen),
    .zctl(intf.zctl),
    .vss(intf.vss)
);

rdac rdac(
    .out(vref),
    .sel(intf.vref_sel),
    .vdd(intf.vdd),
    .vss(intf.vss)
);

rx_afe afe(
    .vref(vref),
    .din(clkin),
    .a_en(intf.a_en),
    .a_pc(intf.a_pc),
    .b_en(intf.b_en),
    .b_pc(intf.b_pc),
    .sel_a(intf.sel_a),
    .dout(clkout_raw),
    .vdd(intf.vdd),
    .vss(intf.vss)
);

endmodule

module des12 (
    input logic din,
    input logic clk,
    output logic [1:0] dout
);
    wire din_delayed;
    logic d0_int;

    assign #(`DES_IN_DELAY) din_delayed = din;

    neg_latch d0_l0 (
        .clkb(clk),
        .d(din_delayed),
        .q(d0_int)
    );

    pos_latch d0_l1 (
        .clk(clk),
        .d(d0_int),
        .q(dout[0])
    );

    pos_latch d1_l0 (
        .clk(clk),
        .d(din_delayed),
        .q(dout[1])
    );

endmodule

interface sbrx_tile_intf;
    wire din;
endinterface

// The mainband deserializer: a binary tree of `des12` cells, the fastest one
// first, that turns a double data rate serial stream into a `2**STAGES` bit
// word.
//
// This is the mirror image of `tree_ser`: the tree pairs ADJACENT bus bits at
// every level, so a cell only ever drives the two neighbouring bits of its
// output bus. Each level takes the earlier of its two half rate streams into
// the low half of its bus, which at the last level leaves cell k driving
// `dout[2*k]` and `dout[2*k+1]`.
//
// That wiring undoes the tree's own bit reversal on the way in, so `dout[j]`
// carries the bit received in UI `bitrev(j)`, the reversal of the STAGES index
// bits, i.e. for 32 bits `dout[0]` is UI 0, `dout[1]` is UI 16, `dout[2]` is
// UI 8, and so on rather than `dout[t]` being UI `t`. A `tree_ser` on the far
// end reverses the same way, so the two cancel bit for bit once the word
// boundaries line up. The delivered tile hands over its word in arrival order,
// so the `RX_EDIT_DCC` shim undoes the tree with `shuffle`.
//
// One consequence: which `2**STAGES` UI of the stream land in one word is set
// by where this tile's divider chain came out of reset, and because the tree
// reverses bit order an offset capture is NOT a rotation of `dout`. Word
// alignment has to be fixed on the serial side, before the tree.
module tree_des #(
    parameter integer STAGES = `SERDES_STAGES
)(
    input logic din,
    input logic [STAGES-1:0] clk,
    output logic [2**STAGES-1:0] dout
);
    generate
        if (STAGES == 1) begin
            des12 ser (
                .clk(clk[0]),
                .din(din),
                .dout(dout)
            );
        end
        else begin
            logic [1:0] dout_int;
            logic [2**(STAGES-1)-1:0] dout0;
            logic [2**(STAGES-1)-1:0] dout1;

            // `dout_int[0]` is the bit this level captured first, so the
            // earlier of the two streams fills the low half of the bus.
            assign dout[2**(STAGES-1)-1:0] = dout0;
            assign dout[2**STAGES-1:2**(STAGES-1)] = dout1;

            tree_des #(
                .STAGES(STAGES-1)
            ) ser0 (
                .clk(clk[STAGES-1:1]),
                .din(dout_int[0]),
                .dout(dout0)
            );

            tree_des #(
                .STAGES(STAGES-1)
            ) ser1 (
                .clk(clk[STAGES-1:1]),
                .din(dout_int[1]),
                .dout(dout1)
            );

            des12 ser (
                .clk(clk[0]),
                .din(din),
                .dout(dout_int)
            );
        end
    endgenerate

endmodule


module des_tb;

    parameter STAGES = `SERDES_STAGES;
    localparam CYCLES = 16;    // number of test cycles
    localparam DIN_DELAY = `T_HOLD_DEFAULT; // delay after fast clock edge that din changes

    // The bit `dout[j]` carries came in on UI `treeBitOrder(j)`: the reversal
    // of the STAGES index bits. See `tree_des`.
    function automatic integer treeBitOrder(integer t);
        treeBitOrder = 0;
        for (int b = 0; b < STAGES; b++) begin
            treeBitOrder |= ((t >> b) & 1) << (STAGES - 1 - b);
        end
    endfunction

    logic clk;
    logic [STAGES-1:0] desclk;
    logic rstb;
    logic [2**STAGES-1:0] dout;
    logic din;

    assign desclk[0] = clk;

    generate
        if (STAGES > 1) begin
            clkdiv #(
                .STAGES(STAGES - 1)
            ) clkdiv (
                .clkin(clk),
                .clkout(desclk[STAGES-1:1]),
                .rstb(rstb)
            );
        end
    endgenerate


    tree_des #(
        .STAGES(STAGES)
    ) dut (
        .clk(desclk),
        .din(din),
        .dout(dout)
    );

    // Clock generation
    initial clk = 0;
    always #(`MIN_PERIOD/2) clk = ~clk;

    // The same window in time order: `dout_time[t]` is the bit that came in on
    // UI `t`. `treeBitOrder` is its own inverse, so applying it to the index
    // undoes the tree. The alignment search below slides the captured window
    // by whole UI, and that is a rotation only in time order.
    logic [2**STAGES-1:0] dout_time;
    always_comb begin
        for (int t = 0; t < 2**STAGES; t++) begin
            dout_time[t] = dout[treeBitOrder(t)];
        end
    end

    bit [2**STAGES-1:0] expected_q[$];
    bit [2**STAGES-1:0] next_bits;

    // Test stimulus
    initial begin
        rstb = 0;
        din = 0;
        repeat (5) @(posedge clk);
        rstb = 1;
        repeat (5) @(posedge clk);

        // Apply 1 to input to find start of output.
        #(DIN_DELAY);
        din = 1;

        // Apply random inputs
        for (integer i = 0; i < CYCLES; i=i+1) begin
            next_bits = $urandom_range(0, 2**(2**STAGES) - 1);
            expected_q.push_back(next_bits);
            for (integer j = 0; j < 2**STAGES; j++ ) begin
                @(posedge clk, negedge clk);
                #(DIN_DELAY);
                din = next_bits[0];
                next_bits >>= 1;
            end
        end

    end

    bit [2**STAGES-1:0] expected;
    reg [2**STAGES-1:0] prev;
    reg [2**STAGES-1:0] next;
    reg [STAGES:0] shift;
    initial begin
        @(posedge |dout_time);
        @(posedge desclk[STAGES-1]);
        for (integer i = 2**STAGES - 1; i >= 0; i--) begin
            if (dout_time[i]) shift = i + 1;
        end
        prev = dout_time >> shift;

        for (integer i = 0; i < CYCLES; i++) begin
            @(posedge desclk[STAGES-1]);
            next = prev | (dout_time << (2**STAGES - shift));
            prev = dout_time >> shift;
            expected = expected_q.pop_front();
            $display("Expected %0b, got %0b", expected, next);
            if (expected !== next)
                $error("Mismatch at time %t: expected %0b, got %0b",
                        $time, expected, next);
        end

        $display("Simulation complete.");
        $finish;
    end

endmodule

module des12_tb;
    des_tb #(.STAGES(1)) inner ();
endmodule

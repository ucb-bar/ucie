`timescale 1ps/100fs

// Shim matching the `TX_EDIT4_DCC` blackbox in `phy/macros/Tx.scala`, so a
// design emitted from Chisel can be simulated against the tile model below.
// The port widths are fixed here rather than taken from `constants.vams`
// because they have to track `TxLane` on the Chisel side.
//
// The real tile sends `O_ST5[0]`, `E_ST5[0]`, `O_ST5[1]`, ... in that
// order, bit 0 of the word first. `txdata_tile` sends its `DataIN` through a
// bit-reversing tree, so the shim hands it the word through `shuffle`, which
// undoes the tree. `CLK16` is the tree's slowest clock: the tree takes its word
// on the rising edge, as the tile does.
//
// The duty-cycle corrector is the `dcc` model, on the clock ahead of the
// tile as in the tile model. It passes the clock unchanged and gives
// `cmp_q` for the calibration controller.
//
// VDDQ, VDD, and VSS are pins on the tile; this shim ties them off so the
// digital-only flow does not have to route supplies.
module TX_EDIT4_DCC (
  input CLK_IN_TX,
  input RESET,
  input [15:0] O_ST5,
  input [15:0] E_ST5,
  output CLK16,
  output D2D_TX,
  input [31:0] Dctrl,
  input [8:0] ENP,
  input [8:0] ENN,
  input [3:0] ENP_EQ,
  input [3:0] ENN_EQ,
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

  // The word in the order it goes out on the wire.
  logic [31:0] word;
  always_comb begin
    for (int k = 0; k < 16; k++) begin
      word[2 * k] = O_ST5[k];
      word[2 * k + 1] = E_ST5[k];
    end
  end

  wire clk;
  dcc corrector (
    .vin(CLK_IN_TX),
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

  txdata_tile_intf intf();
  assign intf.DataIN = shuffle(word);
  assign intf.CK = clk;
  assign intf.Dctrl = Dctrl;
  assign intf.ENP = ENP;
  assign intf.ENN = ENN;
  assign intf.ENP_EQ = ENP_EQ;
  assign intf.ENN_EQ = ENN_EQ;
  assign intf.RST_async = RESET;
  assign intf.vddq = 1'b1;
  assign intf.vdd = 1'b1;
  assign intf.vss = 1'b0;
  assign CLK16 = intf.divclk;
  txdata_tile tile(
    .intf(intf),
    .D2D_TX(D2D_TX)
  );

endmodule

// Shim matching the `High_Speed_Driver` blackbox in `phy/macros/PadDriver.scala`:
// a pad driver with no enable or impedance control.
//
// VDD and VSS are pins on the cell; this shim ties them off so the
// digital-only flow does not have to route supplies.
module High_Speed_Driver (
  input IN,
  output IO_signal
);
  pad_driver_cell drv (
      .din(IN),
      .dout(IO_signal),
      .vdd(1'b1),
      .vss(1'b0)
  );
endmodule

interface txdata_tile_intf;
    logic [2**`SERDES_STAGES-1:0] DataIN;
    // The tile takes a single-ended high speed clock and makes its own
    // complement internally.
    logic CK;
    // Asynchronous reset for the tile's clock dividers, active high.
    logic RST_async;
    // Driver segment enables, thermometer coded: pull-up and pull-down for the
    // main stack, then for the equalizer branch. `ENP_EQ` gates the
    // equalizer's PMOS headers and is active low; the other three are active
    // high. So the bump is high impedance with `ENP`, `ENN` and `ENN_EQ` all
    // zeros and `ENP_EQ` all ones.
    logic [`TX_DRIVER_SEGMENTS-1:0] ENP, ENN;
    logic [`TX_DRIVER_EQ_SEGMENTS-1:0] ENP_EQ, ENN_EQ;
    logic [`TX_DCDL_TAPS-1:0] Dctrl;
    // The serializer's slowest clock. The tree takes `DataIN` on its rising
    // edge.
    logic divclk;
    // VDDQ supplies the output driver, VDD the pre-driver and digital logic.
    // `vddq` here only switches the driver's supply on; the tile makes it at
    // `VDDQ`.
    wire vddq, vdd, vss;
endinterface

// The bump a tile drives is a pin rather than a member of `txdata_tile_intf`,
// because a SystemVerilog interface cannot hold an electrical net: a bump
// routed through one is resolved to a logic net, and the analog models on
// either side of it get connect modules instead of a shared node. On a pin the
// net resolves to whatever is attached, so a bench that wires two tiles
// together with a plain `wire` gets the driver, the channel and the far
// termination as one analog node -- which is the whole of what the eye's height
// is made of. See `verilog/README.md`.
module txdata_tile (
    txdata_tile_intf intf,
    output D2D_TX
);

    logic clkin;
    local_delayline dl(
        .clk_in(intf.CK),
        .dl_ctrl(intf.Dctrl),
        .clk_out(clkin)
    );

    // The delay line moves the edge the serializer loads `DataIN` on, but not
    // enough to matter: its whole range, `TX_DCDL_TAPS` steps of
    // `DCDL_DELAY_STEP` (a fraction of a UI), is small next to a 32 UI word,
    // and the digital hands each word over about half a word away from the
    // load (see the TX handoff in `Phy.scala`). No code can pull the load into
    // a change.
    logic [`SERDES_STAGES-1:0] serclk;
    assign serclk[0] = clkin;
    generate
        if (`SERDES_STAGES > 1) begin
            clkdiv clkdiv (
                .clkin(clkin),
                .clkout(serclk[`SERDES_STAGES-1:1]),
                .rstb(~intf.RST_async)
            );
        end
    endgenerate
    assign intf.divclk = serclk[`SERDES_STAGES-1];
    wire serdout;
    tree_ser ser(
        .din(intf.DataIN),
        .clk(serclk),
        .dout(serdout)
    );

    // The driver's own supply, made at `VDDQ` while the interface's `vddq` is
    // on: the interface carries it only as a logic level (`supply.vams`).
    wire vddq_rail;
    vddq_supply vddq_src (
        .en(intf.vddq),
        .vddq(vddq_rail),
        .vss(intf.vss)
    );

    tx_tile_driver drv (
        .din(serdout),
        .ENP(intf.ENP),
        .ENN(intf.ENN),
        .ENP_EQ(intf.ENP_EQ),
        .ENN_EQ(intf.ENN_EQ),
        .dout(D2D_TX),
        .vddq(vddq_rail),
        .vss(intf.vss)
    );

endmodule

// Sideband bump driver: the 2:1 serializer and the pad driver as one cell,
// matching the `SIDEBAND_TX` blackbox in `phy/macros/SbDriver.scala`.
//
// VDD and VSS are pins on the cell; this shim ties them off so the
// digital-only flow does not have to route supplies.
module SIDEBAND_TX (
  input CLK,
  input EVEN,
  input ODD,
  output IO_signal
);
  wire serdout;
  sb_ser ser (
      .clk(CLK),
      .even(EVEN),
      .odd(ODD),
      .dout(serdout)
  );
  pad_driver_cell drv (
      .din(serdout),
      .dout(IO_signal),
      .vdd(1'b1),
      .vss(1'b0)
  );
endmodule

interface sb_driver_tile_intf;
    // Half rate bits and the clock to serialize them on. `d0` goes out first.
    logic clk, d0, d1;
    wire vdd, vss;
endinterface

// The tile behind `SIDEBAND_TX`: its 2:1 serializer feeding a pad driver. Its
// bump is a pin for the same reason `txdata_tile`'s is.
module sb_driver_tile (
    sb_driver_tile_intf intf,
    output out
);
    wire serdout;
    sb_ser ser (
        .clk(intf.clk),
        .even(intf.d1),
        .odd(intf.d0),
        .dout(serdout)
    );
    pad_driver_cell drv (
        .din(serdout),
        .dout(out),
        .vdd(intf.vdd),
        .vss(intf.vss)
    );
endmodule

// The 2:1 serializer in `SIDEBAND_TX`. Two flops take `even` and `odd` on the
// rising edge of `clk`, and a third retakes `even` on the falling edge. A mux
// passes that third flop while `clk` is high and `odd` while it is low, so of
// a pair taken on one rising edge, `odd` goes out first.
module sb_ser (
    input logic clk,
    input logic even,
    input logic odd,
    output logic dout
);
    // Zero before the first edges, so an idle bump does not start at X.
    logic even_q = 1'b0, odd_q = 1'b0, even_neg = 1'b0;

    always @(posedge clk) begin
        even_q <= even;
        odd_q <= odd;
    end

    always @(negedge clk) even_neg <= even_q;

    assign dout = clk ? even_neg : odd_q;
endmodule

// 2:1 double data rate serializer, the cell of the mainband serializer tree.
module ser21 (
    input logic [1:0] din,
    input logic clk,
    output logic dout
);
    logic d0_hold, d1_int, d1_hold;

    neg_latch d0_l0 (
        .clkb(clk),
        .d(din[0]),
        .q(d0_hold)
    );

    neg_latch d1_l0 (
        .clkb(clk),
        .d(din[1]),
        .q(d1_int)
    );

    pos_latch d1_l1 (
        .clk(clk),
        .d(d1_int),
        .q(d1_hold)
    );

    mux mux (
        .sel_a(clk),
        .a(d0_hold),
        .b(d1_hold),
        .o(dout)
    );

endmodule

// The mainband serializer: a binary tree of `ser21` cells, the fastest one
// last, that turns a `2**STAGES` bit word into a double data rate serial
// stream.
//
// The tree pairs ADJACENT bus bits at every level, so a cell only ever sees the
// two neighbouring bits of its input bus and the layout stays a regular tree.
// Each level splits its bus into contiguous halves and sends the low half
// first, which at the last level leaves cell k holding `din[2*k]` and
// `din[2*k+1]`.
//
// That wiring emits the bit-reversal permutation: the bit sent in UI `t` is
// `din[bitrev(t)]`, the reversal of the STAGES index bits, i.e. for 32 bits
//
//   D0 D16 D8 D24 D4 D20 D12 D28 D2 D18 D10 D26 D6 D22 D14 D30
//   D1 D17 D9 D25 D5 D21 D13 D29 D3 D19 D11 D27 D7 D23 D15 D31
//
// rather than D0 D1 D2 D3. `tree_des` reverses the same way, so a tree at each
// end of a link cancels once the word boundaries line up. The real tile
// sends in plain order, so the `TX_EDIT4_DCC` shim undoes the tree with
// `shuffle`.
module tree_ser #(
    parameter integer STAGES = `SERDES_STAGES
)(
    input logic [2**STAGES-1:0] din,
    input logic [STAGES-1:0] clk,
    output logic dout
);
    generate
        if (STAGES == 1) begin
            ser21 ser (
                .clk(clk[0]),
                .din(din),
                .dout(dout)
            );
        end
        else begin
            logic [1:0] din_int;
            logic [2**(STAGES-1)-1:0] din0;
            logic [2**(STAGES-1)-1:0] din1;

            // `din_int[0]` goes out during the high phase of this level's
            // clock, so the low half of the bus is the half that goes first.
            assign din0 = din[2**(STAGES-1)-1:0];
            assign din1 = din[2**STAGES-1:2**(STAGES-1)];

            tree_ser #(
                .STAGES(STAGES-1)
            ) ser0 (
                .clk(clk[STAGES-1:1]),
                .din(din0),
                .dout(din_int[0])
            );

            tree_ser #(
                .STAGES(STAGES-1)
            ) ser1 (
                .clk(clk[STAGES-1:1]),
                .din(din1),
                .dout(din_int[1])
            );

            ser21 ser (
                .clk(clk[0]),
                .din(din_int),
                .dout(dout)
            );
        end
    endgenerate

endmodule


module ser_tb;

    parameter STAGES = `SERDES_STAGES;          // width of serializer
    parameter CYCLES = 16;    // number of test cycles

    // The bit the tree sends in UI `t` is `din[treeBitOrder(t)]`: the reversal
    // of the STAGES index bits. See `tree_ser`.
    function automatic integer treeBitOrder(integer t);
        treeBitOrder = 0;
        for (int b = 0; b < STAGES; b++) begin
            treeBitOrder |= ((t >> b) & 1) << (STAGES - 1 - b);
        end
    endfunction

    logic clk;
    logic [STAGES-1:0] serclk;
    logic rstb;
    logic [2**STAGES-1:0] din;
    logic dout;

    assign serclk[0] = clk;

    generate
        if (STAGES > 1) begin
            clkdiv #(
                .STAGES(STAGES - 1)
            ) clkdiv (
                .clkin(clk),
                .clkout(serclk[STAGES-1:1]),
                .rstb(rstb)
            );
        end
    endgenerate

    tree_ser #(
        .STAGES(STAGES)
    ) dut (
        .clk(serclk),
        .din(din),
        .dout(dout)
    );

    // Clock generation
    initial clk = 0;
    always #(`MIN_PERIOD/2) clk = ~clk;

    bit expected_q[$];

    // Test stimulus
    initial begin
        $display("OUTPUT: clk\tdin\tdout");
        $monitor("OUTPUT: %b\t%h\t%b\t%b", clk, din, dout, rstb);

        rstb = 0;
        din = 0;
        repeat (5) @(posedge clk);
        rstb = 1;
        repeat (5) @(posedge clk);

        // Apply all ones to input to find start of output.
        @(negedge serclk[STAGES-1]);
        din = {2**STAGES{1'b1}};

        // Apply random inputs
        for (integer i = 0; i < CYCLES; i=i+1) begin
            @(negedge serclk[STAGES-1]);
            din = $urandom_range(0, 2**(2**STAGES) - 1);
            for (int t = 0; t < 2**STAGES; t++) begin
                expected_q.push_back(din[treeBitOrder(t)]);
            end
        end
    end

    bit expected;
    initial begin
        @(posedge dout)
        repeat (2**STAGES) @(posedge clk, negedge clk);
        
        for (integer i = 0; i < CYCLES * 2**STAGES; i++) begin
            @(posedge clk, negedge clk);
            expected = expected_q.pop_front();
            if (expected !== dout)
                $error("Mismatch at time %t: expected %0b, got %0b",
                        $time, expected, dout);
        end

        $display("Simulation complete.");
        $finish;
    end

endmodule

module ser21_tb;
    ser_tb #(.STAGES(1)) inner ();
endmodule

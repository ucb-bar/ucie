`timescale 1ps/100fs

// The permutation a lane's serdes tree applies, and the shuffle that cancels
// it.
//
// A TX tile serializes through an adjacent-pairing binary tree, so the bit it
// sends in UI `t` is `DataIN[tree_bit_order(t)]` -- the reversal of the
// `SERDES_STAGES` index bits -- and an RX tile deserializes through the mirror
// image, so `dout[j]` is the bit it received in UI `tree_bit_order(j)`. The
// delivered tiles send and receive in plain order, so the `TX_EDIT4_DCC` and
// `RX_EDIT_DCC` shims cancel the trees with `shuffle`, as does a testbench
// that wires the tile models up directly. See `tree_ser` in `common/tx.sv`.
package ucie_serdes_order;

    // Reversal of the `SERDES_STAGES` index bits. Its own inverse, so the same
    // mapping serves in either direction.
    function automatic integer tree_bit_order(input integer t);
        tree_bit_order = 0;
        for (int b = 0; b < `SERDES_STAGES; b++) begin
            tree_bit_order |= ((t >> b) & 1) << (`SERDES_STAGES - 1 - b);
        end
    endfunction

    // `dout[i] = din[bitrev(i)]`.
    // Feed it a word in the order it should appear ON THE WIRE to get the
    // `DataIN` a tile wants, and feed it a tile's `dout` to get the word back
    // in wire order.
    function automatic logic [2**`SERDES_STAGES-1:0] shuffle(
        input logic [2**`SERDES_STAGES-1:0] din
    );
        for (int i = 0; i < 2**`SERDES_STAGES; i++) begin
            shuffle[i] = din[tree_bit_order(i)];
        end
    endfunction

endpackage

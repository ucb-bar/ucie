`timescale 1ps/100fs

module serdes_order_tb;
    import ucie_serdes_order::*;

    // Independently enumerated UI-to-input map for the current 32-bit tile.
    localparam logic [159:0] ORDER = {
        5'd31, 5'd15, 5'd23, 5'd7, 5'd27, 5'd11, 5'd19, 5'd3,
        5'd29, 5'd13, 5'd21, 5'd5, 5'd25, 5'd9, 5'd17, 5'd1,
        5'd30, 5'd14, 5'd22, 5'd6, 5'd26, 5'd10, 5'd18, 5'd2,
        5'd28, 5'd12, 5'd20, 5'd4, 5'd24, 5'd8, 5'd16, 5'd0
    };

    initial begin
        if (`SERDES_STAGES != 5)
            $fatal(1, "Update the explicit UI order for a different tile width");
        for (integer ui = 0; ui < 32; ui = ui + 1) begin
            if (tree_bit_order(ui) !== int'(ORDER[5*ui +: 5]))
                $fatal(1, "tree_bit_order mismatch at UI %0d", ui);
            if (shuffle(32'h1 << ORDER[5*ui +: 5]) !== (32'h1 << ui))
                $fatal(1, "shuffle mismatch at UI %0d", ui);
        end
        if (shuffle(32'hfedc_ba98) !== 32'hffccaaf0)
            $fatal(1, "shuffle mismatch for dense word");
        $display("All 32 SerDes UI positions passed");
        $finish;
    end
endmodule

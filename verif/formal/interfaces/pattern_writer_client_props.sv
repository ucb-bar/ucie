// Pattern writer client holds its claim from the request that the writer
// accepts until its complete, as the LTSM routes the writer only to the
// claiming client. mbinit and d2c_engines assert this for all five clients, and
// link_training_sm assumes it. ENGINE is set for the four Data to Clock
// engines, which have two more rules than MBINIT's own client.

module pattern_writer_client_props #(
  parameter bit CLIENT_IS_DUT = 1'b1,
  parameter bit ENGINE = 1'b1,
  parameter int MIN_CYCLES_BURST_TO_DONE = 4
) (
  input logic clk,
  input logic rst,
  input logic using_writer,
  input logic req_valid,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic complete,

  // Engine's test is over, unused for MBINIT
  input logic done
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // From the accepted request up to its complete
  logic pattern_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) pattern_active <= 1'b0;
    else if (req_valid && req_ready) pattern_active <= 1'b1;
    else if (complete) pattern_active <= 1'b0;
  end

  property p_claim_held_until_complete;
    req_valid || pattern_active |-> using_writer;
  endproperty

  // Clock repair is the only pattern without Valid, and only MBINIT sends it
  property p_pattern_has_valid;
    req_valid |-> req_type != 2'd0;
  endproperty

  // Test is done only after its End exchange over the sideband, so its burst
  // ended some time earlier, long enough for the postamble to be sent
  logic [2:0] idle_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) idle_cycles <= '1;
    else if (req_valid || pattern_active) idle_cycles <= '0;
    else if (idle_cycles != '1) idle_cycles <= idle_cycles + 3'd1;
  end
  property p_burst_ends_before_done;
    done |->
        !req_valid && !pattern_active &&
        idle_cycles >= 3'(MIN_CYCLES_BURST_TO_DONE);
  endproperty

  if (CLIENT_IS_DUT) begin : g_client
    assert_pattern_writer_client_claim_held_until_complete: assert property (
        p_claim_held_until_complete
    );
    if (ENGINE) begin : g_eng
      assert_pattern_writer_client_pattern_has_valid: assert property (
          p_pattern_has_valid
      );

      assert_pattern_writer_client_burst_ends_before_done: assert property (
          p_burst_ends_before_done
      );
    end
  end else begin : g_ltsm
    assume_pattern_writer_client_claim_held_until_complete: assume property (
        p_claim_held_until_complete
    );
    if (ENGINE) begin : g_eng
      assume_pattern_writer_client_pattern_has_valid: assume property (
          p_pattern_has_valid
      );

      assume_pattern_writer_client_burst_ends_before_done: assume property (
          p_burst_ends_before_done
      );
    end
  end

endmodule

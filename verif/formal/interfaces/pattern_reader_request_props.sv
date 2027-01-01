// Kinds of window that a pattern reader client may request. The target of
// each client asserts it and pattern_reader assumes it. link_training_sm
// assumes it of its clients and asserts it on the output of the LTSM.

module pattern_reader_request_props #(
  parameter bit CLIENT_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic req_valid,
  input logic [1:0] req_type,
  input logic req_aggregate,
  input logic req_consecutive,
  input logic req_burst,
  input logic [15:0] req_ui
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] TYPE_CLOCK_REPAIR = 2'd0, TYPE_VALTRAIN = 2'd1,
      TYPE_PER_LANE_ID = 2'd2,
    TYPE_LFSR = 2'd3;

  // Consecutive counts are per Lane and never on LFSR data, and clock repair
  // always counts consecutive passes (MBINIT.REPAIRCLK). The VALTRAIN that
  // counts them is MBINIT's own, with 128 iterations and no gap.
  property p_legal_settings;
    req_valid |->
      (req_consecutive -> !req_aggregate && req_type != TYPE_LFSR) &&
      (req_type == TYPE_CLOCK_REPAIR -> req_consecutive) &&
      (req_consecutive && req_type == TYPE_VALTRAIN -> !req_burst);
  endproperty

  // Valid is sent in whole groups, so a length is a whole number of them, and
  // of the 16 UI pattern for Per Lane ID. In Burst mode it is the length of one
  // burst, and 0 means that the bursts cannot be distinguished.
  property p_length_is_whole_groups;
    req_valid |-> req_ui[2:0] == 3'd0 &&
      (req_type != TYPE_PER_LANE_ID || req_ui[3:0] == 4'd0);
  endproperty

  // Continuous pattern whose errors are counted ends at its length, so it
  // needs a length
  property p_counted_pattern_has_length;
    req_valid |-> req_consecutive || req_burst || req_ui != '0;
  endproperty

  if (CLIENT_IS_DUT) begin : g_client
    assert_pattern_reader_request_counted_pattern_has_length: assert property (
        p_counted_pattern_has_length
    );

    assert_pattern_reader_request_legal_settings: assert property (
        p_legal_settings
    );

    assert_pattern_reader_request_length_is_whole_groups: assert property (
        p_length_is_whole_groups
    );
  end else begin : g_reader
    assume_pattern_reader_request_counted_pattern_has_length: assume property (
        p_counted_pattern_has_length
    );

    assume_pattern_reader_request_legal_settings: assume property (
        p_legal_settings
    );

    assume_pattern_reader_request_length_is_whole_groups: assume property (
        p_length_is_whole_groups
    );
  end

endmodule

// Checks that the start req of each Data to Clock test carries the parameters
// of the pattern that the test then runs, in the layout of the spec's Data to
// Clock training parameters

module d2c_start_fv (
  input logic clk,
  input logic rst,
  input logic txpt_start,
  input logic [1:0] txpt_patternType,
  input logic txpt_sbLaneIo_tx_valid,
  input logic [127:0] txpt_sbLaneIo_tx_bits_data,
  input logic [1:0] txpt_patternWriterIo_req_bits_patternType,
  input logic txew_start,
  input logic [1:0] txew_patternType,
  input logic txew_sbLaneIo_tx_valid,
  input logic [127:0] txew_sbLaneIo_tx_bits_data,
  input logic [1:0] txew_patternWriterIo_req_bits_patternType,
  input logic rxpt_start,
  input logic [1:0] rxpt_patternType,
  input logic rxpt_sbLaneIo_tx_valid,
  input logic [127:0] rxpt_sbLaneIo_tx_bits_data,
  input logic [1:0] rxpt_patternReaderIo_req_bits_patternType,
  input logic rxew_start,
  input logic [1:0] rxew_patternType,
  input logic rxew_sbLaneIo_tx_valid,
  input logic [127:0] rxew_sbLaneIo_tx_bits_data,
  input logic [1:0] rxew_patternReaderIo_req_bits_patternType
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] VALTRAIN = 2'd1, PER_LANE_ID = 2'd2, LFSR = 2'd3;

  function automatic logic is_start(
      logic [127:0] packet_bits, logic [7:0] msg_subcode);
    return packet_bits[4:0] == 5'b11011 && packet_bits[21:14] == 8'h85 &&
        packet_bits[39:32] == msg_subcode;
  endfunction

  // Every pattern runs in Continuous mode, so Burst Count is the whole pattern
  // length in UI, Idle Count is 0 and Iteration Count is 1. The Data Pattern
  // field is 1h for Per Lane ID and 0h otherwise.
  function automatic logic are_params_correct(
      logic [127:0] packet_bits, logic [1:0] pattern_type);
    logic [63:0] data_bits;
    data_bits = packet_bits[127:64];
    return data_bits[26:11] == (pattern_type == LFSR ? 16'd4096 :
                                pattern_type == PER_LANE_ID ?
                                    16'd2048 : 16'd1024) &&
           data_bits[2:0] == (pattern_type == PER_LANE_ID ? 3'd1 : 3'd0) &&
           data_bits[10] == 1'b0 && data_bits[42:27] == '0 &&
               data_bits[58:43] == 16'd1;
  endfunction

  assume_d2c_host_picks_defined_pattern: assume property (
      txpt_patternType != 2'd0 && txew_patternType != 2'd0 &&
      rxpt_patternType != 2'd0 && rxew_patternType != 2'd0
  );

  assert_d2c_txpt_start_req_matches_pattern: assert property (
      txpt_sbLaneIo_tx_valid && is_start(txpt_sbLaneIo_tx_bits_data, 8'h01)
      |-> are_params_correct(txpt_sbLaneIo_tx_bits_data,
                             txpt_patternWriterIo_req_bits_patternType)
  );

  assert_d2c_txew_start_req_matches_pattern: assert property (
      txew_sbLaneIo_tx_valid && is_start(txew_sbLaneIo_tx_bits_data, 8'h05)
      |-> are_params_correct(txew_sbLaneIo_tx_bits_data,
                             txew_patternWriterIo_req_bits_patternType)
  );

  assert_d2c_rxpt_start_req_matches_pattern: assert property (
      rxpt_sbLaneIo_tx_valid && is_start(rxpt_sbLaneIo_tx_bits_data, 8'h07)
      |-> are_params_correct(rxpt_sbLaneIo_tx_bits_data,
                             rxpt_patternReaderIo_req_bits_patternType)
  );

  assert_d2c_rxew_start_req_matches_pattern: assert property (
      rxew_sbLaneIo_tx_valid && is_start(rxew_sbLaneIo_tx_bits_data, 8'h0A)
      |-> are_params_correct(rxew_sbLaneIo_tx_bits_data,
                             rxew_patternReaderIo_req_bits_patternType)
  );

  cover_d2c_txpt_lfsr_start_req: cover property (
      txpt_sbLaneIo_tx_valid && is_start(txpt_sbLaneIo_tx_bits_data, 8'h01) &&
      txpt_patternWriterIo_req_bits_patternType == LFSR
  );

  cover_d2c_txew_lfsr_start_req: cover property (
      txew_sbLaneIo_tx_valid && is_start(txew_sbLaneIo_tx_bits_data, 8'h05) &&
      txew_patternWriterIo_req_bits_patternType == LFSR
  );

  cover_d2c_rxpt_lfsr_start_req: cover property (
      rxpt_sbLaneIo_tx_valid && is_start(rxpt_sbLaneIo_tx_bits_data, 8'h07) &&
      rxpt_patternReaderIo_req_bits_patternType == LFSR
  );

  cover_d2c_rxew_lfsr_start_req: cover property (
      rxew_sbLaneIo_tx_valid && is_start(rxew_sbLaneIo_tx_bits_data, 8'h0A) &&
      rxew_patternReaderIo_req_bits_patternType == LFSR
  );

endmodule

bind D2CStartView d2c_start_fv u_fv (.*);

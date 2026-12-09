// Checks that each Data to Clock test's start req carries the parameters of the
// pattern the test then runs, as the spec's Data to Clock training parameters
// lay them out

module D2CStart_checker (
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

  // PatternSelect codes in the RTL
  localparam logic [1:0] VALTRAIN = 2'd1, PERLANEID = 2'd2, LFSR = 2'd3;

  // Matches one of the four D2C start reqs by its subcode
  function automatic logic is_start(logic [127:0] w, logic [7:0] sub);
    return w[4:0] == 5'b11011 && w[21:14] == 8'h85 && w[39:32] == sub;
  endfunction

  // Every pattern runs in continuous mode. So Burst Count is the length of
  // the whole pattern in UI, Idle Count is 0 and Iteration Count is 1. The
  // data pattern field is 1h for Per Lane ID and 0h otherwise.
  function automatic logic params_ok(logic [127:0] w, logic [1:0] pt);
    logic [63:0] d;
    d = w[127:64];
    return d[26:11] == (pt == LFSR ? 16'd4096 :
                        pt == PERLANEID ? 16'd2048 : 16'd1024) &&
           d[2:0] == (pt == PERLANEID ? 3'd1 : 3'd0) &&
           d[10] == 1'b0 && d[42:27] == '0 && d[58:43] == 16'd1;
  endfunction

  // The caller always picks one of the three patterns a test can run
  assume_d2c_pattern: assume property (
    txpt_patternType != 2'd0 && txew_patternType != 2'd0 &&
    rxpt_patternType != 2'd0 && rxew_patternType != 2'd0);

  // Each start req carries the parameters of the pattern the test then
  // sends or reads
  assert_d2c_txpt: assert property (
    txpt_sbLaneIo_tx_valid && is_start(txpt_sbLaneIo_tx_bits_data, 8'h01)
    |-> params_ok(txpt_sbLaneIo_tx_bits_data,
                  txpt_patternWriterIo_req_bits_patternType));
  assert_d2c_txew: assert property (
    txew_sbLaneIo_tx_valid && is_start(txew_sbLaneIo_tx_bits_data, 8'h05)
    |-> params_ok(txew_sbLaneIo_tx_bits_data,
                  txew_patternWriterIo_req_bits_patternType));
  assert_d2c_rxpt: assert property (
    rxpt_sbLaneIo_tx_valid && is_start(rxpt_sbLaneIo_tx_bits_data, 8'h07)
    |-> params_ok(rxpt_sbLaneIo_tx_bits_data,
                  rxpt_patternReaderIo_req_bits_patternType));
  assert_d2c_rxew: assert property (
    rxew_sbLaneIo_tx_valid && is_start(rxew_sbLaneIo_tx_bits_data, 8'h0A)
    |-> params_ok(rxew_sbLaneIo_tx_bits_data,
                  rxew_patternReaderIo_req_bits_patternType));

  // Each of the four requesters sends a start req for an LFSR test
  cover_d2c_txpt: cover property (
    txpt_sbLaneIo_tx_valid && is_start(txpt_sbLaneIo_tx_bits_data, 8'h01) &&
    txpt_patternWriterIo_req_bits_patternType == LFSR);
  cover_d2c_txew: cover property (
    txew_sbLaneIo_tx_valid && is_start(txew_sbLaneIo_tx_bits_data, 8'h05) &&
    txew_patternWriterIo_req_bits_patternType == LFSR);
  cover_d2c_rxpt: cover property (
    rxpt_sbLaneIo_tx_valid && is_start(rxpt_sbLaneIo_tx_bits_data, 8'h07) &&
    rxpt_patternReaderIo_req_bits_patternType == LFSR);
  cover_d2c_rxew: cover property (
    rxew_sbLaneIo_tx_valid && is_start(rxew_sbLaneIo_tx_bits_data, 8'h0A) &&
    rxew_patternReaderIo_req_bits_patternType == LFSR);

endmodule

bind D2CStartView D2CStart_checker u_checker (.*);

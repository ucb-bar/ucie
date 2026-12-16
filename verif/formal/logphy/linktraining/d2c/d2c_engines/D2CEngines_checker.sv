// Checks the hold windows each Data to Clock engine gives the tuner. Our
// Transmitter must keep one clock phase while the remote compares what it
// sends, and our Receiver must keep its settings while it compares. The
// windows come from the sideband messages each test exchanges.

module D2CEngines_checker (
  input logic clk,
  input logic rst,
  input logic rxewr_usingPatternWriter,
  input logic rxewr_patternWriterIo_req_valid,
  input logic rxewr_patternWriterIo_req_ready,
  input logic rxewr_patternWriterIo_resp_complete,
  input logic rxptr_usingPatternWriter,
  input logic rxptr_patternWriterIo_req_valid,
  input logic rxptr_patternWriterIo_req_ready,
  input logic rxptr_patternWriterIo_resp_complete,
  input logic txewr_usingPatternReader,
  input logic txptr_usingPatternReader,
  input logic rxew_usingPatternReader,
  input logic rxpt_usingPatternReader,
  input logic txew_usingPatternWriter,
  input logic txew_patternWriterIo_req_valid,
  input logic txew_patternWriterIo_req_ready,
  input logic txew_patternWriterIo_resp_complete,
  input logic txpt_usingPatternWriter,
  input logic txpt_patternWriterIo_req_valid,
  input logic txpt_patternWriterIo_req_ready,
  input logic txpt_patternWriterIo_resp_complete,
  input logic txptr_patternReaderIo_req_valid,
  input logic [1:0] txptr_patternReaderIo_req_bits_patternType,
  input logic txptr_patternReaderIo_req_bits_comparisonMode,
  input logic txptr_patternReaderIo_req_bits_doConsecutiveCount,
  input logic txptr_patternReaderIo_req_ready,
  input logic txptr_patternReaderIo_resp_valid,
  input logic txptr_patternReaderIo_resp_ready,
  input logic txptr_patternReaderIo_done,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_0,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_1,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_2,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_3,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_4,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_5,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_6,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_7,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_8,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_9,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_10,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_11,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_12,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_13,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_14,
  input logic txptr_patternReaderIo_resp_bits_perLaneStatusBits_15,
  input logic txptr_patternReaderIo_resp_bits_aggregateStatus,
  input logic txptr_patternReaderIo_verdictFinal,
  input logic txewr_patternReaderIo_req_valid,
  input logic [1:0] txewr_patternReaderIo_req_bits_patternType,
  input logic txewr_patternReaderIo_req_bits_comparisonMode,
  input logic txewr_patternReaderIo_req_bits_doConsecutiveCount,
  input logic txewr_patternReaderIo_req_ready,
  input logic txewr_patternReaderIo_resp_valid,
  input logic txewr_patternReaderIo_resp_ready,
  input logic txewr_patternReaderIo_done,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_0,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_1,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_2,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_3,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_4,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_5,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_6,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_7,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_8,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_9,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_10,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_11,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_12,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_13,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_14,
  input logic txewr_patternReaderIo_resp_bits_perLaneStatusBits_15,
  input logic txewr_patternReaderIo_resp_bits_aggregateStatus,
  input logic txewr_patternReaderIo_verdictFinal,
  input logic rxpt_patternReaderIo_req_valid,
  input logic [1:0] rxpt_patternReaderIo_req_bits_patternType,
  input logic rxpt_patternReaderIo_req_bits_comparisonMode,
  input logic rxpt_patternReaderIo_req_bits_doConsecutiveCount,
  input logic rxpt_patternReaderIo_req_ready,
  input logic rxpt_patternReaderIo_resp_valid,
  input logic rxpt_patternReaderIo_resp_ready,
  input logic rxpt_patternReaderIo_done,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_0,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_1,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_2,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_3,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_4,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_5,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_6,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_7,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_8,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_9,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_10,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_11,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_12,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_13,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_14,
  input logic rxpt_patternReaderIo_resp_bits_perLaneStatusBits_15,
  input logic rxpt_patternReaderIo_resp_bits_aggregateStatus,
  input logic rxpt_patternReaderIo_verdictFinal,
  input logic rxew_patternReaderIo_req_valid,
  input logic [1:0] rxew_patternReaderIo_req_bits_patternType,
  input logic rxew_patternReaderIo_req_bits_comparisonMode,
  input logic rxew_patternReaderIo_req_bits_doConsecutiveCount,
  input logic rxew_patternReaderIo_req_ready,
  input logic rxew_patternReaderIo_resp_valid,
  input logic rxew_patternReaderIo_resp_ready,
  input logic rxew_patternReaderIo_done,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_0,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_1,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_2,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_3,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_4,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_5,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_6,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_7,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_8,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_9,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_10,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_11,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_12,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_13,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_14,
  input logic rxew_patternReaderIo_resp_bits_perLaneStatusBits_15,
  input logic rxew_patternReaderIo_resp_bits_aggregateStatus,
  input logic rxew_patternReaderIo_verdictFinal,
  input logic txpt_start,
  input logic [1:0] txpt_patternType,
  input logic txpt_done,
  input logic txpt_txInitPtTestResults_valid,
  input logic txew_start,
  input logic [1:0] txew_patternType,
  input logic txew_done,
  input logic txew_txInitEyeWidthSweepResults_valid,
  input logic rxpt_start,
  input logic [1:0] rxpt_patternType,
  input logic rxpt_done,
  input logic rxpt_rxInitPtTestLocalResults_valid,
  input logic rxew_start,
  input logic [1:0] rxew_patternType,
  input logic rxew_done,
  input logic rxew_rxInitEyeWidthSweepResults_valid,
  input logic [1:0] txptr_patternType,
  input logic txptr_done,
  input logic [1:0] txewr_patternType,
  input logic txewr_done,
  input logic [1:0] rxptr_patternType,
  input logic rxptr_done,
  input logic [1:0] rxewr_patternType,
  input logic rxewr_done,
  input logic rxewr_rxEyeWidthSweepRemoteResults_valid,
  input logic txpt_sbLaneIo_tx_valid,
  input logic txpt_sbLaneIo_tx_ready,
  input logic [127:0] txpt_sbLaneIo_tx_bits_data,
  input logic txpt_sbLaneIo_rx_valid,
  input logic txpt_sbLaneIo_rx_ready,
  input logic [127:0] txpt_sbLaneIo_rx_bits_data,
  input logic txew_sbLaneIo_tx_valid,
  input logic txew_sbLaneIo_tx_ready,
  input logic [127:0] txew_sbLaneIo_tx_bits_data,
  input logic txew_sbLaneIo_rx_valid,
  input logic txew_sbLaneIo_rx_ready,
  input logic [127:0] txew_sbLaneIo_rx_bits_data,
  input logic rxpt_sbLaneIo_tx_valid,
  input logic rxpt_sbLaneIo_tx_ready,
  input logic [127:0] rxpt_sbLaneIo_tx_bits_data,
  input logic rxpt_sbLaneIo_rx_valid,
  input logic rxpt_sbLaneIo_rx_ready,
  input logic [127:0] rxpt_sbLaneIo_rx_bits_data,
  input logic rxew_sbLaneIo_tx_valid,
  input logic rxew_sbLaneIo_tx_ready,
  input logic [127:0] rxew_sbLaneIo_tx_bits_data,
  input logic rxew_sbLaneIo_rx_valid,
  input logic rxew_sbLaneIo_rx_ready,
  input logic [127:0] rxew_sbLaneIo_rx_bits_data,
  input logic txptr_sbLaneIo_tx_valid,
  input logic txptr_sbLaneIo_tx_ready,
  input logic [127:0] txptr_sbLaneIo_tx_bits_data,
  input logic txptr_sbLaneIo_rx_valid,
  input logic txptr_sbLaneIo_rx_ready,
  input logic [127:0] txptr_sbLaneIo_rx_bits_data,
  input logic txewr_sbLaneIo_tx_valid,
  input logic txewr_sbLaneIo_tx_ready,
  input logic [127:0] txewr_sbLaneIo_tx_bits_data,
  input logic txewr_sbLaneIo_rx_valid,
  input logic txewr_sbLaneIo_rx_ready,
  input logic [127:0] txewr_sbLaneIo_rx_bits_data,
  input logic rxptr_sbLaneIo_tx_valid,
  input logic rxptr_sbLaneIo_tx_ready,
  input logic [127:0] rxptr_sbLaneIo_tx_bits_data,
  input logic rxptr_sbLaneIo_rx_valid,
  input logic rxptr_sbLaneIo_rx_ready,
  input logic [127:0] rxptr_sbLaneIo_rx_bits_data,
  input logic rxewr_sbLaneIo_tx_valid,
  input logic rxewr_sbLaneIo_tx_ready,
  input logic [127:0] rxewr_sbLaneIo_tx_bits_data,
  input logic rxewr_sbLaneIo_rx_valid,
  input logic rxewr_sbLaneIo_rx_ready,
  input logic [127:0] rxewr_sbLaneIo_rx_bits_data,
  input logic txew_decision_valid,
  input logic txew_decision_ready,
  input logic rxewr_decision_valid,
  input logic rxewr_decision_ready,
  input logic txptr_start,
  input logic txewr_start,
  input logic rxptr_start,
  input logic rxewr_start,
  input logic rxptr_txClockPhase_req_valid,
  input logic [1:0] rxptr_txClockPhase_req_bits,
  input logic rxptr_txClockPhase_done,
  input logic txpt_txHold,
  input logic txew_txHold,
  input logic rxpt_rxHold,
  input logic rxew_rxHold,
  input logic txptr_rxHold,
  input logic txewr_rxHold,
  input logic rxptr_txHold,
  input logic rxewr_txHold,
  input logic [7:0] rxewr_localEyeEdges_left,
  input logic txpt_txInitPtTestResults_bits_0,
  input logic txpt_txInitPtTestResults_bits_1,
  input logic txpt_txInitPtTestResults_bits_2,
  input logic txpt_txInitPtTestResults_bits_3,
  input logic txpt_txInitPtTestResults_bits_4,
  input logic txpt_txInitPtTestResults_bits_5,
  input logic txpt_txInitPtTestResults_bits_6,
  input logic txpt_txInitPtTestResults_bits_7,
  input logic txpt_txInitPtTestResults_bits_8,
  input logic txpt_txInitPtTestResults_bits_9,
  input logic txpt_txInitPtTestResults_bits_10,
  input logic txpt_txInitPtTestResults_bits_11,
  input logic txpt_txInitPtTestResults_bits_12,
  input logic txpt_txInitPtTestResults_bits_13,
  input logic txpt_txInitPtTestResults_bits_14,
  input logic txpt_txInitPtTestResults_bits_15,
  input logic txew_txInitEyeWidthSweepResults_bits_0,
  input logic txew_txInitEyeWidthSweepResults_bits_1,
  input logic txew_txInitEyeWidthSweepResults_bits_2,
  input logic txew_txInitEyeWidthSweepResults_bits_3,
  input logic txew_txInitEyeWidthSweepResults_bits_4,
  input logic txew_txInitEyeWidthSweepResults_bits_5,
  input logic txew_txInitEyeWidthSweepResults_bits_6,
  input logic txew_txInitEyeWidthSweepResults_bits_7,
  input logic txew_txInitEyeWidthSweepResults_bits_8,
  input logic txew_txInitEyeWidthSweepResults_bits_9,
  input logic txew_txInitEyeWidthSweepResults_bits_10,
  input logic txew_txInitEyeWidthSweepResults_bits_11,
  input logic txew_txInitEyeWidthSweepResults_bits_12,
  input logic txew_txInitEyeWidthSweepResults_bits_13,
  input logic txew_txInitEyeWidthSweepResults_bits_14,
  input logic txew_txInitEyeWidthSweepResults_bits_15,
  input logic rxpt_rxInitPtTestLocalResults_bits_0,
  input logic rxpt_rxInitPtTestLocalResults_bits_1,
  input logic rxpt_rxInitPtTestLocalResults_bits_2,
  input logic rxpt_rxInitPtTestLocalResults_bits_3,
  input logic rxpt_rxInitPtTestLocalResults_bits_4,
  input logic rxpt_rxInitPtTestLocalResults_bits_5,
  input logic rxpt_rxInitPtTestLocalResults_bits_6,
  input logic rxpt_rxInitPtTestLocalResults_bits_7,
  input logic rxpt_rxInitPtTestLocalResults_bits_8,
  input logic rxpt_rxInitPtTestLocalResults_bits_9,
  input logic rxpt_rxInitPtTestLocalResults_bits_10,
  input logic rxpt_rxInitPtTestLocalResults_bits_11,
  input logic rxpt_rxInitPtTestLocalResults_bits_12,
  input logic rxpt_rxInitPtTestLocalResults_bits_13,
  input logic rxpt_rxInitPtTestLocalResults_bits_14,
  input logic rxpt_rxInitPtTestLocalResults_bits_15,
  input logic rxew_rxInitEyeWidthSweepResults_bits_0,
  input logic rxew_rxInitEyeWidthSweepResults_bits_1,
  input logic rxew_rxInitEyeWidthSweepResults_bits_2,
  input logic rxew_rxInitEyeWidthSweepResults_bits_3,
  input logic rxew_rxInitEyeWidthSweepResults_bits_4,
  input logic rxew_rxInitEyeWidthSweepResults_bits_5,
  input logic rxew_rxInitEyeWidthSweepResults_bits_6,
  input logic rxew_rxInitEyeWidthSweepResults_bits_7,
  input logic rxew_rxInitEyeWidthSweepResults_bits_8,
  input logic rxew_rxInitEyeWidthSweepResults_bits_9,
  input logic rxew_rxInitEyeWidthSweepResults_bits_10,
  input logic rxew_rxInitEyeWidthSweepResults_bits_11,
  input logic rxew_rxInitEyeWidthSweepResults_bits_12,
  input logic rxew_rxInitEyeWidthSweepResults_bits_13,
  input logic rxew_rxInitEyeWidthSweepResults_bits_14,
  input logic rxew_rxInitEyeWidthSweepResults_bits_15,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_0,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_1,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_2,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_3,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_4,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_5,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_6,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_7,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_8,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_9,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_10,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_11,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_12,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_13,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_14,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_15,
  input logic rxew_remoteEyeEdges_valid,
  input logic [7:0] rxew_remoteEyeEdges_bits_left,
  input logic [7:0] rxew_remoteEyeEdges_bits_right,
  input logic [15:0] txptr_patternReaderIo_req_bits_errorThreshold,
  input logic [15:0] txewr_patternReaderIo_req_bits_errorThreshold,
  input logic [15:0] rxpt_patternReaderIo_req_bits_errorThreshold,
  input logic [15:0] rxew_patternReaderIo_req_bits_errorThreshold,
  input logic [1:0] txpt_patternWriterIo_req_bits_patternType,
  input logic [1:0] txew_patternWriterIo_req_bits_patternType,
  input logic [1:0] rxptr_patternWriterIo_req_bits_patternType,
  input logic [1:0] rxewr_patternWriterIo_req_bits_patternType,
  input logic txew_decision_bits,
  input logic rxewr_decision_bits,
  input logic [7:0] rxewr_localEyeEdges_right
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // A message by MsgCode and MsgSubcode, with or without data
  function automatic logic is_msg(logic [127:0] w, logic [7:0] code,
                                  logic [7:0] sub);
    return (w[4:0] == 5'b10010 || w[4:0] == 5'b11011) &&
           w[21:14] == code && w[39:32] == sub;
  endfunction

  // A message this engine sends, offers or takes
  `define sent(e, c, s) (e``_sbLaneIo_tx_valid && e``_sbLaneIo_tx_ready && \
    is_msg(e``_sbLaneIo_tx_bits_data, c, s))
  `define offer(e, c, s) (e``_sbLaneIo_tx_valid && \
    is_msg(e``_sbLaneIo_tx_bits_data, c, s))
  `define rcvd(e, c, s) (e``_sbLaneIo_rx_valid && e``_sbLaneIo_rx_ready && \
    is_msg(e``_sbLaneIo_rx_bits_data, c, s))

  // Each engine against its host, the training state machine, as mbinit
  // and mbtrain prove it
  D2CHost_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1),
    .RES_BEFORE(1'b1)) u_host_txpt (
    .clk, .rst, .stop(1'b0), .start(txpt_start), .pattern(txpt_patternType),
    .done(txpt_done), .res_valid(txpt_txInitPtTestResults_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1),
    .RES_BEFORE(1'b1)) u_host_txew (
    .clk, .rst, .stop(1'b0), .start(txew_start), .pattern(txew_patternType),
    .done(txew_done), .res_valid(txew_txInitEyeWidthSweepResults_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1)) u_host_rxpt (
    .clk, .rst, .stop(1'b0), .start(rxpt_start), .pattern(rxpt_patternType),
    .done(rxpt_done), .res_valid(rxpt_rxInitPtTestLocalResults_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1)) u_host_rxew (
    .clk, .rst, .stop(1'b0), .start(rxew_start), .pattern(rxew_patternType),
    .done(rxew_done), .res_valid(rxew_rxInitEyeWidthSweepResults_valid));
  D2CHost_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b0),
    .RESPONDER(1'b1)) u_host_txptr (
    .clk, .rst, .stop(1'b0), .start(txptr_start), .pattern(txptr_patternType),
    .done(txptr_done), .res_valid(1'b0));
  D2CHost_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b0),
    .RESPONDER(1'b1)) u_host_txewr (
    .clk, .rst, .stop(1'b0), .start(txewr_start), .pattern(txewr_patternType),
    .done(txewr_done), .res_valid(1'b0));
  D2CHost_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b0),
    .RESPONDER(1'b1)) u_host_rxptr (
    .clk, .rst, .stop(1'b0), .start(rxptr_start), .pattern(rxptr_patternType),
    .done(rxptr_done), .res_valid(1'b0));
  D2CHost_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1),
    .RESPONDER(1'b1)) u_host_rxewr (
    .clk, .rst, .stop(1'b0), .start(rxewr_start), .pattern(rxewr_patternType),
    .done(rxewr_done), .res_valid(rxewr_rxEyeWidthSweepRemoteResults_valid));

  logic txew_dec_fire, rxewr_dec_fire;
  assign txew_dec_fire = txew_decision_valid && txew_decision_ready;
  assign rxewr_dec_fire = rxewr_decision_valid && rxewr_decision_ready;
  // Each requester gives its results once a test, the Tx eye sweep once a
  // step, and so does the responder to the remote's Rx eye sweep
  D2CStep_props #(.ENGINE_IS_DUT(1'b1)) u_step_txpt (
    .clk, .rst, .start(txpt_start), .done(txpt_done),
    .res_valid(txpt_txInitPtTestResults_valid), .dec_fire(1'b0),
    .dec_finish(1'b0));
  D2CStep_props #(.ENGINE_IS_DUT(1'b1), .HAS_DECISION(1'b1)) u_step_txew (
    .clk, .rst, .start(txew_start), .done(txew_done),
    .res_valid(txew_txInitEyeWidthSweepResults_valid),
    .dec_fire(txew_dec_fire), .dec_finish(txew_decision_bits));
  D2CStep_props #(.ENGINE_IS_DUT(1'b1)) u_step_rxpt (
    .clk, .rst, .start(rxpt_start), .done(rxpt_done),
    .res_valid(rxpt_rxInitPtTestLocalResults_valid), .dec_fire(1'b0),
    .dec_finish(1'b0));
  D2CStep_props #(.ENGINE_IS_DUT(1'b1)) u_step_rxew (
    .clk, .rst, .start(rxew_start), .done(rxew_done),
    .res_valid(rxew_rxInitEyeWidthSweepResults_valid), .dec_fire(1'b0),
    .dec_finish(1'b0));
  D2CStep_props #(.ENGINE_IS_DUT(1'b1), .RESPONDER(1'b1)) u_step_rxewr (
    .clk, .rst, .start(rxewr_start), .done(rxewr_done),
    .res_valid(rxewr_rxEyeWidthSweepRemoteResults_valid),
    .dec_fire(rxewr_dec_fire), .dec_finish(rxewr_decision_bits));

  // The Rx point test responder's phase request, up until the tuner is done
  logic phase_pending;
  assign phase_pending = rxptr_txClockPhase_req_valid;

  // Our Tx point test holds one phase from its start req to its End resp
  D2CHold_props #(.HAS_GAP(0), .HAS_PHASE(0)) u_txpt (
    .clk, .rst,
    .need_open(`sent(txpt, 8'h85, 8'h01)),
    .need_close(`rcvd(txpt, 8'h8A, 8'h04)),
    .abandon(1'b0),
    .test_open(`offer(txpt, 8'h85, 8'h01)),
    .test_close(`rcvd(txpt, 8'h8A, 8'h04)),
    .gap_open(1'b0), .gap_close(1'b0),
    .phase_pending(1'b0),
    .hold(txpt_txHold));

  // Our Tx eye sweep holds each step from its req to its results and
  // frees the phase until the next step is decided
  D2CHold_props #(.HAS_GAP(1), .HAS_PHASE(0)) u_txew (
    .clk, .rst,
    .need_open(`sent(txew, 8'h85, 8'h05) || `sent(txew, 8'h85, 8'h02)),
    .need_close(`rcvd(txew, 8'h8A, 8'h03)),
    .abandon(1'b0),
    .test_open(`offer(txew, 8'h85, 8'h05)),
    .test_close(`rcvd(txew, 8'h8A, 8'h06)),
    .gap_open(`rcvd(txew, 8'h8A, 8'h03)), .gap_close(txew_dec_fire),
    .phase_pending(1'b0),
    .hold(txew_txHold));

  // Our Rx point test holds our Receiver from its start req to its End resp
  D2CHold_props #(.HAS_GAP(0), .HAS_PHASE(0)) u_rxpt (
    .clk, .rst,
    .need_open(`sent(rxpt, 8'h85, 8'h07)),
    .need_close(`rcvd(rxpt, 8'h8A, 8'h09)),
    .abandon(1'b0),
    .test_open(`offer(rxpt, 8'h85, 8'h07)),
    .test_close(`rcvd(rxpt, 8'h8A, 8'h09)),
    .gap_open(1'b0), .gap_close(1'b0),
    .phase_pending(1'b0),
    .hold(rxpt_rxHold));

  // Our Rx eye sweep holds our Receiver across every step, since the
  // remote sweeps its own clock
  D2CHold_props #(.HAS_GAP(0), .HAS_PHASE(0)) u_rxew (
    .clk, .rst,
    .need_open(`sent(rxew, 8'h85, 8'h0A)),
    .need_close(`rcvd(rxew, 8'h8A, 8'h0D)),
    .abandon(1'b0),
    .test_open(`offer(rxew, 8'h85, 8'h0A)),
    .test_close(`rcvd(rxew, 8'h8A, 8'h0D)),
    .gap_open(1'b0), .gap_close(1'b0),
    .phase_pending(1'b0),
    .hold(rxew_rxHold));

  // A responder's caller drops start as the substate ends, after the remote's
  // last test, or on the way to TRAINERROR, which abandons the test. So a
  // responder's window closes then too.

  // The remote's Tx point test holds our Receiver from our start resp to
  // our End resp
  D2CHold_props #(.HAS_GAP(0), .HAS_PHASE(0)) u_txptr (
    .clk, .rst,
    .need_open(`sent(txptr, 8'h8A, 8'h01)),
    .need_close(`sent(txptr, 8'h8A, 8'h04)),
    .abandon(!txptr_start),
    .test_open(`rcvd(txptr, 8'h85, 8'h01)),
    .test_close(`sent(txptr, 8'h8A, 8'h04)),
    .gap_open(1'b0), .gap_close(1'b0),
    .phase_pending(1'b0),
    .hold(txptr_rxHold));

  // The remote's Tx eye sweep holds our Receiver across every step
  D2CHold_props #(.HAS_GAP(0), .HAS_PHASE(0)) u_txewr (
    .clk, .rst,
    .need_open(`sent(txewr, 8'h8A, 8'h05)),
    .need_close(`sent(txewr, 8'h8A, 8'h06)),
    .abandon(!txewr_start),
    .test_open(`rcvd(txewr, 8'h85, 8'h05)),
    .test_close(`sent(txewr, 8'h8A, 8'h06)),
    .gap_open(1'b0), .gap_close(1'b0),
    .phase_pending(1'b0),
    .hold(txewr_rxHold));

  // The remote's Rx point test holds our Transmitter at the phase it asked
  // for, from our start resp until it ends the test
  D2CHold_props #(.HAS_GAP(0), .HAS_PHASE(1)) u_rxptr (
    .clk, .rst,
    .need_open(`sent(rxptr, 8'h8A, 8'h07)),
    .need_close(`rcvd(rxptr, 8'h85, 8'h09)),
    .abandon(!rxptr_start),
    .test_open(`rcvd(rxptr, 8'h85, 8'h07)),
    .test_close(`sent(rxptr, 8'h8A, 8'h09)),
    .gap_open(1'b0), .gap_close(1'b0),
    .phase_pending(phase_pending),
    .hold(rxptr_txHold));

  // The Rx sweep responder reports our Transmitter's edges as the tuner
  // gives them, Right in data [15:8] and Left in [7:0], with MsgInfo and
  // the other data bits reserved
  assert_rxewr_edges: assert property (
    `offer(rxewr, 8'h81, 8'h0C) |->
      rxewr_sbLaneIo_tx_bits_data[4:0] == 5'b11011 &&
      rxewr_sbLaneIo_tx_bits_data[55:40] == '0 &&
      rxewr_sbLaneIo_tx_bits_data[127:64] ==
        {48'h0, rxewr_localEyeEdges_right, rxewr_localEyeEdges_left});
  cover_rxewr_edges: cover property (
    `sent(rxewr, 8'h81, 8'h0C) && rxewr_localEyeEdges_left != '0);

  // The remote's Rx eye sweep holds our Transmitter through each step and
  // frees our clock phase until the next step is decided
  D2CHold_props #(.HAS_GAP(1), .HAS_PHASE(0)) u_rxewr (
    .clk, .rst,
    .need_open(`sent(rxewr, 8'h8A, 8'h0A) || `sent(rxewr, 8'h85, 8'h02)),
    .need_close(`rcvd(rxewr, 8'h8A, 8'h0B)),
    .abandon(!rxewr_start),
    .test_open(`rcvd(rxewr, 8'h85, 8'h0A)),
    .test_close(`sent(rxewr, 8'h8A, 8'h0D)),
    .gap_open(`rcvd(rxewr, 8'h8A, 8'h0B)), .gap_close(rxewr_dec_fire),
    .phase_pending(1'b0),
    .hold(rxewr_txHold));

  // A start req with a reserved clock phase still gets its start resp, at
  // the phase our Transmitter already has
  logic [2:0] resv_wait;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) resv_wait <= '0;
    else if (`offer(rxptr, 8'h8A, 8'h07) || !rxptr_start) resv_wait <= '0;
    else if (`rcvd(rxptr, 8'h85, 8'h07) &&
             rxptr_sbLaneIo_rx_bits_data[73:70] > 4'd2) resv_wait <= 3'd1;
    else if (resv_wait != '0 && resv_wait != 3'd7)
      resv_wait <= resv_wait + 3'd1;
  end
  assert_rxptr_reserved_phase: assert property (resv_wait < 3'd5);
  cover_rxptr_reserved_phase: cover property (
    resv_wait != '0 ##1 `offer(rxptr, 8'h8A, 8'h07));

  // TxClockPhase codes, in the order of the Clock Phase field
  localparam logic [1:0] PH_LEFT = 2'd1, PH_RIGHT = 2'd2;

  logic [3:0] asked_code;
  assign asked_code = rxptr_sbLaneIo_rx_bits_data[73:70];

  // The tuner is asked for the phase the start req names
  assert_rxptr_phase_asked: assert property (
    `rcvd(rxptr, 8'h85, 8'h07) && asked_code <= 4'd2 |=>
      rxptr_txClockPhase_req_valid &&
      rxptr_txClockPhase_req_bits == $past(asked_code[1:0]));

  // A request stays up, unchanged, until the tuner is done or the test is
  // abandoned
  assert_rxptr_phase_held: assert property (
    rxptr_txClockPhase_req_valid && !rxptr_txClockPhase_done &&
      rxptr_start |=>
      rxptr_txClockPhase_req_valid && $stable(rxptr_txClockPhase_req_bits));
  assert_rxptr_phase_drop: assert property (
    rxptr_txClockPhase_req_valid && rxptr_txClockPhase_done |=>
      !rxptr_txClockPhase_req_valid);

  // The start resp says our Transmitter is set up, so it waits for done
  logic phase_ok;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) phase_ok <= 1'b0;
    else if (`rcvd(rxptr, 8'h85, 8'h07)) phase_ok <= asked_code > 4'd2;
    else if (rxptr_txClockPhase_req_valid && rxptr_txClockPhase_done)
      phase_ok <= 1'b1;
  end
  assert_rxptr_resp_after_phase: assert property (
    `offer(rxptr, 8'h8A, 8'h07) |-> phase_ok);

  // No resp goes out while the tuner is still moving the phase
  assert_rxptr_end_after_phase: assert property (
    `offer(rxptr, 8'h8A, 8'h09) |-> !rxptr_txClockPhase_req_valid);

  cover_rxptr_phase_left: cover property (
    rxptr_txClockPhase_req_valid && rxptr_txClockPhase_req_bits == PH_LEFT
    ##[1:$] `offer(rxptr, 8'h8A, 8'h07));
  cover_rxptr_phase_right: cover property (
    rxptr_txClockPhase_req_valid && rxptr_txClockPhase_req_bits == PH_RIGHT
    ##[1:$] `offer(rxptr, 8'h8A, 8'h07));

  `undef sent
  `undef offer
  `undef rcvd

  // ==========================================================================
  // Quiet between tests
  // ==========================================================================
  // An engine neither offers nor claims a message unless started or in a
  // test, so the LTSM sees none outside MBINIT and MBTRAIN once their tests
  // are over. A responder's test is the one the remote began.
  D2CQuiet_props #(.ENGINE_IS_DUT(1'b1)) u_quiet_txpt (
    .clk, .rst, .start(txpt_start), .done(txpt_done), .remote_test(1'b0),
    .tx_valid(txpt_sbLaneIo_tx_valid), .rx_ready(txpt_sbLaneIo_rx_ready),
    .using_pattern(txpt_usingPatternWriter));
  D2CQuiet_props #(.ENGINE_IS_DUT(1'b1)) u_quiet_txew (
    .clk, .rst, .start(txew_start), .done(txew_done), .remote_test(1'b0),
    .tx_valid(txew_sbLaneIo_tx_valid), .rx_ready(txew_sbLaneIo_rx_ready),
    .using_pattern(txew_usingPatternWriter));
  D2CQuiet_props #(.ENGINE_IS_DUT(1'b1)) u_quiet_rxpt (
    .clk, .rst, .start(rxpt_start), .done(rxpt_done), .remote_test(1'b0),
    .tx_valid(rxpt_sbLaneIo_tx_valid), .rx_ready(rxpt_sbLaneIo_rx_ready),
    .using_pattern(rxpt_usingPatternReader));
  D2CQuiet_props #(.ENGINE_IS_DUT(1'b1)) u_quiet_rxew (
    .clk, .rst, .start(rxew_start), .done(rxew_done), .remote_test(1'b0),
    .tx_valid(rxew_sbLaneIo_tx_valid), .rx_ready(rxew_sbLaneIo_rx_ready),
    .using_pattern(rxew_usingPatternReader));
  D2CQuiet_props #(.ENGINE_IS_DUT(1'b1), .RESPONDER(1'b1)) u_quiet_txptr (
    .clk, .rst, .start(txptr_start), .done(txptr_done),
    .remote_test(u_txptr.test_q), .tx_valid(txptr_sbLaneIo_tx_valid),
    .rx_ready(txptr_sbLaneIo_rx_ready),
    .using_pattern(txptr_usingPatternReader));
  D2CQuiet_props #(.ENGINE_IS_DUT(1'b1), .RESPONDER(1'b1)) u_quiet_txewr (
    .clk, .rst, .start(txewr_start), .done(txewr_done),
    .remote_test(u_txewr.test_q), .tx_valid(txewr_sbLaneIo_tx_valid),
    .rx_ready(txewr_sbLaneIo_rx_ready),
    .using_pattern(txewr_usingPatternReader));
  D2CQuiet_props #(.ENGINE_IS_DUT(1'b1), .RESPONDER(1'b1)) u_quiet_rxptr (
    .clk, .rst, .start(rxptr_start), .done(rxptr_done),
    .remote_test(u_rxptr.test_q), .tx_valid(rxptr_sbLaneIo_tx_valid),
    .rx_ready(rxptr_sbLaneIo_rx_ready),
    .using_pattern(rxptr_usingPatternWriter));
  D2CQuiet_props #(.ENGINE_IS_DUT(1'b1), .RESPONDER(1'b1)) u_quiet_rxewr (
    .clk, .rst, .start(rxewr_start), .done(rxewr_done),
    .remote_test(u_rxewr.test_q), .tx_valid(rxewr_sbLaneIo_tx_valid),
    .rx_ready(rxewr_sbLaneIo_rx_ready),
    .using_pattern(rxewr_usingPatternWriter));

  // Each engine takes only its test's messages, and only in that test, so
  // with the remote running one test of a kind at a time the LTSM's
  // clients never share a packet
  `define CLAIM(e, t, r) D2CClaim_props #(.ENGINE_IS_DUT(1'b1), .TEST(t), \
    .REQUESTER(r)) u_claim_``e (.clk, .rst, .start(e``_start), \
    .done(e``_done), .rx_valid(e``_sbLaneIo_rx_valid), \
    .rx_data(e``_sbLaneIo_rx_bits_data), .rx_ready(e``_sbLaneIo_rx_ready));
  `CLAIM(txpt, 0, 1'b1)
  `CLAIM(txew, 1, 1'b1)
  `CLAIM(rxpt, 2, 1'b1)
  `CLAIM(rxew, 3, 1'b1)
  `CLAIM(txptr, 0, 1'b0)
  `CLAIM(txewr, 1, 1'b0)
  `CLAIM(rxptr, 2, 1'b0)
  `CLAIM(rxewr, 3, 1'b0)
  `undef CLAIM

  // ==========================================================================
  // Pattern reader requests
  // ==========================================================================
  // The kinds of window the four reader clients ask for, which the reader
  // assumes
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b1)) u_txptr_pr (
    .clk, .rst, .req_valid(txptr_patternReaderIo_req_valid),
    .req_type(txptr_patternReaderIo_req_bits_patternType),
    .req_aggregate(txptr_patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(txptr_patternReaderIo_req_bits_doConsecutiveCount));
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b1)) u_txewr_pr (
    .clk, .rst, .req_valid(txewr_patternReaderIo_req_valid),
    .req_type(txewr_patternReaderIo_req_bits_patternType),
    .req_aggregate(txewr_patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(txewr_patternReaderIo_req_bits_doConsecutiveCount));
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b1)) u_rxpt_pr (
    .clk, .rst, .req_valid(rxpt_patternReaderIo_req_valid),
    .req_type(rxpt_patternReaderIo_req_bits_patternType),
    .req_aggregate(rxpt_patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(rxpt_patternReaderIo_req_bits_doConsecutiveCount));
  PatternReaderRequest_props #(.CLIENT_IS_DUT(1'b1)) u_rxew_pr (
    .clk, .rst, .req_valid(rxew_patternReaderIo_req_valid),
    .req_type(rxew_patternReaderIo_req_bits_patternType),
    .req_aggregate(rxew_patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(rxew_patternReaderIo_req_bits_doConsecutiveCount));
  // The writer crossing's host, as pattern_writer_cross proves it, and
  // each writer engine holding the writer from its request to its
  // complete, which link_training_sm assumes
  PatternWriterHost_props #(.HOST_IS_DUT(1'b0)) u_txpt_pwh (
    .clk, .rst, .req_valid(txpt_patternWriterIo_req_valid),
    .req_ready(txpt_patternWriterIo_req_ready),
    .complete(txpt_patternWriterIo_resp_complete));
  PatternWriterClient_props #(.CLIENT_IS_DUT(1'b1)) u_txpt_pwc (
    .clk, .rst, .using_writer(txpt_usingPatternWriter),
    .req_valid(txpt_patternWriterIo_req_valid),
    .req_ready(txpt_patternWriterIo_req_ready),
    .complete(txpt_patternWriterIo_resp_complete));
  PatternWriterHost_props #(.HOST_IS_DUT(1'b0)) u_txew_pwh (
    .clk, .rst, .req_valid(txew_patternWriterIo_req_valid),
    .req_ready(txew_patternWriterIo_req_ready),
    .complete(txew_patternWriterIo_resp_complete));
  PatternWriterClient_props #(.CLIENT_IS_DUT(1'b1)) u_txew_pwc (
    .clk, .rst, .using_writer(txew_usingPatternWriter),
    .req_valid(txew_patternWriterIo_req_valid),
    .req_ready(txew_patternWriterIo_req_ready),
    .complete(txew_patternWriterIo_resp_complete));
  PatternWriterHost_props #(.HOST_IS_DUT(1'b0)) u_rxptr_pwh (
    .clk, .rst, .req_valid(rxptr_patternWriterIo_req_valid),
    .req_ready(rxptr_patternWriterIo_req_ready),
    .complete(rxptr_patternWriterIo_resp_complete));
  PatternWriterClient_props #(.CLIENT_IS_DUT(1'b1)) u_rxptr_pwc (
    .clk, .rst, .using_writer(rxptr_usingPatternWriter),
    .req_valid(rxptr_patternWriterIo_req_valid),
    .req_ready(rxptr_patternWriterIo_req_ready),
    .complete(rxptr_patternWriterIo_resp_complete));
  PatternWriterHost_props #(.HOST_IS_DUT(1'b0)) u_rxewr_pwh (
    .clk, .rst, .req_valid(rxewr_patternWriterIo_req_valid),
    .req_ready(rxewr_patternWriterIo_req_ready),
    .complete(rxewr_patternWriterIo_resp_complete));
  PatternWriterClient_props #(.CLIENT_IS_DUT(1'b1)) u_rxewr_pwc (
    .clk, .rst, .using_writer(rxewr_usingPatternWriter),
    .req_valid(rxewr_patternWriterIo_req_valid),
    .req_ready(rxewr_patternWriterIo_req_ready),
    .complete(rxewr_patternWriterIo_resp_complete));
  // The reader crossing's host, as pattern_reader_cross proves it. The
  // engines are reset with the LTSM, so the host sees no LTSM reset here.
  PatternReaderHost_props #(.HOST_IS_DUT(1'b0), .N_LANES(16)) u_txptr_prh (
    .clk, .rst, .ltsm_in_reset(1'b0),
    .req_valid(txptr_patternReaderIo_req_valid),
    .req_ready(txptr_patternReaderIo_req_ready),
    .done(txptr_patternReaderIo_done),
    .resp_valid(txptr_patternReaderIo_resp_valid),
    .resp_ready(txptr_patternReaderIo_resp_ready),
    .resp_lanes({
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_15,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_14,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_13,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_12,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_11,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_10,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_9,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_8,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_7,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_6,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_5,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_4,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_3,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_2,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_1,
      txptr_patternReaderIo_resp_bits_perLaneStatusBits_0}),
    .resp_aggregate(txptr_patternReaderIo_resp_bits_aggregateStatus),
    .verdict_final(txptr_patternReaderIo_verdictFinal));
  PatternReaderHost_props #(.HOST_IS_DUT(1'b0), .N_LANES(16)) u_txewr_prh (
    .clk, .rst, .ltsm_in_reset(1'b0),
    .req_valid(txewr_patternReaderIo_req_valid),
    .req_ready(txewr_patternReaderIo_req_ready),
    .done(txewr_patternReaderIo_done),
    .resp_valid(txewr_patternReaderIo_resp_valid),
    .resp_ready(txewr_patternReaderIo_resp_ready),
    .resp_lanes({
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_15,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_14,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_13,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_12,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_11,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_10,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_9,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_8,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_7,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_6,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_5,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_4,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_3,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_2,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_1,
      txewr_patternReaderIo_resp_bits_perLaneStatusBits_0}),
    .resp_aggregate(txewr_patternReaderIo_resp_bits_aggregateStatus),
    .verdict_final(txewr_patternReaderIo_verdictFinal));
  PatternReaderHost_props #(.HOST_IS_DUT(1'b0), .N_LANES(16)) u_rxpt_prh (
    .clk, .rst, .ltsm_in_reset(1'b0),
    .req_valid(rxpt_patternReaderIo_req_valid),
    .req_ready(rxpt_patternReaderIo_req_ready),
    .done(rxpt_patternReaderIo_done),
    .resp_valid(rxpt_patternReaderIo_resp_valid),
    .resp_ready(rxpt_patternReaderIo_resp_ready),
    .resp_lanes({
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_15,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_14,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_13,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_12,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_11,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_10,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_9,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_8,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_7,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_6,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_5,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_4,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_3,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_2,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_1,
      rxpt_patternReaderIo_resp_bits_perLaneStatusBits_0}),
    .resp_aggregate(rxpt_patternReaderIo_resp_bits_aggregateStatus),
    .verdict_final(rxpt_patternReaderIo_verdictFinal));
  PatternReaderHost_props #(.HOST_IS_DUT(1'b0), .N_LANES(16)) u_rxew_prh (
    .clk, .rst, .ltsm_in_reset(1'b0),
    .req_valid(rxew_patternReaderIo_req_valid),
    .req_ready(rxew_patternReaderIo_req_ready),
    .done(rxew_patternReaderIo_done),
    .resp_valid(rxew_patternReaderIo_resp_valid),
    .resp_ready(rxew_patternReaderIo_resp_ready),
    .resp_lanes({
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_15,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_14,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_13,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_12,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_11,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_10,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_9,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_8,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_7,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_6,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_5,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_4,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_3,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_2,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_1,
      rxew_patternReaderIo_resp_bits_perLaneStatusBits_0}),
    .resp_aggregate(rxew_patternReaderIo_resp_bits_aggregateStatus),
    .verdict_final(rxew_patternReaderIo_verdictFinal));
  // Each holds the reader from its request to its response, which
  // link_training_sm assumes
  PatternReaderClient_props #(.CLIENT_IS_DUT(1'b1)) u_txptr_prc (
    .clk, .rst, .using_reader(txptr_usingPatternReader),
    .req_valid(txptr_patternReaderIo_req_valid),
    .req_ready(txptr_patternReaderIo_req_ready),
    .resp_valid(txptr_patternReaderIo_resp_valid),
    .resp_ready(txptr_patternReaderIo_resp_ready));
  PatternReaderClient_props #(.CLIENT_IS_DUT(1'b1)) u_txewr_prc (
    .clk, .rst, .using_reader(txewr_usingPatternReader),
    .req_valid(txewr_patternReaderIo_req_valid),
    .req_ready(txewr_patternReaderIo_req_ready),
    .resp_valid(txewr_patternReaderIo_resp_valid),
    .resp_ready(txewr_patternReaderIo_resp_ready));
  PatternReaderClient_props #(.CLIENT_IS_DUT(1'b1)) u_rxpt_prc (
    .clk, .rst, .using_reader(rxpt_usingPatternReader),
    .req_valid(rxpt_patternReaderIo_req_valid),
    .req_ready(rxpt_patternReaderIo_req_ready),
    .resp_valid(rxpt_patternReaderIo_resp_valid),
    .resp_ready(rxpt_patternReaderIo_resp_ready));
  PatternReaderClient_props #(.CLIENT_IS_DUT(1'b1)) u_rxew_prc (
    .clk, .rst, .using_reader(rxew_usingPatternReader),
    .req_valid(rxew_patternReaderIo_req_valid),
    .req_ready(rxew_patternReaderIo_req_ready),
    .resp_valid(rxew_patternReaderIo_resp_valid),
    .resp_ready(rxew_patternReaderIo_resp_ready));

  // ==========================================================================
  // Message order
  // ==========================================================================
  `define L16(p) {p``15, p``14, p``13, p``12, p``11, p``10, p``9, p``8, \
    p``7, p``6, p``5, p``4, p``3, p``2, p``1, p``0}
  `define SB(e) .tx_valid(e``_sbLaneIo_tx_valid), \
    .tx_ready(e``_sbLaneIo_tx_ready), .tx_data(e``_sbLaneIo_tx_bits_data), \
    .rx_valid(e``_sbLaneIo_rx_valid), .rx_ready(e``_sbLaneIo_rx_ready), \
    .rx_data(e``_sbLaneIo_rx_bits_data)
  `define PW(e) .pw_req_valid(e``_patternWriterIo_req_valid), \
    .pw_req_ready(e``_patternWriterIo_req_ready), \
    .pw_complete(e``_patternWriterIo_resp_complete), \
    .pr_req_valid(1'b0), .pr_req_ready(1'b0), .pr_done(1'b0), \
    .pr_resp_valid(1'b0), .pr_resp_ready(1'b0), .pr_final(1'b0)
  `define PR(e) .pw_req_valid(1'b0), .pw_req_ready(1'b0), \
    .pw_complete(1'b0), \
    .pr_req_valid(e``_patternReaderIo_req_valid), \
    .pr_req_ready(e``_patternReaderIo_req_ready), \
    .pr_done(e``_patternReaderIo_done), \
    .pr_resp_valid(e``_patternReaderIo_resp_valid), \
    .pr_resp_ready(e``_patternReaderIo_resp_ready), \
    .pr_final(e``_patternReaderIo_verdictFinal)
  `define NODEC .dec_valid(1'b0), .dec_ready(1'b0), .dec_bits(1'b0)

  // Each engine keeps the step order of its test, sends its pattern or compares
  // in the step the spec gives it, and a sweep follows the tuner's decision
  D2CSeq_props #(.TEST(0), .REQUESTER(1'b1)) u_seq_txpt (
    .clk, .rst, .start(txpt_start), .done(txpt_done), `SB(txpt), `PW(txpt),
    `NODEC);
  D2CSeq_props #(.TEST(1), .REQUESTER(1'b1), .HAS_DECISION(1'b1)) u_seq_txew (
    .clk, .rst, .start(txew_start), .done(txew_done), `SB(txew), `PW(txew),
    .dec_valid(txew_decision_valid), .dec_ready(txew_decision_ready),
    .dec_bits(txew_decision_bits));
  D2CSeq_props #(.TEST(2), .REQUESTER(1'b1)) u_seq_rxpt (
    .clk, .rst, .start(rxpt_start), .done(rxpt_done), `SB(rxpt), `PR(rxpt),
    `NODEC);
  D2CSeq_props #(.TEST(3), .REQUESTER(1'b1)) u_seq_rxew (
    .clk, .rst, .start(rxew_start), .done(rxew_done), `SB(rxew), `PR(rxew),
    `NODEC);
  D2CSeq_props #(.TEST(0), .REQUESTER(1'b0)) u_seq_txptr (
    .clk, .rst, .start(txptr_start), .done(txptr_done), `SB(txptr),
    `PR(txptr), `NODEC);
  D2CSeq_props #(.TEST(1), .REQUESTER(1'b0)) u_seq_txewr (
    .clk, .rst, .start(txewr_start), .done(txewr_done), `SB(txewr),
    `PR(txewr), `NODEC);
  D2CSeq_props #(.TEST(2), .REQUESTER(1'b0)) u_seq_rxptr (
    .clk, .rst, .start(rxptr_start), .done(rxptr_done), `SB(rxptr),
    `PW(rxptr), `NODEC);
  D2CSeq_props #(.TEST(3), .REQUESTER(1'b0), .HAS_DECISION(1'b1)) u_seq_rxewr (
    .clk, .rst, .start(rxewr_start), .done(rxewr_done), `SB(rxewr),
    `PW(rxewr), .dec_valid(rxewr_decision_valid),
    .dec_ready(rxewr_decision_ready), .dec_bits(rxewr_decision_bits));

  `undef SB
  `undef PW
  `undef PR
  `undef NODEC

  // ==========================================================================
  // Setup and results
  // ==========================================================================
  localparam logic [1:0] VALTRAIN = 2'd1;

  // A message an engine sends or takes, by MsgCode and MsgSubcode
  `define sent(e, c, s) (e``_sbLaneIo_tx_valid && e``_sbLaneIo_tx_ready && \
    is_msg(e``_sbLaneIo_tx_bits_data, c, s))
  `define offer(e, c, s) (e``_sbLaneIo_tx_valid && \
    is_msg(e``_sbLaneIo_tx_bits_data, c, s))
  `define rcvd(e, c, s) (e``_sbLaneIo_rx_valid && e``_sbLaneIo_rx_ready && \
    is_msg(e``_sbLaneIo_rx_bits_data, c, s))

  // A results resp as a standard package lays it out. A VALTRAIN test compares
  // only Valid, so the data Lanes pass.
  function automatic logic res_msg_ok(logic [127:0] w, logic [1:0] pat,
                                      logic [15:0] lanes, logic cum);
    return w[127:80] == '0 && w[55:46] == '0 && w[43:40] == '0 &&
           w[79:64] == (pat == VALTRAIN ? 16'hFFFF : lanes) &&
           w[45] == (pat == VALTRAIN ? lanes[0] : 1'b1) && w[44] == cum;
  endfunction

  // Results as the host reads them. In aggregate mode bit 0 is the
  // cumulative result and in a VALTRAIN test the Valid Lane's, with the
  // other bits unused. Otherwise the bits are per Lane.
  function automatic logic host_res_ok(logic [15:0] got, logic agg,
                                       logic [1:0] pat, logic [15:0] lanes,
                                       logic cum, logic vld);
    if (agg) return got[0] == cum;
    if (pat == VALTRAIN) return got[0] == vld;
    return got == lanes;
  endfunction

  // A requester's pattern, from the rise of start that begins its test
  logic [1:0] txpt_pat, txew_pat, rxpt_pat, rxew_pat;
  logic [1:0] txpt_pat_now, txew_pat_now, rxpt_pat_now, rxew_pat_now;
  assign txpt_pat_now = u_seq_txpt.busy ? txpt_pat : txpt_patternType;
  assign txew_pat_now = u_seq_txew.busy ? txew_pat : txew_patternType;
  assign rxpt_pat_now = u_seq_rxpt.busy ? rxpt_pat : rxpt_patternType;
  assign rxew_pat_now = u_seq_rxew.busy ? rxew_pat : rxew_patternType;
  always_ff @(posedge clk) begin
    txpt_pat <= txpt_pat_now;
    txew_pat <= txew_pat_now;
    rxpt_pat <= rxpt_pat_now;
    rxew_pat <= rxew_pat_now;
  end

  // A responder's pattern, from the remote's start req, as its host may
  // drop start and change it once the test runs
  logic [1:0] txptr_pat, txewr_pat, rxptr_pat, rxewr_pat;
  logic [1:0] txptr_pat_now, txewr_pat_now, rxptr_pat_now, rxewr_pat_now;
  assign txptr_pat_now =
    `rcvd(txptr, 8'h85, 8'h01) ? txptr_patternType : txptr_pat;
  assign txewr_pat_now =
    `rcvd(txewr, 8'h85, 8'h05) ? txewr_patternType : txewr_pat;
  assign rxptr_pat_now =
    `rcvd(rxptr, 8'h85, 8'h07) ? rxptr_patternType : rxptr_pat;
  assign rxewr_pat_now =
    `rcvd(rxewr, 8'h85, 8'h0A) ? rxewr_patternType : rxewr_pat;
  always_ff @(posedge clk) begin
    txptr_pat <= txptr_pat_now;
    txewr_pat <= txewr_pat_now;
    rxptr_pat <= rxptr_pat_now;
    rxewr_pat <= rxewr_pat_now;
  end

  // The remote ends a substate only after its last test, so its host
  // raises start in a remote test only for that test's pattern. Owed to
  // the two-die run.
  assume_d2c_resp_pattern_txptr: assume property (
    txptr_start && u_seq_txptr.step != 0 |-> txptr_patternType == txptr_pat);
  assume_d2c_resp_pattern_txewr: assume property (
    txewr_start && u_seq_txewr.step != 0 |-> txewr_patternType == txewr_pat);
  assume_d2c_resp_pattern_rxptr: assume property (
    rxptr_start && u_seq_rxptr.step != 0 |-> rxptr_patternType == rxptr_pat);
  assume_d2c_resp_pattern_rxewr: assume property (
    rxewr_start && u_seq_rxewr.step != 0 |-> rxewr_patternType == rxewr_pat);

  // The Rx Compare Setup a start req carries, MsgInfo the error threshold
  // and data bit 59 the comparison mode, kept from the start req of the
  // test
  logic [15:0] txptr_thr, txewr_thr, rxpt_thr, rxew_thr;
  logic txptr_agg, txewr_agg, rxpt_agg, rxew_agg, txpt_agg, txew_agg;
  logic rxewr_agg;
  always_ff @(posedge clk) begin
    if (`rcvd(txptr, 8'h85, 8'h01)) begin
      txptr_thr <= txptr_sbLaneIo_rx_bits_data[55:40];
      txptr_agg <= txptr_sbLaneIo_rx_bits_data[123];
    end
    if (`rcvd(txewr, 8'h85, 8'h05)) begin
      txewr_thr <= txewr_sbLaneIo_rx_bits_data[55:40];
      txewr_agg <= txewr_sbLaneIo_rx_bits_data[123];
    end
    if (`rcvd(rxewr, 8'h85, 8'h0A))
      rxewr_agg <= rxewr_sbLaneIo_rx_bits_data[123];
    if (`sent(rxpt, 8'h85, 8'h07)) begin
      rxpt_thr <= rxpt_sbLaneIo_tx_bits_data[55:40];
      rxpt_agg <= rxpt_sbLaneIo_tx_bits_data[123];
    end
    if (`sent(rxew, 8'h85, 8'h0A)) begin
      rxew_thr <= rxew_sbLaneIo_tx_bits_data[55:40];
      rxew_agg <= rxew_sbLaneIo_tx_bits_data[123];
    end
    if (`sent(txpt, 8'h85, 8'h01)) txpt_agg <= txpt_sbLaneIo_tx_bits_data[123];
    if (`sent(txew, 8'h85, 8'h05)) txew_agg <= txew_sbLaneIo_tx_bits_data[123];
  end

  // Each Receiver compares with the setup its test's start req carries and the
  // pattern the test runs
  assert_d2c_setup_txptr: assert property (
    txptr_patternReaderIo_req_valid |->
      txptr_patternReaderIo_req_bits_errorThreshold == txptr_thr &&
      txptr_patternReaderIo_req_bits_comparisonMode == txptr_agg &&
      txptr_patternReaderIo_req_bits_patternType == txptr_pat_now);
  assert_d2c_setup_txewr: assert property (
    txewr_patternReaderIo_req_valid |->
      txewr_patternReaderIo_req_bits_errorThreshold == txewr_thr &&
      txewr_patternReaderIo_req_bits_comparisonMode == txewr_agg &&
      txewr_patternReaderIo_req_bits_patternType == txewr_pat_now);
  assert_d2c_setup_rxpt: assert property (
    rxpt_patternReaderIo_req_valid |->
      rxpt_patternReaderIo_req_bits_errorThreshold == rxpt_thr &&
      rxpt_patternReaderIo_req_bits_comparisonMode == rxpt_agg &&
      rxpt_patternReaderIo_req_bits_patternType == rxpt_pat_now);
  assert_d2c_setup_rxew: assert property (
    rxew_patternReaderIo_req_valid |->
      rxew_patternReaderIo_req_bits_errorThreshold == rxew_thr &&
      rxew_patternReaderIo_req_bits_comparisonMode == rxew_agg &&
      rxew_patternReaderIo_req_bits_patternType == rxew_pat_now);
  // and each Transmitter sends the pattern its test runs
  assert_d2c_pattern_txpt: assert property (
    txpt_patternWriterIo_req_valid |->
      txpt_patternWriterIo_req_bits_patternType == txpt_pat_now);
  assert_d2c_pattern_txew: assert property (
    txew_patternWriterIo_req_valid |->
      txew_patternWriterIo_req_bits_patternType == txew_pat_now);
  assert_d2c_pattern_rxptr: assert property (
    rxptr_patternWriterIo_req_valid |->
      rxptr_patternWriterIo_req_bits_patternType == rxptr_pat_now);
  assert_d2c_pattern_rxewr: assert property (
    rxewr_patternWriterIo_req_valid |->
      rxewr_patternWriterIo_req_bits_patternType == rxewr_pat_now);

  // The verdict each reader gives, as it holds until the next request
  logic [15:0] txewr_lanes, rxpt_lanes, rxew_lanes;
  assign txewr_lanes = `L16(txewr_patternReaderIo_resp_bits_perLaneStatusBits_);
  assign rxpt_lanes = `L16(rxpt_patternReaderIo_resp_bits_perLaneStatusBits_);
  assign rxew_lanes = `L16(rxew_patternReaderIo_resp_bits_perLaneStatusBits_);

  // The two sweep responders' results resps carry the reader's verdict like the
  // point test's, without its Receiver width mask
  assert_d2c_result_txewr: assert property (
    `offer(txewr, 8'h8A, 8'h03) |->
      res_msg_ok(txewr_sbLaneIo_tx_bits_data, txewr_pat_now,
                 txewr_lanes, txewr_patternReaderIo_resp_bits_aggregateStatus));
  assert_d2c_result_rxew: assert property (
    `offer(rxew, 8'h8A, 8'h0B) |->
      res_msg_ok(rxew_sbLaneIo_tx_bits_data, rxew_pat_now, rxew_lanes,
                 rxew_patternReaderIo_resp_bits_aggregateStatus));
  cover_d2c_result_txewr_valtrain: cover property (
    `sent(txewr, 8'h8A, 8'h03) && txewr_pat_now == VALTRAIN);
  cover_d2c_result_rxew_fail: cover property (
    `sent(rxew, 8'h8A, 8'h0B) && rxew_sbLaneIo_tx_bits_data[79:64] != '1);

  // The last results resp each requester took, and the edges of the last
  // sweep done
  logic [127:0] txpt_res, txew_res, rxewr_res;
  logic [15:0] edges;
  logic edges_seen;
  always_ff @(posedge clk) begin
    if (`rcvd(txpt, 8'h8A, 8'h03)) txpt_res <= txpt_sbLaneIo_rx_bits_data;
    if (`rcvd(txew, 8'h8A, 8'h03)) txew_res <= txew_sbLaneIo_rx_bits_data;
    if (`rcvd(rxewr, 8'h8A, 8'h0B)) rxewr_res <= rxewr_sbLaneIo_rx_bits_data;
    if (`rcvd(rxew, 8'h81, 8'h0C)) edges <= rxew_sbLaneIo_rx_bits_data[79:64];
  end
  always_ff @(posedge clk or posedge rst)
    if (rst) edges_seen <= 1'b0;
    else if (`rcvd(rxew, 8'h81, 8'h0C)) edges_seen <= 1'b1;

  // The host gets the results the remote sent, in the test's mode
  assert_d2c_host_txpt: assert property (
    txpt_txInitPtTestResults_valid |->
      host_res_ok(`L16(txpt_txInitPtTestResults_bits_), txpt_agg, txpt_pat,
        txpt_res[79:64], txpt_res[44], txpt_res[45]));
  assert_d2c_host_txew: assert property (
    txew_txInitEyeWidthSweepResults_valid |->
      host_res_ok(`L16(txew_txInitEyeWidthSweepResults_bits_), txew_agg,
        txew_pat, txew_res[79:64], txew_res[44], txew_res[45]));
  assert_d2c_host_rxewr: assert property (
    rxewr_rxEyeWidthSweepRemoteResults_valid |->
      host_res_ok(`L16(rxewr_rxEyeWidthSweepRemoteResults_bits_), rxewr_agg,
        rxewr_pat_now, rxewr_res[79:64], rxewr_res[44], rxewr_res[45]));
  // and its own Receiver's verdict in the Rx tests
  assert_d2c_host_rxpt: assert property (
    rxpt_rxInitPtTestLocalResults_valid |->
      host_res_ok(`L16(rxpt_rxInitPtTestLocalResults_bits_), rxpt_agg,
        rxpt_pat, rxpt_lanes, rxpt_patternReaderIo_resp_bits_aggregateStatus,
        rxpt_lanes[0]));
  // A sweep's local results pass a Lane that passed at any step, as the
  // remote sweeps its clock for the passing range
  logic [15:0] rxew_acc, rxew_step_res;
  assign rxew_step_res =
    rxew_agg ? {15'b0, rxew_patternReaderIo_resp_bits_aggregateStatus} :
    rxew_pat == VALTRAIN ? {15'b0, rxew_lanes[0]} : rxew_lanes;
  always_ff @(posedge clk)
    if (`sent(rxew, 8'h85, 8'h0A)) rxew_acc <= '0;
    else if (`sent(rxew, 8'h8A, 8'h0B)) rxew_acc <= rxew_acc | rxew_step_res;
  assert_d2c_host_rxew: assert property (
    rxew_rxInitEyeWidthSweepResults_valid |->
      host_res_ok(`L16(rxew_rxInitEyeWidthSweepResults_bits_), rxew_agg,
        rxew_pat, rxew_acc, rxew_acc[0], rxew_acc[0]));
  // The remote's edges for our Receiver are the ones its sweep done sent
  logic [15:0] edges_now;
  assign edges_now = `rcvd(rxew, 8'h81, 8'h0C) ?
    rxew_sbLaneIo_rx_bits_data[79:64] : edges;
  assert_d2c_host_edges: assert property (
    rxew_remoteEyeEdges_valid |->
      (edges_seen || `rcvd(rxew, 8'h81, 8'h0C)) &&
      rxew_remoteEyeEdges_bits_right == edges_now[15:8] &&
      rxew_remoteEyeEdges_bits_left == edges_now[7:0]);
  cover_d2c_host_edges: cover property (
    rxew_remoteEyeEdges_valid && rxew_remoteEyeEdges_bits_left != '0);
  cover_d2c_host_txpt_valtrain: cover property (
    txpt_txInitPtTestResults_valid && txpt_pat == VALTRAIN && !txpt_agg);
  cover_d2c_host_rxpt_agg: cover property (
    rxpt_rxInitPtTestLocalResults_valid && rxpt_agg);

  // The tuner answers a phase request
  assume_d2c_phase_live: assume property (
    rxptr_txClockPhase_req_valid |->
      s_eventually (rxptr_txClockPhase_done || !rxptr_txClockPhase_req_valid));

  `undef sent
  `undef offer
  `undef rcvd
  `undef L16

endmodule

bind D2CEnginesView D2CEngines_checker u_checker (.*);

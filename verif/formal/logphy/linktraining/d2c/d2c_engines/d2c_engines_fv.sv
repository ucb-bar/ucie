// Checks the hold windows that each Data to Clock engine gives the tuner. The
// local Transmitter keeps one clock phase while the remote die compares, and
// the local Receiver keeps its settings while it compares.

module d2c_engines_fv
  import verif_cfg_pkg::*;
(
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
  input logic txptr_patternReaderIo_req_bits_burstMode,
  input logic [15:0] txptr_patternReaderIo_req_bits_patternUi,
  input logic [15:0] txptr_patternReaderIo_req_bits_iterationCount,
  input logic [2:0] txptr_patternReaderIo_req_bits_idleUi,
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
  input logic txptr_patternReaderIo_resp_bits_validStatus,
  input logic [15:0] txptr_rxLaneMask,
  input logic txptr_detectIterations,
  input logic [15:0] txewr_rxLaneMask,
  input logic [15:0] rxew_rxLaneMask,
  input logic txptr_patternReaderIo_verdictFinal,
  input logic txewr_patternReaderIo_req_valid,
  input logic [1:0] txewr_patternReaderIo_req_bits_patternType,
  input logic txewr_patternReaderIo_req_bits_comparisonMode,
  input logic txewr_patternReaderIo_req_bits_doConsecutiveCount,
  input logic txewr_patternReaderIo_req_bits_burstMode,
  input logic [15:0] txewr_patternReaderIo_req_bits_patternUi,
  input logic [15:0] txewr_patternReaderIo_req_bits_iterationCount,
  input logic [2:0] txewr_patternReaderIo_req_bits_idleUi,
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
  input logic txewr_patternReaderIo_resp_bits_validStatus,
  input logic txewr_patternReaderIo_verdictFinal,
  input logic rxpt_patternReaderIo_req_valid,
  input logic [1:0] rxpt_patternReaderIo_req_bits_patternType,
  input logic rxpt_patternReaderIo_req_bits_comparisonMode,
  input logic rxpt_patternReaderIo_req_bits_doConsecutiveCount,
  input logic rxpt_patternReaderIo_req_bits_burstMode,
  input logic [15:0] rxpt_patternReaderIo_req_bits_patternUi,
  input logic [15:0] rxpt_patternReaderIo_req_bits_iterationCount,
  input logic [2:0] rxpt_patternReaderIo_req_bits_idleUi,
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
  input logic rxpt_patternReaderIo_resp_bits_validStatus,
  input logic rxpt_patternReaderIo_verdictFinal,
  input logic rxew_patternReaderIo_req_valid,
  input logic [1:0] rxew_patternReaderIo_req_bits_patternType,
  input logic rxew_patternReaderIo_req_bits_comparisonMode,
  input logic rxew_patternReaderIo_req_bits_doConsecutiveCount,
  input logic rxew_patternReaderIo_req_bits_burstMode,
  input logic [15:0] rxew_patternReaderIo_req_bits_patternUi,
  input logic [15:0] rxew_patternReaderIo_req_bits_iterationCount,
  input logic [2:0] rxew_patternReaderIo_req_bits_idleUi,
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
  input logic rxew_patternReaderIo_resp_bits_validStatus,
  input logic rxew_patternReaderIo_verdictFinal,
  input logic txpt_start,
  input logic [3:0] txpt_linkTrainingParameters_clockPhase,
  input logic [2:0] txpt_linkTrainingParameters_dataPattern,
  input logic [2:0] txpt_linkTrainingParameters_validPattern,
  input logic txpt_linkTrainingParameters_patternMode,
  input logic [15:0] txpt_linkTrainingParameters_iterationCount,
  input logic [15:0] txpt_linkTrainingParameters_idleCount,
  input logic [15:0] txpt_linkTrainingParameters_burstCount,
  input logic [15:0] txpt_linkTrainingParameters_maxErrorThreshold,
  input logic txpt_linkTrainingParameters_comparisonMode,
  input logic [3:0] txew_linkTrainingParameters_clockPhase,
  input logic [2:0] txew_linkTrainingParameters_dataPattern,
  input logic [2:0] txew_linkTrainingParameters_validPattern,
  input logic txew_linkTrainingParameters_patternMode,
  input logic [15:0] txew_linkTrainingParameters_iterationCount,
  input logic [15:0] txew_linkTrainingParameters_idleCount,
  input logic [15:0] txew_linkTrainingParameters_burstCount,
  input logic [15:0] txew_linkTrainingParameters_maxErrorThreshold,
  input logic txew_linkTrainingParameters_comparisonMode,
  input logic [3:0] rxpt_linkTrainingParameters_clockPhase,
  input logic [2:0] rxpt_linkTrainingParameters_dataPattern,
  input logic [2:0] rxpt_linkTrainingParameters_validPattern,
  input logic rxpt_linkTrainingParameters_patternMode,
  input logic [15:0] rxpt_linkTrainingParameters_iterationCount,
  input logic [15:0] rxpt_linkTrainingParameters_idleCount,
  input logic [15:0] rxpt_linkTrainingParameters_burstCount,
  input logic [15:0] rxpt_linkTrainingParameters_maxErrorThreshold,
  input logic rxpt_linkTrainingParameters_comparisonMode,
  input logic [3:0] rxew_linkTrainingParameters_clockPhase,
  input logic [2:0] rxew_linkTrainingParameters_dataPattern,
  input logic [2:0] rxew_linkTrainingParameters_validPattern,
  input logic rxew_linkTrainingParameters_patternMode,
  input logic [15:0] rxew_linkTrainingParameters_iterationCount,
  input logic [15:0] rxew_linkTrainingParameters_idleCount,
  input logic [15:0] rxew_linkTrainingParameters_burstCount,
  input logic [15:0] rxew_linkTrainingParameters_maxErrorThreshold,
  input logic rxew_linkTrainingParameters_comparisonMode,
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
  input logic txpt_txInitPtTestResults_bits_lanes_0,
  input logic txpt_txInitPtTestResults_bits_lanes_1,
  input logic txpt_txInitPtTestResults_bits_lanes_2,
  input logic txpt_txInitPtTestResults_bits_lanes_3,
  input logic txpt_txInitPtTestResults_bits_lanes_4,
  input logic txpt_txInitPtTestResults_bits_lanes_5,
  input logic txpt_txInitPtTestResults_bits_lanes_6,
  input logic txpt_txInitPtTestResults_bits_lanes_7,
  input logic txpt_txInitPtTestResults_bits_lanes_8,
  input logic txpt_txInitPtTestResults_bits_lanes_9,
  input logic txpt_txInitPtTestResults_bits_lanes_10,
  input logic txpt_txInitPtTestResults_bits_lanes_11,
  input logic txpt_txInitPtTestResults_bits_lanes_12,
  input logic txpt_txInitPtTestResults_bits_lanes_13,
  input logic txpt_txInitPtTestResults_bits_lanes_14,
  input logic txpt_txInitPtTestResults_bits_lanes_15,
  input logic txpt_txInitPtTestResults_bits_cumulative_valid,
  input logic txpt_txInitPtTestResults_bits_cumulative_bits,
  input logic txpt_txInitPtTestResults_bits_validPass,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_0,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_1,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_2,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_3,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_4,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_5,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_6,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_7,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_8,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_9,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_10,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_11,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_12,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_13,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_14,
  input logic txew_txInitEyeWidthSweepResults_bits_lanes_15,
  input logic txew_txInitEyeWidthSweepResults_bits_cumulative_valid,
  input logic txew_txInitEyeWidthSweepResults_bits_cumulative_bits,
  input logic txew_txInitEyeWidthSweepResults_bits_validPass,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_0,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_1,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_2,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_3,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_4,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_5,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_6,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_7,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_8,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_9,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_10,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_11,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_12,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_13,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_14,
  input logic rxpt_rxInitPtTestLocalResults_bits_lanes_15,
  input logic rxpt_rxInitPtTestLocalResults_bits_cumulative_valid,
  input logic rxpt_rxInitPtTestLocalResults_bits_cumulative_bits,
  input logic rxpt_rxInitPtTestLocalResults_bits_validPass,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_0,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_1,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_2,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_3,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_4,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_5,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_6,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_7,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_8,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_9,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_10,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_11,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_12,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_13,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_14,
  input logic rxew_rxInitEyeWidthSweepResults_bits_lanes_15,
  input logic rxew_rxInitEyeWidthSweepResults_bits_cumulative_valid,
  input logic rxew_rxInitEyeWidthSweepResults_bits_cumulative_bits,
  input logic rxew_rxInitEyeWidthSweepResults_bits_validPass,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_0,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_1,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_2,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_3,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_4,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_5,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_6,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_7,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_8,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_9,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_10,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_11,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_12,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_13,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_14,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_15,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_cumulative_valid,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_cumulative_bits,
  input logic rxewr_rxEyeWidthSweepRemoteResults_bits_validPass,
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
  input logic txpt_patternWriterIo_req_bits_mode_burstMode,
  input logic [15:0] txpt_patternWriterIo_req_bits_mode_burstCount,
  input logic [15:0] txpt_patternWriterIo_req_bits_mode_idleCount,
  input logic [15:0] txpt_patternWriterIo_req_bits_mode_iterationCount,
  input logic txew_patternWriterIo_req_bits_mode_burstMode,
  input logic [15:0] txew_patternWriterIo_req_bits_mode_burstCount,
  input logic [15:0] txew_patternWriterIo_req_bits_mode_idleCount,
  input logic [15:0] txew_patternWriterIo_req_bits_mode_iterationCount,
  input logic rxptr_patternWriterIo_req_bits_mode_burstMode,
  input logic [15:0] rxptr_patternWriterIo_req_bits_mode_burstCount,
  input logic [15:0] rxptr_patternWriterIo_req_bits_mode_idleCount,
  input logic [15:0] rxptr_patternWriterIo_req_bits_mode_iterationCount,
  input logic rxewr_patternWriterIo_req_bits_mode_burstMode,
  input logic [15:0] rxewr_patternWriterIo_req_bits_mode_burstCount,
  input logic [15:0] rxewr_patternWriterIo_req_bits_mode_idleCount,
  input logic [15:0] rxewr_patternWriterIo_req_bits_mode_iterationCount,
  input logic txew_decision_bits,
  input logic rxewr_decision_bits,
  input logic [7:0] rxewr_localEyeEdges_right
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Matches a message by MsgCode and MsgSubcode, with or without data
  function automatic logic is_msg(
      logic [127:0] packet_bits, logic [7:0] code, logic [7:0] msg_subcode);
    return (packet_bits[4:0] == 5'b10010 || packet_bits[4:0] == 5'b11011) &&
           packet_bits[21:14] == code && packet_bits[39:32] == msg_subcode;
  endfunction

  // Message that an engine sends, offers or accepts
  `define D2C_SENT(engine_prefix, c, s) (engine_prefix``_sbLaneIo_tx_valid && \
      engine_prefix``_sbLaneIo_tx_ready && \
    is_msg(engine_prefix``_sbLaneIo_tx_bits_data, c, s))
  `define D2C_OFFERED(engine_prefix, c, s) \
    (engine_prefix``_sbLaneIo_tx_valid && \
    is_msg(engine_prefix``_sbLaneIo_tx_bits_data, c, s))
  `define D2C_RECEIVED(engine_prefix, c, s) \
    (engine_prefix``_sbLaneIo_rx_valid && \
      engine_prefix``_sbLaneIo_rx_ready && \
    is_msg(engine_prefix``_sbLaneIo_rx_bits_data, c, s))

  // Host of each engine, which is the training state machine, as mbinit and
  // mbtrain prove it
  d2c_host_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1),
    .RESULTS_BEFORE_DONE(1'b1)) u_host_txpt (
    .clk, .rst, .stop(1'b0), .start(txpt_start), .pattern(txpt_patternType),
    .done(txpt_done), .results_valid(txpt_txInitPtTestResults_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1),
    .RESULTS_BEFORE_DONE(1'b1)) u_host_txew (
    .clk, .rst, .stop(1'b0), .start(txew_start), .pattern(txew_patternType),
    .done(txew_done), .results_valid(txew_txInitEyeWidthSweepResults_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1)) u_host_rxpt (
    .clk, .rst, .stop(1'b0), .start(rxpt_start), .pattern(rxpt_patternType),
    .done(rxpt_done), .results_valid(rxpt_rxInitPtTestLocalResults_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1)) u_host_rxew (
    .clk, .rst, .stop(1'b0), .start(rxew_start), .pattern(rxew_patternType),
    .done(rxew_done), .results_valid(rxew_rxInitEyeWidthSweepResults_valid));
  d2c_host_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b0),
    .IS_RESPONDER(1'b1), .MAY_ABANDON_TEST(1'b1)) u_host_txptr (
    .clk, .rst, .stop(1'b0), .start(txptr_start), .pattern(txptr_patternType),
    .done(txptr_done), .results_valid(1'b0));
  d2c_host_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b0),
    .IS_RESPONDER(1'b1)) u_host_txewr (
    .clk, .rst, .stop(1'b0), .start(txewr_start), .pattern(txewr_patternType),
    .done(txewr_done), .results_valid(1'b0));
  d2c_host_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b0),
    .IS_RESPONDER(1'b1)) u_host_rxptr (
    .clk, .rst, .stop(1'b0), .start(rxptr_start), .pattern(rxptr_patternType),
    .done(rxptr_done), .results_valid(1'b0));
  d2c_host_props #(.HOST_IS_DUT(1'b0), .HAS_RESULTS(1'b1),
    .IS_RESPONDER(1'b1)) u_host_rxewr (
    .clk, .rst, .stop(1'b0), .start(rxewr_start), .pattern(rxewr_patternType),
    .done(rxewr_done),
        .results_valid(rxewr_rxEyeWidthSweepRemoteResults_valid));

  logic txew_decision_accepted, rxewr_decision_accepted;
  assign txew_decision_accepted = txew_decision_valid && txew_decision_ready;
  assign rxewr_decision_accepted = rxewr_decision_valid && rxewr_decision_ready;

  // Each requester gives its results once per test, and the Tx eye sweep once
  // per step, as does the responder to the remote Rx eye sweep
  d2c_step_props #(.ENGINE_IS_DUT(1'b1)) u_step_txpt (
    .clk, .rst, .start(txpt_start), .done(txpt_done),
    .results_valid(txpt_txInitPtTestResults_valid),
        .sweep_decision_accepted(1'b0),
    .sweep_decision_is_finish(1'b0));
  d2c_step_props #(.ENGINE_IS_DUT(1'b1), .HAS_DECISION(1'b1)) u_step_txew (
    .clk, .rst, .start(txew_start), .done(txew_done),
    .results_valid(txew_txInitEyeWidthSweepResults_valid),
    .sweep_decision_accepted(txew_decision_accepted),
        .sweep_decision_is_finish(txew_decision_bits));
  d2c_step_props #(.ENGINE_IS_DUT(1'b1)) u_step_rxpt (
    .clk, .rst, .start(rxpt_start), .done(rxpt_done),
    .results_valid(rxpt_rxInitPtTestLocalResults_valid),
        .sweep_decision_accepted(1'b0),
    .sweep_decision_is_finish(1'b0));
  d2c_step_props #(.ENGINE_IS_DUT(1'b1)) u_step_rxew (
    .clk, .rst, .start(rxew_start), .done(rxew_done),
    .results_valid(rxew_rxInitEyeWidthSweepResults_valid),
        .sweep_decision_accepted(1'b0),
    .sweep_decision_is_finish(1'b0));
  d2c_step_props #(.ENGINE_IS_DUT(1'b1), .IS_RESPONDER(1'b1)) u_step_rxewr (
    .clk, .rst, .start(rxewr_start), .done(rxewr_done),
    .results_valid(rxewr_rxEyeWidthSweepRemoteResults_valid),
    .sweep_decision_accepted(rxewr_decision_accepted),
        .sweep_decision_is_finish(rxewr_decision_bits));

  // Phase request of the Rx point test responder, held until the tuner is
  // done
  logic phase_pending;
  assign phase_pending = rxptr_txClockPhase_req_valid;

  // Local Tx point test holds one phase from its start req to its End resp
  d2c_hold_props #(.HAS_SWEEP_GAP(0), .HAS_PHASE_REQUEST(0)) u_txpt (
    .clk, .rst,
    .hold_required_start(`D2C_SENT(txpt, 8'h85, 8'h01)),
    .hold_required_end(`D2C_RECEIVED(txpt, 8'h8A, 8'h04)),
    .test_abandoned(1'b0),
    .test_start(`D2C_OFFERED(txpt, 8'h85, 8'h01)),
    .test_end(`D2C_RECEIVED(txpt, 8'h8A, 8'h04)),
    .sweep_gap_start(1'b0), .sweep_gap_end(1'b0),
    .phase_pending(1'b0),
    .hold(txpt_txHold));

  // Local Tx eye sweep holds each step from its req to its results, and
  // releases the phase until the next step is decided
  d2c_hold_props #(.HAS_SWEEP_GAP(1), .HAS_PHASE_REQUEST(0)) u_txew (
    .clk, .rst,
    .hold_required_start(`D2C_SENT(txew, 8'h85, 8'h05) ||
        `D2C_SENT(txew, 8'h85, 8'h02)),
    .hold_required_end(`D2C_RECEIVED(txew, 8'h8A, 8'h03)),
    .test_abandoned(1'b0),
    .test_start(`D2C_OFFERED(txew, 8'h85, 8'h05)),
    .test_end(`D2C_RECEIVED(txew, 8'h8A, 8'h06)),
    .sweep_gap_start(`D2C_RECEIVED(txew, 8'h8A, 8'h03)),
        .sweep_gap_end(txew_decision_accepted),
    .phase_pending(1'b0),
    .hold(txew_txHold));

  // Local Rx point test holds the local Receiver from its start req to its
  // End resp
  d2c_hold_props #(.HAS_SWEEP_GAP(0), .HAS_PHASE_REQUEST(0)) u_rxpt (
    .clk, .rst,
    .hold_required_start(`D2C_SENT(rxpt, 8'h85, 8'h07)),
    .hold_required_end(`D2C_RECEIVED(rxpt, 8'h8A, 8'h09)),
    .test_abandoned(1'b0),
    .test_start(`D2C_OFFERED(rxpt, 8'h85, 8'h07)),
    .test_end(`D2C_RECEIVED(rxpt, 8'h8A, 8'h09)),
    .sweep_gap_start(1'b0), .sweep_gap_end(1'b0),
    .phase_pending(1'b0),
    .hold(rxpt_rxHold));

  // Local Rx eye sweep holds the local Receiver across every step, because
  // the remote die sweeps its own clock
  d2c_hold_props #(.HAS_SWEEP_GAP(0), .HAS_PHASE_REQUEST(0)) u_rxew (
    .clk, .rst,
    .hold_required_start(`D2C_SENT(rxew, 8'h85, 8'h0A)),
    .hold_required_end(`D2C_RECEIVED(rxew, 8'h8A, 8'h0D)),
    .test_abandoned(1'b0),
    .test_start(`D2C_OFFERED(rxew, 8'h85, 8'h0A)),
    .test_end(`D2C_RECEIVED(rxew, 8'h8A, 8'h0D)),
    .sweep_gap_start(1'b0), .sweep_gap_end(1'b0),
    .phase_pending(1'b0),
    .hold(rxew_rxHold));

  // Host of a responder deasserts start when the sub-state ends, after the
  // last remote test, or when training leaves for TRAINERROR, which abandons
  // the test. The window of a responder therefore also closes then.

  // Remote Tx point test holds the local Receiver from the local start resp
  // to the local End resp
  d2c_hold_props #(.HAS_SWEEP_GAP(0), .HAS_PHASE_REQUEST(0),
      .MAY_ABANDON_TEST(1)) u_txptr (
    .clk, .rst,
    .hold_required_start(`D2C_SENT(txptr, 8'h8A, 8'h01)),
    .hold_required_end(`D2C_SENT(txptr, 8'h8A, 8'h04)),
    .test_abandoned(!txptr_start),
    .test_start(`D2C_RECEIVED(txptr, 8'h85, 8'h01)),
    .test_end(`D2C_SENT(txptr, 8'h8A, 8'h04)),
    .sweep_gap_start(1'b0), .sweep_gap_end(1'b0),
    .phase_pending(1'b0),
    .hold(txptr_rxHold));

  // Remote Tx eye sweep holds the local Receiver across every step
  d2c_hold_props #(.HAS_SWEEP_GAP(0), .HAS_PHASE_REQUEST(0)) u_txewr (
    .clk, .rst,
    .hold_required_start(`D2C_SENT(txewr, 8'h8A, 8'h05)),
    .hold_required_end(`D2C_SENT(txewr, 8'h8A, 8'h06)),
    .test_abandoned(!txewr_start),
    .test_start(`D2C_RECEIVED(txewr, 8'h85, 8'h05)),
    .test_end(`D2C_SENT(txewr, 8'h8A, 8'h06)),
    .sweep_gap_start(1'b0), .sweep_gap_end(1'b0),
    .phase_pending(1'b0),
    .hold(txewr_rxHold));

  // Remote Rx point test holds the local Transmitter at the requested
  // phase, from the local start resp until the remote die ends the test
  d2c_hold_props #(.HAS_SWEEP_GAP(0), .HAS_PHASE_REQUEST(1)) u_rxptr (
    .clk, .rst,
    .hold_required_start(`D2C_SENT(rxptr, 8'h8A, 8'h07)),
    .hold_required_end(`D2C_RECEIVED(rxptr, 8'h85, 8'h09)),
    .test_abandoned(!rxptr_start),
    .test_start(`D2C_RECEIVED(rxptr, 8'h85, 8'h07)),
    .test_end(`D2C_SENT(rxptr, 8'h8A, 8'h09)),
    .sweep_gap_start(1'b0), .sweep_gap_end(1'b0),
    .phase_pending(phase_pending),
    .hold(rxptr_txHold));

  // Rx sweep responder reports the edges of the local Transmitter as the
  // tuner gives them, Right in data [15:8] and Left in [7:0], with MsgInfo and
  // the other data bits reserved
  assert_d2c_rxewr_tuner_edges_reported: assert property (
      `D2C_OFFERED(rxewr, 8'h81, 8'h0C) |->
        rxewr_sbLaneIo_tx_bits_data[4:0] == 5'b11011 &&
        rxewr_sbLaneIo_tx_bits_data[55:40] == '0 &&
        rxewr_sbLaneIo_tx_bits_data[127:64] ==
          {48'h0, rxewr_localEyeEdges_right, rxewr_localEyeEdges_left}
  );

  cover_d2c_rxewr_left_edge_nonzero: cover property (
      `D2C_SENT(rxewr, 8'h81, 8'h0C) && rxewr_localEyeEdges_left != '0
  );

  // Remote Rx eye sweep holds the local Transmitter through each step and
  // releases the local clock phase until the next step is decided
  d2c_hold_props #(.HAS_SWEEP_GAP(1), .HAS_PHASE_REQUEST(0)) u_rxewr (
    .clk, .rst,
    .hold_required_start(`D2C_SENT(rxewr, 8'h8A, 8'h0A) ||
        `D2C_SENT(rxewr, 8'h85, 8'h02)),
    .hold_required_end(`D2C_RECEIVED(rxewr, 8'h8A, 8'h0B)),
    .test_abandoned(!rxewr_start),
    .test_start(`D2C_RECEIVED(rxewr, 8'h85, 8'h0A)),
    .test_end(`D2C_SENT(rxewr, 8'h8A, 8'h0D)),
    .sweep_gap_start(`D2C_RECEIVED(rxewr, 8'h8A, 8'h0B)),
        .sweep_gap_end(rxewr_decision_accepted),
    .phase_pending(1'b0),
    .hold(rxewr_txHold));

  // TxClockPhase codes, in the order of the Clock Phase field
  localparam logic [1:0] PHASE_CENTER = 2'd0, PHASE_LEFT = 2'd1,
      PHASE_RIGHT = 2'd2;

  logic [3:0] requested_phase_code;
  assign requested_phase_code = rxptr_sbLaneIo_rx_bits_data[73:70];

  assert_d2c_rxptr_requested_phase_given_to_tuner: assert property (
      `D2C_RECEIVED(rxptr, 8'h85, 8'h07) && requested_phase_code <= 4'd2 |=>
        rxptr_txClockPhase_req_valid &&
        rxptr_txClockPhase_req_bits == $past(requested_phase_code[1:0])
  );

  // Undefined code selects no phase, so the test runs at the eye center, and
  // the start resp is still sent once the local Transmitter is set up
  assert_d2c_rxptr_reserved_phase_is_center: assert property (
      `D2C_RECEIVED(rxptr, 8'h85, 8'h07) && requested_phase_code > 4'd2 |=>
        rxptr_txClockPhase_req_valid &&
            rxptr_txClockPhase_req_bits == PHASE_CENTER
  );
  logic reserved_code_seen;
  logic [2:0] cycles_since_reserved_phase_set;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      reserved_code_seen <= 1'b0;
      cycles_since_reserved_phase_set <= '0;
    end else if (!rxptr_start || `D2C_OFFERED(rxptr, 8'h8A, 8'h07)) begin
      reserved_code_seen <= 1'b0;
      cycles_since_reserved_phase_set <= '0;
    end else if (`D2C_RECEIVED(rxptr, 8'h85, 8'h07)) begin
      reserved_code_seen <= requested_phase_code > 4'd2;
      cycles_since_reserved_phase_set <= '0;
    end else if (cycles_since_reserved_phase_set == '0) begin
      if (reserved_code_seen && rxptr_txClockPhase_req_valid &&
          rxptr_txClockPhase_done) cycles_since_reserved_phase_set <= 3'd1;
    end else if (cycles_since_reserved_phase_set !=
        3'd7) begin
      cycles_since_reserved_phase_set <=
          cycles_since_reserved_phase_set + 3'd1;
    end
  end

  assert_d2c_rxptr_resp_after_reserved_phase: assert property (
      cycles_since_reserved_phase_set < 3'd5
  );

  cover_d2c_rxptr_reserved_phase_answered: cover property (
      cycles_since_reserved_phase_set != '0
          ##1 `D2C_OFFERED(rxptr, 8'h8A, 8'h07)
  );

  assert_d2c_rxptr_phase_req_held: assert property (
      rxptr_txClockPhase_req_valid && !rxptr_txClockPhase_done &&
        rxptr_start |=>
        rxptr_txClockPhase_req_valid && $stable(rxptr_txClockPhase_req_bits)
  );

  assert_d2c_rxptr_phase_req_dropped_after_done: assert property (
      rxptr_txClockPhase_req_valid && rxptr_txClockPhase_done |=>
        !rxptr_txClockPhase_req_valid
  );

  // Start resp states that the local Transmitter is set up, so the resp
  // waits for done
  logic phase_set_by_tuner;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) phase_set_by_tuner <= 1'b0;
    else if (`D2C_RECEIVED(rxptr, 8'h85, 8'h07)) phase_set_by_tuner <= 1'b0;
    else if (rxptr_txClockPhase_req_valid && rxptr_txClockPhase_done) begin
      phase_set_by_tuner <= 1'b1;
    end
  end

  assert_d2c_rxptr_start_resp_after_phase: assert property (
      `D2C_OFFERED(rxptr, 8'h8A, 8'h07) |-> phase_set_by_tuner
  );

  assert_d2c_rxptr_end_resp_after_phase: assert property (
      `D2C_OFFERED(rxptr, 8'h8A, 8'h09) |-> !rxptr_txClockPhase_req_valid
  );

  cover_d2c_rxptr_phase_left: cover property (
      rxptr_txClockPhase_req_valid && rxptr_txClockPhase_req_bits == PHASE_LEFT
      ##[1:$] `D2C_OFFERED(rxptr, 8'h8A, 8'h07)
  );

  cover_d2c_rxptr_phase_right: cover property (
      rxptr_txClockPhase_req_valid && rxptr_txClockPhase_req_bits == PHASE_RIGHT
      ##[1:$] `D2C_OFFERED(rxptr, 8'h8A, 8'h07)
  );

  // Each client requests a reader window only between the remote LFSR clear req
  // and the local resp, and requests it before sending the resp. The remote die
  // sends its pattern only after that resp, so its clock never restarts close
  // to the arming, as pattern_reader_cross assumes.
  logic txptr_clear_resp_pending, txptr_reader_armed_for_clear,
      txptr_clear_req_received;
  assign txptr_clear_req_received = `D2C_RECEIVED(txptr, 8'h85, 8'h02);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      txptr_clear_resp_pending <= 1'b0;
      txptr_reader_armed_for_clear <= 1'b0;
    end else if (!txptr_start) begin
      txptr_clear_resp_pending <= 1'b0;
      txptr_reader_armed_for_clear <= 1'b0;
    end else begin
      if (txptr_clear_req_received) begin
        txptr_clear_resp_pending <= 1'b1;
        txptr_reader_armed_for_clear <= 1'b0;
      end
      if (txptr_patternReaderIo_req_valid && txptr_patternReaderIo_req_ready) begin
        txptr_reader_armed_for_clear <= 1'b1;
      end
      if (`D2C_SENT(txptr, 8'h8A, 8'h02)) txptr_clear_resp_pending <= 1'b0;
    end
  end

  assert_d2c_txptr_reader_armed_during_clear: assert property (
      txptr_patternReaderIo_req_valid |->
          txptr_clear_resp_pending || txptr_clear_req_received
  );

  assert_d2c_txptr_reader_armed_before_clear_resp: assert property (
      `D2C_OFFERED(txptr, 8'h8A, 8'h02) |-> txptr_reader_armed_for_clear
  );
  logic txewr_clear_resp_pending, txewr_reader_armed_for_clear,
      txewr_clear_req_received;
  assign txewr_clear_req_received = `D2C_RECEIVED(txewr, 8'h85, 8'h02);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      txewr_clear_resp_pending <= 1'b0;
      txewr_reader_armed_for_clear <= 1'b0;
    end else begin
      if (txewr_clear_req_received) begin
        txewr_clear_resp_pending <= 1'b1;
        txewr_reader_armed_for_clear <= 1'b0;
      end
      if (txewr_patternReaderIo_req_valid && txewr_patternReaderIo_req_ready) begin
        txewr_reader_armed_for_clear <= 1'b1;
      end
      if (`D2C_SENT(txewr, 8'h8A, 8'h02)) txewr_clear_resp_pending <= 1'b0;
    end
  end

  assert_d2c_txewr_reader_armed_during_clear: assert property (
      txewr_patternReaderIo_req_valid |->
          txewr_clear_resp_pending || txewr_clear_req_received
  );

  assert_d2c_txewr_reader_armed_before_clear_resp: assert property (
      `D2C_OFFERED(txewr, 8'h8A, 8'h02) |-> txewr_reader_armed_for_clear
  );
  logic rxpt_clear_resp_pending, rxpt_reader_armed_for_clear,
      rxpt_clear_req_received;
  assign rxpt_clear_req_received = `D2C_RECEIVED(rxpt, 8'h85, 8'h02);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rxpt_clear_resp_pending <= 1'b0;
      rxpt_reader_armed_for_clear <= 1'b0;
    end else begin
      if (rxpt_clear_req_received) begin
        rxpt_clear_resp_pending <= 1'b1;
        rxpt_reader_armed_for_clear <= 1'b0;
      end
      if (rxpt_patternReaderIo_req_valid && rxpt_patternReaderIo_req_ready) begin
        rxpt_reader_armed_for_clear <= 1'b1;
      end
      if (`D2C_SENT(rxpt, 8'h8A, 8'h02)) rxpt_clear_resp_pending <= 1'b0;
    end
  end

  assert_d2c_rxpt_reader_armed_during_clear: assert property (
      rxpt_patternReaderIo_req_valid |->
          rxpt_clear_resp_pending || rxpt_clear_req_received
  );

  assert_d2c_rxpt_reader_armed_before_clear_resp: assert property (
      `D2C_OFFERED(rxpt, 8'h8A, 8'h02) |-> rxpt_reader_armed_for_clear
  );
  logic rxew_clear_resp_pending, rxew_reader_armed_for_clear,
      rxew_clear_req_received;
  assign rxew_clear_req_received = `D2C_RECEIVED(rxew, 8'h85, 8'h02);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rxew_clear_resp_pending <= 1'b0;
      rxew_reader_armed_for_clear <= 1'b0;
    end else begin
      if (rxew_clear_req_received) begin
        rxew_clear_resp_pending <= 1'b1;
        rxew_reader_armed_for_clear <= 1'b0;
      end
      if (rxew_patternReaderIo_req_valid && rxew_patternReaderIo_req_ready) begin
        rxew_reader_armed_for_clear <= 1'b1;
      end
      if (`D2C_SENT(rxew, 8'h8A, 8'h02)) rxew_clear_resp_pending <= 1'b0;
    end
  end

  assert_d2c_rxew_reader_armed_during_clear: assert property (
      rxew_patternReaderIo_req_valid |->
          rxew_clear_resp_pending || rxew_clear_req_received
  );

  assert_d2c_rxew_reader_armed_before_clear_resp: assert property (
      `D2C_OFFERED(rxew, 8'h8A, 8'h02) |-> rxew_reader_armed_for_clear
  );

  // Two sideband messages in sequence separate the start of a window from the
  // next request, on which pattern_reader_cross relies. They are the local
  // clear resp and then the next remote clear req. Reset counts as both,
  // because SBINIT comes first. After an abandoned test they are the start resp
  // of the next test and its clear req.
  `define D2C_ARM_SPACING(engine_prefix) \
    logic engine_prefix``_resp_sent_since_arming, \
        engine_prefix``_req_received_since_arming, \
        engine_prefix``_reader_req_accepted, \
        engine_prefix``_reader_req_pending_q, \
        engine_prefix``_reader_req_raised; \
    assign engine_prefix``_reader_req_raised = \
        engine_prefix``_patternReaderIo_req_valid && \
        !engine_prefix``_reader_req_pending_q; \
    always_ff @(posedge clk or posedge rst) \
      if (rst) engine_prefix``_reader_req_pending_q <= 1'b0; \
      else engine_prefix``_reader_req_pending_q <= \
          engine_prefix``_patternReaderIo_req_valid && \
          !engine_prefix``_reader_req_accepted; \
    assign engine_prefix``_reader_req_accepted = \
        engine_prefix``_patternReaderIo_req_valid && \
        engine_prefix``_patternReaderIo_req_ready; \
    always_ff @(posedge clk or posedge rst) \
      if (rst) begin \
        engine_prefix``_resp_sent_since_arming <= 1'b1; \
        engine_prefix``_req_received_since_arming <= 1'b1; \
      end else if (engine_prefix``_reader_req_raised || \
          engine_prefix``_reader_req_accepted) begin \
        engine_prefix``_resp_sent_since_arming <= 1'b0; \
        engine_prefix``_req_received_since_arming <= 1'b0; \
      end else begin \
        if (`D2C_SENT(engine_prefix, 8'h8A, 8'h02) || \
            `D2C_SENT(engine_prefix, 8'h8A, 8'h01)) \
          engine_prefix``_resp_sent_since_arming <= 1'b1; \
        if (engine_prefix``_resp_sent_since_arming && \
            engine_prefix``_clear_req_received) \
          engine_prefix``_req_received_since_arming <= 1'b1; \
      end \
    assert_d2c_``engine_prefix``_reader_requests_apart: assert property ( \
      engine_prefix``_reader_req_raised |-> \
          engine_prefix``_req_received_since_arming || \
          engine_prefix``_resp_sent_since_arming && \
          engine_prefix``_clear_req_received); \
    logic engine_prefix``_reader_armed_seen; \
    always_ff @(posedge clk or posedge rst) \
      if (rst) engine_prefix``_reader_armed_seen <= 1'b0; \
      else if (engine_prefix``_reader_req_accepted) \
        engine_prefix``_reader_armed_seen <= 1'b1; \
    cover_d2c_``engine_prefix``_reader_armed_again: cover property ( \
        engine_prefix``_reader_req_accepted && \
        engine_prefix``_reader_armed_seen);
  `D2C_ARM_SPACING(txptr)
  `D2C_ARM_SPACING(txewr)
  `D2C_ARM_SPACING(rxpt)
  `D2C_ARM_SPACING(rxew)
  `undef D2C_ARM_SPACING

  // Requirement that link_training_sm places on every module that shares
  // the sideband. An engine that sends the pattern has no reader and never
  // answers a clear req.
  `define D2C_READER_ASK(engine_prefix, flag, host_lets_go, req_valid_signal, req_fire_signal, req_done_signal, let_go_signal) \
    \
    pattern_reader_ask_props #( \
      .CLIENT_IS_DUT(1'b1), .HAS_READER(flag), \
          .MAY_ABANDON_TEST(host_lets_go)) \
    u_ask_``engine_prefix (.clk, .rst, \
        .rx_valid(engine_prefix``_sbLaneIo_rx_valid), \
    .rx_ready(engine_prefix``_sbLaneIo_rx_ready), \
        .rx_data(engine_prefix``_sbLaneIo_rx_bits_data), \
    .tx_valid(engine_prefix``_sbLaneIo_tx_valid), \
        .tx_ready(engine_prefix``_sbLaneIo_tx_ready), \
    .tx_data(engine_prefix``_sbLaneIo_tx_bits_data), \
        .req_valid(req_valid_signal), \
    .req_accepted(req_fire_signal), .req_done(req_done_signal), \
        .let_go(let_go_signal));
  `D2C_READER_ASK(txptr, 1'b1, 1'b1, txptr_patternReaderIo_req_valid,
                  txptr_reader_req_accepted, txptr_patternReaderIo_done, !txptr_start)
  `D2C_READER_ASK(txewr, 1'b1, 1'b0, txewr_patternReaderIo_req_valid,
                  txewr_reader_req_accepted, txewr_patternReaderIo_done, 1'b0)
  `D2C_READER_ASK(rxpt, 1'b1, 1'b0, rxpt_patternReaderIo_req_valid,
                  rxpt_reader_req_accepted, rxpt_patternReaderIo_done, 1'b0)
  `D2C_READER_ASK(rxew, 1'b1, 1'b0, rxew_patternReaderIo_req_valid,
                  rxew_reader_req_accepted, rxew_patternReaderIo_done, 1'b0)
  `D2C_READER_ASK(txpt, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0)
  `D2C_READER_ASK(txew, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0)
  `D2C_READER_ASK(rxptr, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0)
  `D2C_READER_ASK(rxewr, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0)
  `undef D2C_READER_ASK


  `undef D2C_SENT
  `undef D2C_OFFERED
  `undef D2C_RECEIVED

  /////////////////////////
  // Quiet between tests //
  /////////////////////////
  // An engine neither offers nor claims a message unless started or in a test,
  // so the LTSM receives none outside MBINIT and MBTRAIN after their tests have
  // ended. The test of a responder is the one that the remote die began.
  d2c_quiet_props #(.ENGINE_IS_DUT(1'b1)) u_quiet_txpt (
    .clk, .rst, .start(txpt_start), .done(txpt_done), .remote_test(1'b0),
    .tx_valid(txpt_sbLaneIo_tx_valid), .rx_ready(txpt_sbLaneIo_rx_ready),
    .using_pattern(txpt_usingPatternWriter));
  d2c_quiet_props #(.ENGINE_IS_DUT(1'b1)) u_quiet_txew (
    .clk, .rst, .start(txew_start), .done(txew_done), .remote_test(1'b0),
    .tx_valid(txew_sbLaneIo_tx_valid), .rx_ready(txew_sbLaneIo_rx_ready),
    .using_pattern(txew_usingPatternWriter));
  d2c_quiet_props #(.ENGINE_IS_DUT(1'b1)) u_quiet_rxpt (
    .clk, .rst, .start(rxpt_start), .done(rxpt_done), .remote_test(1'b0),
    .tx_valid(rxpt_sbLaneIo_tx_valid), .rx_ready(rxpt_sbLaneIo_rx_ready),
    .using_pattern(rxpt_usingPatternReader));
  d2c_quiet_props #(.ENGINE_IS_DUT(1'b1)) u_quiet_rxew (
    .clk, .rst, .start(rxew_start), .done(rxew_done), .remote_test(1'b0),
    .tx_valid(rxew_sbLaneIo_tx_valid), .rx_ready(rxew_sbLaneIo_rx_ready),
    .using_pattern(rxew_usingPatternReader));
  d2c_quiet_props #(.ENGINE_IS_DUT(1'b1), .IS_RESPONDER(1'b1),
    .MAY_ABANDON_TEST(1'b1)) u_quiet_txptr (
    .clk, .rst, .start(txptr_start), .done(txptr_done),
    .remote_test(u_txptr.test_active_q), .tx_valid(txptr_sbLaneIo_tx_valid),
    .rx_ready(txptr_sbLaneIo_rx_ready),
    .using_pattern(txptr_usingPatternReader));
  d2c_quiet_props #(.ENGINE_IS_DUT(1'b1), .IS_RESPONDER(1'b1)) u_quiet_txewr (
    .clk, .rst, .start(txewr_start), .done(txewr_done),
    .remote_test(u_txewr.test_active_q), .tx_valid(txewr_sbLaneIo_tx_valid),
    .rx_ready(txewr_sbLaneIo_rx_ready),
    .using_pattern(txewr_usingPatternReader));
  d2c_quiet_props #(.ENGINE_IS_DUT(1'b1), .IS_RESPONDER(1'b1)) u_quiet_rxptr (
    .clk, .rst, .start(rxptr_start), .done(rxptr_done),
    .remote_test(u_rxptr.test_active_q), .tx_valid(rxptr_sbLaneIo_tx_valid),
    .rx_ready(rxptr_sbLaneIo_rx_ready),
    .using_pattern(rxptr_usingPatternWriter));
  d2c_quiet_props #(.ENGINE_IS_DUT(1'b1), .IS_RESPONDER(1'b1)) u_quiet_rxewr (
    .clk, .rst, .start(rxewr_start), .done(rxewr_done),
    .remote_test(u_rxewr.test_active_q), .tx_valid(rxewr_sbLaneIo_tx_valid),
    .rx_ready(rxewr_sbLaneIo_rx_ready),
    .using_pattern(rxewr_usingPatternWriter));

  // Each engine accepts only the messages of its test, and only during that
  // test. With one remote test of each kind at a time, the clients of the LTSM
  // therefore never share a packet.
  `define D2C_CLAIM(engine_prefix, test_index, flag, lets_go) \
    d2c_claim_props #(.ENGINE_IS_DUT(1'b1), \
    .TEST(test_index), .IS_REQUESTER(flag), \
        .MAY_ABANDON_TEST(lets_go)) u_claim_``engine_prefix ( \
    .clk, .rst, .start(engine_prefix``_start), \
    .done(engine_prefix``_done), .rx_valid(engine_prefix``_sbLaneIo_rx_valid), \
    .rx_data(engine_prefix``_sbLaneIo_rx_bits_data), \
        .rx_ready(engine_prefix``_sbLaneIo_rx_ready));
  `D2C_CLAIM(txpt, 0, 1'b1, 1'b0)
  `D2C_CLAIM(txew, 1, 1'b1, 1'b0)
  `D2C_CLAIM(rxpt, 2, 1'b1, 1'b0)
  `D2C_CLAIM(rxew, 3, 1'b1, 1'b0)
  `D2C_CLAIM(txptr, 0, 1'b0, 1'b1)
  `D2C_CLAIM(txewr, 1, 1'b0, 1'b0)
  `D2C_CLAIM(rxptr, 2, 1'b0, 1'b0)
  `D2C_CLAIM(rxewr, 3, 1'b0, 1'b0)
  `undef D2C_CLAIM

  /////////////////////////////
  // Pattern reader requests //
  /////////////////////////////
  // The kinds of window that the four reader clients request, which the reader
  // assumes
  pattern_reader_request_props #(
    .CLIENT_IS_DUT(1'b1)) u_txptr_pr (
    .clk, .rst, .req_valid(txptr_patternReaderIo_req_valid),
    .req_type(txptr_patternReaderIo_req_bits_patternType),
    .req_aggregate(txptr_patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(txptr_patternReaderIo_req_bits_doConsecutiveCount),
    .req_burst(txptr_patternReaderIo_req_bits_burstMode),
    .req_ui(txptr_patternReaderIo_req_bits_patternUi));
  pattern_reader_request_props #(
    .CLIENT_IS_DUT(1'b1)) u_txewr_pr (
    .clk, .rst, .req_valid(txewr_patternReaderIo_req_valid),
    .req_type(txewr_patternReaderIo_req_bits_patternType),
    .req_aggregate(txewr_patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(txewr_patternReaderIo_req_bits_doConsecutiveCount),
    .req_burst(txewr_patternReaderIo_req_bits_burstMode),
    .req_ui(txewr_patternReaderIo_req_bits_patternUi));
  pattern_reader_request_props #(
    .CLIENT_IS_DUT(1'b1)) u_rxpt_pr (
    .clk, .rst, .req_valid(rxpt_patternReaderIo_req_valid),
    .req_type(rxpt_patternReaderIo_req_bits_patternType),
    .req_aggregate(rxpt_patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(rxpt_patternReaderIo_req_bits_doConsecutiveCount),
    .req_burst(rxpt_patternReaderIo_req_bits_burstMode),
    .req_ui(rxpt_patternReaderIo_req_bits_patternUi));
  pattern_reader_request_props #(
    .CLIENT_IS_DUT(1'b1)) u_rxew_pr (
    .clk, .rst, .req_valid(rxew_patternReaderIo_req_valid),
    .req_type(rxew_patternReaderIo_req_bits_patternType),
    .req_aggregate(rxew_patternReaderIo_req_bits_comparisonMode),
    .req_consecutive(rxew_patternReaderIo_req_bits_doConsecutiveCount),
    .req_burst(rxew_patternReaderIo_req_bits_burstMode),
    .req_ui(rxew_patternReaderIo_req_bits_patternUi));

  // Writer host, as pattern_writer_cross proves it. Each engine that sends
  // holds the writer from its request to complete, which link_training_sm
  // assumes.
  pattern_writer_host_props #(.HOST_IS_DUT(1'b0)) u_txpt_pwh (
    .clk, .rst, .ltsm_in_reset(1'b0),
    .req_valid(txpt_patternWriterIo_req_valid),
    .req_ready(txpt_patternWriterIo_req_ready),
    .complete(txpt_patternWriterIo_resp_complete));
  pattern_writer_client_props #(.CLIENT_IS_DUT(1'b1)) u_txpt_pwc (
    .clk, .rst, .using_writer(txpt_usingPatternWriter),
    .req_valid(txpt_patternWriterIo_req_valid),
    .req_ready(txpt_patternWriterIo_req_ready),
    .req_type(txpt_patternWriterIo_req_bits_patternType),
    .complete(txpt_patternWriterIo_resp_complete), .done(txpt_done));
  pattern_writer_host_props #(.HOST_IS_DUT(1'b0)) u_txew_pwh (
    .clk, .rst, .ltsm_in_reset(1'b0),
    .req_valid(txew_patternWriterIo_req_valid),
    .req_ready(txew_patternWriterIo_req_ready),
    .complete(txew_patternWriterIo_resp_complete));
  pattern_writer_client_props #(.CLIENT_IS_DUT(1'b1)) u_txew_pwc (
    .clk, .rst, .using_writer(txew_usingPatternWriter),
    .req_valid(txew_patternWriterIo_req_valid),
    .req_ready(txew_patternWriterIo_req_ready),
    .req_type(txew_patternWriterIo_req_bits_patternType),
    .complete(txew_patternWriterIo_resp_complete), .done(txew_done));
  pattern_writer_host_props #(.HOST_IS_DUT(1'b0)) u_rxptr_pwh (
    .clk, .rst, .ltsm_in_reset(1'b0),
    .req_valid(rxptr_patternWriterIo_req_valid),
    .req_ready(rxptr_patternWriterIo_req_ready),
    .complete(rxptr_patternWriterIo_resp_complete));
  pattern_writer_client_props #(.CLIENT_IS_DUT(1'b1)) u_rxptr_pwc (
    .clk, .rst, .using_writer(rxptr_usingPatternWriter),
    .req_valid(rxptr_patternWriterIo_req_valid),
    .req_ready(rxptr_patternWriterIo_req_ready),
    .req_type(rxptr_patternWriterIo_req_bits_patternType),
    .complete(rxptr_patternWriterIo_resp_complete), .done(rxptr_done));
  pattern_writer_host_props #(.HOST_IS_DUT(1'b0)) u_rxewr_pwh (
    .clk, .rst, .ltsm_in_reset(1'b0),
    .req_valid(rxewr_patternWriterIo_req_valid),
    .req_ready(rxewr_patternWriterIo_req_ready),
    .complete(rxewr_patternWriterIo_resp_complete));
  pattern_writer_client_props #(.CLIENT_IS_DUT(1'b1)) u_rxewr_pwc (
    .clk, .rst, .using_writer(rxewr_usingPatternWriter),
    .req_valid(rxewr_patternWriterIo_req_valid),
    .req_ready(rxewr_patternWriterIo_req_ready),
    .req_type(rxewr_patternWriterIo_req_bits_patternType),
    .complete(rxewr_patternWriterIo_resp_complete), .done(rxewr_done));

  // Reader host, as pattern_reader_cross proves it. The engines are reset
  // together with the LTSM, so no LTSM reset reaches the host.
  pattern_reader_host_props #(.HOST_IS_DUT(1'b0), .N_LANES(16)) u_txptr_prh (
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
    .resp_valid_lane(txptr_patternReaderIo_resp_bits_validStatus),
    .verdict_final(txptr_patternReaderIo_verdictFinal));
  pattern_reader_host_props #(.HOST_IS_DUT(1'b0), .N_LANES(16)) u_txewr_prh (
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
    .resp_valid_lane(txewr_patternReaderIo_resp_bits_validStatus),
    .verdict_final(txewr_patternReaderIo_verdictFinal));
  pattern_reader_host_props #(.HOST_IS_DUT(1'b0), .N_LANES(16)) u_rxpt_prh (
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
    .resp_valid_lane(rxpt_patternReaderIo_resp_bits_validStatus),
    .verdict_final(rxpt_patternReaderIo_verdictFinal));
  pattern_reader_host_props #(.HOST_IS_DUT(1'b0), .N_LANES(16)) u_rxew_prh (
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
    .resp_valid_lane(rxew_patternReaderIo_resp_bits_validStatus),
    .verdict_final(rxew_patternReaderIo_verdictFinal));

  // Each engine holds the reader from its request to its response, which
  // link_training_sm assumes
  pattern_reader_client_props #(.CLIENT_IS_DUT(1'b1),
                              .MAY_ABANDON_TEST(1'b1)) u_txptr_prc (
    .clk, .rst, .using_reader(txptr_usingPatternReader),
    .req_valid(txptr_patternReaderIo_req_valid),
    .req_ready(txptr_patternReaderIo_req_ready),
    .req_bits({txptr_patternReaderIo_req_bits_patternType,
      txptr_patternReaderIo_req_bits_comparisonMode,
      txptr_patternReaderIo_req_bits_errorThreshold,
      txptr_patternReaderIo_req_bits_doConsecutiveCount,
      txptr_patternReaderIo_req_bits_burstMode,
      txptr_patternReaderIo_req_bits_patternUi,
      txptr_patternReaderIo_req_bits_iterationCount,
      txptr_patternReaderIo_req_bits_idleUi}),
    .done(txptr_patternReaderIo_done),
    .resp_valid(txptr_patternReaderIo_resp_valid),
    .resp_ready(txptr_patternReaderIo_resp_ready));
  pattern_reader_client_props #(.CLIENT_IS_DUT(1'b1)) u_txewr_prc (
    .clk, .rst, .using_reader(txewr_usingPatternReader),
    .req_valid(txewr_patternReaderIo_req_valid),
    .req_ready(txewr_patternReaderIo_req_ready),
    .req_bits({txewr_patternReaderIo_req_bits_patternType,
      txewr_patternReaderIo_req_bits_comparisonMode,
      txewr_patternReaderIo_req_bits_errorThreshold,
      txewr_patternReaderIo_req_bits_doConsecutiveCount,
      txewr_patternReaderIo_req_bits_burstMode,
      txewr_patternReaderIo_req_bits_patternUi,
      txewr_patternReaderIo_req_bits_iterationCount,
      txewr_patternReaderIo_req_bits_idleUi}),
    .done(txewr_patternReaderIo_done),
    .resp_valid(txewr_patternReaderIo_resp_valid),
    .resp_ready(txewr_patternReaderIo_resp_ready));
  pattern_reader_client_props #(.CLIENT_IS_DUT(1'b1)) u_rxpt_prc (
    .clk, .rst, .using_reader(rxpt_usingPatternReader),
    .req_valid(rxpt_patternReaderIo_req_valid),
    .req_ready(rxpt_patternReaderIo_req_ready),
    .req_bits({rxpt_patternReaderIo_req_bits_patternType,
      rxpt_patternReaderIo_req_bits_comparisonMode,
      rxpt_patternReaderIo_req_bits_errorThreshold,
      rxpt_patternReaderIo_req_bits_doConsecutiveCount,
      rxpt_patternReaderIo_req_bits_burstMode,
      rxpt_patternReaderIo_req_bits_patternUi,
      rxpt_patternReaderIo_req_bits_iterationCount,
      rxpt_patternReaderIo_req_bits_idleUi}),
    .done(rxpt_patternReaderIo_done),
    .resp_valid(rxpt_patternReaderIo_resp_valid),
    .resp_ready(rxpt_patternReaderIo_resp_ready));
  pattern_reader_client_props #(.CLIENT_IS_DUT(1'b1)) u_rxew_prc (
    .clk, .rst, .using_reader(rxew_usingPatternReader),
    .req_valid(rxew_patternReaderIo_req_valid),
    .req_ready(rxew_patternReaderIo_req_ready),
    .req_bits({rxew_patternReaderIo_req_bits_patternType,
      rxew_patternReaderIo_req_bits_comparisonMode,
      rxew_patternReaderIo_req_bits_errorThreshold,
      rxew_patternReaderIo_req_bits_doConsecutiveCount,
      rxew_patternReaderIo_req_bits_burstMode,
      rxew_patternReaderIo_req_bits_patternUi,
      rxew_patternReaderIo_req_bits_iterationCount,
      rxew_patternReaderIo_req_bits_idleUi}),
    .done(rxew_patternReaderIo_done),
    .resp_valid(rxew_patternReaderIo_resp_valid),
    .resp_ready(rxew_patternReaderIo_resp_ready));

  ///////////////////
  // Message order //
  ///////////////////
  `define D2C_LANES(prefix) {prefix``15, prefix``14, prefix``13, prefix``12, \
      prefix``11, prefix``10, prefix``9, prefix``8, \
    prefix``7, prefix``6, prefix``5, prefix``4, prefix``3, prefix``2, \
        prefix``1, prefix``0}
  `define D2C_SIDEBAND_PORTS(engine_prefix) .tx_valid( \
      engine_prefix``_sbLaneIo_tx_valid), \
    .tx_ready(engine_prefix``_sbLaneIo_tx_ready), \
        .tx_data(engine_prefix``_sbLaneIo_tx_bits_data), \
    .rx_valid(engine_prefix``_sbLaneIo_rx_valid), \
        .rx_ready(engine_prefix``_sbLaneIo_rx_ready), \
    .rx_data(engine_prefix``_sbLaneIo_rx_bits_data)
  `define D2C_WRITER_PORTS(engine_prefix) .pw_req_valid( \
      engine_prefix``_patternWriterIo_req_valid), \
    .pw_req_ready(engine_prefix``_patternWriterIo_req_ready), \
    .pw_complete(engine_prefix``_patternWriterIo_resp_complete), \
    .pr_req_valid(1'b0), .pr_req_ready(1'b0), .pr_done(1'b0), \
    .pr_resp_valid(1'b0), .pr_resp_ready(1'b0), .pr_resp_final(1'b0)
  `define D2C_READER_PORTS(engine_prefix) .pw_req_valid(1'b0), \
      .pw_req_ready(1'b0), \
    .pw_complete(1'b0), \
    .pr_req_valid(engine_prefix``_patternReaderIo_req_valid), \
    .pr_req_ready(engine_prefix``_patternReaderIo_req_ready), \
    .pr_done(engine_prefix``_patternReaderIo_done), \
    .pr_resp_valid(engine_prefix``_patternReaderIo_resp_valid), \
    .pr_resp_ready(engine_prefix``_patternReaderIo_resp_ready), \
    .pr_resp_final(engine_prefix``_patternReaderIo_verdictFinal)
  `define D2C_NO_DECISION .sweep_decision_valid(1'b0), \
      .sweep_decision_ready(1'b0), .sweep_decision_bits(1'b0)

  // Each engine keeps the step order of its test, sends or compares its pattern
  // in the step that the spec defines, and a sweep follows the decision of the
  // tuner
  d2c_seq_props #(.TEST(0), .IS_REQUESTER(1'b1)) u_seq_txpt (
    .clk, .rst, .start(txpt_start), .done(txpt_done), `D2C_SIDEBAND_PORTS(txpt),
        `D2C_WRITER_PORTS(txpt),
    `D2C_NO_DECISION);
  d2c_seq_props #(.TEST(1), .IS_REQUESTER(1'b1),
      .HAS_DECISION(1'b1)) u_seq_txew (
    .clk, .rst, .start(txew_start), .done(txew_done), `D2C_SIDEBAND_PORTS(txew),
        `D2C_WRITER_PORTS(txew),
    .sweep_decision_valid(txew_decision_valid),
        .sweep_decision_ready(txew_decision_ready),
    .sweep_decision_bits(txew_decision_bits));
  d2c_seq_props #(.TEST(2), .IS_REQUESTER(1'b1)) u_seq_rxpt (
    .clk, .rst, .start(rxpt_start), .done(rxpt_done), `D2C_SIDEBAND_PORTS(rxpt),
        `D2C_READER_PORTS(rxpt),
    `D2C_NO_DECISION);
  d2c_seq_props #(.TEST(3), .IS_REQUESTER(1'b1)) u_seq_rxew (
    .clk, .rst, .start(rxew_start), .done(rxew_done), `D2C_SIDEBAND_PORTS(rxew),
        `D2C_READER_PORTS(rxew),
    `D2C_NO_DECISION);
  d2c_seq_props #(.TEST(0), .IS_REQUESTER(1'b0),
      .MAY_ABANDON_TEST(1'b1)) u_seq_txptr (
    .clk, .rst, .start(txptr_start), .done(txptr_done),
        `D2C_SIDEBAND_PORTS(txptr),
    `D2C_READER_PORTS(txptr), `D2C_NO_DECISION);
  d2c_seq_props #(.TEST(1), .IS_REQUESTER(1'b0)) u_seq_txewr (
    .clk, .rst, .start(txewr_start), .done(txewr_done),
        `D2C_SIDEBAND_PORTS(txewr),
    `D2C_READER_PORTS(txewr), `D2C_NO_DECISION);
  d2c_seq_props #(.TEST(2), .IS_REQUESTER(1'b0)) u_seq_rxptr (
    .clk, .rst, .start(rxptr_start), .done(rxptr_done),
        `D2C_SIDEBAND_PORTS(rxptr),
    `D2C_WRITER_PORTS(rxptr), `D2C_NO_DECISION);
  d2c_seq_props #(.TEST(3), .IS_REQUESTER(1'b0),
      .HAS_DECISION(1'b1)) u_seq_rxewr (
    .clk, .rst, .start(rxewr_start), .done(rxewr_done),
        `D2C_SIDEBAND_PORTS(rxewr),
    `D2C_WRITER_PORTS(rxewr), .sweep_decision_valid(rxewr_decision_valid),
    .sweep_decision_ready(rxewr_decision_ready),
        .sweep_decision_bits(rxewr_decision_bits));

  `undef D2C_SIDEBAND_PORTS
  `undef D2C_WRITER_PORTS
  `undef D2C_READER_PORTS
  `undef D2C_NO_DECISION

  ///////////////////////
  // Setup and results //
  ///////////////////////
  localparam logic [1:0] VALTRAIN = 2'd1;

  // Message that an engine sends or accepts, by MsgCode and MsgSubcode
  `define D2C_SENT(engine_prefix, c, s) (engine_prefix``_sbLaneIo_tx_valid && \
      engine_prefix``_sbLaneIo_tx_ready && \
    is_msg(engine_prefix``_sbLaneIo_tx_bits_data, c, s))
  `define D2C_OFFERED(engine_prefix, c, s) \
    (engine_prefix``_sbLaneIo_tx_valid && \
    is_msg(engine_prefix``_sbLaneIo_tx_bits_data, c, s))
  `define D2C_RECEIVED(engine_prefix, c, s) \
    (engine_prefix``_sbLaneIo_rx_valid && \
      engine_prefix``_sbLaneIo_rx_ready && \
    is_msg(engine_prefix``_sbLaneIo_rx_bits_data, c, s))

  // Results resp in the Standard Package layout, with one bit for each data
  // Lane, bit 5 for Valid and bit 4 for all Lanes together. A VALTRAIN test
  // compares only Valid, so the data Lanes pass. A Lane whose Receiver is
  // disabled fails, as it observed nothing and the remote die would otherwise
  // continue to use it.
  function automatic logic is_result_resp_correct(
      logic [127:0] packet_bits, logic [1:0] test_pattern, logic [15:0] lanes,
      logic [15:0]
                                                      lanes_enabled,
      logic cumulative_pass, logic valid_ui);
    return packet_bits[127:80] == '0 && packet_bits[55:46] == '0 &&
        packet_bits[43:40] == '0 &&
           packet_bits[79:64] == ((test_pattern == VALTRAIN ?
               16'hFFFF : lanes) & lanes_enabled) &&
           packet_bits[45] == valid_ui && packet_bits[44] == cumulative_pass;
  endfunction

  // Results as the host reads them. Every test has a Valid result, and a
  // cumulative result marked as valid if the test compared all Lanes together.
  // Each data Lane has its bit in both modes, except in a VALTRAIN test, which
  // tests none.
  function automatic logic is_host_result_correct(
      logic [15:0] got_lanes, logic got_valid_pass, logic got_has_cumulative,
      logic got_cumulative, logic is_aggregate, logic [1:0] test_pattern,
      logic [15:0] lanes, logic cumulative_pass, logic valid_ui);
    return got_valid_pass == valid_ui && got_has_cumulative == is_aggregate &&
        (!is_aggregate || got_cumulative == cumulative_pass) &&
           (test_pattern == VALTRAIN || got_lanes == lanes);
  endfunction

  // Pattern of each requester, held from the start of its test
  logic [1:0] txpt_pattern_q, txew_pattern_q, rxpt_pattern_q, rxew_pattern_q;
  logic [1:0] txpt_pattern, txew_pattern, rxpt_pattern, rxew_pattern;
  assign txpt_pattern = u_seq_txpt.requester_test_active ? txpt_pattern_q : txpt_patternType;
  assign txew_pattern = u_seq_txew.requester_test_active ? txew_pattern_q : txew_patternType;
  assign rxpt_pattern = u_seq_rxpt.requester_test_active ? rxpt_pattern_q : rxpt_patternType;
  assign rxew_pattern = u_seq_rxew.requester_test_active ? rxew_pattern_q : rxew_patternType;
  always_ff @(posedge clk) begin
    txpt_pattern_q <= txpt_pattern;
    txew_pattern_q <= txew_pattern;
    rxpt_pattern_q <= rxpt_pattern;
    rxew_pattern_q <= rxew_pattern;
  end

  // Training parameters that the host of a requester gives with start, in the
  // layout of the start req, with MsgInfo above the data
  `define D2C_HOST_PARAMS(engine_prefix) { \
      engine_prefix``_linkTrainingParameters_maxErrorThreshold, 4'h0, \
    engine_prefix``_linkTrainingParameters_comparisonMode, \
    engine_prefix``_linkTrainingParameters_iterationCount, \
    engine_prefix``_linkTrainingParameters_idleCount, \
    engine_prefix``_linkTrainingParameters_burstCount, \
    engine_prefix``_linkTrainingParameters_patternMode, \
    engine_prefix``_linkTrainingParameters_clockPhase, \
    engine_prefix``_linkTrainingParameters_validPattern, \
    engine_prefix``_linkTrainingParameters_dataPattern}
  logic [79:0] txpt_params_q, txew_params_q, rxpt_params_q, rxew_params_q;
  logic [79:0] txpt_params, txew_params, rxpt_params, rxew_params;
  assign txpt_params = u_seq_txpt.requester_test_active ? txpt_params_q : `D2C_HOST_PARAMS(txpt);
  assign txew_params = u_seq_txew.requester_test_active ? txew_params_q : `D2C_HOST_PARAMS(txew);
  assign rxpt_params = u_seq_rxpt.requester_test_active ? rxpt_params_q : `D2C_HOST_PARAMS(rxpt);
  assign rxew_params = u_seq_rxew.requester_test_active ? rxew_params_q : `D2C_HOST_PARAMS(rxew);
  always_ff @(posedge clk) begin
    txpt_params_q <= txpt_params;
    txew_params_q <= txew_params;
    rxpt_params_q <= rxpt_params;
    rxew_params_q <= rxew_params;
  end
  `undef D2C_HOST_PARAMS

  // Each start req carries the setup that its host gave for the test, with the
  // Rx Compare Setup in MsgInfo and bit 59, the Tx setup below it, and the
  // reserved bits zero
  `define D2C_START_REQ_CHECK(engine_prefix) \
    {engine_prefix``_sbLaneIo_tx_bits_data[55:40], \
        engine_prefix``_sbLaneIo_tx_bits_data[127:64]} \
      == engine_prefix``_params
  assert_d2c_txpt_start_req_params: assert property (
      `D2C_OFFERED(txpt, 8'h85, 8'h01) |-> `D2C_START_REQ_CHECK(txpt)
  );

  assert_d2c_txew_start_req_params: assert property (
      `D2C_OFFERED(txew, 8'h85, 8'h05) |-> `D2C_START_REQ_CHECK(txew)
  );

  assert_d2c_rxpt_start_req_params: assert property (
      `D2C_OFFERED(rxpt, 8'h85, 8'h07) |-> `D2C_START_REQ_CHECK(rxpt)
  );

  assert_d2c_rxew_start_req_params: assert property (
      `D2C_OFFERED(rxew, 8'h85, 8'h0A) |-> `D2C_START_REQ_CHECK(rxew)
  );
  `undef D2C_START_REQ_CHECK

  // Responder runs the pattern that the remote start req names in Data
  // Pattern, 0h for LFSR or 1h for Per Lane ID. Valid Pattern has only the
  // functional pattern, so a VALTRAIN test is identified by the state, which
  // the host gives. The other Data Pattern values are reserved and therefore
  // not constrained.
  localparam logic [1:0] PER_LANE_ID = 2'd2, LFSR = 2'd3;
  function automatic logic [1:0] responder_pattern(
      logic [1:0] host, logic [2:0] data_pattern);
    return host == VALTRAIN ? VALTRAIN : data_pattern == 3'd1 ?
        PER_LANE_ID : LFSR;
  endfunction
  function automatic logic is_pattern_defined(
      logic [1:0] host, logic [2:0] data_pattern);
    return host == VALTRAIN || data_pattern <= 3'd1;
  endfunction

  // Captured from the start req, because the host may deassert start once the
  // test runs
  `define D2C_RESPONDER_PATTERN(engine_prefix, s) \
    logic [1:0] engine_prefix``_pattern_q, engine_prefix``_pattern, \
        engine_prefix``_host_pattern_q, engine_prefix``_host_pattern; \
    logic engine_prefix``_pattern_defined_q, engine_prefix``_pattern_defined; \
    assign engine_prefix``_pattern = `D2C_RECEIVED(engine_prefix, 8'h85, s) ? \
      responder_pattern(engine_prefix``_patternType, \
          engine_prefix``_sbLaneIo_rx_bits_data[66:64]) : \
          engine_prefix``_pattern_q; \
    assign engine_prefix``_pattern_defined = `D2C_RECEIVED(engine_prefix, \
        8'h85, s) ? \
      is_pattern_defined(engine_prefix``_patternType, \
          engine_prefix``_sbLaneIo_rx_bits_data[66:64]) : \
          engine_prefix``_pattern_defined_q; \
    assign engine_prefix``_host_pattern = `D2C_RECEIVED(engine_prefix, 8'h85, \
        s) ? engine_prefix``_patternType : engine_prefix``_host_pattern_q; \
    always_ff @(posedge clk) begin \
      engine_prefix``_pattern_q <= engine_prefix``_pattern; \
      engine_prefix``_pattern_defined_q <= engine_prefix``_pattern_defined; \
      engine_prefix``_host_pattern_q <= engine_prefix``_host_pattern; \
    end \
    cover_d2c_req_pattern_differs_``engine_prefix: cover property ( \
      `D2C_RECEIVED(engine_prefix, 8'h85, s) && \
          engine_prefix``_patternType != VALTRAIN && \
      responder_pattern(engine_prefix``_patternType, \
          engine_prefix``_sbLaneIo_rx_bits_data[66:64]) != \
        engine_prefix``_patternType);
  `D2C_RESPONDER_PATTERN(txptr, 8'h01)
  `D2C_RESPONDER_PATTERN(txewr, 8'h05)
  `D2C_RESPONDER_PATTERN(rxptr, 8'h07)
  `D2C_RESPONDER_PATTERN(rxewr, 8'h0A)
  `undef D2C_RESPONDER_PATTERN

  // Remote die ends a sub-state only after its last test, so the host
  // asserts start during a remote test only for the state of that test. The
  // two-die simulation has to check this assumption.
  assume_d2c_txptr_host_pattern_matches_req: assume property (
      txptr_start && u_seq_txptr.step != 0 |->
          txptr_patternType == txptr_host_pattern_q
  );

  assume_d2c_txewr_host_pattern_matches_req: assume property (
      txewr_start && u_seq_txewr.step != 0 |->
          txewr_patternType == txewr_host_pattern_q
  );

  assume_d2c_rxptr_host_pattern_matches_req: assume property (
      rxptr_start && u_seq_rxptr.step != 0 |->
          rxptr_patternType == rxptr_host_pattern_q
  );

  assume_d2c_rxewr_host_pattern_matches_req: assume property (
      rxewr_start && u_seq_rxewr.step != 0 |->
          rxewr_patternType == rxewr_host_pattern_q
  );

  // Rx Compare Setup of a start req, with the error threshold in MsgInfo and
  // the comparison mode in data bit 59, captured from the start req of the test
  logic [15:0] txptr_threshold, txewr_threshold, rxpt_threshold, rxew_threshold;
  logic txptr_is_aggregate, txewr_is_aggregate, rxpt_is_aggregate,
      rxew_is_aggregate, txpt_is_aggregate, txew_is_aggregate;
  logic rxewr_is_aggregate;

  // Data bit 10 is 0 for Continuous mode and 1 for Burst mode
  logic txptr_is_burst, txewr_is_burst, rxpt_is_burst, rxew_is_burst;

  // Data bits 26 to 11 are the UI in a burst, and 42 to 27 the UI after it
  logic [15:0] txptr_burst_count, txewr_burst_count, rxpt_burst_count,
      rxew_burst_count;
  logic [15:0] txptr_idle_count, txewr_idle_count, rxpt_idle_count,
      rxew_idle_count;

  // Data bits 58 to 43 are the number of bursts that the Transmitter sends
  logic [15:0] txptr_iteration_count, txewr_iteration_count,
      rxpt_iteration_count, rxew_iteration_count;

  // Receiver uses the burst length of the req if it can separate
  // consecutive bursts, and 0 for an unknown length otherwise. This requires
  // whole groups of Valid, and whole patterns for Per Lane ID. The idle time
  // must complete the last word, so that the next burst starts a new word. A
  // single burst has no idle time after it.
  function automatic logic [15:0] named_burst_ui(
      logic is_per_lane_id, logic [15:0] burst_count, logic [15:0] idle_count,
      logic [15:0] iteration_count);
    logic [31:0] ui_to_word_end;
    ui_to_word_end = (SER_RATIO - 32'(burst_count) % SER_RATIO) % SER_RATIO;
    return burst_count[2:0] == 3'd0 && !(is_per_lane_id && burst_count[3]) &&
           (32'(idle_count) >= ui_to_word_end ||
               iteration_count == 16'd1) ? burst_count : 16'd0;
  endfunction

  // Length of the pattern that a Receiver compares, 0 if the length is unknown.
  // In Continuous mode the Burst Count is "the number of UI of transmission".
  // Only whole frames of the pattern can be compared. A count of less than one
  // frame gives no length, so the length of the state applies.
  function automatic logic [15:0] compared_ui(
      logic [1:0] test_pattern, logic [15:0] burst_count,
      logic [15:0] idle_count, logic is_burst, logic [15:0] iteration_count);
    logic [15:0] state_length_ui, whole_frames_ui;
    state_length_ui = test_pattern == VALTRAIN ?
        16'd1024 : test_pattern == PER_LANE_ID ? 16'd2048 :
                      16'd4096;
    if (is_burst) begin
      return named_burst_ui(test_pattern == PER_LANE_ID, burst_count,
          idle_count, iteration_count);
    end
    whole_frames_ui = burst_count & (test_pattern == PER_LANE_ID ?
        ~16'd15 : ~16'd7);
    return whole_frames_ui == '0 ? state_length_ui : whole_frames_ui;
  endfunction
  always_ff @(posedge clk) begin
    if (`D2C_RECEIVED(txptr, 8'h85, 8'h01)) begin
      txptr_threshold <= txptr_sbLaneIo_rx_bits_data[55:40];
      txptr_is_aggregate <= txptr_sbLaneIo_rx_bits_data[123];
      txptr_is_burst <= txptr_sbLaneIo_rx_bits_data[74];
      txptr_burst_count <= txptr_sbLaneIo_rx_bits_data[90:75];
      txptr_idle_count <= txptr_sbLaneIo_rx_bits_data[106:91];
      txptr_iteration_count <= txptr_sbLaneIo_rx_bits_data[122:107];
    end
    if (`D2C_RECEIVED(txewr, 8'h85, 8'h05)) begin
      txewr_threshold <= txewr_sbLaneIo_rx_bits_data[55:40];
      txewr_is_aggregate <= txewr_sbLaneIo_rx_bits_data[123];
      txewr_is_burst <= txewr_sbLaneIo_rx_bits_data[74];
      txewr_burst_count <= txewr_sbLaneIo_rx_bits_data[90:75];
      txewr_idle_count <= txewr_sbLaneIo_rx_bits_data[106:91];
      txewr_iteration_count <= txewr_sbLaneIo_rx_bits_data[122:107];
    end
    if (`D2C_RECEIVED(rxewr, 8'h85, 8'h0A)) begin
      rxewr_is_aggregate <= rxewr_sbLaneIo_rx_bits_data[123];
    end
    if (`D2C_SENT(rxpt, 8'h85, 8'h07)) begin
      rxpt_threshold <= rxpt_sbLaneIo_tx_bits_data[55:40];
      rxpt_is_aggregate <= rxpt_sbLaneIo_tx_bits_data[123];
      rxpt_is_burst <= rxpt_sbLaneIo_tx_bits_data[74];
      rxpt_burst_count <= rxpt_sbLaneIo_tx_bits_data[90:75];
      rxpt_idle_count <= rxpt_sbLaneIo_tx_bits_data[106:91];
      rxpt_iteration_count <= rxpt_sbLaneIo_tx_bits_data[122:107];
    end
    if (`D2C_SENT(rxew, 8'h85, 8'h0A)) begin
      rxew_threshold <= rxew_sbLaneIo_tx_bits_data[55:40];
      rxew_is_aggregate <= rxew_sbLaneIo_tx_bits_data[123];
      rxew_is_burst <= rxew_sbLaneIo_tx_bits_data[74];
      rxew_burst_count <= rxew_sbLaneIo_tx_bits_data[90:75];
      rxew_idle_count <= rxew_sbLaneIo_tx_bits_data[106:91];
      rxew_iteration_count <= rxew_sbLaneIo_tx_bits_data[122:107];
    end
    if (`D2C_SENT(txpt, 8'h85, 8'h01)) begin
      txpt_is_aggregate <= txpt_sbLaneIo_tx_bits_data[123];
    end
    if (`D2C_SENT(txew, 8'h85, 8'h05)) begin
      txew_is_aggregate <= txew_sbLaneIo_tx_bits_data[123];
    end
  end

  assert_d2c_txptr_reader_setup: assert property (
      txptr_patternReaderIo_req_valid |->
        txptr_patternReaderIo_req_bits_errorThreshold == txptr_threshold &&
        txptr_patternReaderIo_req_bits_comparisonMode ==
          (txptr_is_aggregate && !txptr_detection) &&
        txptr_patternReaderIo_req_bits_burstMode == txptr_is_burst &&
        txptr_patternReaderIo_req_bits_patternUi ==
          compared_ui(txptr_patternReaderIo_req_bits_patternType,
              txptr_burst_count,
                      txptr_idle_count, txptr_is_burst, txptr_iteration_count) &&
        (!txptr_pattern_defined ||
         txptr_patternReaderIo_req_bits_patternType == txptr_pattern)
  );

  assert_d2c_txewr_reader_setup: assert property (
      txewr_patternReaderIo_req_valid |->
        txewr_patternReaderIo_req_bits_errorThreshold == txewr_threshold &&
        txewr_patternReaderIo_req_bits_comparisonMode == txewr_is_aggregate &&
        txewr_patternReaderIo_req_bits_burstMode == txewr_is_burst &&
        txewr_patternReaderIo_req_bits_patternUi ==
          compared_ui(txewr_patternReaderIo_req_bits_patternType,
              txewr_burst_count,
                      txewr_idle_count, txewr_is_burst, txewr_iteration_count) &&
        (!txewr_pattern_defined ||
         txewr_patternReaderIo_req_bits_patternType == txewr_pattern)
  );

  assert_d2c_rxpt_reader_setup: assert property (
      rxpt_patternReaderIo_req_valid |->
        rxpt_patternReaderIo_req_bits_errorThreshold == rxpt_threshold &&
        rxpt_patternReaderIo_req_bits_comparisonMode == rxpt_is_aggregate &&
        rxpt_patternReaderIo_req_bits_burstMode == rxpt_is_burst &&
        rxpt_patternReaderIo_req_bits_patternUi ==
          compared_ui(rxpt_patternReaderIo_req_bits_patternType, rxpt_burst_count,
                      rxpt_idle_count, rxpt_is_burst, rxpt_iteration_count) &&
        rxpt_patternReaderIo_req_bits_patternType == rxpt_pattern
  );

  assert_d2c_rxew_reader_setup: assert property (
      rxew_patternReaderIo_req_valid |->
        rxew_patternReaderIo_req_bits_errorThreshold == rxew_threshold &&
        rxew_patternReaderIo_req_bits_comparisonMode == rxew_is_aggregate &&
        rxew_patternReaderIo_req_bits_burstMode == rxew_is_burst &&
        rxew_patternReaderIo_req_bits_patternUi ==
          compared_ui(rxew_patternReaderIo_req_bits_patternType, rxew_burst_count,
                      rxew_idle_count, rxew_is_burst, rxew_iteration_count) &&
        rxew_patternReaderIo_req_bits_patternType == rxew_pattern
  );

  // Missing burst looks like a longer gap, so the reader must have the number
  // of bursts. It is in the start req of the test, which is the remote req when
  // the remote die sends, and the local req when the local die requested the
  // pattern.
  //
  // Test ends with its results even if the reader cannot follow its bursts.
  // So the covers take every length up to nine groups, and too little idle time
  // after a long burst. A burst that ends within a word has a known length with
  // exactly enough idle time, and an unknown one with less.
  //
  // Idle Count gives the position in a group at which the next burst
  // starts.
  `define D2C_BURST_CHECKS(engine_prefix) \
    assert_d2c_burst_count_``engine_prefix: assert property ( \
      engine_prefix``_patternReaderIo_req_valid |-> \
        engine_prefix``_patternReaderIo_req_bits_iterationCount == \
            engine_prefix``_iteration_count); \
    assert_d2c_idle_ui_``engine_prefix: assert property ( \
      engine_prefix``_patternReaderIo_req_valid |-> \
        engine_prefix``_patternReaderIo_req_bits_idleUi == \
            engine_prefix``_idle_count[2:0]); \
    cover_d2c_four_bursts_``engine_prefix: cover property ( \
      engine_prefix``_patternReaderIo_req_valid && engine_prefix``_is_burst && \
          engine_prefix``_iteration_count == 16'd4); \
    cover_d2c_four_then_two_bursts_``engine_prefix: cover property ( \
      engine_prefix``_patternReaderIo_req_valid && engine_prefix``_is_burst && \
          engine_prefix``_iteration_count == 16'd4 ##1 \
        engine_prefix``_patternReaderIo_req_valid [->1] \
            ##0 engine_prefix``_is_burst && \
        engine_prefix``_iteration_count == 16'd2); \
    for (genvar c = 1; c <= 9; c++) begin : g_burst_count_``engine_prefix \
      cover_d2c_four_bursts_complete: cover property ( \
        engine_prefix``_reader_req_accepted && engine_prefix``_is_burst && \
            engine_prefix``_iteration_count == 16'd4 && \
          engine_prefix``_burst_count == 16'(c * 8) && \
              engine_prefix``_idle_count == 16'd4 ##[1:$] \
          engine_prefix``_done && engine_prefix``_start); \
    end \
    for (genvar i = 0; i <= 3; i++) begin : g_idle_count_``engine_prefix \
      cover_d2c_short_idle_completes: cover property ( \
        engine_prefix``_reader_req_accepted && engine_prefix``_is_burst && \
            engine_prefix``_iteration_count == 16'd4 && \
          engine_prefix``_burst_count == 16'd1024 && \
              engine_prefix``_idle_count == 16'(i) ##[1:$] \
          engine_prefix``_done && engine_prefix``_start); \
    end \
    for (genvar c = 1; 8 * c < SER_RATIO; c++) begin : \
        g_partial_word_``engine_prefix \
      cover_d2c_partial_word_burst_named: cover property ( \
        engine_prefix``_reader_req_accepted && engine_prefix``_is_burst && \
            engine_prefix``_iteration_count == 16'd4 && \
          engine_prefix``_patternReaderIo_req_bits_patternUi == 16'(8 * c) && \
          engine_prefix``_idle_count == 16'(SER_RATIO - 8 * c) ##[1:$] \
          engine_prefix``_done && engine_prefix``_start); \
      cover_d2c_partial_word_burst_refused: cover property ( \
        engine_prefix``_reader_req_accepted && engine_prefix``_is_burst && \
            engine_prefix``_burst_count == 16'(8 * c) && \
          engine_prefix``_idle_count == 16'(SER_RATIO - 8 * c - 1) && \
          engine_prefix``_patternReaderIo_req_bits_patternUi == '0); \
    end
  `D2C_BURST_CHECKS(txptr)
  `D2C_BURST_CHECKS(txewr)
  `D2C_BURST_CHECKS(rxpt)
  `D2C_BURST_CHECKS(rxew)
  `undef D2C_BURST_CHECKS

  // MBINIT.REPAIRMB passes a Lane on 16 consecutive Per Lane ID iterations and
  // compares per Lane, regardless of the start req. Every other test counts
  // errors against the threshold.
  logic txptr_detection;
  assign txptr_detection = txptr_detectIterations &&
    txptr_patternReaderIo_req_bits_patternType == PER_LANE_ID;

  // Only the test in MBINIT requests detection, for its whole duration
  // (link_training_sm `assert_link_training_detect_mode_held`)
  assume_d2c_txptr_detection_stable: assume property (
      txptr_start && $past(txptr_start) |-> $stable(txptr_detectIterations)
  );

  assert_d2c_txptr_consecutive_only_for_detection: assert property (
      txptr_patternReaderIo_req_valid |->
        txptr_patternReaderIo_req_bits_doConsecutiveCount == txptr_detection
  );

  assert_d2c_txewr_counts_against_threshold: assert property (
      txewr_patternReaderIo_req_valid |->
        !txewr_patternReaderIo_req_bits_doConsecutiveCount
  );

  assert_d2c_rxpt_counts_against_threshold: assert property (
      rxpt_patternReaderIo_req_valid |->
        !rxpt_patternReaderIo_req_bits_doConsecutiveCount
  );

  assert_d2c_rxew_counts_against_threshold: assert property (
      rxew_patternReaderIo_req_valid |->
        !rxew_patternReaderIo_req_bits_doConsecutiveCount
  );

  cover_d2c_txptr_detection_with_aggregate: cover property (
      txptr_patternReaderIo_req_valid && txptr_detection && txptr_is_aggregate
  );

  assert_d2c_txpt_writer_pattern: assert property (
      txpt_patternWriterIo_req_valid |->
        txpt_patternWriterIo_req_bits_patternType == txpt_pattern
  );

  assert_d2c_txew_writer_pattern: assert property (
      txew_patternWriterIo_req_valid |->
        txew_patternWriterIo_req_bits_patternType == txew_pattern
  );

  assert_d2c_rxptr_writer_pattern: assert property (
      rxptr_patternWriterIo_req_valid |->
        (!rxptr_pattern_defined ||
         rxptr_patternWriterIo_req_bits_patternType == rxptr_pattern)
  );

  assert_d2c_rxewr_writer_pattern: assert property (
      rxewr_patternWriterIo_req_valid |->
        (!rxewr_pattern_defined ||
         rxewr_patternWriterIo_req_bits_patternType == rxewr_pattern)
  );

  // Each Transmitter sends for as long as the start req of the test states,
  // local or remote. Data bits 10 to 58 are the mode, Burst Count, Idle Count
  // and Iteration Count.
  `define D2C_WRITER_MODE(engine_prefix) { \
      engine_prefix``_patternWriterIo_req_bits_mode_iterationCount, \
    engine_prefix``_patternWriterIo_req_bits_mode_idleCount, \
    engine_prefix``_patternWriterIo_req_bits_mode_burstCount, \
    engine_prefix``_patternWriterIo_req_bits_mode_burstMode}
  logic [48:0] rxptr_writer_mode, rxewr_writer_mode;
  always_ff @(posedge clk) begin
    if (`D2C_RECEIVED(rxptr, 8'h85, 8'h07)) begin
      rxptr_writer_mode <= rxptr_sbLaneIo_rx_bits_data[122:74];
    end
    if (`D2C_RECEIVED(rxewr, 8'h85, 8'h0A)) begin
      rxewr_writer_mode <= rxewr_sbLaneIo_rx_bits_data[122:74];
    end
  end

  assert_d2c_txpt_writer_length: assert property (
      txpt_patternWriterIo_req_valid |->
          `D2C_WRITER_MODE(txpt) == txpt_params[58:10]
  );

  assert_d2c_txew_writer_length: assert property (
      txew_patternWriterIo_req_valid |->
          `D2C_WRITER_MODE(txew) == txew_params[58:10]
  );

  assert_d2c_rxptr_writer_length: assert property (
      rxptr_patternWriterIo_req_valid |->
          `D2C_WRITER_MODE(rxptr) == rxptr_writer_mode
  );

  assert_d2c_rxewr_writer_length: assert property (
      rxewr_patternWriterIo_req_valid |->
          `D2C_WRITER_MODE(rxewr) == rxewr_writer_mode
  );

  cover_d2c_rxptr_repeated_bursts: cover property (
      rxptr_patternWriterIo_req_valid && rxptr_writer_mode[0] &&
          rxptr_writer_mode[48:33] > 1
  );

  cover_d2c_rxewr_continuous_8192_ui: cover property (
      rxewr_patternWriterIo_req_valid && !rxewr_writer_mode[0] &&
        rxewr_writer_mode[16:1] == 16'd8192
  );

  // Verdict of each reader, held until the next request
  logic [15:0] txewr_lanes, rxpt_lanes, rxew_lanes;
  assign txewr_lanes =
      `D2C_LANES(txewr_patternReaderIo_resp_bits_perLaneStatusBits_);
  assign rxpt_lanes =
      `D2C_LANES(rxpt_patternReaderIo_resp_bits_perLaneStatusBits_);
  assign rxew_lanes =
      `D2C_LANES(rxew_patternReaderIo_resp_bits_perLaneStatusBits_);

  // Each results resp carries the verdict of the reader, with a Lane outside
  // the Receiver width reported as failed. The LTSM holds the width throughout
  // a test.
  assume_d2c_txptr_lane_mask_stable: assume property (
      txptr_start && $past(txptr_start) |-> $stable(txptr_rxLaneMask)
  );

  assume_d2c_txewr_lane_mask_stable: assume property (
      txewr_start && $past(txewr_start) |-> $stable(txewr_rxLaneMask)
  );

  assume_d2c_rxew_lane_mask_stable: assume property (
      rxew_start && $past(rxew_start) |-> $stable(rxew_rxLaneMask)
  );
  logic [15:0] txptr_lanes;
  assign txptr_lanes =
      `D2C_LANES(txptr_patternReaderIo_resp_bits_perLaneStatusBits_);

  assert_d2c_txptr_result_resp: assert property (
      `D2C_OFFERED(txptr, 8'h8A, 8'h03) |->
        is_result_resp_correct(txptr_sbLaneIo_tx_bits_data, txptr_pattern,
            txptr_lanes,
                               txptr_rxLaneMask,
                               txptr_patternReaderIo_resp_bits_aggregateStatus,
                               txptr_patternReaderIo_resp_bits_validStatus)
  );

  assert_d2c_txewr_result_resp: assert property (
      `D2C_OFFERED(txewr, 8'h8A, 8'h03) |->
        is_result_resp_correct(txewr_sbLaneIo_tx_bits_data, txewr_pattern,
            txewr_lanes,
                               txewr_rxLaneMask,
                               txewr_patternReaderIo_resp_bits_aggregateStatus,
                               txewr_patternReaderIo_resp_bits_validStatus)
  );

  assert_d2c_rxew_result_resp: assert property (
      `D2C_OFFERED(rxew, 8'h8A, 8'h0B) |->
        is_result_resp_correct(rxew_sbLaneIo_tx_bits_data, rxew_pattern,
            rxew_lanes,
                               rxew_rxLaneMask,
                               rxew_patternReaderIo_resp_bits_aggregateStatus,
                               rxew_patternReaderIo_resp_bits_validStatus)
  );

  cover_d2c_txptr_masked_lane_result: cover property (
      `D2C_SENT(txptr, 8'h8A, 8'h03) && txptr_pattern != VALTRAIN &&
        |(txptr_lanes & ~txptr_rxLaneMask)
  );

  cover_d2c_txewr_masked_lane_result: cover property (
      `D2C_SENT(txewr, 8'h8A, 8'h03) && |(txewr_lanes & ~txewr_rxLaneMask)
  );

  cover_d2c_rxew_masked_lane_result: cover property (
      `D2C_SENT(rxew, 8'h8A, 8'h0B) && |(rxew_lanes & ~rxew_rxLaneMask)
  );

  cover_d2c_txptr_valid_fails_data_test: cover property (
      `D2C_SENT(txptr, 8'h8A, 8'h03) && txptr_pattern != VALTRAIN &&
        !txptr_sbLaneIo_tx_bits_data[45] &&
        txptr_sbLaneIo_tx_bits_data[79:64] == '1
  );

  cover_d2c_txewr_valtrain_result: cover property (
      `D2C_SENT(txewr, 8'h8A, 8'h03) && txewr_pattern == VALTRAIN
  );

  cover_d2c_rxew_lane_fails: cover property (
      `D2C_SENT(rxew, 8'h8A, 8'h0B) && rxew_sbLaneIo_tx_bits_data[79:64] != '1
  );

  // Last results resp that each requester accepted, and the edges of the last
  // completed sweep
  logic [127:0] txpt_result_resp, txew_result_resp, rxewr_result_resp;
  logic [15:0] remote_edges_q;
  logic remote_edges_seen;
  always_ff @(posedge clk) begin
    if (`D2C_RECEIVED(txpt, 8'h8A, 8'h03)) begin
      txpt_result_resp <= txpt_sbLaneIo_rx_bits_data;
    end
    if (`D2C_RECEIVED(txew, 8'h8A, 8'h03)) begin
      txew_result_resp <= txew_sbLaneIo_rx_bits_data;
    end
    if (`D2C_RECEIVED(rxewr, 8'h8A, 8'h0B)) begin
      rxewr_result_resp <= rxewr_sbLaneIo_rx_bits_data;
    end
    if (`D2C_RECEIVED(rxew, 8'h81, 8'h0C)) begin
      remote_edges_q <= rxew_sbLaneIo_rx_bits_data[79:64];
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) remote_edges_seen <= 1'b0;
    else if (`D2C_RECEIVED(rxew, 8'h81, 8'h0C)) remote_edges_seen <= 1'b1;
  end

  // Host receives the results that the remote die sent, in the mode of the
  // test
  assert_d2c_txpt_host_result: assert property (
      txpt_txInitPtTestResults_valid |->
        is_host_result_correct(`D2C_LANES(txpt_txInitPtTestResults_bits_lanes_),
          txpt_txInitPtTestResults_bits_validPass,
          txpt_txInitPtTestResults_bits_cumulative_valid,
          txpt_txInitPtTestResults_bits_cumulative_bits, txpt_is_aggregate,
              txpt_pattern_q,
          txpt_result_resp[79:64], txpt_result_resp[44], txpt_result_resp[45])
  );

  assert_d2c_txew_host_result: assert property (
      txew_txInitEyeWidthSweepResults_valid |->
        is_host_result_correct(`D2C_LANES(
            txew_txInitEyeWidthSweepResults_bits_lanes_),
          txew_txInitEyeWidthSweepResults_bits_validPass,
          txew_txInitEyeWidthSweepResults_bits_cumulative_valid,
          txew_txInitEyeWidthSweepResults_bits_cumulative_bits, txew_is_aggregate,
          txew_pattern_q, txew_result_resp[79:64], txew_result_resp[44],
              txew_result_resp[45])
  );

  assert_d2c_rxewr_host_result: assert property (
      rxewr_rxEyeWidthSweepRemoteResults_valid |->
        is_host_result_correct(`D2C_LANES(
            rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_),
          rxewr_rxEyeWidthSweepRemoteResults_bits_validPass,
          rxewr_rxEyeWidthSweepRemoteResults_bits_cumulative_valid,
          rxewr_rxEyeWidthSweepRemoteResults_bits_cumulative_bits,
              rxewr_is_aggregate,
          rxewr_pattern, rxewr_result_resp[79:64], rxewr_result_resp[44],
              rxewr_result_resp[45])
  );

  // In the Rx tests the host receives the verdict of the local Receiver
  assert_d2c_rxpt_host_result: assert property (
      rxpt_rxInitPtTestLocalResults_valid |->
        is_host_result_correct(`D2C_LANES(
            rxpt_rxInitPtTestLocalResults_bits_lanes_),
          rxpt_rxInitPtTestLocalResults_bits_validPass,
          rxpt_rxInitPtTestLocalResults_bits_cumulative_valid,
          rxpt_rxInitPtTestLocalResults_bits_cumulative_bits, rxpt_is_aggregate,
          rxpt_pattern_q, rxpt_lanes,
              rxpt_patternReaderIo_resp_bits_aggregateStatus,
          rxpt_patternReaderIo_resp_bits_validStatus)
  );

  // In a sweep a local result passes if it passed at any step, because the
  // remote die sweeps its clock to find the passing range
  logic [15:0] rxew_passed_lanes;
  logic rxew_passed_cumulative, rxew_passed_valid;
  always_ff @(posedge clk) begin
    if (`D2C_SENT(rxew, 8'h85, 8'h0A)) begin
      rxew_passed_lanes <= '0;
      rxew_passed_cumulative <= 1'b0;
      rxew_passed_valid <= 1'b0;
    end else if (`D2C_SENT(rxew, 8'h8A, 8'h0B)) begin
      rxew_passed_lanes <= rxew_passed_lanes | rxew_lanes;
      rxew_passed_cumulative <= rxew_passed_cumulative ||
        rxew_patternReaderIo_resp_bits_aggregateStatus;
      rxew_passed_valid <= rxew_passed_valid ||
        rxew_patternReaderIo_resp_bits_validStatus;
    end
  end

  assert_d2c_rxew_host_result: assert property (
      rxew_rxInitEyeWidthSweepResults_valid |->
        is_host_result_correct(`D2C_LANES(
            rxew_rxInitEyeWidthSweepResults_bits_lanes_),
          rxew_rxInitEyeWidthSweepResults_bits_validPass,
          rxew_rxInitEyeWidthSweepResults_bits_cumulative_valid,
          rxew_rxInitEyeWidthSweepResults_bits_cumulative_bits, rxew_is_aggregate,
          rxew_pattern_q, rxew_passed_lanes, rxew_passed_cumulative,
              rxew_passed_valid)
  );

  // Remote edges for the local Receiver are those sent by the sweep done
  // message
  logic [15:0] remote_edges;
  assign remote_edges = `D2C_RECEIVED(rxew, 8'h81, 8'h0C) ?
    rxew_sbLaneIo_rx_bits_data[79:64] : remote_edges_q;

  assert_d2c_rxew_host_edges: assert property (
      rxew_remoteEyeEdges_valid |->
        (remote_edges_seen || `D2C_RECEIVED(rxew, 8'h81, 8'h0C)) &&
        rxew_remoteEyeEdges_bits_right == remote_edges[15:8] &&
        rxew_remoteEyeEdges_bits_left == remote_edges[7:0]
  );

  cover_d2c_rxew_host_edges: cover property (
      rxew_remoteEyeEdges_valid && rxew_remoteEyeEdges_bits_left != '0
  );

  cover_d2c_txpt_valtrain_host_result: cover property (
      txpt_txInitPtTestResults_valid && txpt_pattern_q == VALTRAIN &&
          !txpt_is_aggregate
  );

  cover_d2c_rxpt_aggregate_host_result: cover property (
      rxpt_rxInitPtTestLocalResults_valid && rxpt_is_aggregate
  );

  // Remote die compares all Lanes together. Either all pass, or each Lane
  // passes and the combined errors exceed the threshold.
  cover_d2c_rxewr_aggregate_pass: cover property (
      rxewr_rxEyeWidthSweepRemoteResults_valid &&
      rxewr_rxEyeWidthSweepRemoteResults_bits_cumulative_valid &&
      rxewr_rxEyeWidthSweepRemoteResults_bits_cumulative_bits &&
      `D2C_LANES(rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_) == '1
  );

  cover_d2c_rxewr_aggregate_fail_lanes_pass: cover property (
      rxewr_rxEyeWidthSweepRemoteResults_valid &&
      rxewr_rxEyeWidthSweepRemoteResults_bits_cumulative_valid &&
      !rxewr_rxEyeWidthSweepRemoteResults_bits_cumulative_bits &&
      `D2C_LANES(rxewr_rxEyeWidthSweepRemoteResults_bits_lanes_) == '1
  );

  assume_d2c_tuner_answers_phase_req: assume property (
      rxptr_txClockPhase_req_valid |->
        s_eventually (rxptr_txClockPhase_done || !rxptr_txClockPhase_req_valid)
  );

  `undef D2C_SENT
  `undef D2C_OFFERED
  `undef D2C_RECEIVED
  `undef D2C_LANES

endmodule

bind D2CEnginesView d2c_engines_fv u_fv (.*);

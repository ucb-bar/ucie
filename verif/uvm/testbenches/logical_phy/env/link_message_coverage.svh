// Messages of the PHY itself, in each direction. Messages of the Adapter
// are only forwarded, and the Adapter testbench covers them
class link_message_coverage extends uvm_subscriber #(sideband_packet);
  `uvm_component_utils(link_message_coverage)

  covergroup messages with function sample(sideband_msg_e message,
                                           sideband_direction_e way,
                                           bit is_stall);
    option.per_instance = 1;
    option.comment = "Messages of RDI and of the training, each way";
    direction: coverpoint way;
    name: coverpoint message {
      bins rdi[] = {[SidebandMsgLinkMgmtRdiReqActive:SidebandMsgLinkMgmtRdiRspDisable]};
      bins training[] = {
        [SidebandMsgStartTxInitDToCPointTestReq:SidebandMsgRecalTrackTxAdjustResp]};

      // This die has no power states and refuses all of them
      ignore_bins never_granted = {SidebandMsgLinkMgmtRdiRspL1, SidebandMsgLinkMgmtRdiRspL2};

      // For another package, a rate above 32 GT/s, several modules or a feature
      // that the design doesn't support
      ignore_bins never_sent = {
        SidebandMsgMbInitParamSbfeReq, SidebandMsgMbInitParamSbfeResp,
        SidebandMsgMbInitRepairClkApplyRepairReq, SidebandMsgMbInitRepairClkApplyRepairResp,
        SidebandMsgMbInitRepairClkCheckRepairInitReq,
        SidebandMsgMbInitRepairClkCheckRepairInitResp,
        SidebandMsgMbInitRepairClkCheckResultsReq, SidebandMsgMbInitRepairClkCheckResultsResp,
        SidebandMsgMbInitRepairValApplyRepairReq, SidebandMsgMbInitRepairValApplyRepairResp,
        SidebandMsgMbInitRepairMbApplyRepairReq, SidebandMsgMbInitRepairMbApplyRepairResp,
        SidebandMsgMbTrainLinkSpeedMultiModuleDisableModuleResp,
        SidebandMsgMbTrainRepairApplyRepairReq, SidebandMsgMbTrainRepairApplyRepairResp,
        SidebandMsgMbTrainRxDeskewEqPresetReq, SidebandMsgMbTrainRxDeskewEqPresetResp,
        SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Req,
        SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Resp,
        SidebandMsgMbTrainRxClkCalTcknLShiftReq, SidebandMsgMbTrainRxClkCalTcknLShiftResp};
    }
    stall: coverpoint is_stall;
    each_way: cross name, direction {
      // Design never requests a power state, so no request is refused
      ignore_bins never_requested =
          binsof(name) intersect {SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2} &&
          binsof(direction) intersect {SidebandDirectionToRemote} ||
          binsof(name) intersect {SidebandMsgLinkMgmtRdiRspPmnak} &&
          binsof(direction) intersect {SidebandDirectionFromRemote};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    messages = new();
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern || t.message == SidebandMsgUndefined ||
        t.direction == SidebandDirectionFromRemote && !counts_for_design(t)) return;
    messages.sample(t.message, t.direction, t.is_stall());
  endfunction
endclass

// Covers the types and the fields of the packets
class sideband_packet_coverage extends uvm_subscriber #(sideband_packet);
  `uvm_component_utils(sideband_packet_coverage)

  local sideband_packet packet;

  covergroup packet_types;
    option.per_instance = 1;
    option.comment = "packet types";
    direction: coverpoint packet.direction;
    opcode: coverpoint packet.opcode {
      ignore_bins unsupported = {
        SidebandOpcodeDmsRead32, SidebandOpcodeDmsWrite32, SidebandOpcodeDmsRead64,
        SidebandOpcodeDmsWrite64,
        SidebandOpcodeManagementWithoutData, SidebandOpcodeManagementWithData,
        SidebandOpcodePriorityPacketMore,
        SidebandOpcodePriorityPacketLast};
    }
    opcode_by_direction: cross opcode, direction;
  endgroup

  covergroup register_requests;
    option.per_instance = 1;
    option.comment = "register access requests";
    byte_enable: coverpoint packet.byte_enable {
      bins none = {0};
      bins lower_word = {8'h0F};
      bins all_bytes = {8'hFF};
      bins partial = default;
    }
    locator: coverpoint packet.address[23:20] {
      bins first = {0};
      bins memory = {[1:3]};
      bins shadowed = {15};
      bins reserved = {[4:14]};
    }
    poison: coverpoint packet.poison;
  endgroup

  covergroup completions;
    option.per_instance = 1;
    option.comment = "register access completions";
    status: coverpoint packet.status;
    opcode: coverpoint packet.opcode {
      bins forms[] = {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                      SidebandOpcodeCompletionWith64Data};
    }
    form_by_status: cross opcode, status {
      ignore_bins short_refusal =
          binsof(opcode) intersect {SidebandOpcodeCompletionWith32Data} &&
          binsof(status) intersect {SidebandStatusUnsupportedRequest, SidebandStatusCompleterAbort};
      ignore_bins abort_without_data =
          binsof(opcode) intersect {SidebandOpcodeCompletionWithoutData} &&
          binsof(status) intersect {SidebandStatusCompleterAbort};
    }
  endgroup

  covergroup messages;
    option.per_instance = 1;
    option.comment = "messages with and without data";
    direction: coverpoint packet.direction;
    message: coverpoint packet.message {
      // Always refused, as power management is not implemented and Raw Format
      // has no parity feature
      ignore_bins never_granted = {
        SidebandMsgLinkMgmtRdiRspL1, SidebandMsgLinkMgmtRdiRspL2, SidebandMsgLinkMgmtAdapter0RspL1,
        SidebandMsgLinkMgmtAdapter0RspL2, SidebandMsgParityFeatureAck};
      ignore_bins out_of_scope = {
        SidebandMsgLinkMgmtAdapter1ReqActive,
        SidebandMsgLinkMgmtAdapter1ReqL1,
        SidebandMsgLinkMgmtAdapter1ReqL2,
        SidebandMsgLinkMgmtAdapter1ReqLinkReset,
        SidebandMsgLinkMgmtAdapter1ReqDisable,
        SidebandMsgLinkMgmtAdapter1RspActive,
        SidebandMsgLinkMgmtAdapter1RspPmnak,
        SidebandMsgLinkMgmtAdapter1RspL1,
        SidebandMsgLinkMgmtAdapter1RspL2,
        SidebandMsgLinkMgmtAdapter1RspLinkReset,
        SidebandMsgLinkMgmtAdapter1RspDisable,
        SidebandMsgMbInitRepairClkApplyRepairReq,
        SidebandMsgMbInitRepairClkApplyRepairResp,
        SidebandMsgMbInitRepairClkCheckRepairInitReq,
        SidebandMsgMbInitRepairClkCheckRepairInitResp,
        SidebandMsgMbInitRepairClkCheckResultsReq,
        SidebandMsgMbInitRepairClkCheckResultsResp,
        SidebandMsgMbInitRepairValApplyRepairReq,
        SidebandMsgMbInitRepairValApplyRepairResp,
        SidebandMsgMbInitRepairMbApplyRepairReq,
        SidebandMsgMbInitRepairMbApplyRepairResp,
        SidebandMsgMbTrainLinkSpeedMultiModuleDisableModuleResp,
        SidebandMsgMbTrainRepairApplyRepairReq,
        SidebandMsgMbTrainRepairApplyRepairResp,
        SidebandMsgMbTrainRxDeskewEqPresetReq,
        SidebandMsgMbTrainRxDeskewEqPresetResp,
        SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Req,
        SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Resp,
        SidebandMsgMbTrainRxClkCalTcknLShiftReq,
        SidebandMsgMbTrainRxClkCalTcknLShiftResp,
        SidebandMsgAdvCapCxl,
        SidebandMsgFinCapCxl,
        SidebandMsgMultiProtAdvCapAdapter,
        SidebandMsgMultiProtFinCapAdapter,
        SidebandMsgUndefined};
    }
    message_by_direction: cross message, direction;
    stall: coverpoint packet.is_stall();
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_types = new();
    register_requests = new();
    completions = new();
    messages = new();
  endfunction

  virtual function void write(sideband_packet t);
    packet = t;
    if (packet.is_clock_pattern) return;
    packet_types.sample();
    if (is_register_request(packet.opcode)) register_requests.sample();
    if (is_completion(packet.opcode)) completions.sample();
    if (is_message(packet.opcode)) messages.sample();
  endfunction
endclass

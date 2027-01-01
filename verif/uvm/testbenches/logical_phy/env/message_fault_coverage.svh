// Which message of the remote was corrupted, in which state and by which fault
class message_fault_coverage extends uvm_subscriber #(message_spoiler);
  `uvm_component_utils(message_fault_coverage)

  covergroup faults with function sample(message_fault_e kind,
                                         training_state_e where,
                                         sideband_msg_e struck,
                                         bit stays_silent);
    option.per_instance = 1;
    option.comment = "LTSM-02, TRAINERROR-05, SB-PAR-01, SB-SINK-01";
    fault: coverpoint kind;
    state: coverpoint where {
      bins state[] = {[StateSbInit:StateLinkInit], StatePhyRetrain};
      bins active = {StateActive};
    }

    // Training messages of this package at up to 32 GT/s. The spoiler
    // excludes the start of SBINIT and the end of a training
    message: coverpoint struck {
      bins test[] = {[SidebandMsgStartTxInitDToCPointTestReq:
                      SidebandMsgEndRxInitDToCEyeSweepResp]};
      bins training[] = {
        [SidebandMsgSbInitDoneReq:SidebandMsgMbTrainRepairApplyDegradeResp],
        SidebandMsgPhyRetrainRetrainStartReq, SidebandMsgPhyRetrainRetrainStartResp};
      ignore_bins never_sent = {
        SidebandMsgMbInitParamSbfeReq, SidebandMsgMbInitParamSbfeResp,
        SidebandMsgMbInitRepairClkApplyRepairReq, SidebandMsgMbInitRepairClkApplyRepairResp,
        SidebandMsgMbInitRepairClkCheckRepairInitReq,
        SidebandMsgMbInitRepairClkCheckRepairInitResp,
        SidebandMsgMbInitRepairClkCheckResultsReq, SidebandMsgMbInitRepairClkCheckResultsResp,
        SidebandMsgMbInitRepairValApplyRepairReq, SidebandMsgMbInitRepairValApplyRepairResp,
        SidebandMsgMbInitRepairMbApplyRepairReq, SidebandMsgMbInitRepairMbApplyRepairResp,
        SidebandMsgMbTrainLinkSpeedMultiModuleDisableModuleResp,
        SidebandMsgMbTrainRepairApplyRepairReq, SidebandMsgMbTrainRepairApplyRepairResp};
    }
    end_unanswered: coverpoint stays_silent {
      option.comment = "TRAINERROR-06";
    }
    fault_by_state: cross fault, state {
      // LINKINIT has RDI messages, and those are only omitted or repeated
      ignore_bins rdi = binsof(state) intersect {StateLinkInit} &&
          !binsof(fault) intersect {MessageFaultNeverSent, MessageFaultRepeated};

      // ACTIVE has no training message
      ignore_bins active = binsof(state.active) &&
          !binsof(fault) intersect {MessageFaultParityError, MessageFaultPacketInData,
              MessageFaultPowerLoss};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    faults = new();
  endfunction

  virtual function void write(message_spoiler t);
    faults.sample(t.fault, t.state, t.struck_message, t.leaves_end_unanswered);
  endfunction
endclass

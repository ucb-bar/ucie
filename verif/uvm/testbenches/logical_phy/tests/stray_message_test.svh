// In Active the remote sends messages that the PHY doesn't use. A
// vendor-defined message has to be discarded and isn't an error. An unrequested
// response is logged once, and so is a message for another package, a higher
// rate or a feature that the design never offers, and one with an undefined
// code or subcode. None of them affects the link.
//
// Spec doesn't require the log entry. For undefined codes it is a decision
// for this design, and for the others a contract of this design
class stray_message_test extends link_up_test;
  localparam int unsigned MESSAGES = 12;
  localparam int unsigned UNKNOWN_CODES = 4;
  localparam realtime TIME_TO_LOG = 500ns;
  localparam logic [3:0] ACTIVE_CODE = 5;

  localparam sideband_msg_e VENDORS[] = '{
      SidebandMsgVendorDefined, SidebandMsgVendorDefinedWithData};
  localparam sideband_msg_e ANSWERS[] = '{
      SidebandMsgSbInitDoneResp, SidebandMsgMbInitCalDoneResp, SidebandMsgMbInitRepairMbEndResp,
      SidebandMsgMbTrainDataVrefEndResp, SidebandMsgMbTrainLinkSpeedDoneResp,
      SidebandMsgMbTrainRepairEndResp};

  // {MBTRAIN.RXDESKEW EQ Preset req} and its response have the codes of an exit
  // of LINKSPEED, so on the wires they are identical
  localparam sideband_msg_e FOREIGN[] = '{
      SidebandMsgMbInitParamSbfeReq, SidebandMsgMbInitParamSbfeResp,
      SidebandMsgMbInitRepairClkApplyRepairReq, SidebandMsgMbInitRepairClkApplyRepairResp,
      SidebandMsgMbInitRepairClkCheckRepairInitReq,
      SidebandMsgMbInitRepairClkCheckRepairInitResp,
      SidebandMsgMbInitRepairClkCheckResultsReq,
      SidebandMsgMbInitRepairClkCheckResultsResp, SidebandMsgMbInitRepairValApplyRepairReq,
      SidebandMsgMbInitRepairValApplyRepairResp, SidebandMsgMbInitRepairMbApplyRepairReq,
      SidebandMsgMbInitRepairMbApplyRepairResp,
      SidebandMsgMbTrainLinkSpeedMultiModuleDisableModuleResp,
      SidebandMsgMbTrainRepairApplyRepairReq, SidebandMsgMbTrainRepairApplyRepairResp,
      SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Req,
      SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Resp,
      SidebandMsgMbTrainRxClkCalTcknLShiftReq, SidebandMsgMbTrainRxClkCalTcknLShiftResp};

  `uvm_component_utils(stray_message_test)

  covergroup unexpected_messages with function sample(sideband_msg_e message,
                                         bit is_after_another);
    option.per_instance = 1;
    option.comment = "SB, messages for nobody";
    sent: coverpoint message {
      bins vendors[] = {SidebandMsgVendorDefined,
                        SidebandMsgVendorDefinedWithData};
      bins answers[] = {SidebandMsgSbInitDoneResp, SidebandMsgMbInitCalDoneResp,
                        SidebandMsgMbInitRepairMbEndResp, SidebandMsgMbTrainDataVrefEndResp,
                        SidebandMsgMbTrainLinkSpeedDoneResp, SidebandMsgMbTrainRepairEndResp};
      bins foreign[] = {
          SidebandMsgMbInitParamSbfeReq, SidebandMsgMbInitParamSbfeResp,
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
          SidebandMsgMbTrainRepairApplyRepairReq, SidebandMsgMbTrainRepairApplyRepairResp,
          SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Req,
          SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Resp,
          SidebandMsgMbTrainRxClkCalTcknLShiftReq,
          SidebandMsgMbTrainRxClkCalTcknLShiftResp};
    }
    flag_was_up: coverpoint is_after_another;
    all: cross sent, flag_was_up {
      ignore_bins one_is_enough = binsof(sent.foreign);
    }
  endgroup

  covergroup unknown_codes with function sample(
      remote_message_port::message_code_fault_e flaw);
    option.per_instance = 1;
    option.comment = "SB, messages with a code that has no meaning";
    kind: coverpoint flaw {
      ignore_bins none = {remote_message_port::MessageCodeFaultNone};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    unknown_codes = new();
    unexpected_messages = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.sideband.error_injection_enabled = 1;
  endfunction

  virtual task run_stimulus();
    expected_fault_catcher::allow("sideband_link_response_has_request", "*");
    foreach (FOREIGN[i]) allow_other_package(FOREIGN[i]);
    allow_unknown_code("sideband_packet_source_legal");
    allow_unknown_code("sideband_packet_destination_legal");
    allow_unknown_code("sideband_packet_message_defined");
    super.run_stimulus();
    wait (env.remote.status.state == StateActive);
    repeat (MESSAGES) begin
      if ($urandom_range(1))
        try_message(VENDORS[$urandom_range(VENDORS.size() - 1)], 0);
      else try_message(ANSWERS[$urandom_range(ANSWERS.size() - 1)], 1);
    end
    foreach (FOREIGN[i]) try_message(FOREIGN[i], 1);
    repeat (UNKNOWN_CODES) begin
      try_message(ANSWERS[$urandom_range(ANSWERS.size() - 1)], 1,
                  remote_message_port::MessageCodeFaultUnknownCode);
      try_message(ANSWERS[$urandom_range(ANSWERS.size() - 1)], 1,
                  remote_message_port::MessageCodeFaultUnknownSubcode);
    end
    exchange_data();
  endtask

  local function void allow_unknown_code(string rule_id);
    expected_fault_catcher::allow(rule_id, "*undefined message ",
                               "*.env.sideband.monitor.packet_checker");
  endfunction

  local function void allow_other_package(sideband_msg_e message);
    sideband_message_table messages = sideband_message_table::get();
    expected_fault_catcher::allow("sideband_packet_message_supported",
        {"expected a message this design supports, actual *",
         messages.describe(message).name},
        "*.env.sideband.monitor.packet_checker");
  endfunction

  local task try_message(sideband_msg_e message, int unsigned wanted,
                         remote_message_port::message_code_fault_e flaw =
                             remote_message_port::MessageCodeFaultNone);
    int unsigned events = 0;
    bit was_up = control_vif.has_unread_message;
    if (flaw == remote_message_port::MessageCodeFaultNone)
      unexpected_messages.sample(message, was_up);
    else unknown_codes.sample(flaw);
    fork
      begin
        fork
          forever begin
            @(control_vif.cb);
            if (control_vif.cb.has_fatal_packet === 1) events++;
          end
          begin
            env.remote.messages.send_unexpected_message(message, flaw);
            #(TIME_TO_LOG);
          end
        join_any
        disable fork;
      end
    join
    if (events != wanted)
      `uvm_error("unexpected_message_logged_once", $sformatf(
          "expected %0d entries in the error log for %s, actual %0d", wanted,
          message.name(), events))
    if (wanted != 0 && control_vif.has_unread_message !== 1)
      `uvm_error("unexpected_message_logged_once", $sformatf(
          "expected the bit of a message that wasn't consumed after %s, actual 0",
          message.name()))
    if (wanted == 0 && control_vif.has_unread_message !== was_up)
      `uvm_error("unexpected_message_logged_once", $sformatf(
          "expected no fault for %s, actual one", message.name()))
    if (control_vif.link_state !== ACTIVE_CODE)
      `uvm_error("unexpected_message_has_no_effect", $sformatf(
          "expected Active after %s, actual state %0d", message.name(),
          control_vif.link_state))
  endtask
endclass

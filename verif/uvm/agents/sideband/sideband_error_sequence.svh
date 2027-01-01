// Sends one illegal packet or exchange. Needs cfg.error_injection_enabled.
class sideband_error_sequence extends sideband_base_sequence;
  typedef enum int {
    ExchangeErrorPacketFault,
    ExchangeErrorResponseWithoutRequest,
    ExchangeErrorSecondLinkRequest,
    ExchangeErrorLinkErrorOverRequest,
    ExchangeErrorMessageOutOfScope,
    ExchangeErrorCompletionWithoutRequest,
    ExchangeErrorCompletionWithOtherBytes,
    ExchangeErrorCompletionOfOtherLength,
    ExchangeErrorAbortWithoutData,
    ExchangeErrorUnlistedLaneMap,
    ExchangeErrorUnlistedRetrainEncoding,
    ExchangeErrorUnlistedTestSetting,
    ExchangeErrorUnlistedLinkSpeed,
    ExchangeErrorUnlistedVoltageSwing,
    ExchangeErrorTagUsedTwice,
    ExchangeErrorTooManyAccesses
  } exchange_error_e;

  exchange_error_e exchange_error = ExchangeErrorPacketFault;
  sideband_error_e packet_error = SidebandErrorNone;

  // Larger than any credit count, as completions may return credits in between
  localparam int unsigned ACCESSES_TO_OVERRUN = 40;

  `uvm_object_utils(sideband_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    case (exchange_error)
      ExchangeErrorResponseWithoutRequest: send_message(SidebandMsgTrainErrorEntryResp);
      ExchangeErrorSecondLinkRequest: begin
        send_message(SidebandMsgLinkMgmtAdapter0ReqActive);
        send_message(SidebandMsgLinkMgmtAdapter0ReqLinkReset);
      end
      ExchangeErrorLinkErrorOverRequest: begin
        send_message(SidebandMsgLinkMgmtRdiReqActive);
        send_message(SidebandMsgLinkMgmtRdiReqLinkError);
      end
      ExchangeErrorMessageOutOfScope: send_message(SidebandMsgMbTrainRepairApplyRepairResp);
      ExchangeErrorCompletionWithoutRequest: send_faulty(SidebandOpcodeCompletionWithoutData);
      ExchangeErrorCompletionWithOtherBytes, ExchangeErrorCompletionOfOtherLength,
      ExchangeErrorAbortWithoutData: answer_wrongly();
      ExchangeErrorUnlistedLaneMap:
        send_with_info($urandom_range(1) ? SidebandMsgMbInitRepairMbApplyDegradeReq
                                         : SidebandMsgMbTrainRepairApplyDegradeReq,
                       $urandom_range(7, 6));
      ExchangeErrorUnlistedRetrainEncoding: begin
        bit [15:0] unlisted[] = '{0, 3, 5, 6, 7};
        send_with_info($urandom_range(1) ? SidebandMsgPhyRetrainRetrainStartReq
                                         : SidebandMsgPhyRetrainRetrainStartResp,
                       unlisted[$urandom_range(unlisted.size() - 1)]);
      end
      ExchangeErrorUnlistedTestSetting: send_unlisted_setting();
      ExchangeErrorUnlistedLinkSpeed:
        send_with_data($urandom_range(1) ? SidebandMsgMbInitParamConfigurationReq
                                         : SidebandMsgMbInitParamConfigurationResp,
                       64'hF, $urandom_range(15, 8));
      ExchangeErrorUnlistedVoltageSwing:
        send_with_data(SidebandMsgMbInitParamConfigurationReq, 64'h1F0,
                       ($urandom_range(1) ? 0 : $urandom_range(31, 17)) << 4);
      ExchangeErrorTagUsedTwice: repeat (2) send_access(0);
      ExchangeErrorTooManyAccesses:
        for (int unsigned i = 0; i < ACCESSES_TO_OVERRUN; i++) send_access(i);
      default:
        case (packet_error)
          SidebandErrorUpperDataSet:      send_faulty(SidebandOpcodeMemoryWrite32);
          SidebandErrorMisalignedAddress: send_faulty(SidebandOpcodeMemoryRead64);
          SidebandErrorReservedStatus:    send_faulty(SidebandOpcodeCompletionWithoutData);
          SidebandErrorBadMessageInfo, SidebandErrorUndefinedEncoding:
            send_faulty_message(SidebandMsgErrMsgFatal);
          SidebandErrorBadMessageData: send_faulty_message(SidebandMsgAdvCapAdapter);
          default:                     begin
            // Gap rule needs a packet before the one with the fault
            send_faulty(SidebandOpcodeMessageWithoutData, 0);
            send_faulty(SidebandOpcodeMemoryWrite64);
            send_message(SidebandMsgErrMsgFatal);
          end
        endcase
    endcase
  endtask

  // Needs a register access from the other side, and a remote that leaves the
  // response to this sequence
  local task answer_wrongly();
    sideband_packet request;
    sideband_packet completion = sideband_packet::type_id::create("completion");
    do heard.get(request);
    while (request.direction != SidebandDirectionToRemote ||
           !is_register_request(request.opcode));
    completion.set_completion(request, SidebandStatusSuccessfulCompletion);
    case (exchange_error)
      ExchangeErrorCompletionWithOtherBytes: completion.byte_enable ^= 1;
      ExchangeErrorCompletionOfOtherLength:
        completion.opcode = completion.opcode == SidebandOpcodeCompletionWith64Data ?
                            SidebandOpcodeCompletionWith32Data : SidebandOpcodeCompletionWith64Data;
      default: begin
        completion.opcode = SidebandOpcodeCompletionWithoutData;
        completion.status = SidebandStatusCompleterAbort;
      end
    endcase
    send_packet(completion);
  endtask

  local task send_faulty_message(sideband_msg_e message);
    sideband_packet packet = make_message(message);
    packet.error = packet_error;
    send_packet(packet);
  endtask

  // One field of the settings gets a value that the spec doesn't list
  local task send_unlisted_setting();
    sideband_msg_e tests[] = '{SidebandMsgStartTxInitDToCPointTestReq,
                                   SidebandMsgStartTxInitDToCEyeSweepReq,
                                   SidebandMsgStartRxInitDToCPointTestReq,
                                   SidebandMsgStartRxInitDToCEyeSweepReq};
    sideband_msg_e message = tests[$urandom_range(tests.size() - 1)];
    randcase
      1: send_with_data(message, 64'h3C0, $urandom_range(15, 3) << 6);
      1: send_with_data(message, 64'h38, $urandom_range(7, 1) << 3);
      1: send_with_data(message, 64'h7, $urandom_range(7, 2));
    endcase
  endtask

  local task send_with_info(sideband_msg_e message, bit [15:0] info);
    sideband_packet packet = make_message(message);
    packet.message_info = info;
    send_packet(packet);
  endtask

  // The other fields keep the values of a legal message
  local task send_with_data(sideband_msg_e kind, bit [63:0] field,
                            bit [63:0] value);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {opcode == SidebandOpcodeMessageWithData;
                                  message == kind;})
      `uvm_fatal("randomize", "message with data")
    packet.data = packet.data & ~field | value;
    send_packet(packet);
  endtask

  local task send_access(bit [4:0] used_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {opcode == SidebandOpcodeMemoryRead32; tag == used_tag;
                                  header_gap == 0;})
      `uvm_fatal("randomize", "access")
    send_packet(packet);
  endtask

  local task send_faulty(sideband_opcode_e kind, bit is_faulty = 1);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {opcode == kind;
                                  kind == SidebandOpcodeMessageWithoutData ->
                                      message == SidebandMsgErrMsgFatal;})
      `uvm_fatal("randomize", "faulty packet")
    if (is_faulty) packet.error = packet_error;
    send_packet(packet);
  endtask
endclass

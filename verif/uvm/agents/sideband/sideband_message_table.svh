typedef struct {
  string           name;
  bit [7:0]        code;
  bit [7:0]        subcode;
  bit [15:0]       info_mask;
  bit              may_stall;
  bit              has_data;
  bit [63:0]       data_mask;
  sideband_layer_e layer;
  bit              in_scope;
} sideband_message_s;

// Message encodings with the defined bits of MsgInfo and data. Out of scope
// are Advanced Package repair, rates above 32 GT/s, a second stack or module,
// and CXL.
class sideband_message_table;
  localparam bit NO_STALL = 0, ANSWERS_STALL = 1;
  localparam bit NO_DATA = 0, WITH_DATA = 1;
  localparam bit OUT_OF_SCOPE = 0, IN_SCOPE = 1;
  localparam bit [7:0] VENDOR_DEFINED_CODE = 8'hFF;
  localparam bit [15:0] MOST_CREDITS = 4;

  // Requests from the PHY end in 5h and their responses in Ah
  localparam bit [3:0] TRAINING_REQUEST = 4'h5;
  localparam bit [3:0] TRAINING_RESPONSE = 4'hA;

  local static sideband_message_table instance_handle;
  local sideband_message_s descriptions[sideband_msg_e];
  local sideband_msg_e by_encoding[bit [16:0]];

  static function sideband_message_table get();
    if (instance_handle == null) instance_handle = new();
    return instance_handle;
  endfunction

  local function void add(sideband_msg_e message, string name,
                          bit [7:0] code, bit [7:0] subcode,
                          bit [15:0] info_mask, bit may_stall,
                          bit has_data, bit [63:0] data_mask,
                          sideband_layer_e layer, bit in_scope);
    sideband_message_s entry;
    entry.name = name;
    entry.code = code;
    entry.subcode = subcode;
    entry.info_mask = info_mask;
    entry.may_stall = may_stall;
    entry.has_data = has_data;
    entry.data_mask = data_mask;
    entry.layer = layer;
    entry.in_scope = in_scope;
    descriptions[message] = entry;

    // Two pairs of messages share an encoding. The first one listed is the one
    // in scope.
    if (!by_encoding.exists({has_data, code, subcode}))
      by_encoding[{has_data, code, subcode}] = message;
  endfunction

  function sideband_message_s describe(sideband_msg_e message);
    return descriptions[message];
  endfunction

  function bit is_known(sideband_msg_e message);
    return descriptions.exists(message);
  endfunction

  function sideband_msg_e decode(bit has_data, bit [7:0] code,
                                     bit [7:0] subcode);
    if (code == VENDOR_DEFINED_CODE) subcode = 0;
    if (!by_encoding.exists({has_data, code, subcode}))
      return SidebandMsgUndefined;
    return by_encoding[{has_data, code, subcode}];
  endfunction

  // If the tables list values for MsgInfo, any other value is undefined.
  // Otherwise MsgInfo is reserved or vendor-defined, and every value is
  // accepted.
  function bit is_defined_info(sideband_msg_e message, bit [15:0] info);
    sideband_message_s entry = descriptions[message];
    if (message == SidebandMsgNopCrd) return info <= MOST_CREDITS;
    return !entry.may_stall || info == MESSAGE_STALL ||
           (info & ~entry.info_mask) == 0;
  endfunction

  // All other messages without a defined MsgInfo send zero there
  function bit has_reserved_info(sideband_msg_e message);
    return is_known(message) && !descriptions[message].has_data &&
           !descriptions[message].may_stall &&
           descriptions[message].code inside {8'h01, 8'h03, 8'h05, 8'h07,
                                              8'h09};
  endfunction

  function bit is_link_management_request(sideband_msg_e message);
    return is_known(message) && !descriptions[message].has_data &&
           descriptions[message].code inside {8'h01, 8'h03, 8'h05};
  endfunction

  function bit asks_for_sleep(sideband_msg_e message);
    return message inside {SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2,
                           SidebandMsgLinkMgmtAdapter0ReqL1, SidebandMsgLinkMgmtAdapter0ReqL2};
  endfunction

  function bit is_link_management_response(sideband_msg_e message);
    return is_known(message) && !descriptions[message].has_data &&
           descriptions[message].code inside {8'h02, 8'h04, 8'h06};
  endfunction

  function bit is_training_request(sideband_msg_e message);
    return is_known(message) && descriptions[message].code[7] &&
           descriptions[message].code[3:0] == TRAINING_REQUEST;
  endfunction

  function bit is_training_response(sideband_msg_e message);
    return is_known(message) && descriptions[message].code[7] &&
           descriptions[message].code != VENDOR_DEFINED_CODE &&
           descriptions[message].code[3:0] == TRAINING_RESPONSE;
  endfunction

  function bit is_request(sideband_msg_e message);
    return is_link_management_request(message) ||
           is_training_request(message) || message == SidebandMsgParityFeatureReq;
  endfunction

  function bit is_response(sideband_msg_e message);
    return is_link_management_response(message) ||
           is_training_response(message) ||
           message inside {SidebandMsgParityFeatureAck, SidebandMsgParityFeatureNak};
  endfunction

  // Standard response to a request. The caller may choose PMNAK or Nak
  // instead.
  function sideband_msg_e response_to(sideband_msg_e request);
    sideband_message_s entry = descriptions[request];
    bit [7:0] code;
    if (request == SidebandMsgParityFeatureReq) return SidebandMsgParityFeatureAck;
    code = is_training_request(request) ?
           {entry.code[7:4], TRAINING_RESPONSE} : entry.code + 8'h01;
    foreach (descriptions[message])
      if (is_response(message) && descriptions[message].code == code &&
          descriptions[message].subcode == entry.subcode)
        return message;
    return SidebandMsgUndefined;
  endfunction

  function bit answers(sideband_msg_e response, sideband_msg_e request);
    if (response == SidebandMsgParityFeatureNak) return request == SidebandMsgParityFeatureReq;
    if (response == SidebandMsgLinkMgmtRdiRspPmnak)
      return request inside {SidebandMsgLinkMgmtRdiReqL1, SidebandMsgLinkMgmtRdiReqL2};
    if (response == SidebandMsgLinkMgmtAdapter0RspPmnak)
      return request inside {SidebandMsgLinkMgmtAdapter0ReqL1,
                             SidebandMsgLinkMgmtAdapter0ReqL2};
    if (response == SidebandMsgLinkMgmtAdapter1RspPmnak)
      return request inside {SidebandMsgLinkMgmtAdapter1ReqL1,
                             SidebandMsgLinkMgmtAdapter1ReqL2};
    return response_to(request) == response;
  endfunction

  local function new();
    add(SidebandMsgNopCrd,
        "Nop.Crd",
        8'h00, 8'h00, 16'h0007, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiReqActive,
        "LinkMgmt.RDI.Req.Active",
        8'h01, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiReqL1,
        "LinkMgmt.RDI.Req.L1",
        8'h01, 8'h04, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiReqL2,
        "LinkMgmt.RDI.Req.L2",
        8'h01, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiReqLinkReset,
        "LinkMgmt.RDI.Req.LinkReset",
        8'h01, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiReqLinkError,
        "LinkMgmt.RDI.Req.LinkError",
        8'h01, 8'h0A, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiReqRetrain,
        "LinkMgmt.RDI.Req.Retrain",
        8'h01, 8'h0B, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiReqDisable,
        "LinkMgmt.RDI.Req.Disable",
        8'h01, 8'h0C, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiRspActive,
        "LinkMgmt.RDI.Rsp.Active",
        8'h02, 8'h01, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiRspPmnak,
        "LinkMgmt.RDI.Rsp.PMNAK",
        8'h02, 8'h02, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiRspL1,
        "LinkMgmt.RDI.Rsp.L1",
        8'h02, 8'h04, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiRspL2,
        "LinkMgmt.RDI.Rsp.L2",
        8'h02, 8'h08, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiRspLinkReset,
        "LinkMgmt.RDI.Rsp.LinkReset",
        8'h02, 8'h09, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiRspLinkError,
        "LinkMgmt.RDI.Rsp.LinkError",
        8'h02, 8'h0A, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiRspRetrain,
        "LinkMgmt.RDI.Rsp.Retrain",
        8'h02, 8'h0B, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtRdiRspDisable,
        "LinkMgmt.RDI.Rsp.Disable",
        8'h02, 8'h0C, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0ReqActive,
        "LinkMgmt.Adapter0.Req.Active",
        8'h03, 8'h01, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0ReqL1,
        "LinkMgmt.Adapter0.Req.L1",
        8'h03, 8'h04, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0ReqL2,
        "LinkMgmt.Adapter0.Req.L2",
        8'h03, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0ReqLinkReset,
        "LinkMgmt.Adapter0.Req.LinkReset",
        8'h03, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0ReqDisable,
        "LinkMgmt.Adapter0.Req.Disable",
        8'h03, 8'h0C, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0RspActive,
        "LinkMgmt.Adapter0.Rsp.Active",
        8'h04, 8'h01, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0RspPmnak,
        "LinkMgmt.Adapter0.Rsp.PMNAK",
        8'h04, 8'h02, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0RspL1,
        "LinkMgmt.Adapter0.Rsp.L1",
        8'h04, 8'h04, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0RspL2,
        "LinkMgmt.Adapter0.Rsp.L2",
        8'h04, 8'h08, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0RspLinkReset,
        "LinkMgmt.Adapter0.Rsp.LinkReset",
        8'h04, 8'h09, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter0RspDisable,
        "LinkMgmt.Adapter0.Rsp.Disable",
        8'h04, 8'h0C, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1ReqActive,
        "LinkMgmt.Adapter1.Req.Active",
        8'h05, 8'h01, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1ReqL1,
        "LinkMgmt.Adapter1.Req.L1",
        8'h05, 8'h04, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1ReqL2,
        "LinkMgmt.Adapter1.Req.L2",
        8'h05, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1ReqLinkReset,
        "LinkMgmt.Adapter1.Req.LinkReset",
        8'h05, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1ReqDisable,
        "LinkMgmt.Adapter1.Req.Disable",
        8'h05, 8'h0C, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1RspActive,
        "LinkMgmt.Adapter1.Rsp.Active",
        8'h06, 8'h01, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1RspPmnak,
        "LinkMgmt.Adapter1.Rsp.PMNAK",
        8'h06, 8'h02, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1RspL1,
        "LinkMgmt.Adapter1.Rsp.L1",
        8'h06, 8'h04, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1RspL2,
        "LinkMgmt.Adapter1.Rsp.L2",
        8'h06, 8'h08, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1RspLinkReset,
        "LinkMgmt.Adapter1.Rsp.LinkReset",
        8'h06, 8'h09, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgLinkMgmtAdapter1RspDisable,
        "LinkMgmt.Adapter1.Rsp.Disable",
        8'h06, 8'h0C, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgParityFeatureReq,
        "ParityFeature.Req",
        8'h07, 8'h00, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgParityFeatureAck,
        "ParityFeature.Ack",
        8'h08, 8'h00, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgParityFeatureNak,
        "ParityFeature.Nak",
        8'h08, 8'h01, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgErrMsgCorrectable,
        "ErrMsg Correctable",
        8'h09, 8'h00, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgErrMsgNonFatal,
        "ErrMsg Non-Fatal",
        8'h09, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgErrMsgFatal,
        "ErrMsg Fatal",
        8'h09, 8'h02, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgVendorDefined,
        "Vendor Defined Message",
        8'hFF, 8'h00, 16'hFFFF, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgVendorDefinedWithData,
        "Vendor Defined Message with data",
        8'hFF, 8'h00, 16'hFFFF, NO_STALL,
        WITH_DATA, 64'hFFFF_FFFF_FFFF_FFFF,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgStartTxInitDToCPointTestReq,
        "Start Tx Init D to C point test req",
        8'h85, 8'h01, 16'hFFFF, NO_STALL,
        WITH_DATA, 64'h0FFF_FFFF_FFFF_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgStartTxInitDToCPointTestResp,
        "Start Tx Init D to C point test resp",
        8'h8A, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLfsrClearErrorReq,
        "LFSR_clear_error req",
        8'h85, 8'h02, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgLfsrClearErrorResp,
        "LFSR_clear_error resp",
        8'h8A, 8'h02, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgTxInitDToCResultsReq,
        "Tx Init D to C results req",
        8'h85, 8'h03, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgTxInitDToCResultsResp,
        "Tx Init D to C results resp",
        8'h8A, 8'h03, 16'h0030, NO_STALL,
        WITH_DATA, 64'h0000_0000_0000_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgEndTxInitDToCPointTestReq,
        "End Tx Init D to C point test req",
        8'h85, 8'h04, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgEndTxInitDToCPointTestResp,
        "End Tx Init D to C point test resp",
        8'h8A, 8'h04, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgStartTxInitDToCEyeSweepReq,
        "Start Tx Init D to C eye sweep req",
        8'h85, 8'h05, 16'hFFFF, NO_STALL,
        WITH_DATA, 64'h0FFF_FFFF_FFFF_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgStartTxInitDToCEyeSweepResp,
        "Start Tx Init D to C eye sweep resp",
        8'h8A, 8'h05, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgEndTxInitDToCEyeSweepReq,
        "End Tx Init D to C eye sweep req",
        8'h85, 8'h06, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgEndTxInitDToCEyeSweepResp,
        "End Tx Init D to C eye sweep resp",
        8'h8A, 8'h06, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgStartRxInitDToCPointTestReq,
        "Start Rx Init D to C point test req",
        8'h85, 8'h07, 16'hFFFF, NO_STALL,
        WITH_DATA, 64'h0FFF_FFFF_FFFF_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgStartRxInitDToCPointTestResp,
        "Start Rx Init D to C point test resp",
        8'h8A, 8'h07, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRxInitDToCTxCountDoneReq,
        "Rx Init D to C Tx Count Done req",
        8'h85, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRxInitDToCTxCountDoneResp,
        "Rx Init D to C Tx Count Done resp",
        8'h8A, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgEndRxInitDToCPointTestReq,
        "End Rx Init D to C point test req",
        8'h85, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgEndRxInitDToCPointTestResp,
        "End Rx Init D to C point test resp",
        8'h8A, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgStartRxInitDToCEyeSweepReq,
        "Start Rx Init D to C eye sweep req",
        8'h85, 8'h0A, 16'hFFFF, NO_STALL,
        WITH_DATA, 64'h0FFF_FFFF_FFFF_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgStartRxInitDToCEyeSweepResp,
        "Start Rx Init D to C eye sweep resp",
        8'h8A, 8'h0A, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRxInitDToCResultsReq,
        "Rx Init D to C results req",
        8'h85, 8'h0B, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRxInitDToCResultsResp,
        "Rx Init D to C results resp",
        8'h8A, 8'h0B, 16'h0030, NO_STALL,
        WITH_DATA, 64'h0000_0000_0000_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRxInitDToCSweepDoneWithResults,
        "Rx Init D to C sweep done with results",
        8'h81, 8'h0C, 16'h0000, NO_STALL,
        WITH_DATA, 64'h0000_0000_0000_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgEndRxInitDToCEyeSweepReq,
        "End Rx Init D to C eye sweep req",
        8'h85, 8'h0D, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgEndRxInitDToCEyeSweepResp,
        "End Rx Init D to C eye sweep resp",
        8'h8A, 8'h0D, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgSbInitOutOfReset,
        "SBINIT out of Reset",
        8'h91, 8'h00, 16'h000F, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgSbInitDoneReq,
        "SBINIT done req",
        8'h95, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgSbInitDoneResp,
        "SBINIT done resp",
        8'h9A, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitParamConfigurationReq,
        "MBINIT.PARAM configuration req",
        8'hA5, 8'h00, 16'h0000, NO_STALL,
        WITH_DATA, 64'h0000_0000_0000_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitParamConfigurationResp,
        "MBINIT.PARAM configuration resp",
        8'hAA, 8'h00, 16'h0000, NO_STALL,
        WITH_DATA, 64'h0000_0000_0000_C60F,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitParamSbfeReq,
        "MBINIT.PARAM SBFE req",
        8'hA5, 8'h01, 16'h0000, NO_STALL,
        WITH_DATA, 64'h0000_0000_0000_001F,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitParamSbfeResp,
        "MBINIT.PARAM SBFE resp",
        8'hAA, 8'h01, 16'h0000, ANSWERS_STALL,
        WITH_DATA, 64'h0000_0000_0000_001F,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitCalDoneReq,
        "MBINIT.CAL Done req",
        8'hA5, 8'h02, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitCalDoneResp,
        "MBINIT.CAL Done resp",
        8'hAA, 8'h02, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairClkInitReq,
        "MBINIT.REPAIRCLK init req",
        8'hA5, 8'h03, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairClkInitResp,
        "MBINIT.REPAIRCLK init resp",
        8'hAA, 8'h03, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairClkResultReq,
        "MBINIT.REPAIRCLK result req",
        8'hA5, 8'h04, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairClkResultResp,
        "MBINIT.REPAIRCLK result resp",
        8'hAA, 8'h04, 16'h000F, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairClkApplyRepairReq,
        "MBINIT.REPAIRCLK apply repair req",
        8'hA5, 8'h05, 16'h000F, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairClkApplyRepairResp,
        "MBINIT.REPAIRCLK apply repair resp",
        8'hAA, 8'h05, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairClkCheckRepairInitReq,
        "MBINIT.REPAIRCLK check repair init req",
        8'hA5, 8'h06, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairClkCheckRepairInitResp,
        "MBINIT.REPAIRCLK check repair init resp",
        8'hAA, 8'h06, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairClkCheckResultsReq,
        "MBINIT.REPAIRCLK check results req",
        8'hA5, 8'h07, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairClkCheckResultsResp,
        "MBINIT.REPAIRCLK check results resp",
        8'hAA, 8'h07, 16'h000F, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairClkDoneReq,
        "MBINIT.REPAIRCLK done req",
        8'hA5, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairClkDoneResp,
        "MBINIT.REPAIRCLK done resp",
        8'hAA, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairValInitReq,
        "MBINIT.REPAIRVAL init req",
        8'hA5, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairValInitResp,
        "MBINIT.REPAIRVAL init resp",
        8'hAA, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairValResultReq,
        "MBINIT.REPAIRVAL result req",
        8'hA5, 8'h0A, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairValResultResp,
        "MBINIT.REPAIRVAL result resp",
        8'hAA, 8'h0A, 16'h0003, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairValApplyRepairReq,
        "MBINIT.REPAIRVAL apply repair req",
        8'hA5, 8'h0B, 16'h0003, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairValApplyRepairResp,
        "MBINIT.REPAIRVAL apply repair resp",
        8'hAA, 8'h0B, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairValDoneReq,
        "MBINIT.REPAIRVAL done req",
        8'hA5, 8'h0C, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairValDoneResp,
        "MBINIT.REPAIRVAL done resp",
        8'hAA, 8'h0C, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitReversalMbInitReq,
        "MBINIT.REVERSALMB init req",
        8'hA5, 8'h0D, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitReversalMbInitResp,
        "MBINIT.REVERSALMB init resp",
        8'hAA, 8'h0D, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitReversalMbClearErrorReq,
        "MBINIT.REVERSALMB clear error req",
        8'hA5, 8'h0E, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitReversalMbClearErrorResp,
        "MBINIT.REVERSALMB clear error resp",
        8'hAA, 8'h0E, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitReversalMbResultReq,
        "MBINIT.REVERSALMB result req",
        8'hA5, 8'h0F, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitReversalMbResultResp,
        "MBINIT.REVERSALMB result resp",
        8'hAA, 8'h0F, 16'h0000, NO_STALL,
        WITH_DATA, 64'h0000_0000_0000_FFFF,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitReversalMbDoneReq,
        "MBINIT.REVERSALMB done req",
        8'hA5, 8'h10, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitReversalMbDoneResp,
        "MBINIT.REVERSALMB done resp",
        8'hAA, 8'h10, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairMbStartReq,
        "MBINIT.REPAIRMB start req",
        8'hA5, 8'h11, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairMbStartResp,
        "MBINIT.REPAIRMB start resp",
        8'hAA, 8'h11, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairMbApplyRepairReq,
        "MBINIT.REPAIRMB Apply repair req",
        8'hA5, 8'h12, 16'h0000, NO_STALL,
        WITH_DATA, 64'h0000_0000_FFFF_FFFF,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairMbApplyRepairResp,
        "MBINIT.REPAIRMB Apply repair resp",
        8'hAA, 8'h12, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbInitRepairMbEndReq,
        "MBINIT.REPAIRMB end req",
        8'hA5, 8'h13, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairMbEndResp,
        "MBINIT.REPAIRMB end resp",
        8'hAA, 8'h13, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairMbApplyDegradeReq,
        "MBINIT.REPAIRMB apply degrade req",
        8'hA5, 8'h14, 16'h0007, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbInitRepairMbApplyDegradeResp,
        "MBINIT.REPAIRMB apply degrade resp",
        8'hAA, 8'h14, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValVrefStartReq,
        "MBTRAIN.VALVREF start req",
        8'hB5, 8'h00, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValVrefStartResp,
        "MBTRAIN.VALVREF start resp",
        8'hBA, 8'h00, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValVrefEndReq,
        "MBTRAIN.VALVREF end req",
        8'hB5, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValVrefEndResp,
        "MBTRAIN.VALVREF end resp",
        8'hBA, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataVrefStartReq,
        "MBTRAIN.DATAVREF start req",
        8'hB5, 8'h02, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataVrefStartResp,
        "MBTRAIN.DATAVREF start resp",
        8'hBA, 8'h02, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataVrefEndReq,
        "MBTRAIN.DATAVREF end req",
        8'hB5, 8'h03, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataVrefEndResp,
        "MBTRAIN.DATAVREF end resp",
        8'hBA, 8'h03, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainSpeedIdleDoneReq,
        "MBTRAIN.SPEEDIDLE done req",
        8'hB5, 8'h04, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainSpeedIdleDoneResp,
        "MBTRAIN.SPEEDIDLE done resp",
        8'hBA, 8'h04, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainTxSelfCalDoneReq,
        "MBTRAIN.TXSELFCAL Done req",
        8'hB5, 8'h05, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainTxSelfCalDoneResp,
        "MBTRAIN.TXSELFCAL Done resp",
        8'hBA, 8'h05, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxClkCalStartReq,
        "MBTRAIN.RXCLKCAL start req",
        8'hB5, 8'h06, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxClkCalStartResp,
        "MBTRAIN.RXCLKCAL start resp",
        8'hBA, 8'h06, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxClkCalDoneReq,
        "MBTRAIN.RXCLKCAL done req",
        8'hB5, 8'h07, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxClkCalDoneResp,
        "MBTRAIN.RXCLKCAL done resp",
        8'hBA, 8'h07, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValTrainCenterStartReq,
        "MBTRAIN.VALTRAINCENTER start req",
        8'hB5, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValTrainCenterStartResp,
        "MBTRAIN.VALTRAINCENTER start resp",
        8'hBA, 8'h08, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValTrainCenterDoneReq,
        "MBTRAIN.VALTRAINCENTER done req",
        8'hB5, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValTrainCenterDoneResp,
        "MBTRAIN.VALTRAINCENTER done resp",
        8'hBA, 8'h09, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValTrainVrefStartReq,
        "MBTRAIN.VALTRAINVREF start req",
        8'hB5, 8'h0A, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValTrainVrefStartResp,
        "MBTRAIN.VALTRAINVREF start resp",
        8'hBA, 8'h0A, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValTrainVrefDoneReq,
        "MBTRAIN.VALTRAINVREF done req",
        8'hB5, 8'h0B, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainValTrainVrefDoneResp,
        "MBTRAIN.VALTRAINVREF done resp",
        8'hBA, 8'h0B, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainCenter1StartReq,
        "MBTRAIN.DATATRAINCENTER1 start req",
        8'hB5, 8'h0C, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainCenter1StartResp,
        "MBTRAIN.DATATRAINCENTER1 start resp",
        8'hBA, 8'h0C, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainCenter1EndReq,
        "MBTRAIN.DATATRAINCENTER1 end req",
        8'hB5, 8'h0D, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainCenter1EndResp,
        "MBTRAIN.DATATRAINCENTER1 end resp",
        8'hBA, 8'h0D, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainVrefStartReq,
        "MBTRAIN.DATATRAINVREF start req",
        8'hB5, 8'h0E, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainVrefStartResp,
        "MBTRAIN.DATATRAINVREF start resp",
        8'hBA, 8'h0E, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainVrefEndReq,
        "MBTRAIN.DATATRAINVREF end req",
        8'hB5, 8'h10, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainVrefEndResp,
        "MBTRAIN.DATATRAINVREF end resp",
        8'hBA, 8'h10, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxDeskewStartReq,
        "MBTRAIN.RXDESKEW start req",
        8'hB5, 8'h11, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxDeskewStartResp,
        "MBTRAIN.RXDESKEW start resp",
        8'hBA, 8'h11, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxDeskewEndReq,
        "MBTRAIN.RXDESKEW end req",
        8'hB5, 8'h12, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxDeskewEndResp,
        "MBTRAIN.RXDESKEW end resp",
        8'hBA, 8'h12, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainCenter2StartReq,
        "MBTRAIN.DATATRAINCENTER2 start req",
        8'hB5, 8'h13, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainCenter2StartResp,
        "MBTRAIN.DATATRAINCENTER2 start resp",
        8'hBA, 8'h13, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainCenter2EndReq,
        "MBTRAIN.DATATRAINCENTER2 end req",
        8'hB5, 8'h14, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainDataTrainCenter2EndResp,
        "MBTRAIN.DATATRAINCENTER2 end resp",
        8'hBA, 8'h14, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedStartReq,
        "MBTRAIN.LINKSPEED start req",
        8'hB5, 8'h15, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedStartResp,
        "MBTRAIN.LINKSPEED start resp",
        8'hBA, 8'h15, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedErrorReq,
        "MBTRAIN.LINKSPEED error req",
        8'hB5, 8'h16, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedErrorResp,
        "MBTRAIN.LINKSPEED error resp",
        8'hBA, 8'h16, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedExitToRepairReq,
        "MBTRAIN.LINKSPEED exit to repair req",
        8'hB5, 8'h17, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedExitToRepairResp,
        "MBTRAIN.LINKSPEED exit to repair resp",
        8'hBA, 8'h17, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
        "MBTRAIN.LINKSPEED exit to speed degrade req",
        8'hB5, 8'h18, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeResp,
        "MBTRAIN.LINKSPEED exit to speed degrade resp",
        8'hBA, 8'h18, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedDoneReq,
        "MBTRAIN.LINKSPEED done req",
        8'hB5, 8'h19, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedDoneResp,
        "MBTRAIN.LINKSPEED done resp",
        8'hBA, 8'h19, 16'h0000, ANSWERS_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedMultiModuleDisableModuleResp,
        "MBTRAIN.LINKSPEED multi-module disable module resp",
        8'hBA, 8'h1A, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedExitToPhyRetrainReq,
        "MBTRAIN.LINKSPEED exit to phy retrain req",
        8'hB5, 8'h1F, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainLinkSpeedExitToPhyRetrainResp,
        "MBTRAIN.LINKSPEED exit to phy retrain resp",
        8'hBA, 8'h1F, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRepairInitReq,
        "MBTRAIN.REPAIR init req",
        8'hB5, 8'h1B, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRepairInitResp,
        "MBTRAIN.REPAIR init resp",
        8'hBA, 8'h1B, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRepairApplyRepairReq,
        "MBTRAIN.REPAIR Apply repair req",
        8'hB5, 8'h1C, 16'h0000, NO_STALL,
        WITH_DATA, 64'h0000_0000_FFFF_FFFF,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbTrainRepairApplyRepairResp,
        "MBTRAIN.REPAIR Apply repair resp",
        8'hBA, 8'h1C, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbTrainRepairEndReq,
        "MBTRAIN.REPAIR end req",
        8'hB5, 8'h1D, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRepairEndResp,
        "MBTRAIN.REPAIR end resp",
        8'hBA, 8'h1D, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRepairApplyDegradeReq,
        "MBTRAIN.REPAIR Apply degrade req",
        8'hB5, 8'h1E, 16'h0007, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRepairApplyDegradeResp,
        "MBTRAIN.REPAIR Apply degrade resp",
        8'hBA, 8'h1E, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgMbTrainRxDeskewEqPresetReq,
        "MBTRAIN.RXDESKEW EQ Preset req",
        8'hB5, 8'h1F, 16'h000F, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbTrainRxDeskewEqPresetResp,
        "MBTRAIN.RXDESKEW EQ Preset resp",
        8'hBA, 8'h1F, 16'h0001, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Req,
        "MBTRAIN.RXDESKEW exit to DATATRAINCENTER1 req",
        8'hB5, 8'h20, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbTrainRxDeskewExitToDataTrainCenter1Resp,
        "MBTRAIN.RXDESKEW exit to DATATRAINCENTER1 resp",
        8'hBA, 8'h20, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbTrainRxClkCalTcknLShiftReq,
        "MBTRAIN.RXCLKCAL TCKN_L shift req",
        8'hB5, 8'h21, 16'h003F, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgMbTrainRxClkCalTcknLShiftResp,
        "MBTRAIN.RXCLKCAL TCKN_L shift resp",
        8'hBA, 8'h21, 16'h0001, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, OUT_OF_SCOPE);
    add(SidebandMsgPhyRetrainRetrainStartReq,
        "PHYRETRAIN.retrain start req",
        8'hC5, 8'h01, 16'h0007, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgPhyRetrainRetrainStartResp,
        "PHYRETRAIN.retrain start resp",
        8'hCA, 8'h01, 16'h0007, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgTrainErrorEntryReq,
        "TRAINERROR Entry req",
        8'hE5, 8'h00, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgTrainErrorEntryResp,
        "TRAINERROR Entry resp",
        8'hEA, 8'h00, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRecalTrackPatternInitReq,
        "RECAL.track pattern init req",
        8'hD5, 8'h00, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRecalTrackPatternInitResp,
        "RECAL.track pattern init resp",
        8'hDA, 8'h00, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRecalTrackPatternDoneReq,
        "RECAL.track pattern done req",
        8'hD5, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRecalTrackPatternDoneResp,
        "RECAL.track pattern done resp",
        8'hDA, 8'h01, 16'h0000, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRecalTrackTxAdjustReq,
        "RECAL.track tx adjust req",
        8'hB5, 8'h22, 16'h01FF, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgRecalTrackTxAdjustResp,
        "RECAL.track tx adjust resp",
        8'hBA, 8'h22, 16'h0003, NO_STALL,
        NO_DATA, 64'h0,
        SidebandLayerPhy, IN_SCOPE);
    add(SidebandMsgAdvCapAdapter,
        "AdvCap.Adapter",
        8'h01, 8'h00, 16'h0000, ANSWERS_STALL,
        WITH_DATA, 64'h0000_0000_FFFF_FFFF,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgFinCapAdapter,
        "FinCap.Adapter",
        8'h02, 8'h00, 16'h0000, ANSWERS_STALL,
        WITH_DATA, 64'h0000_0000_FFFF_FFFF,
        SidebandLayerAdapter, IN_SCOPE);
    add(SidebandMsgAdvCapCxl,
        "AdvCap.CXL",
        8'h01, 8'h01, 16'h0001, ANSWERS_STALL,
        WITH_DATA, 64'h0000_0000_00FF_FFFF,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgFinCapCxl,
        "FinCap.CXL",
        8'h02, 8'h01, 16'h0001, ANSWERS_STALL,
        WITH_DATA, 64'h0000_0000_00FF_FFFF,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgMultiProtAdvCapAdapter,
        "MultiProtAdvCap.Adapter",
        8'h01, 8'h02, 16'h0000, ANSWERS_STALL,
        WITH_DATA, 64'h0000_0000_0000_001F,
        SidebandLayerAdapter, OUT_OF_SCOPE);
    add(SidebandMsgMultiProtFinCapAdapter,
        "MultiProtFinCap.Adapter",
        8'h02, 8'h02, 16'h0000, ANSWERS_STALL,
        WITH_DATA, 64'h0000_0000_0000_0017,
        SidebandLayerAdapter, OUT_OF_SCOPE);
  endfunction
endclass

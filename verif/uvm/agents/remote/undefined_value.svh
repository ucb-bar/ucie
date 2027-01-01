// Values of MsgInfo in training messages that the spec doesn't define. Reserved
// bits don't count, because a Receiver ignores them. {TRAINERROR Entry req}
// ends the training regardless of its content
function automatic bit has_zero_info(sideband_msg_e message);
  sideband_message_table messages = sideband_message_table::get();
  sideband_message_s entry;
  if (!messages.is_known(message)) return 0;
  entry = messages.describe(message);

  // First two are vendor-defined, and the third contains only reserved bits
  return entry.code[7] && entry.info_mask == 0 &&
         !(message inside {SidebandMsgVendorDefined,
                           SidebandMsgVendorDefinedWithData,
                           SidebandMsgMbInitReversalMbResultResp,
                           SidebandMsgTrainErrorEntryReq});
endfunction

function automatic bit has_undefined_value(sideband_packet t);
  if (t.is_clock_pattern || !is_message(t.opcode)) return 0;
  if (t.message inside {SidebandMsgPhyRetrainRetrainStartReq,
                        SidebandMsgPhyRetrainRetrainStartResp})
    return !(t.message_info[2:0] inside {RetrainEncodingTxSelfCal,
                                         RetrainEncodingSpeedIdle,
                                         RetrainEncodingRepair});
  if (t.message == SidebandMsgRecalTrackTxAdjustResp) return t.message_info[1:0] == 0;
  return has_zero_info(t.message) && t.message_info != 0 &&
         !(t.message == SidebandMsgMbTrainLinkSpeedDoneResp && t.is_stall());
endfunction

function automatic bit names_width(sideband_msg_e message);
  return message inside {SidebandMsgMbInitRepairMbApplyDegradeReq,
                         SidebandMsgMbTrainRepairApplyDegradeReq};
endfunction

// 000b is defined and means that no width is available. Four Lanes and the
// upper eight Lanes are each valid for one kind of link only
function automatic bit is_undefined_width(bit [2:0] code, bit is_x8);
  return is_x8 ? code inside {3'b010, 3'b110, 3'b111} : code >= 3'b100;
endfunction

function automatic bit has_undefined_width(sideband_packet t, bit is_x8);
  return !t.is_clock_pattern && is_message(t.opcode) &&
         names_width(t.message) && is_undefined_width(t.message_info[2:0],
                                                      is_x8);
endfunction

function automatic bit can_be_undefined(sideband_msg_e message);
  return has_zero_info(message) || names_width(message) ||
         message inside {SidebandMsgPhyRetrainRetrainStartReq,
                         SidebandMsgPhyRetrainRetrainStartResp,
                         SidebandMsgRecalTrackTxAdjustResp};
endfunction

// Reserved bits next to the field get any value
function automatic void undefine(sideband_packet t, bit is_x8);
  do t.message_info = $urandom_range(1) ? 16'(1 << $urandom_range(15)) :
                                          16'($urandom());
  while (!has_undefined_value(t) && !has_undefined_width(t, is_x8));
endfunction

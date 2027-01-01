// Whether a packet of the remote is a message to the design's PHY. A packet
// with wrong parity, with an undefined route or for the Adapter isn't, and
// neither is one with an undefined value. {TRAINERROR Entry req} counts
// regardless of its content
function automatic bit counts_for_design(sideband_packet t);
  return !t.is_clock_pattern && is_message(t.opcode) && !is_unreadable(t) &&
         !route_checker::has_invalid_route(t) &&
         t.destination[1:0] == 2'(SidebandLayerPhy) && !has_undefined_value(t) &&
         !(t.message inside {SidebandMsgLinkMgmtRdiRspActive,
                             SidebandMsgLinkMgmtRdiRspL1, SidebandMsgLinkMgmtRdiRspL2,
                             SidebandMsgLinkMgmtRdiRspLinkReset,
                             SidebandMsgLinkMgmtRdiRspLinkError,
                             SidebandMsgLinkMgmtRdiRspRetrain,
                             SidebandMsgLinkMgmtRdiRspDisable,
                             SidebandMsgLinkMgmtRdiRspPmnak} &&
           t.has_undefined_info());
endfunction

// Checks the content of single packets, for every bus that carries them
class sideband_packet_checker extends
    protocol_rule_checker #(sideband_packet_rule_e);

  // Spec calls bits reserved without saying that they are zero. A test may
  // disable this check for a remote that sets them.
  bit checks_reserved_fields = 1;
  bit checks_parity = 1;

  // Receiver identifies a completion by its tag, so a test may use any
  // destination
  bit allows_any_destination = 0;

  `uvm_component_utils(sideband_packet_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(sideband_packet_rule_e rule);
    return rule.name();
  endfunction

  function bit check_packet(sideband_packet packet);
    int unsigned violations_before = get_total_violations();
    check_content(packet);
    return get_total_violations() == violations_before;
  endfunction

  local function void check_content(sideband_packet packet);
    string text = packet.convert2string();
    bit [4:0] opcode = packet.opcode;

    `AGENT_CHECK_RULE(SidebandPacketOpcodeDefined, is_defined_opcode(opcode),
                ("expected a defined opcode, actual 0b%05b", opcode))
    if (!is_defined_opcode(opcode)) return;
    `AGENT_CHECK_RULE(SidebandPacketOpcodeSupported, is_supported_opcode(opcode),
                ("expected an opcode in scope, actual 0b%05b", opcode))
    if (checks_parity) check_parity_bits(packet, text);
    if (!is_supported_opcode(opcode)) return;

    check_route(packet, text);
    if (checks_reserved_fields) check_reserved_fields(packet, text);
    if (carries_32_bit_data(opcode))
      `AGENT_CHECK_RULE(SidebandPacketUpperDataZero, packet.data[63:32] == 0,
                  ("expected the upper half zero, actual %s", text))
    if (is_register_request(opcode))
      `AGENT_CHECK_RULE(SidebandPacketAddressAligned,
                  packet.address[1:0] == 0 &&
                  !(is_64_bit_request(opcode) && packet.address[2]),
                  ("expected the low address bits zero, actual %s", text))
    if (is_completion(opcode)) check_completion(packet, text);
    if (is_message(opcode)) check_message(packet, text);
  endfunction

  local function void check_parity_bits(sideband_packet packet, string text);
    bit parity = ^packet.header_seen[HEADER_BITS-3:0];
    `AGENT_CHECK_RULE(SidebandPacketControlParity, packet.control_parity == parity,
                ("expected 0b%0b, actual 0b%0b in %s", parity,
                 packet.control_parity, text))

    // Without a payload the data is zero, and so is its parity
    `AGENT_CHECK_RULE(SidebandPacketDataParity, packet.data_parity == ^packet.data_seen,
                ("expected 0b%0b, actual 0b%0b in %s", ^packet.data_seen,
                 packet.data_parity, text))
  endfunction

  local function void check_route(sideband_packet packet, string text);
    bit [2:0] source = packet.source;
    bit [2:0] destination = packet.destination;
    bit source_legal, destination_legal;
    bit [2:0] layer = SidebandLayerAdapter;
    if (is_message(packet.opcode) && packet.message != SidebandMsgUndefined)
      layer = sideband_message_table::get().describe(packet.message).layer;

    case (packet.location)
      SidebandLocationLink: begin
        source_legal = source inside {SidebandLayerAdapter, SidebandLayerPhy};
        if (is_register_request(packet.opcode))
          destination_legal = destination[2];
        else if (is_completion(packet.opcode))
          destination_legal =
              destination == (REMOTE_DESTINATION | SidebandLayerAdapter);
        else begin
          source_legal = source == layer || packet.message_code ==
                         sideband_message_table::VENDOR_DEFINED_CODE;
          destination_legal = destination == (REMOTE_DESTINATION | layer) ||
              (packet.message_code ==
               sideband_message_table::VENDOR_DEFINED_CODE && destination[2]);
        end
      end
      SidebandLocationRdi: begin
        source_legal = source inside {SidebandLayerProtocol, SidebandLayerAdapter,
                                      SidebandLayerProtocol1, SidebandLayerPhy};
        if (is_register_request(packet.opcode))
          destination_legal = destination[2] || destination == SidebandLayerPhy;
        else if (is_completion(packet.opcode))
          destination_legal = !destination[2] ||
              destination == (REMOTE_DESTINATION | SidebandLayerAdapter);
        else
          destination_legal =
              destination == (REMOTE_DESTINATION | SidebandLayerAdapter);
      end
      default: begin
        source_legal = is_completion(packet.opcode) ||
                       source inside {SidebandLayerProtocol,
                                      SidebandLayerProtocol1};
        destination_legal = is_completion(packet.opcode) ||
                            destination inside {SidebandLayerAdapter, SidebandLayerPhy};
      end
    endcase
    `AGENT_CHECK_RULE(SidebandPacketSourceLegal, source_legal,
                ("expected a source allowed %s, actual 0b%03b in %s",
                 packet.location.name(), source, text))
    if (!(allows_any_destination && is_completion(packet.opcode)))
      `AGENT_CHECK_RULE(SidebandPacketDestinationLegal, destination_legal,
                  ("expected a destination allowed %s, actual 0b%03b in %s",
                   packet.location.name(), destination, text))

    // Only register accesses are legal on FDI, and only the Protocol Layer
    // sends requests
    if (packet.location == SidebandLocationFdi)
      `AGENT_CHECK_RULE(SidebandPacketAllowedOnFdi,
                  packet.direction == SidebandDirectionToRemote ?
                      is_register_request(packet.opcode) :
                      is_completion(packet.opcode),
                  ("expected a request down or a completion up, actual %s",
                   text))
  endfunction

  local function void check_reserved_fields(sideband_packet packet,
                                            string text);
    sideband_header_u header;
    bit [20:0] reserved;
    header.bits = packet.header_used;
    if (is_message(packet.opcode))
      reserved = {header.message.reserved_high, header.message.reserved_middle,
                  header.message.reserved_low};
    else begin
      reserved = {header.request.reserved_high, header.request.reserved_middle,
                  header.request.reserved_low};
      if (is_completion(packet.opcode))
        reserved |= header.completion.reserved_status;

      // "Reserved for completion messages transferred over FDI". The credit
      // return is not used on FDI either.
      if (is_completion(packet.opcode) && packet.location == SidebandLocationFdi)
        reserved |= {packet.source, packet.destination, packet.credit_return};
    end
    `AGENT_CHECK_RULE(SidebandPacketReservedFieldsZero, reserved == 0,
                ("expected reserved bits zero, actual header 0x%016h, %s",
                 packet.header_seen, text))
  endfunction

  local function void check_completion(sideband_packet packet, string text);
    bit fits;
    bit legal = packet.status inside {SidebandStatusSuccessfulCompletion,
                                      SidebandStatusUnsupportedRequest,
                                      SidebandStatusCompleterAbort,
                                      SidebandStatusCompletionStall};
    `AGENT_CHECK_RULE(SidebandPacketStatusLegal, legal,
                ("expected a defined status, actual 0b%03b", packet.status))
    if (!legal) return;
    case (packet.status)
      // Register access that timed out returns this status without data
      SidebandStatusUnsupportedRequest: fits = packet.opcode != SidebandOpcodeCompletionWith32Data;
      SidebandStatusCompleterAbort:     fits = packet.opcode == SidebandOpcodeCompletionWith64Data;
      default:                          fits = 1;
    endcase
    `AGENT_CHECK_RULE(SidebandPacketStatusMatchesOpcode, fits,
                ("expected 64 bits of data with this status, actual %s", text))
  endfunction

  local function void check_message(sideband_packet packet, string text);
    sideband_message_s entry;
    `AGENT_CHECK_RULE(SidebandPacketMessageDefined, packet.message != SidebandMsgUndefined,
                ("expected a message the spec defines, actual %s", text))
    if (packet.message == SidebandMsgUndefined) return;
    entry = sideband_message_table::get().describe(packet.message);

    // Remote may send a Stall for any capability message, even for a
    // protocol that this design doesn't support
    `AGENT_CHECK_RULE(SidebandPacketMessageSupported, entry.in_scope || packet.is_stall() &&
                packet.direction == SidebandDirectionFromRemote,
                ("expected a message this design supports, actual %s", text))
    `AGENT_CHECK_RULE(SidebandPacketMessageInfoLegal, is_legal_info(packet, entry),
                ("expected MsgInfo within 0x%04h and listed, actual %s",
                 entry.info_mask, text))

    // Remote may set reserved bits, which the receiver ignores
    if (entry.has_data && packet.direction == SidebandDirectionToRemote)
      `AGENT_CHECK_RULE(SidebandPacketMessageDataLegal,
                  (packet.data & ~entry.data_mask) == 0 &&
                  has_listed_data(packet),
                  ("expected data within 0x%016h and listed, actual %s",
                   entry.data_mask, text))
  endfunction

  local function bit is_legal_info(sideband_packet packet,
                                   sideband_message_s entry);
    if (packet.is_stall()) return 1;
    if (packet.message == SidebandMsgNopCrd) return packet.message_info inside {[1:4]};
    if (packet.message == SidebandMsgRecalTrackTxAdjustResp)
      return packet.message_info inside {[1:3]};
    if (packet.direction == SidebandDirectionToRemote && !has_listed_info(packet)) return 0;
    return (packet.message_info & ~entry.info_mask) == 0;
  endfunction

  // Some fields can hold more values than the spec lists. A test may send an
  // unlisted value from the remote, which the design has to refuse.
  local function bit has_listed_info(sideband_packet packet);
    case (packet.message)
      SidebandMsgMbInitRepairMbApplyDegradeReq, SidebandMsgMbTrainRepairApplyDegradeReq:
        return packet.message_info < sideband_packet::LANE_MAPS;
      SidebandMsgPhyRetrainRetrainStartReq, SidebandMsgPhyRetrainRetrainStartResp:

        // Encodings of TXSELFCAL, SPEEDIDLE and REPAIR
        return packet.message_info inside {1, 2, 4};
      default: return 1;
    endcase
  endfunction

  local function bit has_listed_data(sideband_packet packet);
    case (packet.message)
      SidebandMsgStartTxInitDToCPointTestReq,
      SidebandMsgStartTxInitDToCEyeSweepReq,
      SidebandMsgStartRxInitDToCPointTestReq,
      SidebandMsgStartRxInitDToCEyeSweepReq:
        return packet.data[9:6] < sideband_packet::CLOCK_PHASES &&
               packet.data[5:3] == 0 && packet.data[2:0] inside {0, 1};
      SidebandMsgMbInitParamConfigurationReq:
        return packet.data[3:0] < sideband_packet::LINK_SPEEDS &&
               packet.data[8:4] inside {[1:sideband_packet::VOLTAGE_SWINGS]};
      SidebandMsgMbInitParamConfigurationResp:
        return packet.data[3:0] < sideband_packet::LINK_SPEEDS;
      default: return 1;
    endcase
  endfunction
endclass

// One sideband packet. Randomization without further constraints gives a legal
// packet in the supported scope.
class sideband_packet extends uvm_sequence_item;
  rand sideband_opcode_e   opcode;
  rand sideband_msg_e  message;
  rand sideband_location_e location;
  rand bit [2:0]           source;
  rand bit [2:0]           destination;
  rand bit [4:0]           tag;
  rand bit [7:0]           byte_enable;
  rand bit                 poison;
  rand bit                 credit_return;
  rand bit [23:0]          address;
  rand sideband_status_e   status;
  rand bit [15:0]          message_info;
  rand bit [63:0]          data;
  bit [7:0]                message_code;
  bit [7:0]                message_subcode;

  // Additional idle time before the header and before the data. The unit is a
  // unit interval on the wires and a clock on a parallel bus.
  rand int unsigned        header_gap;
  rand int unsigned        data_gap;

  // Pattern of 64 unit intervals that starts link initialization, which is
  // not a packet
  bit                      is_clock_pattern;

  sideband_error_e         error = SidebandErrorNone;

  // Bit that SidebandErrorFlippedHeaderBit inverts after the parity was
  // computed
  int unsigned             flipped_bit;

  // Opcode that SidebandErrorReservedOpcode uses
  bit [4:0]                unknown_opcode = 5'b11010;

  // Test has set source and destination, so they don't depend on the location
  bit                      keeps_route;

  // Set by the monitor
  sideband_direction_e     direction;
  bit                      control_parity;
  bit                      data_parity;
  bit [63:0]               header_seen;
  bit [63:0]               data_seen;

  // Header without its reserved bits, if the monitor ignores those
  bit [63:0]               header_used;

  // Values that the sender puts on reserved bits, by default zero
  bit [63:0]               reserved_header;
  bit [63:0]               reserved_data;

  // Time of the first phase or bit
  realtime                 start_time;

  // Packet has data after a corrupted header without data, so the receiver
  // may count that data as another packet
  bit                      has_leftover;

  // Packet had as many phases as one with data, whatever its opcode
  // announced
  bit                      had_data_phases;

  // Receiver was not ready for the packet, so it was lost
  bit                      was_refused;

  static sideband_msg_e plain_messages[$];
  static sideband_msg_e data_messages[$];

  // Messages of the Adapter, the only ones that RDI carries
  static sideband_msg_e plain_adapter_messages[$];
  static sideband_msg_e data_adapter_messages[$];

  localparam int unsigned ALL_ONES_PERCENT = 25;
  localparam int unsigned GAP_LONGEST = 200;
  localparam int unsigned GAP_SHORT = 8;

  // Number of values that the spec lists for these fields
  localparam int unsigned CREDIT_COUNTS = 4;
  localparam int unsigned CLOCK_PHASES = 3;
  localparam int unsigned LANE_MAPS = 6;
  localparam int unsigned RETRAIN_ENCODINGS = 3;
  localparam int unsigned LINK_SPEEDS = 8;
  localparam int unsigned VOLTAGE_SWINGS = 16;
  localparam int unsigned DRIFT_RESULTS = 3;

  localparam bit [3:0] LOCATOR_SHADOWED = 4'hF;
  localparam bit [3:0] LOCATOR_LAST_MEMORY = 4'h3;

  constraint on_link_by_default_c { soft location == SidebandLocationLink; }

  // Written as a list because the solver chooses function arguments first
  constraint supported_opcode_c {
    opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                   SidebandOpcodeConfigurationRead32,
                   SidebandOpcodeConfigurationWrite32, SidebandOpcodeMemoryRead64,
                   SidebandOpcodeMemoryWrite64,
                   SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite64,
                   SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                   SidebandOpcodeCompletionWith64Data, SidebandOpcodeMessageWithoutData,
                   SidebandOpcodeMessageWithData};
    location == SidebandLocationFdi ->
        !(opcode inside {SidebandOpcodeMessageWithoutData, SidebandOpcodeMessageWithData});
  }

  constraint message_fits_opcode_c {
    solve opcode before message;
    if (opcode == SidebandOpcodeMessageWithData) message inside {data_messages};
    else if (opcode == SidebandOpcodeMessageWithoutData) message inside {plain_messages};
    else message == SidebandMsgUndefined;
    if (location == SidebandLocationRdi && opcode == SidebandOpcodeMessageWithData)
      message inside {data_adapter_messages};
    if (location == SidebandLocationRdi && opcode == SidebandOpcodeMessageWithoutData)
      message inside {plain_adapter_messages};
  }

  // For a 32-bit access the upper byte enables and address bit 2 are reserved
  constraint register_fields_c {
    solve opcode before address, byte_enable;
    address[1:0] == 0;
    if (opcode inside {SidebandOpcodeMemoryRead64, SidebandOpcodeMemoryWrite64,
                       SidebandOpcodeConfigurationRead64,
                       SidebandOpcodeConfigurationWrite64}) address[2] == 0;
    else if (!(opcode == SidebandOpcodeCompletionWith64Data)) byte_enable[7:4] == 0;
    if (is_configuration_access(opcode)) {
      address[19:12] == 0;
      address[23:20] dist {0 := 10, LOCATOR_SHADOWED := 2, [1:14] :/ 1};
    } else {
      address[23:20] dist {[0:LOCATOR_LAST_MEMORY] :/ 10,
                           LOCATOR_SHADOWED := 2, [4:14] :/ 1};
    }
    poison dist {0 := 30, 1 := 1};
    soft credit_return == 0;
  }

  constraint status_fits_opcode_c {
    solve opcode before status;
    opcode == SidebandOpcodeCompletionWith32Data -> status inside {
        SidebandStatusSuccessfulCompletion,
                                                        SidebandStatusCompletionStall};
    opcode == SidebandOpcodeCompletionWithoutData -> status != SidebandStatusCompleterAbort;
  }

  constraint gaps_mostly_short_c {
    header_gap dist {0 := 5, [1:GAP_SHORT] :/ 3, [GAP_SHORT:GAP_LONGEST] :/ 1};
    data_gap dist {0 := 5, [1:GAP_SHORT] :/ 3, [GAP_SHORT:GAP_LONGEST] :/ 1};
  }

  `uvm_object_utils(sideband_packet)

  function new(string name = "");
    super.new(name);
    if (plain_messages.size() == 0) list_messages();
  endfunction

  local static function void list_messages();
    sideband_message_table messages = sideband_message_table::get();
    sideband_msg_e message = message.first();
    do begin
      if (messages.is_known(message) && messages.describe(message).in_scope)
      begin
        sideband_message_s entry = messages.describe(message);
        if (entry.has_data) data_messages.push_back(message);
        else plain_messages.push_back(message);
        if (entry.layer == SidebandLayerAdapter)
          if (entry.has_data) data_adapter_messages.push_back(message);
          else plain_adapter_messages.push_back(message);
      end
      message = message.next();
    end while (message != message.first());
  endfunction

  function void post_randomize();
    if (is_message(opcode)) complete_message();
    if (carries_32_bit_data(opcode)) data[63:32] = 0;
    if (!carries_data(opcode)) data = 0;
    set_route();
  endfunction

  local function void complete_message();
    sideband_message_table messages = sideband_message_table::get();
    sideband_message_s entry = messages.describe(message);
    message_code = entry.code;
    message_subcode = entry.subcode;
    if (message_code == sideband_message_table::VENDOR_DEFINED_CODE)
      message_subcode = tag;
    if (!(entry.may_stall && message_info == MESSAGE_STALL))
      message_info &= entry.info_mask;
    data &= entry.data_mask;
    case (message)
      SidebandMsgNopCrd: message_info = 1 + (message_info % CREDIT_COUNTS);
      SidebandMsgStartTxInitDToCPointTestReq,
      SidebandMsgStartTxInitDToCEyeSweepReq,
      SidebandMsgStartRxInitDToCPointTestReq,
      SidebandMsgStartRxInitDToCEyeSweepReq: begin
        // Spec defines three clock phases, one Valid pattern and two data
        // patterns
        data[9:6] = data[9:6] % CLOCK_PHASES;
        data[5:3] = 0;
        data[2:0] = data[0];
      end
      SidebandMsgMbInitParamConfigurationReq: begin
        data[3:0] = data[3:0] % LINK_SPEEDS;
        data[8:4] = 1 + data[8:4] % VOLTAGE_SWINGS;
      end
      SidebandMsgMbInitParamConfigurationResp: data[3:0] = data[3:0] % LINK_SPEEDS;
      SidebandMsgMbInitRepairMbApplyDegradeReq, SidebandMsgMbTrainRepairApplyDegradeReq:
        message_info = message_info % LANE_MAPS;
      SidebandMsgPhyRetrainRetrainStartReq, SidebandMsgPhyRetrainRetrainStartResp:
        message_info = 1 << (message_info % RETRAIN_ENCODINGS);
      SidebandMsgRecalTrackTxAdjustResp:
        message_info = 1 + (message_info % DRIFT_RESULTS);
      default: ;
    endcase
  endfunction

  // Source and destination follow from the packet type and the bus. A register
  // request on RDI may also address the local PHY.
  function void set_route();
    if (keeps_route) return;
    case (location)
      SidebandLocationLink: begin
        source = is_message(opcode) ? message_layer() : SidebandLayerAdapter;
        if (is_register_request(opcode)) destination = REMOTE_DESTINATION;
        else destination = REMOTE_DESTINATION | source;
      end
      SidebandLocationRdi: begin
        if (is_message(opcode)) begin
          source = message_layer();
          destination = REMOTE_DESTINATION | source;
        end else if (is_register_request(opcode)) begin
          source = SidebandLayerAdapter;
          destination = destination[2] ? REMOTE_DESTINATION : SidebandLayerPhy;
        end else if (destination[2]) begin
          source = SidebandLayerAdapter;
          destination = REMOTE_DESTINATION | SidebandLayerAdapter;
        end else begin
          source = 0;
          destination = 0;
        end
      end
      default: begin
        source = 0;
        if (is_register_request(opcode))
          destination = destination[0] ? SidebandLayerAdapter : SidebandLayerPhy;
        else destination = 0;
      end
    endcase
  endfunction

  local function bit [2:0] message_layer();
    return sideband_message_table::get().describe(message).layer;
  endfunction

  function void set_message(sideband_msg_e message,
                            bit [15:0] message_info = 0,
                            bit [63:0] data = 0);
    sideband_message_s entry = sideband_message_table::get().describe(message);
    this.message = message;
    this.message_info = message_info;
    this.data = data;
    opcode = entry.has_data ? SidebandOpcodeMessageWithData : SidebandOpcodeMessageWithoutData;
    message_code = entry.code;
    message_subcode = entry.subcode;
    set_route();
  endfunction

  // Unsuccessful completion returns the header of its request
  function void set_completion(sideband_packet request,
                               sideband_status_e status, bit [63:0] data = 0);
    this.status = status;
    this.data = data;
    message = SidebandMsgUndefined;
    tag = request.tag;
    byte_enable = request.byte_enable_seen();
    location = request.location;
    destination = request.destination;
    poison = 0;
    case (status)
      SidebandStatusSuccessfulCompletion:
        if (!is_register_read(request.opcode)) opcode = SidebandOpcodeCompletionWithoutData;
        else if (is_64_bit_request(request.opcode))
          opcode = SidebandOpcodeCompletionWith64Data;
        else opcode = SidebandOpcodeCompletionWith32Data;
      SidebandStatusCompletionStall: opcode = SidebandOpcodeCompletionWithoutData;
      default: begin
        opcode = SidebandOpcodeCompletionWith64Data;

        // Reserved bits are returned as well. Only a packet from the monitor
        // contains them.
        this.data = request.header_seen != 0 ? request.header_seen
                                             : request.pack_header();
      end
    endcase
    if (opcode == SidebandOpcodeCompletionWithoutData) this.data = 0;
    if (opcode == SidebandOpcodeCompletionWith32Data) this.data[63:32] = 0;
    set_route();
  endfunction

  // Spec names no opcode for a Stall, so a Stall may have data without a
  // meaning
  function void vary_stall();
    opcode = sideband_opcode_e'(pick_completion());
    data = {$urandom, $urandom};
    if (opcode == SidebandOpcodeCompletionWithoutData) data = 0;
    if (opcode == SidebandOpcodeCompletionWith32Data) data[63:32] = 0;
  endfunction

  local function sideband_opcode_e pick_completion();
    randcase
      1: return SidebandOpcodeCompletionWithoutData;
      1: return SidebandOpcodeCompletionWith32Data;
      1: return SidebandOpcodeCompletionWith64Data;
    endcase
  endfunction

  // Includes the reserved bits if the packet came from a monitor
  function bit [7:0] byte_enable_seen();
    request_header_s header = header_seen;
    return header_seen != 0 ? header.byte_enable : byte_enable;
  endfunction

  // "The same value that the original request had". A receiver ignores the
  // reserved ones.
  function bit echoes(sideband_packet request);
    bit [7:0] wrong = byte_enable ^ request.byte_enable_seen();
    return is_64_bit_request(request.opcode) ? wrong == 0 : wrong[3:0] == 0;
  endfunction

  // Refusal contains the header of the refused request, except after a
  // timeout
  function bit has_data_for(sideband_packet request);
    case (status)
      SidebandStatusSuccessfulCompletion:
        if (!is_register_read(request.opcode))
          return opcode == SidebandOpcodeCompletionWithoutData;
        else if (is_64_bit_request(request.opcode))
          return opcode == SidebandOpcodeCompletionWith64Data;
        else return opcode == SidebandOpcodeCompletionWith32Data;
      SidebandStatusUnsupportedRequest:
        return opcode == SidebandOpcodeCompletionWithoutData ||
               opcode == SidebandOpcodeCompletionWith64Data && data == request.header_seen;
      SidebandStatusCompleterAbort:
        return opcode == SidebandOpcodeCompletionWith64Data && data == request.header_seen;
      default: return 1;
    endcase
  endfunction

  function bit [63:0] pack_header();
    sideband_header_u header;
    bit [2:0] sent_source = source;
    bit [2:0] sent_destination = destination;
    header.bits = 0;
    if (error == SidebandErrorBadSource) sent_source = 3'b111;
    if (error == SidebandErrorBadDestination) sent_destination = 3'b000;
    if (is_message(opcode)) begin
      header.message.source = sent_source;
      header.message.destination = sent_destination;
      header.message.info = message_info;
      header.message.code = message_code;
      header.message.subcode = message_subcode;
      if (error == SidebandErrorUndefinedEncoding) header.message.code = 8'h7E;
      if (error == SidebandErrorBadMessageInfo) header.message.info ^= 16'h5000;
      if (error == SidebandErrorReservedFieldSet) header.message.reserved_low = 1;
    end else begin
      header.request.source = sent_source;
      header.request.destination = sent_destination;
      header.request.tag = tag;
      header.request.byte_enable = byte_enable;
      header.request.poison = poison;
      header.request.credit_return = credit_return;
      if (is_completion(opcode)) begin
        header.completion.status = status;
        if (error == SidebandErrorReservedStatus) header.completion.status = 3'b010;
      end else header.request.address = address;
      if (error == SidebandErrorMisalignedAddress) header.request.address[0] = 1;
      if (error == SidebandErrorReservedFieldSet) header.request.reserved_low = 1;
    end
    header.message.opcode = opcode;
    header.bits |= reserved_header;
    if (error == SidebandErrorReservedOpcode) header.message.opcode = unknown_opcode;
    if (error == SidebandErrorOpcodeNotSupported)
      header.message.opcode = SidebandOpcodeManagementWithoutData;
    header.message.control_parity = ^header.bits;
    header.message.data_parity = ^pack_data();
    if (error == SidebandErrorBadControlParity) header.message.control_parity ^= 1;
    if (error == SidebandErrorBadDataParity) header.message.data_parity ^= 1;
    if (error == SidebandErrorFlippedHeaderBit) header.bits[flipped_bit] ^= 1;
    return header.bits;
  endfunction

  // Opcode that the receiver samples, including an injected error
  function bit [4:0] opcode_sent();
    sideband_header_u header;
    if (error == SidebandErrorNone) return opcode;
    header.bits = pack_header();
    return header.message.opcode;
  endfunction

  // Valid only for a packet from a monitor
  function bit has_bad_parity();
    return is_header_spoiled(header_seen) || data_parity != ^data_seen;
  endfunction

  static function bit is_header_spoiled(bit [63:0] header_bits);
    sideband_header_u header;
    header.bits = header_bits;
    return header.message.control_parity != ^header_bits[HEADER_BITS-3:0];
  endfunction

  function bit [63:0] pack_data();
    if (!carries_data(opcode) || error == SidebandErrorOpcodeNotSupported) return 0;
    if (error == SidebandErrorUpperDataSet) return data | (64'h1 << 32);
    if (error == SidebandErrorBadMessageData) return data | (64'h1 << 63);
    return data | reserved_data;
  endfunction

  // MsgInfo as received, including reserved bits
  function bit [15:0] info_seen();
    sideband_header_u header;
    header.bits = header_seen;
    return header.message.info;
  endfunction

  // Sets all reserved bits to random values, which the receiver has to ignore.
  // Except in a reserved field, all ones would mean a Stall.
  function void fill_reserved_bits();
    if (error != SidebandErrorNone) return;
    reserved_header = reserved_header_mask();
    if (!happens(ALL_ONES_PERCENT)) reserved_header &= {$urandom, $urandom};
    reserved_data = {$urandom, $urandom} & reserved_data_mask();
  endfunction

  function void drop_reserved_bits();
    data &= ~reserved_data_mask();
    header_used = header_seen & ~reserved_header_mask();
    read_fields(header_used);
  endfunction

  local function bit [63:0] reserved_header_mask();
    sideband_header_u mask;
    mask.bits = 0;
    if (is_message(opcode)) begin
      mask.message.reserved_high = '1;
      mask.message.reserved_middle = '1;
      mask.message.reserved_low = '1;
      mask.message.info = reserved_info_mask();
    end else if (is_supported_opcode(opcode)) begin
      mask.request.reserved_high = '1;
      mask.request.reserved_middle = '1;
      mask.request.reserved_low = '1;
      if (is_completion(opcode)) add_completion_mask(mask);
      else add_request_mask(mask);
    end
    return mask.bits;
  endfunction

  local function void add_request_mask(ref sideband_header_u mask);
    mask.request.address[1:0] = '1;
    if (is_64_bit_request(opcode)) mask.request.address[2] = 1;
    else mask.request.byte_enable[7:4] = '1;
    if (is_configuration_access(opcode)) mask.request.address[19:12] = '1;
    if (location != SidebandLocationFdi && destination[2])
      mask.request.destination[1:0] = '1;
  endfunction

  // Source and destination only matter in a completion from the other die. On
  // RDI the highest destination bit distinguishes a remote completion from a
  // local one, so that bit is kept.
  local function void add_completion_mask(ref sideband_header_u mask);
    mask.completion.reserved_status = '1;
    if (location == SidebandLocationFdi) mask.completion.destination = '1;
    else if (location == SidebandLocationRdi && !destination[2])
      mask.completion.destination[1:0] = '1;
    else return;
    mask.completion.source = '1;
  endfunction

  // Some messages define values for the whole field. Other values are then
  // undefined, not reserved.
  local function bit [15:0] reserved_info_mask();
    sideband_message_table messages = sideband_message_table::get();
    sideband_message_s entry;
    if (!messages.is_known(message) || message == SidebandMsgNopCrd) return 0;
    entry = messages.describe(message);
    if (entry.may_stall) return 0;
    if (entry.info_mask != 0) return ~entry.info_mask;
    return messages.has_reserved_info(message) ? '1 : '0;
  endfunction

  local function bit [63:0] reserved_data_mask();
    sideband_message_table messages = sideband_message_table::get();
    if (opcode != SidebandOpcodeMessageWithData || !messages.is_known(message)) return 0;
    return ~messages.describe(message).data_mask;
  endfunction

  function void unpack_bits(bit [63:0] header_bits, bit [63:0] data_bits);
    header_seen = header_bits;
    header_used = header_bits;
    data = data_bits;
    data_seen = data_bits;
    read_fields(header_bits);
  endfunction

  local function void read_fields(bit [63:0] header_bits);
    sideband_header_u header;
    header.bits = header_bits;
    opcode = sideband_opcode_e'(header.message.opcode);
    source = header.message.source;
    destination = header.message.destination;
    control_parity = header.message.control_parity;
    data_parity = header.message.data_parity;
    message = SidebandMsgUndefined;
    if (is_message(opcode)) begin
      message_code = header.message.code;
      message_subcode = header.message.subcode;
      message_info = header.message.info;
      message = sideband_message_table::get().decode(
          carries_data(opcode), message_code, message_subcode);
    end else begin
      tag = header.request.tag;
      byte_enable = header.request.byte_enable;
      poison = header.request.poison;
      credit_return = header.request.credit_return;
      address = header.request.address;
      status = sideband_status_e'(header.completion.status);
    end
  endfunction

  function bit is_stall();
    if (is_completion(opcode)) return status == SidebandStatusCompletionStall;
    if (!is_message(opcode) || message == SidebandMsgUndefined) return 0;
    return sideband_message_table::get().describe(message).may_stall &&
           message_info == MESSAGE_STALL;
  endfunction

  // For a test that violates the rules for source and destination
  function void set_fixed_route(bit [2:0] source, bit [2:0] destination);
    keeps_route = 1;
    this.source = source;
    this.destination = destination;
  endfunction

  function void set_dms_opcode();
    opcode = sideband_opcode_e'(opcode | SidebandOpcodeDmsRead32);
  endfunction

  // Register request with an undefined value, which has to be refused. A
  // reserved bit alone doesn't make a request illegal.
  function bit is_broken_request();
    return is_dms_request(opcode) || is_register_request(opcode) &&
           (has_undefined_source() || has_undefined_destination());
  endfunction

  // Returns the first reason to refuse a request that came from a monitor
  function bit find_flaw(output request_flaw_e flaw);
    request_header_s reserved = header_seen & reserved_header_mask();
    flaw = RequestFlawReservedHeaderBit;
    if (is_dms_request(opcode)) flaw = RequestFlawDmsOpcode;
    else if (has_undefined_source()) flaw = RequestFlawUndefinedSource;
    else if (has_undefined_destination()) flaw = RequestFlawUndefinedDestination;
    else if (poison) flaw = RequestFlawPoisonedRequest;
    else if (reserved.address[2:0] != 0) flaw = RequestFlawUnalignedAddress;
    else if (reserved.address != 0) flaw = RequestFlawReservedAddressBit;
    else if (reserved.byte_enable != 0) flaw = RequestFlawUpperByteEnables;
    else return reserved != 0;
    return 1;
  endfunction

  // This die has a single stack, so the second stack has no Protocol Layer
  function bit has_undefined_source();
    if (location == SidebandLocationFdi) return source != SidebandLayerProtocol;
    return source > SidebandLayerProtocol1;
  endfunction

  // Over FDI the Protocol Layer only reaches the local die. Below the Adapter a
  // request addresses the remote die or the local PHY. A message always
  // addresses a layer of the remote die.
  function bit has_undefined_destination();
    if (location == SidebandLocationFdi)
      return !(destination inside {SidebandLayerAdapter, SidebandLayerPhy});
    if (is_message(opcode)) return destination <= REMOTE_DESTINATION;
    return !destination[2] && destination != SidebandLayerPhy;
  endfunction

  // Only an Adapter, a PHY or a Management Port Gateway sends over the link. A
  // request with any other source is refused.
  function bit has_undefined_sender();
    return location != SidebandLocationFdi && is_message(opcode) && !is_unknown_packet() &&
           !(source inside {SidebandLayerAdapter, SidebandLayerPhy,
                            SidebandLayerManagementGateway});
  endfunction

  // Completion for the remote die whose source has no registers. In a local
  // completion this field is reserved.
  function bit is_answer_of_nobody();
    return location != SidebandLocationFdi && is_completion(opcode) && destination[2] &&
           !(source inside {SidebandLayerAdapter, SidebandLayerPhy});
  endfunction

  // No layer of this die sends requests or messages to the Protocol Layer, so
  // the Protocol Layer only sends requests
  function bit is_misplaced();
    return location == SidebandLocationFdi && direction == SidebandDirectionToRemote &&
           (is_message(opcode) || is_completion(opcode));
  endfunction

  local function bit is_for_remote_adapter();
    return location == SidebandLocationRdi && is_message(opcode) &&
           destination == (REMOTE_DESTINATION | SidebandLayerAdapter);
  endfunction

  function bit has_undefined_info();
    return message != SidebandMsgUndefined &&
           !sideband_message_table::get().is_defined_info(message,
                                                          message_info);
  endfunction

  // "All other encodings not mentioned in this table are reserved". Messages of
  // the PHY are undefined for an Adapter.
  function bit is_undefined_message();
    if (!is_for_remote_adapter()) return 0;
    return message == SidebandMsgUndefined ||
           sideband_message_table::get().describe(message).layer !=
           SidebandLayerAdapter || has_undefined_info();
  endfunction

  // Opcode is undefined, or belongs to a feature that is never negotiated
  function bit is_unknown_packet();
    return !is_supported_opcode(opcode) && !is_dms_request(opcode);
  endfunction

  // Defined message without a use for an Adapter with one stack in Raw
  // Format, or a return of zero credits. "Unsupported vendor defined messages
  // must be discarded by the receiver"
  function bit is_unused_message();
    if (!is_for_remote_adapter() || is_undefined_message()) return 0;
    if (message == SidebandMsgNopCrd) return message_info == 0;
    return message inside {SidebandMsgVendorDefined,
                           SidebandMsgVendorDefinedWithData, SidebandMsgFinCapAdapter} ||
           !sideband_message_table::get().describe(message).in_scope;
  endfunction

  virtual function void do_copy(uvm_object rhs);
    sideband_packet other;
    super.do_copy(rhs);
    if (!$cast(other, rhs)) `uvm_fatal("copy", "not a sideband_packet")
    opcode = other.opcode;
    message = other.message;
    location = other.location;
    source = other.source;
    destination = other.destination;
    tag = other.tag;
    byte_enable = other.byte_enable;
    poison = other.poison;
    credit_return = other.credit_return;
    address = other.address;
    status = other.status;
    message_info = other.message_info;
    message_code = other.message_code;
    message_subcode = other.message_subcode;
    data = other.data;
    control_parity = other.control_parity;
    data_parity = other.data_parity;
    header_seen = other.header_seen;
    data_seen = other.data_seen;
    header_used = other.header_used;
    reserved_header = other.reserved_header;
    reserved_data = other.reserved_data;
    direction = other.direction;
    start_time = other.start_time;
    was_refused = other.was_refused;
    has_leftover = other.has_leftover;
    is_clock_pattern = other.is_clock_pattern;
    header_gap = other.header_gap;
    data_gap = other.data_gap;
    error = other.error;
    flipped_bit = other.flipped_bit;
    unknown_opcode = other.unknown_opcode;
    had_data_phases = other.had_data_phases;
    keeps_route = other.keeps_route;
  endfunction

  virtual function bit do_compare(uvm_object rhs, uvm_comparer comparer);
    sideband_packet other;
    if (!$cast(other, rhs)) return 0;
    return super.do_compare(rhs, comparer) &&
           pack_header() == other.pack_header() &&
           pack_data() == other.pack_data();
  endfunction

  virtual function string convert2string();
    string text;
    if (is_clock_pattern) return "clock pattern";
    if (is_message(opcode)) begin
      if (message == SidebandMsgUndefined)
        text = $sformatf("{undefined message 0x%02h/0x%02h}", message_code,
                         message_subcode);
      else
        text = $sformatf("{%s} info 0x%04h",
                         sideband_message_table::get().describe(message).name,
                         message_info);
    end else if (is_completion(opcode))
      text = $sformatf("%s %s tag %0d", opcode.name(), status.name(), tag);
    else if (is_register_request(opcode))
      text = $sformatf("%s address 0x%06h be 0x%02h tag %0d", opcode.name(),
                       address, byte_enable, tag);
    else
      text = $sformatf("opcode 0b%05b", opcode);
    if (carries_data(opcode)) text = $sformatf("%s data 0x%016h", text, data);
    if (poison) text = {text, " poisoned"};
    if (is_register_request(opcode) && has_undefined_source())
      text = $sformatf("%s from undefined source 0b%03b", text, source);
    if (is_register_request(opcode) && has_undefined_destination())
      text = $sformatf("%s to undefined destination 0b%03b", text, destination);
    return text;
  endfunction
endclass

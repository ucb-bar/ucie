// Field encodings of a sideband packet
typedef enum bit [4:0] {
  SidebandOpcodeMemoryRead32          = 5'b00000,
  SidebandOpcodeMemoryWrite32         = 5'b00001,
  SidebandOpcodeDmsRead32             = 5'b00010,
  SidebandOpcodeDmsWrite32            = 5'b00011,
  SidebandOpcodeConfigurationRead32   = 5'b00100,
  SidebandOpcodeConfigurationWrite32  = 5'b00101,
  SidebandOpcodeMemoryRead64          = 5'b01000,
  SidebandOpcodeMemoryWrite64         = 5'b01001,
  SidebandOpcodeDmsRead64             = 5'b01010,
  SidebandOpcodeDmsWrite64            = 5'b01011,
  SidebandOpcodeConfigurationRead64   = 5'b01100,
  SidebandOpcodeConfigurationWrite64  = 5'b01101,
  SidebandOpcodeCompletionWithoutData = 5'b10000,
  SidebandOpcodeCompletionWith32Data  = 5'b10001,
  SidebandOpcodeMessageWithoutData    = 5'b10010,
  SidebandOpcodeManagementWithoutData = 5'b10111,
  SidebandOpcodeManagementWithData    = 5'b11000,
  SidebandOpcodeCompletionWith64Data  = 5'b11001,
  SidebandOpcodeMessageWithData       = 5'b11011,
  SidebandOpcodePriorityPacketMore    = 5'b11110,
  SidebandOpcodePriorityPacketLast    = 5'b11111
} sideband_opcode_e;

typedef enum bit [2:0] {
  SidebandLayerProtocol          = 3'b000,
  SidebandLayerAdapter           = 3'b001,
  SidebandLayerPhy               = 3'b010,
  SidebandLayerManagementGateway = 3'b011,
  SidebandLayerProtocol1         = 3'b100
} sideband_layer_e;

typedef enum bit [2:0] {
  SidebandStatusSuccessfulCompletion = 3'b000,
  SidebandStatusUnsupportedRequest   = 3'b001,
  SidebandStatusCompleterAbort       = 3'b100,
  SidebandStatusCompletionStall      = 3'b111
} sideband_status_e;

// Rules for source and destination depend on the bus
typedef enum int {SidebandLocationLink, SidebandLocationRdi,
                  SidebandLocationFdi} sideband_location_e;

// Agent models the remote, so the design receives packets with
// SidebandDirectionFromRemote
typedef enum bit {SidebandDirectionFromRemote, SidebandDirectionToRemote} sideband_direction_e;

parameter bit [63:0] CLOCK_PATTERN = 64'h5555_5555_5555_5555;
parameter bit [15:0] MESSAGE_STALL = 16'hFFFF;
parameter bit [2:0] REMOTE_DESTINATION = 3'b100;
parameter int unsigned HEADER_BITS = 64;
parameter int unsigned DATA_BITS = 64;

// Length of one bit at 800 MT/s, the highest rate of the sideband
parameter realtime SIDEBAND_BIT_TIME = 1.25ns;

// Faults that a test can request. The packet contains the faults of its
// content. The drivers and sequences inject the others.
typedef enum int {
  SidebandErrorNone,
  SidebandErrorBadControlParity,
  SidebandErrorBadDataParity,
  SidebandErrorFlippedHeaderBit,
  SidebandErrorReservedOpcode,
  SidebandErrorOpcodeNotSupported,
  SidebandErrorUndefinedEncoding,
  SidebandErrorReservedFieldSet,
  SidebandErrorBadSource,
  SidebandErrorBadDestination,
  SidebandErrorUpperDataSet,
  SidebandErrorMisalignedAddress,
  SidebandErrorBadMessageInfo,
  SidebandErrorBadMessageData,
  SidebandErrorReservedStatus,
  SidebandErrorShortGap,
  SidebandErrorTruncatedPacket,
  SidebandErrorDataHighWhenIdle,
  SidebandErrorMissingData
} sideband_error_e;

// Changes to an otherwise legal register request. The first four change
// reserved bits, which a receiver ignores. Requests with one of the others are
// refused.
typedef enum int {
  RequestFlawReservedHeaderBit,
  RequestFlawUpperByteEnables,
  RequestFlawUnalignedAddress,
  RequestFlawReservedAddressBit,
  RequestFlawPoisonedRequest,
  RequestFlawDmsOpcode,
  RequestFlawUndefinedSource,
  RequestFlawUndefinedDestination
} request_flaw_e;

typedef enum int {
  SidebandPacketOpcodeDefined,
  SidebandPacketOpcodeSupported,
  SidebandPacketControlParity,
  SidebandPacketDataParity,
  SidebandPacketReservedFieldsZero,
  SidebandPacketSourceLegal,
  SidebandPacketDestinationLegal,
  SidebandPacketAllowedOnFdi,
  SidebandPacketUpperDataZero,
  SidebandPacketAddressAligned,
  SidebandPacketStatusLegal,
  SidebandPacketStatusMatchesOpcode,
  SidebandPacketMessageDefined,
  SidebandPacketMessageSupported,
  SidebandPacketMessageInfoLegal,
  SidebandPacketMessageDataLegal
} sideband_packet_rule_e;

// Header layouts, with bit 0 first on the wire
typedef struct packed {
  bit        data_parity;
  bit        control_parity;
  bit        credit_return;
  bit [1:0]  reserved_high;
  bit [2:0]  destination;
  bit [23:0] address;
  bit [2:0]  source;
  bit [1:0]  reserved_middle;
  bit [4:0]  tag;
  bit [7:0]  byte_enable;
  bit [7:0]  reserved_low;
  bit        poison;
  bit [4:0]  opcode;
} request_header_s;

typedef struct packed {
  bit        data_parity;
  bit        control_parity;
  bit        credit_return;
  bit [1:0]  reserved_high;
  bit [2:0]  destination;
  bit [20:0] reserved_status;
  bit [2:0]  status;
  bit [2:0]  source;
  bit [1:0]  reserved_middle;
  bit [4:0]  tag;
  bit [7:0]  byte_enable;
  bit [7:0]  reserved_low;
  bit        poison;
  bit [4:0]  opcode;
} completion_header_s;

typedef struct packed {
  bit        data_parity;
  bit        control_parity;
  bit [2:0]  reserved_high;
  bit [2:0]  destination;
  bit [15:0] info;
  bit [7:0]  subcode;
  bit [2:0]  source;
  bit [6:0]  reserved_middle;
  bit [7:0]  code;
  bit [8:0]  reserved_low;
  bit [4:0]  opcode;
} message_header_s;

typedef union packed {
  bit [HEADER_BITS-1:0] bits;
  request_header_s      request;
  completion_header_s   completion;
  message_header_s      message;
} sideband_header_u;

function automatic bit is_register_request(bit [4:0] opcode);
  return opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                        SidebandOpcodeConfigurationRead32,
                        SidebandOpcodeConfigurationWrite32, SidebandOpcodeMemoryRead64,
                        SidebandOpcodeMemoryWrite64,
                        SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite64,
                        SidebandOpcodeDmsRead32, SidebandOpcodeDmsWrite32, SidebandOpcodeDmsRead64,
                        SidebandOpcodeDmsWrite64};
endfunction

function automatic bit is_register_read(bit [4:0] opcode);
  return opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeConfigurationRead32,
                        SidebandOpcodeMemoryRead64,
                        SidebandOpcodeConfigurationRead64, SidebandOpcodeDmsRead32,
                        SidebandOpcodeDmsRead64};
endfunction

function automatic bit is_64_bit_request(bit [4:0] opcode);
  return is_register_request(opcode) && opcode[3];
endfunction

// All other register accesses are memory accesses
function automatic bit is_configuration_access(sideband_opcode_e opcode);
  return opcode inside {SidebandOpcodeConfigurationRead32, SidebandOpcodeConfigurationWrite32,
                        SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite64};
endfunction

function automatic sideband_opcode_e request_opcode(bit is_write, bit is_long,
                                                    bit is_configuration);
  return sideband_opcode_e'({1'b0, is_long, is_configuration, 1'b0, is_write});
endfunction

function automatic bit is_dms_request(bit [4:0] opcode);
  return opcode inside {SidebandOpcodeDmsRead32, SidebandOpcodeDmsWrite32, SidebandOpcodeDmsRead64,
                        SidebandOpcodeDmsWrite64};
endfunction

function automatic bit is_completion(bit [4:0] opcode);
  return opcode inside {SidebandOpcodeCompletionWithoutData, SidebandOpcodeCompletionWith32Data,
                        SidebandOpcodeCompletionWith64Data};
endfunction

function automatic bit is_message(bit [4:0] opcode);
  return opcode inside {SidebandOpcodeMessageWithoutData, SidebandOpcodeMessageWithData};
endfunction

function automatic bit is_defined_opcode(bit [4:0] opcode);
  return is_register_request(opcode) || is_completion(opcode) ||
         is_message(opcode) ||
         opcode inside {SidebandOpcodeManagementWithoutData, SidebandOpcodeManagementWithData,
                        SidebandOpcodePriorityPacketMore, SidebandOpcodePriorityPacketLast};
endfunction

// Management transport, manageability registers and priority packets are not
// supported by this design
function automatic bit is_supported_opcode(bit [4:0] opcode);
  return (is_register_request(opcode) && !is_dms_request(opcode)) ||
         is_completion(opcode) || is_message(opcode);
endfunction

function automatic bit carries_data(bit [4:0] opcode);
  return opcode inside {SidebandOpcodeMemoryWrite32, SidebandOpcodeDmsWrite32,
                        SidebandOpcodeConfigurationWrite32,
                        SidebandOpcodeMemoryWrite64, SidebandOpcodeDmsWrite64,
                        SidebandOpcodeConfigurationWrite64,
                        SidebandOpcodeCompletionWith32Data, SidebandOpcodeCompletionWith64Data,
                        SidebandOpcodeManagementWithData, SidebandOpcodeMessageWithData};
endfunction

function automatic bit carries_32_bit_data(bit [4:0] opcode);
  return opcode inside {SidebandOpcodeMemoryWrite32, SidebandOpcodeDmsWrite32,
                        SidebandOpcodeConfigurationWrite32,
                        SidebandOpcodeCompletionWith32Data};
endfunction

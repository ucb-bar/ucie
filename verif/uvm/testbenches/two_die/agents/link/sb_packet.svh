// One sideband packet as sampled on the wire
class sb_packet extends uvm_sequence_item;
  localparam logic [4:0] OP_MSG      = 5'b10010;
  localparam logic [4:0] OP_MSG_DATA = 5'b11011;

  // Memory, vendor register and configuration writes and completions, each with
  // 32 and with 64 bits
  localparam logic [4:0] OPS_WITH_DATA [] = '{
    5'b00001, 5'b01001, 5'b00011, 5'b01011, 5'b00101, 5'b01101, 5'b10001,
    5'b11001, OP_MSG_DATA};
  localparam logic [4:0] OP_CPL    = 5'b10000;
  localparam logic [4:0] OP_CPL_32 = 5'b10001;
  localparam logic [4:0] OP_CPL_64 = 5'b11001;

  // Status codes of a completion
  localparam logic [2:0] SUCCESS     = 3'b000;
  localparam logic [2:0] UNSUPPORTED = 3'b001;
  localparam logic [2:0] STALL       = 3'b111;

  // Message information of a Stall, which only requests more time
  localparam logic [15:0] STALL_INFO = 16'hffff;

  localparam logic [2:0] ADAPTER = 3'b001;

  // Marks the data of a request as poisoned
  localparam int EP_BIT = 5;

  // Messages about capabilities for CXL and for the second stack
  localparam logic [15:0] CAPABILITIES [] = '{
    16'h0101, 16'h0201, 16'h0102, 16'h0202};

  // Clear in every register request and set in all other packets
  localparam logic [63:0] NO_REQUEST_BIT = 64'h10;

  // Reserved bits of a register request, without those of the address. The two
  // lower bits of the destination are included.
  localparam logic [63:0] RESERVED_BITS = 64'h1b00_0000_1800_3fc0;

  localparam int TAG_BIT         = 22;
  localparam int ADDRESS_BIT     = 32;
  localparam int STATUS_BIT      = 32;
  localparam int LOCATOR_BIT     = 52;
  localparam int CODE_BIT        = 14;
  localparam int SOURCE_BIT      = 29;
  localparam int DESTINATION_BIT = 56;
  localparam int SUBCODE_BIT     = 32;
  localparam int INFO_BIT        = 40;
  localparam int CP_BIT          = 62;
  localparam int DP_BIT          = 63;

  logic [63:0] header;
  logic [63:0] data;
  realtime     start_time;

  `uvm_object_utils(sb_packet)

  function new(string name = "");
    super.new(name);
  endfunction

  function logic [4:0] opcode();
    return header[4:0];
  endfunction

  function bit is_message();
    return opcode() inside {OP_MSG, OP_MSG_DATA};
  endfunction

  function bit has_data();
    return opcode() inside {OPS_WITH_DATA};
  endfunction

  function bit is_completion();
    return opcode() inside {OP_CPL, OP_CPL_32, OP_CPL_64};
  endfunction

  function bit is_request();
    return (header & NO_REQUEST_BIT) == 0;
  endfunction

  function bit is_64();
    return header[3];
  endfunction

  function bit poisoned();
    return header[EP_BIT];
  endfunction

  // Register block that a request addresses, taken from its address
  function logic [3:0] locator();
    return header[LOCATOR_BIT +: 4];
  endfunction

  function bit is_config();
    return header[2];
  endfunction

  function logic [4:0] tag();
    return header[26:22];
  endfunction

  function logic [7:0] byte_enables();
    return header[21:14];
  endfunction

  function logic [2:0] status();
    return header[34:32];
  endfunction

  function bit parity_ok();
    return control_parity_ok() && data_parity_ok();
  endfunction

  function logic [7:0] msgcode();
    return header[21:14];
  endfunction

  function logic [7:0] msgsubcode();
    return header[39:32];
  endfunction

  function logic [15:0] msginfo();
    return header[55:40];
  endfunction

  // Returns the header with another code and subcode. Its parity is no longer
  // correct
  static function logic [63:0] with_code(
    logic [63:0] header, logic [15:0] code
  );
    header[CODE_BIT +: 8]    = code[15:8];
    header[SUBCODE_BIT +: 8] = code[7:0];
    return header;
  endfunction

  // Returns the value to compare a header with to find one kind of message, and
  // the bits that count
  static function logic [63:0] match_message(logic [4:0] op, logic [15:0] code);
    return with_code(64'(op), code);
  endfunction

  static function logic [63:0] message_bits();
    return with_code(64'h1f, '1);
  endfunction

  // Message of the remote's Adapter without data
  static function logic [63:0] vendor_message(
    logic [15:0] code, logic [15:0] info, logic [2:0] destination
  );
    vendor_message = match_message(OP_MSG, code);
    vendor_message[SOURCE_BIT +: 3]      = ADAPTER;
    vendor_message[DESTINATION_BIT +: 3] = destination;
    vendor_message[INFO_BIT +: 16]       = info;
  endfunction

  // Returns the Stall form of a message that was held back
  static function sb_raw_t stall_of(logic [63:0] header, logic [15:0] code);
    sb_packet packet = new("stall");
    packet.header = with_code(header, code);
    packet.header[INFO_BIT +: $bits(STALL_INFO)] = STALL_INFO;
    packet.data = '0;
    packet.fix_parity();
    return packet.raw();
  endfunction

  // Only a Retimer sends these messages, to get more time. They aren't an
  // answer yet.
  function bit is_stall();
    return is_message() && !has_data() && msginfo() == STALL_INFO;
  endfunction

  function sb_raw_t raw();
    raw.header   = header;
    raw.has_data = has_data();
    raw.data     = data;
  endfunction

  // Even parity over the header, without the two parity bits themselves
  function bit control_parity_ok();
    return ^header[CP_BIT-1:0] === header[CP_BIT];
  endfunction

  // Even parity over the payload, and 0 without a payload
  function bit data_parity_ok();
    return header[DP_BIT] === (has_data() ? ^data : 1'b0);
  endfunction

  virtual function void fix_parity();
    header[CP_BIT] = ^header[CP_BIT-1:0];
    header[DP_BIT] = has_data() && ^data;
  endfunction

  function string msg_name();
    if (!is_message())
      return $sformatf("opcode %b header %h", opcode(), header);

    // Two of the codes have another meaning without data
    if (has_data() && {msgcode(), msgsubcode()} inside {CAPABILITIES})
      return $sformatf("capabilities with code %h", {msgcode(), msgsubcode()});
    return sb_msg_name(msgcode(), msgsubcode());
  endfunction

  virtual function string convert2string();
    string text = msg_name();
    if (is_message()) text = {text, $sformatf(" info %h", msginfo())};
    if (has_data()) text = {text, $sformatf(" data %h", data)};
    return text;
  endfunction
endclass

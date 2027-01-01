// Sideband packet as the spec defines it, with its fields and codes, for
// every checker that inspects one

package sideband_packet_pkg;

  // Header and the data are each one serial packet on the Link
  localparam int SERIAL_BITS = 64;
  localparam int PACKET_BITS = 2 * SERIAL_BITS;

  // Data of 32 bits fills only the low part of its serial packet
  localparam int SHORT_DATA_BITS = 32;
  localparam int CP_BIT = SERIAL_BITS - 2;
  localparam int DP_BIT = SERIAL_BITS - 1;

  typedef logic [SERIAL_BITS-1:0] serial_t;

  // Both header words in the low half, the first of them lowest
  typedef logic [PACKET_BITS-1:0] packet_t;

  // SBINIT sends a clock pattern that starts with 1, in RAW mode
  localparam serial_t SBINIT_PATTERN = {SERIAL_BITS / 2{2'b01}};

  ///////////
  // Codes //
  ///////////
  typedef logic [4:0] opcode_t;
  localparam opcode_t OP_MEM_READ_32 = 5'b00000, OP_MEM_WRITE_32 = 5'b00001,
    OP_CFG_READ_32 = 5'b00100, OP_CFG_WRITE_32 = 5'b00101,
    OP_MEM_READ_64 = 5'b01000, OP_MEM_WRITE_64 = 5'b01001,
    OP_CFG_READ_64 = 5'b01100, OP_CFG_WRITE_64 = 5'b01101,
    OP_COMPLETION = 5'b10000, OP_COMPLETION_32 = 5'b10001,
    OP_COMPLETION_64 = 5'b11001, OP_MESSAGE = 5'b10010,
    OP_MESSAGE_64 = 5'b11011;

  // Requests to a management spoke, which has its own registers
  localparam opcode_t OP_DMS_READ_32 = 5'b00010, OP_DMS_WRITE_32 = 5'b00011,
    OP_DMS_READ_64 = 5'b01010, OP_DMS_WRITE_64 = 5'b01011;

  // Packets that occur only once both sides have agreed on them. Their lengths
  // differ from those of the other packets.
  localparam opcode_t OP_MANAGEMENT = 5'b10111,
    OP_MANAGEMENT_DATA = 5'b11000, OP_PRIORITY_MORE = 5'b11110,
    OP_PRIORITY = 5'b11111;

  // Endpoints of a packet, and the same on the other die
  typedef logic [2:0] id_t;
  localparam id_t ID_PROTOCOL = 3'b000, ID_ADAPTER = 3'b001,
    ID_PHY = 3'b010, ID_MANAGEMENT = 3'b011, ID_REMOTE_REQUEST = 3'b100,
    ID_REMOTE_ADAPTER = 3'b101, ID_REMOTE_PHY = 3'b110,
    ID_MANAGEMENT_GATEWAY = 3'b111;

  // Status of a completion
  localparam logic [2:0] STATUS_SUCCESS = 3'b000,
    STATUS_UNSUPPORTED = 3'b001, STATUS_ABORT = 3'b100,
    STATUS_STALL = 3'b111;

  // Message codes. The first two have a different meaning with data than
  // without.
  localparam logic [7:0] CODE_NOP = 8'h00, CODE_RDI_REQ = 8'h01,
    CODE_RDI_RSP = 8'h02, CODE_ADAPTER0_REQ = 8'h03,
    CODE_ADAPTER0_RSP = 8'h04, CODE_ADAPTER1_REQ = 8'h05,
    CODE_ADAPTER1_RSP = 8'h06, CODE_PARITY_REQ = 8'h07,
    CODE_PARITY_RSP = 8'h08, CODE_ERROR = 8'h09, CODE_VENDOR = 8'hff;
  localparam logic [7:0] CODE_ADV_CAP = 8'h01, CODE_FIN_CAP = 8'h02;

  // Subcodes of the link state messages, the capabilities, the parity feature
  // and the errors
  localparam logic [7:0] SUB_ACTIVE = 8'h01, SUB_PMNAK = 8'h02,
    SUB_L1 = 8'h04, SUB_L2 = 8'h08, SUB_LINKRESET = 8'h09,
    SUB_DISABLE = 8'h0c;
  localparam logic [7:0] SUB_CAP_ADAPTER = 8'h00, SUB_CAP_CXL = 8'h01,
    SUB_CAP_MULTI = 8'h02;
  localparam logic [7:0] SUB_PARITY_ACK = 8'h00, SUB_PARITY_NAK = 8'h01;
  localparam logic [7:0] SUB_CORRECTABLE = 8'h00, SUB_NON_FATAL = 8'h01,
    SUB_FATAL = 8'h02;
  localparam logic [15:0] INFO_REGULAR = 16'h0000, INFO_STALL = 16'hffff,
    INFO_STACK1 = 16'h0001, MOST_CREDITS = 16'h0004;

  // Bits of the advertised capabilities
  localparam int CAP_RAW_FORMAT = 0, CAP_68B_FLIT_MODE = 1,
    CAP_CXL_256B = 2, CAP_PCIE_FLIT = 3, CAP_STREAMING = 4, CAP_RETRY = 5,
    CAP_MULTI_PROTOCOL = 6, CAP_STACK0 = 7, CAP_STACK1 = 8,
    CAP_RETIMER = 11;

  // Capability bits of the flit formats for Streaming, numbered as in the spec
  localparam int CAP_FORMAT_2 = 23, CAP_FORMAT_3 = 24, CAP_FORMAT_4 = 25,
    CAP_FORMAT_5 = 26, CAP_FORMAT_6 = 27;

  ////////////
  // Fields //
  ////////////
  function automatic opcode_t opcode(packet_t p);
    return p[4:0];
  endfunction
  function automatic logic poison(packet_t p);
    return p[5];
  endfunction
  function automatic logic [7:0] msgcode(packet_t p);
    return p[21:14];
  endfunction
  function automatic logic [7:0] byte_enables(packet_t p);
    return p[21:14];
  endfunction
  function automatic logic [4:0] tag(packet_t p);
    return p[26:22];
  endfunction
  function automatic id_t srcid(packet_t p);
    return p[31:29];
  endfunction

  // On the Link only an Adapter, a Physical Layer and a Management Port Gateway
  // send, and all other encodings are reserved
  function automatic logic is_link_source(id_t id);
    return id inside {ID_ADAPTER, ID_PHY, ID_MANAGEMENT};
  endfunction

  // Completion that reports the final result of its request. A Stall defers
  // the result, and the other values are reserved.
  function automatic logic is_final_status(packet_t p);
    return status(p) inside {STATUS_SUCCESS, STATUS_UNSUPPORTED, STATUS_ABORT};
  endfunction

  // "Tag ... must be unique for all outstanding requests", and a request is
  // outstanding until it has a completion that is not a Stall. Only the other
  // Adapter or its Physical Layer answers a request from this die.
  function automatic logic closes_tag(packet_t p);
    return is_completion(opcode(p)) && status(p) != STATUS_STALL &&
      srcid(p) inside {ID_ADAPTER, ID_PHY};
  endfunction
  function automatic logic [7:0] msgsubcode(packet_t p);
    return p[39:32];
  endfunction
  function automatic logic [15:0] msginfo(packet_t p);
    return p[55:40];
  endfunction
  function automatic logic [23:0] address(packet_t p);
    return p[55:32];
  endfunction
  function automatic logic [2:0] status(packet_t p);
    return p[34:32];
  endfunction
  function automatic id_t dstid(packet_t p);
    return p[58:56];
  endfunction
  function automatic logic credit_return(packet_t p);
    return p[61];
  endfunction
  function automatic serial_t data(packet_t p);
    return p[PACKET_BITS-1:SERIAL_BITS];
  endfunction

  //////////////////
  // Packet kinds //
  //////////////////
  // These always stay on the die that sends them
  function automatic logic is_dms(opcode_t op);
    return op inside {OP_DMS_READ_32, OP_DMS_WRITE_32, OP_DMS_READ_64,
      OP_DMS_WRITE_64};
  endfunction

  // Excluding requests to a management spoke
  function automatic logic is_request(opcode_t op);
    return op inside {OP_MEM_READ_32, OP_MEM_WRITE_32, OP_CFG_READ_32,
      OP_CFG_WRITE_32, OP_MEM_READ_64, OP_MEM_WRITE_64, OP_CFG_READ_64,
      OP_CFG_WRITE_64};
  endfunction

  // Any request for a register, which therefore gets an answer
  function automatic logic is_register_request(opcode_t op);
    return is_request(op) || is_dms(op);
  endfunction
  function automatic logic is_completion(opcode_t op);
    return op inside {OP_COMPLETION, OP_COMPLETION_32, OP_COMPLETION_64};
  endfunction
  function automatic logic is_message(opcode_t op);
    return op inside {OP_MESSAGE, OP_MESSAGE_64};
  endfunction

  // Messages that the tables list for a Die-to-Die Adapter, whether or not
  // this build has the feature. "All other encodings not mentioned in this
  // table are reserved." The messages between the two Physical Layers are not
  // included.
  function automatic logic is_adapter_message(packet_t p);
    if (msgcode(p) == CODE_VENDOR) return is_message(opcode(p));
    if (opcode(p) == OP_MESSAGE_64) begin
      return msgcode(p) inside {CODE_ADV_CAP, CODE_FIN_CAP} &&
        (msgsubcode(p) inside {SUB_CAP_ADAPTER, SUB_CAP_MULTI} &&
           msginfo(p) inside {INFO_REGULAR, INFO_STALL} ||
         msgsubcode(p) == SUB_CAP_CXL &&
           msginfo(p) inside {INFO_REGULAR, INFO_STACK1, INFO_STALL});
    end
    if (opcode(p) != OP_MESSAGE) return 1'b0;
    case (msgcode(p))
      CODE_NOP: return msgsubcode(p) == '0 && msginfo(p) <= MOST_CREDITS;
      CODE_PARITY_REQ: return msgsubcode(p) == '0;
      CODE_ADAPTER0_REQ, CODE_ADAPTER1_REQ: begin
        return msgsubcode(p) inside
          {SUB_L1, SUB_L2, SUB_LINKRESET, SUB_DISABLE} ||
          msgsubcode(p) == SUB_ACTIVE &&
            msginfo(p) inside {INFO_REGULAR, INFO_STALL};
      end
      CODE_ADAPTER0_RSP, CODE_ADAPTER1_RSP: begin
        return msgsubcode(p) inside
          {SUB_ACTIVE, SUB_PMNAK, SUB_L1, SUB_L2, SUB_LINKRESET, SUB_DISABLE} &&
            msginfo(p) inside {INFO_REGULAR, INFO_STALL};
      end
      CODE_PARITY_RSP: begin
        return msgsubcode(p) inside
          {SUB_PARITY_ACK, SUB_PARITY_NAK} &&
            msginfo(p) inside {INFO_REGULAR, INFO_STALL};
      end
      CODE_ERROR: begin
        return msgsubcode(p) inside
          {SUB_CORRECTABLE, SUB_NON_FATAL, SUB_FATAL};
      end
      default: return 1'b0;
    endcase
  endfunction
  function automatic logic is_64_bit_request(opcode_t op);
    return op inside {OP_MEM_READ_64, OP_MEM_WRITE_64, OP_CFG_READ_64,
      OP_CFG_WRITE_64};
  endfunction
  function automatic logic is_config_request(opcode_t op);
    return op inside {OP_CFG_READ_32, OP_CFG_WRITE_32, OP_CFG_READ_64,
      OP_CFG_WRITE_64};
  endfunction

  // Header of a request with all of its reserved bits 0. "For 64-bit
  // request, Addr[2:0] is reserved", for a 32-bit request two of these bits and
  // the upper byte enables, and in the configuration space eight address bits.
  function automatic serial_t without_reserved(serial_t header);
    without_reserved = header;
    {without_reserved[60:59], without_reserved[28:27]} = '0;
    without_reserved[13:6] = '0;
    without_reserved[33:32] = '0;
    if (is_64_bit_request(header[4:0])) without_reserved[34] = 1'b0;
    else without_reserved[21:18] = '0;
    if (is_config_request(header[4:0])) without_reserved[51:44] = '0;
  endfunction

  // Length of Management Transport and priority packets is unknown to this
  // design
  function automatic logic is_known_opcode(opcode_t op);
    return is_request(op) || is_dms(op) || is_completion(op) ||
      is_message(op);
  endfunction
  localparam int UNUSED_OPS = 4;
  localparam opcode_t [UNUSED_OPS-1:0] OP_UNUSED = {OP_PRIORITY,
    OP_PRIORITY_MORE, OP_MANAGEMENT_DATA, OP_MANAGEMENT};
  function automatic logic is_agreed_opcode(opcode_t op);
    return op inside {OP_MANAGEMENT, OP_MANAGEMENT_DATA, OP_PRIORITY_MORE,
      OP_PRIORITY};
  endfunction

  // Opcode table has no entry for these
  function automatic logic is_reserved_opcode(opcode_t op);
    return !is_known_opcode(op) && !is_agreed_opcode(op);
  endfunction
  function automatic logic has_data_32(opcode_t op);
    return op inside {OP_MEM_WRITE_32, OP_DMS_WRITE_32, OP_CFG_WRITE_32,
      OP_COMPLETION_32};
  endfunction
  function automatic logic has_data(opcode_t op);
    return has_data_32(op) || op inside {OP_MEM_WRITE_64, OP_DMS_WRITE_64,
      OP_CFG_WRITE_64, OP_COMPLETION_64, OP_MESSAGE_64};
  endfunction

  // One message without data, by its code and subcode, and one with data
  function automatic logic is_msg(packet_t p, logic [7:0] code,
                                  logic [7:0] sub);
    return opcode(p) == OP_MESSAGE && msgcode(p) == code &&
      msgsubcode(p) == sub;
  endfunction
  function automatic logic is_msg_64(packet_t p, logic [7:0] code,
                                     logic [7:0] sub);
    return opcode(p) == OP_MESSAGE_64 && msgcode(p) == code &&
      msgsubcode(p) == sub;
  endfunction

  /////////////////
  // Even parity //
  /////////////////
  // CP covers the header but for the two parity bits, reserved bits included,
  // and DP the data, or nothing without data
  function automatic logic control_parity(packet_t p);
    return ^p[CP_BIT-1:0];
  endfunction
  function automatic logic data_parity(packet_t p);
    return has_data(opcode(p)) && ^data(p);
  endfunction
  function automatic logic control_parity_good(packet_t p);
    return p[CP_BIT] == control_parity(p);
  endfunction
  function automatic logic parity_good(packet_t p);
    return control_parity_good(p) && p[DP_BIT] == data_parity(p);
  endfunction

  // Part of a packet that is sent, as a header without data is followed by
  // none
  function automatic packet_t sent_part(packet_t p);
    return has_data(opcode(p)) ? p : packet_t'(p[SERIAL_BITS-1:0]);
  endfunction

  // The same with the fields that a sender must fill in, which are the padding
  // above short data and the parity
  function automatic packet_t as_sent(packet_t p);
    packet_t q;
    q = sent_part(p);
    if (has_data_32(opcode(p))) begin
      q[PACKET_BITS-1:SERIAL_BITS+SHORT_DATA_BITS] = '0;
    end
    q[DP_BIT] = data_parity(q);
    q[CP_BIT] = control_parity(q);
    return q;
  endfunction

endpackage

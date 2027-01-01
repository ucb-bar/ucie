// Codes of FDI and the packets on its sideband as the spec defines them,
// and one value specific to this design for an FDI on three clocks

package spec_fdi_pkg;

  // pl_state_sts
  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
    STS_PMNAK = 4'b0011, STS_L1 = 4'b0100, STS_L2 = 4'b1000,
    STS_LINKRESET = 4'b1001, STS_LINKERROR = 4'b1010, STS_RETRAIN = 4'b1011,
    STS_DISABLED = 4'b1100;

  // lp_state_req
  localparam logic [3:0] REQ_NOP = 4'b0000, REQ_ACTIVE = 4'b0001,
    REQ_L1 = 4'b0100, REQ_L2 = 4'b1000, REQ_LINKRESET = 4'b1001,
    REQ_RETRAIN = 4'b1011, REQ_DISABLED = 4'b1100;

  // Streaming on the first stack, in Raw Format
  localparam logic [7:0] STREAM_ID = 8'h04;
  localparam logic [3:0] PROTOCOL_STREAMING = 4'b0111;
  localparam logic [3:0] FORMAT_RAW = 4'b0001;

  // Formats 2 to 6 have their number as the encoding
  function automatic logic is_flit_format(input logic [3:0] format);
    return format inside {[4'd2:4'd6]};
  endfunction

  // Edges until one side has observed the other's change, which are the three
  // flops of a synchronizer and the late edge. The round trip that both sides
  // of FDI assume is three such crossings.
  localparam int CROSSING_EDGES = 4;

  // Active.PMNAK is a sub-state of Active and keeps its rules
  function automatic logic is_active(logic [3:0] rdi_state);
    return rdi_state inside {STS_ACTIVE, STS_PMNAK};
  endfunction

  // States that drop what is still in the pipelines
  function automatic logic drops_data(logic [3:0] rdi_state);
    return rdi_state inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR};
  endfunction

  // States in which either side may have its clocks off
  function automatic logic may_gate(logic [3:0] rdi_state);
    return rdi_state inside {STS_RESET, STS_LINKRESET, STS_DISABLED, STS_L1,
        STS_L2};
  endfunction

  // Register access packets, a header of 64 bits and then 64 bits of data if
  // the opcode has any
  localparam int HEADER_BITS = 64;
  localparam int PACKET_BITS = 128;
  typedef struct packed {
    logic dp;
    logic cp;
    logic cr;
    logic [1:0] rsvd_60_59;
    logic [2:0] dstid;

    // Address of a request, and the status of a completion in [2:0]
    logic [23:0] addr;
    logic [2:0] srcid;
    logic [1:0] rsvd_28_27;
    logic [4:0] tag;
    logic [7:0] be;
    logic [7:0] rsvd_13_6;
    logic ep;
    logic [4:0] opcode;
  } header_t;

  localparam logic [4:0] CPL_NO_DATA = 5'b10000, CPL_DATA_32 = 5'b10001,
    CPL_DATA_64 = 5'b11001;
  localparam logic [2:0] CPL_SUCCESS = 3'b000, CPL_UNSUPPORTED = 3'b001,
    CPL_ABORT = 3'b100, CPL_STALL = 3'b111;
  localparam logic [2:0] ID_PROTOCOL = 3'b000, ID_ADAPTER = 3'b001,
    ID_PHYSICAL = 3'b010;

  // Locators in the top address bits
  localparam logic [3:0] LAST_MEMORY_LOCATOR = 4'h3, LINK_DVSEC = 4'h0,
    SHADOWED = 4'hF;

  function automatic logic is_request(logic [4:0] opcode);
    return opcode inside {[5'b00000:5'b00101], [5'b01000:5'b01101]};
  endfunction
  function automatic logic is_completion(logic [4:0] opcode);
    return opcode inside {CPL_NO_DATA, CPL_DATA_32, CPL_DATA_64};
  endfunction

  // Bit 3 is the 64 bit access, and bit 0 a write
  function automatic logic is_64_bit(logic [4:0] opcode);
    return opcode[3];
  endfunction
  function automatic logic is_write(logic [4:0] opcode);
    return opcode[0];
  endfunction
  function automatic logic is_memory(logic [4:0] opcode);
    return opcode[2:1] == 2'b00;
  endfunction
  function automatic logic is_config(logic [4:0] opcode);
    return opcode[2:1] == 2'b10;
  endfunction
  function automatic logic has_data(logic [4:0] opcode);
    return is_request(opcode) ? is_write(opcode) :
                                opcode inside {CPL_DATA_32, CPL_DATA_64};
  endfunction
  function automatic logic control_parity_good(header_t header);
    return ^{header.dp, header} == 1'b0;
  endfunction

  // Without data the bit is 0, which is the parity of no bits at all
  function automatic logic data_parity_good(header_t header, logic [63:0] data);
    return header.dp == (has_data(header.opcode) ? ^data : 1'b0);
  endfunction

endpackage

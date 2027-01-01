// Fields of the two channels of the register bus
package register_bus_types_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned ADDRESS_BITS = 15;
  localparam int unsigned BYTES = 4;
  localparam int unsigned DATA_BITS = 32;

  typedef enum logic [2:0] {
    RequestOpcodeWriteWholeWord = 3'd0,
    RequestOpcodeWriteSomeBytes = 3'd1,
    RequestOpcodeRead           = 3'd4
  } request_opcode_e;

  typedef enum logic [2:0] {
    ResponseOpcodeWriteDone = 3'd0,
    ResponseOpcodeReadData  = 3'd1
  } response_opcode_e;

  // Size as a power of two in bytes, which is one word
  localparam logic [1:0] WORD_SIZE = 2'd2;

  typedef struct packed {
    logic [2:0]              opcode;
    logic [2:0]              param;
    logic [1:0]              size;
    logic                    source;
    logic [ADDRESS_BITS-1:0] address;
    logic [BYTES-1:0]        mask;
    logic [DATA_BITS-1:0]    data;
    logic                    corrupt;
  } register_bus_request_s;

  typedef struct packed {
    logic [2:0]           opcode;
    logic [1:0]           param;
    logic [1:0]           size;
    logic                 source;
    logic                 sink;
    logic                 denied;
    logic [DATA_BITS-1:0] data;
    logic                 corrupt;
  } register_bus_response_s;
endpackage

// One TileLink uncached port, with the largest widths of all ports used here.
// The signals are nets, since the die drives one half and an agent the other.
interface tl_if (
  input logic clock,
  input logic reset
);
  import tl_agent_pkg::*;

  // Late enough after the edge that no flop samples the new value early
  localparam realtime DRIVE_SKEW = 10ps;

  wire                 a_valid;
  wire                 a_ready;
  wire [2:0]           a_opcode;
  wire [TL_SIZE_W-1:0] a_size;
  wire [TL_SRC_W-1:0]  a_source;
  wire [TL_ADDR_W-1:0] a_address;
  wire [TL_MASK_W-1:0] a_mask;
  wire [TL_DATA_W-1:0] a_data;
  wire                 d_valid;
  wire                 d_ready;
  wire [2:0]           d_opcode;
  wire [TL_SIZE_W-1:0] d_size;
  wire [TL_SRC_W-1:0]  d_source;
  wire [TL_DATA_W-1:0] d_data;
  wire                 d_denied;
  wire                 d_corrupt;

  clocking host_cb @(posedge clock);
    default input #1step output #DRIVE_SKEW;
    output a_valid, a_opcode, a_size, a_source, a_address, a_mask, a_data;
    output d_ready;
    input  a_ready;
    input  d_valid, d_opcode, d_size, d_source, d_data, d_denied, d_corrupt;
  endclocking

  clocking device_cb @(posedge clock);
    default input #1step output #DRIVE_SKEW;
    output a_ready;
    output d_valid, d_opcode, d_size, d_source, d_data, d_denied, d_corrupt;
    input  a_valid, a_opcode, a_size, a_source, a_address, a_mask, a_data;
    input  d_ready;
  endclocking

  clocking mon_cb @(posedge clock);
    default input #1step;
    input a_valid, a_ready, a_opcode, a_size, a_source, a_address, a_mask;
    input a_data;
    input d_valid, d_ready, d_opcode, d_size, d_source, d_data, d_denied;
    input d_corrupt;
  endclocking
endinterface

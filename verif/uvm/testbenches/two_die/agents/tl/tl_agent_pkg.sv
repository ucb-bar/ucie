// TileLink uncached agent, either as the requester or as the memory that
// answers
package tl_agent_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  parameter int TL_ADDR_W = 22;
  parameter int TL_DATA_W = 64;
  parameter int TL_MASK_W = TL_DATA_W / 8;
  parameter int TL_SRC_W  = 8;
  parameter int TL_SIZE_W = 2;

  // Size code of an access as wide as the port
  parameter logic [TL_SIZE_W-1:0] TL_WORD_SIZE = $clog2(TL_MASK_W);

  // The three requests and two answers of an uncached port
  typedef enum logic [2:0] {
    TlAOpcodePutFull = 3'd0,
    TlAOpcodePutPartial = 3'd1,
    TlAOpcodeGet = 3'd4
  } tl_a_opcode_e;

  typedef enum logic [2:0] {
    TlDOpcodeAck = 3'd0,
    TlDOpcodeAckData = 3'd1
  } tl_d_opcode_e;

  typedef enum int {TlRoleHost, TlRoleDevice} tl_role_e;

  `include "tl_seq_item.svh"
  `include "tl_agent_cfg.svh"
  `include "tl_sequencer.svh"
  `include "tl_monitor.svh"
  `include "tl_host_driver.svh"
  `include "tl_device_driver.svh"
  `include "tl_agent.svh"
  `include "tl_reg_adapter.svh"
  `include "tl_mem_seq.svh"
endpackage

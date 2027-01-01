// Observes what a die's PHY records about the sideband for its error log, and
// the state of its interface to the Adapter. Bound into each die, since
// software reads the record only together with other errors and without its
// time.
`timescale 1ps/100fs
interface phy_log_if (
  input logic clock,
  input logic reset,

  // Message for the PHY that none of its blocks accepted. The flag stays set
  // until reset.
  input logic       unheard,

  // High while the PHY drops a message, in any state
  input logic       dropped,
  input logic [3:0] rdi_state,
  input logic [3:0] rdi_request,
  input logic       stall_req,
  input logic       stall_ack,

  // Status from the PHY to the Adapter about a training and about a link
  input logic in_training,
  input logic inband_pres,

  // Software's start, and the number of retries that the PHY may make without
  // software
  input logic       sw_start,
  input logic [9:0] more_tries,
  input logic [4:0] ltsm_state,

  // Error next to the data uses the divided receive clock
  input logic rx_clock,
  input logic pl_error,

  // Sideband packets for the Adapter, in parts of 32 bits
  input logic        cfg_valid,
  input logic [31:0] cfg_part,

  // Same from the Adapter
  input logic        lp_cfg_valid,
  input logic [31:0] lp_cfg_part
);
  import link_agent_pkg::*;

  localparam logic [3:0]  ACTIVE      = 4'h1;
  localparam logic [3:0]  LINK_RESET  = 4'h9;
  localparam logic [3:0]  LINK_ERROR  = 4'hA;
  localparam logic [3:0]  DISABLED    = 4'hC;
  localparam logic [3:0]  RETRAIN     = 4'hB;
  localparam logic [4:0]  RESET       = 5'h00;
  localparam int          STATES      = 32;
  localparam logic [15:0] REQ_DISABLE = 16'h030C;
  localparam logic [15:0] REQ_RESET   = 16'h0309;

  // Capabilities and retries that the die had when its last request to go
  // down appeared, and its entry into each training state from then on
  realtime asked_at;
  bit      asked_in_training;
  bit      asked_in_reset;
  bit      showed_link;
  realtime entered_at [STATES];

  // Time at which it last left RESET, for any reason
  realtime woke_at;
  realtime went_to_reset;

  // Time at which the Adapter had last requested a Retrain from Active and had
  // also stopped its data for it, so that only the PHY still has to act
  realtime retrain_ready_at;
  bit      ready_noted;

  // Time at which RDI last left Active. The PHY delivers no word after that,
  // while FDI can show the change some clocks later.
  realtime    left_active;

  // Time at which the PHY last began to stall RDI, and the last time it did so
  // for a Retrain
  realtime stalled_at;
  realtime stall_for_retrain;
  logic    last_stall = 1'b0;
  realtime rdi_went_to [16];

  // Time at which pl_inband_pres last fell
  realtime    left_presence;
  logic       last_presence = 1'b0;
  logic [3:0] last_rdi      = '0;

  // Time at which it last left its reset
  realtime    left_reset_at;
  logic [3:0] last_request = '0;
  logic [4:0] last_state   = RESET;

  // Number of register completions that were complete on RDI, and whether the
  // last one was complete while RDI was still in Active. A completion with 32
  // bits of data would be shorter, so a test that uses this requests 64.
  int unsigned completions;
  bit          whole_in_active;
  int          parts;
  logic [4:0]  opcode;
  logic [31:0] first_part;

  // Time at which the PHY last delivered the remote's complete request for
  // Disabled
  realtime     disable_handed_on;

  always @(posedge clock)
    if (reset !== 1'b0) parts = 0;
    else if (cfg_valid === 1'b1) begin
      if (parts == 0) begin
        opcode     = cfg_part[4:0];
        first_part = cfg_part;
      end
      parts++;
      if (parts == 2 && ({cfg_part, first_part} & sb_packet::message_bits()) ===
          sb_packet::match_message(sb_packet::OP_MSG, REQ_DISABLE))
        disable_handed_on = $realtime;
      if (parts == (opcode inside {sb_packet::OPS_WITH_DATA} ? 4 : 2)) begin
        parts = 0;
        if (opcode inside {sb_packet::OP_CPL, sb_packet::OP_CPL_64}) begin
          completions++;
          whole_in_active = rdi_state === ACTIVE;
        end
      end
    end

  // Time at which the Adapter last passed on a request to go down that it had
  // decided on before its RDI was down. One register lies between the two, so a
  // request of the last clock before the new state appears one clock after it.
  // The spec has no number for this. The limit is chosen by the testbench.
  localparam int LATEST_CLOCKS = 1;
  realtime       asked_reset_at;
  realtime       asked_disable_at;
  int            lp_parts;
  logic [4:0]    lp_opcode;
  logic [31:0]   lp_first_part;
  bit            lp_in_time;
  bit            lp_last_clock;

  // Number of requests that were passed on in that one clock
  int unsigned decided_last;

  function automatic bit is_down(logic [3:0] state);
    return state inside {4'h0, LINK_RESET, DISABLED, LINK_ERROR};
  endfunction

  // State at the edges of the last clocks, newest first
  logic [3:0]  rdi_states [LATEST_CLOCKS+1] = '{default: '0};

  always @(posedge clock) begin
    for (int i = LATEST_CLOCKS; i > 0; i--)
      rdi_states[i] <= rdi_states[i-1];
    rdi_states[0] <= rdi_state;
  end

  always @(posedge clock)
    if (reset !== 1'b0) lp_parts = 0;
    else if (lp_cfg_valid === 1'b1) begin
      if (lp_parts == 0) begin
        lp_opcode     = lp_cfg_part[4:0];
        lp_first_part = lp_cfg_part;
        lp_in_time    = !is_down(rdi_states[LATEST_CLOCKS]);
        lp_last_clock = lp_in_time && is_down(rdi_states[0]);
      end
      lp_parts++;
      if (lp_parts == 2 && lp_in_time) begin
        automatic logic [63:0] whole = {lp_cfg_part, lp_first_part} &
                                       sb_packet::message_bits();
        if (whole === sb_packet::match_message(sb_packet::OP_MSG, REQ_RESET))
        begin
          asked_reset_at = $realtime;
          decided_last  += lp_last_clock;
        end
        if (whole === sb_packet::match_message(sb_packet::OP_MSG, REQ_DISABLE))
        begin
          asked_disable_at = $realtime;
          decided_last    += lp_last_clock;
        end
      end
      if (lp_parts == (lp_opcode inside {sb_packet::OPS_WITH_DATA} ? 4 : 2))
        lp_parts = 0;
    end

  // Number of entries of RDI into Active, and its total time there. Before the
  // first reset RDI can have any state.
  int unsigned active_stays;
  realtime     active_time;
  realtime     active_since;
  bit          is_active;

  always @(rdi_state or reset) begin
    if (is_active) active_time += $realtime - active_since;
    is_active = reset === 1'b0 && rdi_state === ACTIVE;
    if (is_active) begin
      active_since = $realtime;
      active_stays++;
    end
  end

  function automatic realtime time_active();
    return active_time + (is_active ? $realtime - active_since : 0);
  endfunction

  // Test can make the Adapter request a state of the test's choice
  bit         asking;
  logic [3:0] wanted;

  function automatic void ask_for(logic [3:0] state);
    wanted = state;
    asking = 1;
  endfunction

  function automatic void ask_no_more();
    asking = 0;
  endfunction

  always @(asking or wanted)
    if (asking) force LogicalPhy.io_rdi_lpStateReq = wanted;
    else release LogicalPhy.io_rdi_lpStateReq;

  // Number of words with pl_error, and the time of the last one
  int unsigned rdi_errors;
  realtime     rdi_error_at;

  always @(posedge rx_clock) if (pl_error === 1'b1) begin
    rdi_errors++;
    rdi_error_at = $realtime;
  end

  always @(negedge reset) left_reset_at = $realtime;

  always @(posedge clock) begin
    if (rdi_request != RETRAIN || rdi_state != ACTIVE) ready_noted <= 0;
    else if (stall_ack === 1'b1 && !ready_noted) begin
      ready_noted      <= 1;
      retrain_ready_at <= $realtime;
    end
    last_request <= rdi_request;
    last_state   <= ltsm_state;
    last_rdi     <= rdi_state;
    if (rdi_state !== last_rdi && !$isunknown(rdi_state))
      rdi_went_to[rdi_state] <= $realtime;
    if (last_rdi == ACTIVE && rdi_state == RETRAIN)
      stall_for_retrain <= stalled_at;
    last_stall <= stall_req;
    if (stall_req === 1'b1 && !last_stall) stalled_at <= $realtime;
    last_presence <= inband_pres;
    if (last_presence && !inband_pres) left_presence <= $realtime;
    if (last_rdi == ACTIVE && rdi_state != ACTIVE) left_active <= $realtime;
    if (last_state == RESET && ltsm_state != RESET) woke_at <= $realtime;
    if (last_state != RESET && ltsm_state == RESET) went_to_reset <= $realtime;
    if (rdi_request != last_request &&
        rdi_request inside {LINK_RESET, DISABLED}) begin
      asked_at          <= $realtime;
      asked_in_training <= in_training;
      asked_in_reset    <= ltsm_state == RESET;
      showed_link       <= inband_pres;
      entered_at        <= '{default: 0};
    end else begin
      showed_link <= showed_link | inband_pres;
      if (ltsm_state != last_state) entered_at[ltsm_state] <= $realtime;
    end
  end
endinterface

bind LogicalPhy phy_log_if u_log (
  .clock       (clock),
  .reset       (reset),
  .unheard     (io_status_sideband_sbUnhandledCurrentLayerMsgSeen),
  .dropped     (sidebandRxUnhandled),
  .rdi_state   (io_rdi_plStateSts),
  .rdi_request (io_rdi_lpStateReq),
  .stall_req   (io_rdi_plStallReq),
  .stall_ack   (io_rdi_lpStallAck),
  .in_training (io_rdi_plPhyInRecenter),
  .inband_pres (io_rdi_plInbandPres),
  .sw_start    (io_ctrl_swStartLinkTraining),
  .more_tries  (io_ctrl_retryTrainingAmt),
  .ltsm_state  (io_status_currentState),
  .rx_clock    (io_clkRst_rxDivClk),
  .pl_error    (io_rdi_plError),
  .cfg_valid   (io_rdi_plCfgVld),
  .cfg_part    (io_rdi_plCfg),
  .lp_cfg_valid(io_rdi_lpCfgVld),
  .lp_cfg_part (io_rdi_lpCfg)
);

// FDI rules, bound into each Adapter. The Adapter has to present the negotiated
// protocol to the Protocol Layer before the link becomes active, and has to
// open and close that layer's receiver around each Active state
module fdi_rules (
  input logic       clock,
  input logic       reset,
  input logic [3:0] state_sts,
  input logic       present,
  input logic       protocol_valid,
  input logic [3:0] protocol,
  input logic [3:0] format,
  input logic       rx_req,
  input logic       rx_sts
);
  import uvm_pkg::*;
  import fdi_agent_pkg::*;
  `include "uvm_macros.svh"

  // The one protocol and the one format that both dies advertise
  localparam logic [3:0] STREAMING  = 4'b0111;
  localparam logic [3:0] RAW_FORMAT = 4'b0001;

  logic [3:0]  old_sts = '0;
  logic        was_req = 1'b0;
  logic        was_sts = 1'b0;
  int unsigned entries;
  int unsigned opens;

  wire opened = rx_req === 1'b1 && !was_req;
  wire closed = rx_req !== 1'b1 && was_req;

  // LinkError may be entered immediately and closes the receiver during its own
  // entry. A refused PM request leaves the link unchanged.
  function automatic bit is_active(logic [3:0] state);
    return state inside {FdiStateActive, FdiStatePmnak};
  endfunction
  wire leaves = old_sts == FdiStateLinkError && state_sts != FdiStateLinkError ||
                is_active(old_sts) && !is_active(state_sts) &&
                state_sts != FdiStateLinkError;

  always @(posedge clock) begin
    if (reset !== 1'b0) begin
      old_sts <= '0;
      was_req <= 1'b0;
      was_sts <= 1'b0;
    end else begin
      old_sts <= state_sts;
      was_req <= rx_req === 1'b1;
      was_sts <= rx_sts === 1'b1;
      if (state_sts == FdiStateActive && old_sts == FdiStateReset) begin
        entries++;
        if ({present, protocol_valid, protocol, format} !==
            {2'b11, STREAMING, RAW_FORMAT})
          `uvm_error("fdi_protocol", $sformatf(
            {"expected a present link with Streaming in Raw Format at the ",
             "entry to Active, got pl_inband_pres %b, pl_protocol_vld %b, ",
             "pl_protocol %b and pl_protocol_flitfmt %b"}, present,
            protocol_valid, protocol, format))
      end
      if (state_sts == FdiStateActive && !is_active(old_sts) &&
          (rx_req & rx_sts) !== 1'b1)
        `uvm_error("fdi_rx_closed", $sformatf(
          "expected an open receiver at the entry to Active, actual %b",
          {rx_req, rx_sts}))
      if (opened) begin
        opens++;
        if (rx_sts !== 1'b0 ||
            !(state_sts inside {FdiStateReset, FdiStateRetrain, FdiStateActive}))
          `uvm_error("fdi_rx_open", $sformatf(
            {"expected pl_rx_active_req to rise with lp_rx_active_sts low in ",
             "Reset, Retrain or Active, got it with %b in 0x%0h"}, rx_sts,
            state_sts))
      end
      if (rx_sts === 1'b1 && !was_sts && !was_req)
        `uvm_error("fdi_rx_sts", {"expected lp_rx_active_sts a clock after ",
                                  "pl_rx_active_req at least"})
      if (closed && rx_sts !== 1'b1)
        `uvm_error("fdi_rx_close", {"expected pl_rx_active_req to fall with ",
                                    "lp_rx_active_sts high only"})

      // Both have to be low one clock ahead of the change
      if (leaves && (was_req || was_sts))
        `uvm_error("fdi_rx_left_open", $sformatf(
          "expected a closed receiver on the way from 0x%0h to 0x%0h, actual %b",
          old_sts, state_sts, {was_req, was_sts}))
    end
  end

  final
    $display("[fdi_rx] %s", $sformatf(
      "%m sampled %0d entries to Active and %0d openings of the receiver", entries,
      opens));
endmodule

bind D2DAdapter fdi_rules u_fdi_rules (
  .clock          (clock),
  .reset          (reset),
  .state_sts      (io_fdi_plStateSts),
  .present        (io_fdi_plInbandPres),
  .protocol_valid (io_fdi_plProtocolVld),
  .protocol       (io_fdi_plProtocol),
  .format         (io_fdi_plProtocolFlitFmt),
  .rx_req         (io_fdi_plRxActiveReq),
  .rx_sts         (io_fdi_lpRxActiveSts)
);

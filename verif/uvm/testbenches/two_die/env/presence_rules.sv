// Rules for pl_inband_pres, bound twice into each Adapter, for RDI and for FDI.
// The signal shows that a link is ready to go to Active, so it must not rise in
// a state in which the link is down. On FDI it has to be low there in every
// clock. On RDI it stays high until the Physical Layer detects that the link is
// down, so only its rise is judged there.
module presence_rules #(
  parameter string NAME          = "",
  parameter bit    LOW_WHEN_DOWN = 1'b1
) (
  input logic       clock,
  input logic       reset,
  input logic [3:0] state_sts,
  input logic       present
);
  import uvm_pkg::*;
  import fdi_agent_pkg::*;
  `include "uvm_macros.svh"

  logic        was_present = 1'b0;

  // Held until the signal falls, so that one fault causes one error
  logic        reported = 1'b0;
  int unsigned rises;
  int unsigned clocks_down;

  wire is_down = state_sts inside {FdiStateLinkReset, FdiStateDisabled, FdiStateLinkError};

  always @(posedge clock) begin
    if (reset !== 1'b0) begin
      was_present <= 1'b0;
      reported    <= 1'b0;
    end else begin
      was_present <= present === 1'b1;
      clocks_down += is_down;
      rises       += present === 1'b1 && !was_present;
      if (present !== 1'b1) reported <= 1'b0;
      else if (is_down && !reported && (LOW_WHEN_DOWN || !was_present)) begin
        reported <= 1'b1;
        `uvm_error("presence_low_while_link_down", $sformatf(
          {"expected no link on %s while it is down, pl_inband_pres is high ",
           "in 0x%0h"},
          NAME, state_sts))
      end
    end
  end

  final
    $display("[presence_low_while_link_down] %s", $sformatf(
      "%m sampled %0d rises and %0d clocks with the link down", rises,
      clocks_down));
endmodule

bind D2DAdapter presence_rules #(.NAME("FDI")) u_fdi_presence (
  .clock     (clock),
  .reset     (reset),
  .state_sts (io_fdi_plStateSts),
  .present   (io_fdi_plInbandPres)
);

bind D2DAdapter presence_rules #(
  .NAME("RDI"), .LOW_WHEN_DOWN(1'b0)
) u_rdi_presence (
  .clock     (clock),
  .reset     (reset),
  .state_sts (io_rdi_plStateSts),
  .present   (io_rdi_plInbandPres)
);

// Stall rules, bound twice into each Adapter, for RDI and for FDI. A stall ends
// traffic during the exit from Active, so none may start in a state without
// traffic. LinkError is entered without waiting for the stall, so one may still
// start there to drain the remaining words.
module stall_rules #(
  parameter string NAME = ""
) (
  input logic       clock,
  input logic       reset,
  input logic [3:0] state_sts,
  input logic       stall_req
);
  import uvm_pkg::*;
  import fdi_agent_pkg::*;
  `include "uvm_macros.svh"

  logic        was_stalled = 1'b0;
  int unsigned starts;

  function automatic bit may_start(logic [3:0] state);
    return state inside {FdiStateActive, FdiStatePmnak, FdiStateLinkError};
  endfunction

  always @(posedge clock) begin
    if (reset !== 1'b0) was_stalled <= 1'b0;
    else begin
      was_stalled <= stall_req === 1'b1;
      if (stall_req === 1'b1 && !was_stalled) begin
        starts++;
        if (!may_start(state_sts))
          `uvm_error("stall_start", $sformatf(
            "expected %s pl_stallreq to rise in Active only, got it in 0x%0h",
            NAME, state_sts))
      end
    end
  end

  final
    $display("[stall_start] %s", $sformatf("%m sampled %0d stalls", starts));
endmodule

bind D2DAdapter stall_rules #(.NAME("FDI")) u_fdi_stall (
  .clock     (clock),
  .reset     (reset),
  .state_sts (io_fdi_plStateSts),
  .stall_req (io_fdi_plStallReq)
);

bind D2DAdapter stall_rules #(.NAME("RDI")) u_rdi_stall (
  .clock     (clock),
  .reset     (reset),
  .state_sts (io_rdi_plStateSts),
  .stall_req (io_rdi_plStallReq)
);

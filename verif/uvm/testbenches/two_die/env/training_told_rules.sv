// Rule for pl_clk_req at the start of a training, bound into each Physical
// Layer. The clocks of the Adapter may be off in Reset, LinkReset and Disabled.
// A training that starts there therefore has to be reported by pl_clk_req, even
// if it ends immediately.
module training_told_rules (
  input logic       clock,
  input logic       reset,
  input logic       in_training,
  input logic [3:0] state_sts,
  input logic       clk_req,
  input logic       clk_ack
);
  import uvm_pkg::*;
  import fdi_agent_pkg::*;
  `include "uvm_macros.svh"

  logic        was_training = 1'b0;

  // Training that hasn't been reported to the Adapter yet, and the state
  // since then
  logic        untold = 1'b0;
  logic [3:0]  untold_in;
  int unsigned told;

  wire starts = in_training === 1'b1 && !was_training &&
                state_sts inside {FdiStateReset, FdiStateLinkReset, FdiStateDisabled};

  // Request after the change to LinkError also needs its acknowledge before
  // RDI may change again
  wire behind_change = untold && FdiStateLinkError inside {untold_in, state_sts};
  wire told_now = (starts || untold) && clk_req === 1'b1 &&
                  (!behind_change || clk_ack === 1'b1);

  // Request has to precede the next training and the end of the state. A
  // change to LinkError doesn't count as the end
  wire too_late = untold && !told_now &&
                  (starts || state_sts !== untold_in &&
                             state_sts !== FdiStateLinkError);

  always @(posedge clock) begin
    if (reset !== 1'b0) begin
      was_training <= 1'b0;
      untold       <= 1'b0;
    end else begin
      was_training <= in_training === 1'b1;
      untold       <= (starts || untold && !too_late) && !told_now;
      untold_in    <= state_sts;
      if (told_now) told++;
      if (too_late)
        `uvm_error("wake_not_shown", $sformatf(
          "expected pl_clk_req for a training in state 0x%0h, now in 0x%0h",
          untold_in, state_sts))
    end
  end

  // Final block would report after the verdict of the run. A callback runs
  // inside the trigger and therefore before the verdict, even if the run was
  // cut short.
  class judge_at_end extends uvm_event_callback;
    function new(string name = "judge_at_end");
      super.new(name);
    endfunction

    virtual function bit pre_trigger(uvm_event e, uvm_object data);
      if (untold)
        `uvm_error("wake_not_shown", $sformatf(
          "expected pl_clk_req for a training in state 0x%0h, actual none",
          untold_in))
      return 0;
    endfunction
  endclass

  initial begin
    automatic uvm_event    run_ends = uvm_event_pool::get_global("run_ends");
    automatic judge_at_end judge    = new();
    run_ends.add_callback(judge);
  end

  final begin
    $display("[wake_told] %s", $sformatf("%m sampled %0d reported trainings", told));
  end
endmodule

bind LogicalPhy training_told_rules u_training_told (
  .clock       (clock),
  .reset       (reset),
  .in_training (io_rdi_plPhyInRecenter),
  .state_sts   (io_rdi_plStateSts),
  .clk_req     (io_rdi_plClkReq),
  .clk_ack     (io_rdi_lpClkAck)
);

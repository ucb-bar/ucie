// State request and the state status on FDI. When the Protocol Layer is the
// DUT its rules are asserted and the Adapter's are assumed, and vice versa. The
// state diagram is that of RDI, so its file is used here.

module fdi_state_props
  import spec_fdi_pkg::*;
#(
  parameter bit PROTOCOL_IS_DUT = 1'b1,

  // This Protocol Layer never requests a power state. With 0, another
  // implementation may.
  parameter bit NO_POWER_REQUEST = 1'b1,

  // Minimum duration of LinkError in cycles, where 0 leaves it open
  parameter int MIN_LINKERROR_CYCLES = 0,

  // Reaching a second Link can be too deep a proof for a DUT that also brings
  // up the first one
  parameter bit COVER_AND_BACK = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic [3:0] lp_state_req,
  input logic lp_linkerror,
  input logic [3:0] pl_state_sts,
  input logic pl_inband_pres,

  // Other clocks on which checks observe the status, if any
  input logic [1:0] other_clks = '0
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules skip
  // the cycle after it, which the reset rules check
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // Just out of reset, which may end before the clock has ticked
  wire from_rst = rst_q && !rst || $past(rst);
  default disable iff (rst || rst_q);

  logic [3:0] req_q, fdi_state_q;

  // NOP was sampled earlier in the current state
  logic nop_seen_q;
  wire nop_seen = nop_seen_q && pl_state_sts == fdi_state_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      req_q <= REQ_NOP;
      fdi_state_q <= STS_RESET;
      nop_seen_q <= 1'b0;
    end else begin
      req_q <= lp_state_req;
      fdi_state_q <= pl_state_sts;
      nop_seen_q <= nop_seen || lp_state_req == REQ_NOP;
    end
  end

  //////////////////////////
  // Protocol Layer rules //
  //////////////////////////
  property p_req_nop_in_reset;
    from_rst |-> lp_state_req == REQ_NOP && !lp_linkerror;
  endproperty
  property p_req_code_defined;
    lp_state_req inside {REQ_NOP, REQ_ACTIVE, REQ_L1, REQ_L2, REQ_LINKRESET,
                         REQ_RETRAIN, REQ_DISABLED};
  endproperty
  property p_no_power_state_req;
    !(lp_state_req inside {REQ_L1, REQ_L2});
  endproperty

  // Reset is left on a change from NOP to one of these three requests. The
  // Adapter has to ignore the others and cannot rely on their absence.
  property p_req_from_nop_leaves_reset;
    pl_state_sts == STS_RESET && req_q == REQ_NOP && lp_state_req != REQ_NOP
      |-> lp_state_req inside {REQ_ACTIVE, REQ_LINKRESET, REQ_DISABLED};
  endproperty

  // Request left over from before Reset may change only to NOP
  property p_nop_before_new_req_in_reset;
    pl_state_sts == STS_RESET && fdi_state_q == STS_RESET && !nop_seen |->
      lp_state_req inside {REQ_NOP, req_q};
  endproperty
  property p_nop_eventually_in_reset;
    pl_state_sts == STS_RESET && !nop_seen |->
      s_eventually (lp_state_req == REQ_NOP || pl_state_sts != STS_RESET);
  endproperty

  // Spec requires a hold for a power state request only, "cannot change
  // this request until it observes" that state, Retrain, Active.PMNAK or
  // LinkError. No other request has to be held, so the Adapter must tolerate
  // one that is withdrawn.
  property p_power_state_req_held;
    req_q inside {REQ_L1, REQ_L2} && fdi_state_q == STS_ACTIVE &&
      pl_state_sts == STS_ACTIVE && lp_state_req != req_q |-> lp_linkerror;
  endproperty

  // Sender of a refused power request goes back to Active
  property p_req_changes_after_pmnak;
    pl_state_sts == STS_PMNAK |->
      s_eventually (lp_state_req inside {REQ_ACTIVE, REQ_LINKRESET,
                                         REQ_RETRAIN, REQ_DISABLED} ||
                    pl_state_sts != STS_PMNAK);
  endproperty

  ///////////////////
  // Adapter rules //
  ///////////////////
  rdi_status_props #(.RDI_IS_DUT(!PROTOCOL_IS_DUT)) u_sts (
    .clk, .rst, .rdi_state(pl_state_sts), .other_clks);

  property p_no_power_state; !(pl_state_sts inside {STS_L1, STS_L2});
  endproperty
  property p_linkerror_held_while_requested;
    $past(pl_state_sts) == STS_LINKERROR && pl_state_sts != STS_LINKERROR |->
      !$past(lp_linkerror);
  endproperty

  if (PROTOCOL_IS_DUT) begin : g_protocol
    assert_fdi_state_req_nop_in_reset: assert property (
        disable iff (1'b0) p_req_nop_in_reset
    );

    assert_fdi_state_req_code_defined: assert property (p_req_code_defined);

    assert_fdi_state_no_power_state_req: assert property (p_no_power_state_req);

    assert_fdi_state_req_from_nop_leaves_reset: assert property (
        p_req_from_nop_leaves_reset
    );

    assert_fdi_state_nop_before_new_req_in_reset: assert property (
        p_nop_before_new_req_in_reset
    );

    assert_fdi_state_nop_eventually_in_reset: assert property (
        p_nop_eventually_in_reset
    );

    assert_fdi_state_req_changes_after_pmnak: assert property (
        p_req_changes_after_pmnak
    );

    assume_fdi_state_no_power_state: assume property (
        @(posedge clk or posedge other_clks[0] or posedge other_clks[1])
          p_no_power_state
    );

    assume_fdi_state_linkerror_held_while_requested: assume property (
        p_linkerror_held_while_requested
    );
  end else begin : g_adapter
    assume_fdi_state_req_nop_in_reset: assume property (
        disable iff (1'b0) p_req_nop_in_reset
    );

    assume_fdi_state_req_code_defined: assume property (p_req_code_defined);
    if (NO_POWER_REQUEST) begin : g_no_power
      assume_fdi_state_no_power_state_req: assume property (
          p_no_power_state_req
      );
    end

    assume_fdi_state_power_state_req_held: assume property (
        p_power_state_req_held
    );

    assume_fdi_state_req_changes_after_pmnak: assume property (
        p_req_changes_after_pmnak
    );

    assert_fdi_state_no_power_state: assert property (p_no_power_state);

    assert_fdi_state_linkerror_held_while_requested: assert property (
        p_linkerror_held_while_requested
    );
  end

  // Active is requested for one cycle in a state that it would end, then
  // withdrawn
  sequence s_let_go(rdi_state);
    pl_state_sts == rdi_state && lp_state_req != REQ_ACTIVE ##1
    pl_state_sts == rdi_state && lp_state_req == REQ_ACTIVE ##1
    pl_state_sts == rdi_state && lp_state_req != REQ_ACTIVE;
  endsequence

  if (MIN_LINKERROR_CYCLES > 0) begin : g_linkerror_time
    localparam int COUNT_WIDTH = $clog2(MIN_LINKERROR_CYCLES + 1);

    // Completed cycles spent in LinkError so far
    logic [COUNT_WIDTH-1:0] linkerror_cycles;
    always_ff @(posedge clk or posedge rst) begin
      if (rst || pl_state_sts != STS_LINKERROR) linkerror_cycles <= '0;
      else if (linkerror_cycles != COUNT_WIDTH'(MIN_LINKERROR_CYCLES)) begin
        linkerror_cycles <= linkerror_cycles + COUNT_WIDTH'(1);
      end
    end
    property p_min_linkerror_cycles;
      $past(pl_state_sts) == STS_LINKERROR && pl_state_sts != STS_LINKERROR
        |-> linkerror_cycles == COUNT_WIDTH'(MIN_LINKERROR_CYCLES);
    endproperty
    if (PROTOCOL_IS_DUT) begin : g_protocol
      assume_fdi_state_min_linkerror_cycles: assume property (
          p_min_linkerror_cycles
      );
    end else begin : g_adapter
      assert_fdi_state_min_linkerror_cycles: assert property (
          p_min_linkerror_cycles
      );
    end

    // Active request is raised and withdrawn before the minimum time is over
    cover_fdi_state_withdrawn_active_req_in_linkerror: cover property (
        s_let_go(STS_LINKERROR)
            ##0 linkerror_cycles != COUNT_WIDTH'(MIN_LINKERROR_CYCLES)
    );
  end else begin : g_no_linkerror_time
    cover_fdi_state_withdrawn_active_req_in_linkerror: cover property (
        s_let_go(STS_LINKERROR)
    );
  end

  cover_fdi_state_withdrawn_active_req_in_disabled: cover property (
      s_let_go(STS_DISABLED)
  );

  // Round through each state that ends in Reset, and up again
  cover_fdi_state_reset_to_active: cover property (
      $past(pl_state_sts) == STS_RESET && pl_state_sts == STS_ACTIVE
  );
  if (COVER_AND_BACK) begin : g_and_back
    cover_fdi_state_active_after_retrain: cover property (
        $past(pl_state_sts) == STS_ACTIVE && pl_state_sts == STS_RETRAIN
          ##[1:$] pl_state_sts == STS_ACTIVE
    );

    cover_fdi_state_active_after_linkreset: cover property (
        pl_state_sts == STS_ACTIVE ##1 pl_state_sts == STS_LINKRESET
          ##[1:$] pl_state_sts == STS_RESET ##[1:$] pl_state_sts == STS_ACTIVE
    );

    cover_fdi_state_active_after_disabled: cover property (
        pl_state_sts == STS_ACTIVE ##1 pl_state_sts == STS_DISABLED
          ##[1:$] pl_state_sts == STS_RESET ##[1:$] pl_state_sts == STS_ACTIVE
    );

    cover_fdi_state_active_after_linkerror: cover property (
        pl_state_sts == STS_ACTIVE ##1 pl_state_sts == STS_LINKERROR
          ##[1:$] pl_state_sts == STS_RESET ##[1:$] pl_state_sts == STS_ACTIVE
    );
  end

endmodule

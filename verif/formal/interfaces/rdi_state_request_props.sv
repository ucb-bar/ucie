// Guarantees of the Adapter to the PHY on lp_state_req. The targets of the PHY
// assume them and the target of the Adapter asserts them.

module rdi_state_request_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,
  parameter bit ONE_CLOCK = 1'b1,

  // This Adapter never requests a power state. The target of the PHY can allow
  // it.
  parameter bit HAS_POWER_STATES = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_state,
  input logic [3:0] req,
  input logic linkerror
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules below
  // skip the cycle after it, whose past is the reset. The init rule checks that
  // cycle.
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // With free-running clocks nothing is known before the first edge, so only
  // the end of a reset is checked there
  wire from_rst = rst_q && !rst || ONE_CLOCK && $past(rst);
  default disable iff (rst || rst_q);

  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
    STS_PMNAK = 4'b0011, STS_RETRAIN = 4'b1011;
  localparam logic [3:0] REQ_NOP = 4'b0000, REQ_ACTIVE = 4'b0001,
    REQ_L1 = 4'b0100, REQ_L2 = 4'b1000,
    REQ_LINKRESET = 4'b1001, REQ_RETRAIN = 4'b1011, REQ_DISABLED = 4'b1100;

  property p_nop_after_reset;
    from_rst |-> req == REQ_NOP && !linkerror;
  endproperty
  property p_code_defined;
    req inside {REQ_NOP, REQ_ACTIVE, REQ_LINKRESET, REQ_RETRAIN,
                REQ_DISABLED} ||
                    HAS_POWER_STATES && req inside {REQ_L1, REQ_L2};
  endproperty

  // In Reset a new request starts only from NOP. A request left over from the
  // previous state starts nothing.
  property p_nop_before_new_req_in_reset;
    $past(rdi_state) == STS_RESET && rdi_state == STS_RESET &&
        req != $past(req) &&
      req != REQ_NOP |-> $past(req) == REQ_NOP;
  endproperty

  // "The lower layer triggers transitions to the Active state upon observing
  // lp_state_req == Reset (NOP) for at least one clock while pl_state_sts is
  // indicating Reset". So a request left over from the previous state changes
  // to NOP in every stay in Reset, or the Link never trains again. The time
  // limit is a choice of this design.
  localparam int NOP_WITHIN = 4;
  logic nop_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) nop_seen <= 1'b0;
    else nop_seen <= rdi_state == STS_RESET && (nop_seen || req == REQ_NOP);
  end
  property p_nop_within_limit_in_reset;
    (rdi_state == STS_RESET) [*NOP_WITHIN] |-> nop_seen;
  endproperty

  // Retrain is left on a change from NOP to Active
  property p_nop_before_active_req_in_retrain;
    $past(rdi_state) == STS_RETRAIN && rdi_state == STS_RETRAIN &&
        req != $past(req) &&
      req == REQ_ACTIVE |-> $past(req) == REQ_NOP;
  endproperty

  // Retrain is requested only while RDI is up, or was until just now
  property p_retrain_only_from_active;
    req == REQ_RETRAIN && $past(req) != REQ_RETRAIN |->
      $past(rdi_state) inside {STS_ACTIVE, STS_PMNAK};
  endproperty

  // Once the Adapter has requested PM it keeps requesting until pl_state_sts
  // responds. It may release the request when RDI leaves Active for any other
  // state too.
  property p_power_state_req_held;
    $past(req) inside {REQ_L1, REQ_L2} && $past(rdi_state) == STS_ACTIVE &&
      rdi_state == STS_ACTIVE |-> req == $past(req);
  endproperty

  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_rdi_state_req_nop_after_reset: assert property (
        disable iff (1'b0) p_nop_after_reset
    );

    assert_rdi_state_req_code_defined: assert property (p_code_defined);

    assert_rdi_state_req_nop_before_new_req_in_reset: assert property (
        p_nop_before_new_req_in_reset
    );

    assert_rdi_state_req_nop_within_limit_in_reset: assert property (
        p_nop_within_limit_in_reset
    );

    // Left-over request is replaced by NOP
    cover_rdi_state_req_nop_replaces_stale_req: cover property (
        rdi_state == STS_RESET && !nop_seen && req == REQ_ACTIVE ##[1:NOP_WITHIN]
          req == REQ_NOP ##[1:$] rdi_state == STS_RESET && req == REQ_ACTIVE
    );

    assert_rdi_state_req_nop_before_active_req_in_retrain: assert property (
        p_nop_before_active_req_in_retrain
    );

    assert_rdi_state_req_retrain_only_from_active: assert property (
        p_retrain_only_from_active
    );

    // This Adapter never requests a power state
    // (assert_rdi_state_req_code_defined), so it has none to keep requesting
    if (HAS_POWER_STATES) begin : g_pm
      assert_rdi_state_req_power_state_req_held: assert property (
          p_power_state_req_held
      );
    end
  end else begin : g_phy
    assume_rdi_state_req_nop_after_reset: assume property (
        disable iff (1'b0) p_nop_after_reset
    );

    assume_rdi_state_req_code_defined: assume property (p_code_defined);

    assume_rdi_state_req_nop_before_new_req_in_reset: assume property (
        p_nop_before_new_req_in_reset
    );

    assume_rdi_state_req_nop_before_active_req_in_retrain: assume property (
        p_nop_before_active_req_in_retrain
    );

    assume_rdi_state_req_retrain_only_from_active: assume property (
        p_retrain_only_from_active
    );

    assume_rdi_state_req_power_state_req_held: assume property (
        p_power_state_req_held
    );
  end

endmodule

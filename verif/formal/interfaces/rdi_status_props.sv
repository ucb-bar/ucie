// pl_state_sts takes only defined codes, starts in Reset and follows only the
// RDI state diagram. rdi_controller asserts this and link_training_sm assumes
// it.

module rdi_status_props #(
  parameter bit RDI_IS_DUT = 1'b1,

  // Whether the PHY ever enters L1 or L2
  parameter bit HAS_POWER_STATES = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_state,

  // Other clocks on which checks observe the status, if any. A flop on clk
  // holds its value from one edge of clk to the next, so these checks only rule
  // out an intermediate value that no such flop could produce.
  input logic [1:0] other_clks = '0
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules below
  // skip the cycle after it, whose past is the reset. The init rules check that
  // cycle.
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // Just out of reset, which may end before the clock has ticked
  wire from_rst = rst_q && !rst || $past(rst);
  default disable iff (rst || rst_q);

  localparam logic [3:0] RESET = 4'b0000, ACTIVE = 4'b0001, PMNAK = 4'b0011,
    L1 = 4'b0100, L2 = 4'b1000, LINKRESET = 4'b1001, LINKERROR = 4'b1010,
    RETRAIN = 4'b1011, DISABLED = 4'b1100;

  // Legal transitions, listed by destination. Active.PMNAK may also retrain on
  // a Link event.
  function automatic logic is_legal_arc(
      logic [3:0] from_state, logic [3:0] to_state);
    case (to_state)
      LINKERROR: return 1'b1;
      DISABLED: return from_state != LINKERROR;
      LINKRESET: return !(from_state inside {LINKERROR, DISABLED});
      RESET: return from_state inside {L2, LINKRESET, DISABLED, LINKERROR};
      ACTIVE: return from_state inside {RESET, PMNAK, RETRAIN};
      PMNAK, L1, L2: return from_state == ACTIVE;
      RETRAIN: return from_state inside {ACTIVE, PMNAK, L1};
      default: return 1'b0;
    endcase
  endfunction

  property p_code_defined;
    rdi_state inside {RESET, ACTIVE, PMNAK, L1, L2, LINKRESET, LINKERROR,
        RETRAIN,
                DISABLED};
  endproperty
  property p_reset_state_after_reset;
    from_rst |-> rdi_state == RESET;
  endproperty
  property p_allowed_transitions;
    rdi_state != $past(rdi_state) |-> is_legal_arc($past(rdi_state), rdi_state);
  endproperty

  // Same transition as seen by the other clocks, before clk ticks again.
  // Otherwise a check on one of them could end its trace on an illegal
  // transition.
  logic [3:0] rdi_state_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rdi_state_q <= RESET;
    else rdi_state_q <= rdi_state;
  end
  property p_arc_seen;
    @(posedge clk or posedge other_clks[0] or posedge other_clks[1])
    rdi_state != rdi_state_q |-> is_legal_arc(rdi_state_q, rdi_state);
  endproperty

  // Every PM request gets a PMNAK, so this PHY never shows L1 or L2
  property p_no_power_state;
    !(rdi_state inside {L1, L2});
  endproperty

  if (RDI_IS_DUT) begin : g_dut
    if (!HAS_POWER_STATES) begin : g_no_pm
      assert_rdi_state_no_power_state: assert property (p_no_power_state);
    end

    assert_rdi_state_code_defined: assert property (p_code_defined);

    assert_rdi_state_reset_state_after_reset: assert property (
        disable iff (1'b0) p_reset_state_after_reset
    );

    assert_rdi_state_allowed_transitions: assert property (
        p_allowed_transitions
    );
  end else begin : g_env
    if (!HAS_POWER_STATES) begin : g_no_pm
      assume_rdi_state_no_power_state: assume property (p_no_power_state);
    end

    assume_rdi_state_code_defined: assume property (p_code_defined);

    assume_rdi_state_reset_state_after_reset: assume property (
        disable iff (1'b0) p_reset_state_after_reset
    );

    assume_rdi_state_allowed_transitions: assume property (p_arc_seen);
  end

endmodule

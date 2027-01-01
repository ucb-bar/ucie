// Rules for the pl_trdy gate of the RDI controller and its echo from the TX
// domain. The gate opens only in Active or during a LinkError drain, and is
// closed together with its echo before the status changes or pl_stallreq falls.
// rdi_controller asserts the gate and assumes the echo, and logical_phy the
// opposite.

module rdi_trdy_gate_props #(
  parameter bit RDI_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_state,
  input logic stall_req,
  input logic trdy_enable,
  input logic trdy_open
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules below
  // skip the cycle after it, whose past is the reset. The init rules check that
  // cycle.
  logic rst_q;
  always_ff @(posedge clk) rst_q <= rst;
  default disable iff (rst || rst_q);

  localparam logic [3:0] STS_ACTIVE = 4'b0001, STS_PMNAK = 4'b0011,
    STS_LINKERROR = 4'b1010;

  // 1 for Active and Active.PMNAK, 2 for LinkError, where pl_trdy may be up
  function automatic logic [1:0] trdy_phase(logic [3:0] state);
    return state inside {STS_ACTIVE, STS_PMNAK} ? 2'd1 :
           state == STS_LINKERROR ? 2'd2 : 2'd0;
  endfunction
  wire gate_closed = !trdy_enable && !trdy_open;

  // Low out of reset
  property p_gate_closed_after_reset;
    $past(rst) |-> !trdy_enable;
  endproperty

  // A four-phase handshake with the echo
  property p_gate_waits_for_echo;
    trdy_enable != $past(trdy_enable) |-> $past(trdy_enable == trdy_open);
  endproperty

  // Opens only in Active, or in LinkError with pl_stallreq high, and never
  // while the status changes
  property p_gate_opens_only_in_allowed_state;
    trdy_enable && !$past(trdy_enable) |->
      trdy_phase(rdi_state) == $past(trdy_phase(rdi_state)) &&
      ($past(trdy_phase(rdi_state)) == 2'd1 ||
          $past(trdy_phase(rdi_state)) == 2'd2 &&
       $past(stall_req) && stall_req);
  endproperty

  // Status leaves Active or LinkError only once the gate is closed
  property p_gate_closed_before_state_exit;
    $past(trdy_phase(rdi_state)) != 2'd0 &&
        trdy_phase(rdi_state) != $past(trdy_phase(rdi_state)) |->
        $past(gate_closed);
  endproperty

  // pl_stallreq falls only once the gate is closed, and the gate stays closed
  property p_gate_closed_before_stall_ends;
    $past(stall_req) && !stall_req |-> $past(gate_closed) && !trdy_enable;
  endproperty

  // Echo is low out of reset and only moves toward the gate
  property p_echo_low_after_reset;
    $past(rst) |-> !trdy_open;
  endproperty
  property p_echo_only_follows_gate;
    trdy_open != $past(trdy_open) |-> $past(trdy_open != trdy_enable);
  endproperty

  // Echo always reaches the gate
  property p_echo_follows_eventually;
    trdy_open != trdy_enable |-> s_eventually trdy_open == trdy_enable;
  endproperty

  if (RDI_IS_DUT) begin : g_dut
    assert_rdi_trdy_gate_gate_closed_after_reset: assert property (
        disable iff (1'b0) p_gate_closed_after_reset
    );

    assert_rdi_trdy_gate_gate_waits_for_echo: assert property (
        p_gate_waits_for_echo
    );

    assert_rdi_trdy_gate_gate_opens_only_in_allowed_state: assert property (
        p_gate_opens_only_in_allowed_state
    );

    assert_rdi_trdy_gate_gate_closed_before_state_exit: assert property (
        p_gate_closed_before_state_exit
    );

    assert_rdi_trdy_gate_gate_closed_before_stall_ends: assert property (
        p_gate_closed_before_stall_ends
    );

    assume_rdi_trdy_gate_echo_low_after_reset: assume property (
        disable iff (1'b0) p_echo_low_after_reset
    );

    assume_rdi_trdy_gate_echo_only_follows_gate: assume property (
        p_echo_only_follows_gate
    );

    assume_rdi_trdy_gate_echo_follows_eventually: assume property (
        p_echo_follows_eventually
    );
  end else begin : g_env
    assume_rdi_trdy_gate_gate_closed_after_reset: assume property (
        disable iff (1'b0) p_gate_closed_after_reset
    );

    assume_rdi_trdy_gate_gate_waits_for_echo: assume property (
        p_gate_waits_for_echo
    );

    assume_rdi_trdy_gate_gate_opens_only_in_allowed_state: assume property (
        p_gate_opens_only_in_allowed_state
    );

    assume_rdi_trdy_gate_gate_closed_before_state_exit: assume property (
        p_gate_closed_before_state_exit
    );

    assume_rdi_trdy_gate_gate_closed_before_stall_ends: assume property (
        p_gate_closed_before_stall_ends
    );

    assert_rdi_trdy_gate_echo_low_after_reset: assert property (
        disable iff (1'b0) p_echo_low_after_reset
    );

    assert_rdi_trdy_gate_echo_only_follows_gate: assert property (
        p_echo_only_follows_gate
    );

    assert_rdi_trdy_gate_echo_follows_eventually: assert property (
        p_echo_follows_eventually
    );
  end

endmodule

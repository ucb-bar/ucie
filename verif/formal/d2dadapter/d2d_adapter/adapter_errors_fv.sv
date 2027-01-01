// Checks the path of errors to the registers, to the Protocol Layer and into
// LinkError. Each report has a cause, and none is invented.

module adapter_errors_fv
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic rdi_in_linkerror,
  input logic rdi_linkerror,
  input logic rdi_cerror,
  input logic rdi_nferror,
  input logic rdi_trainerror,
  input logic fdi_in_linkerror,
  input logic fdi_linkerror,
  input logic fdi_cerror,
  input logic fdi_nferror,
  input logic fdi_trainerror,
  input logic rx_done,
  input logic rx_parity_error,

  // Message with an undefined destination, which counts for nothing else
  input logic rx_astray,

  // Message to this Adapter that no table defines for an Adapter
  input logic rx_undefined,

  // Neither a message nor a request nor a completion, on RDI and on FDI
  input logic rx_odd,
  input logic fdi_odd,
  input packet_t rx_packet,
  input logic fdi_parity_error,
  input logic exchange_invalid,
  input logic timeout_valid,

  // Too many requests of the mailbox in a row ran into a timeout
  input logic access_timeout,

  // Protocol Layer hasn't answered a stall within the timeout
  input logic stall_timeout,
  input logic [3:0] timeout_code,
  input logic parity_event,
  input logic route_event,
  input logic fdi_queue_lost,
  input logic rdi_queue_lost,
  input logic message_fatal,
  input logic message_nonfatal,
  input logic message_correctable,
  input logic phy_fatal,
  input logic phy_nonfatal,
  input logic phy_correctable,

  // Errors after the masks of the register block
  input logic internal_fatal,
  input logic internal_nonfatal,
  input logic internal_correctable,
  input logic link_down_error
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  ////////////////////////////////////////
  // Remote and PHY errors to registers //
  ////////////////////////////////////////
  // Counts the events that aren't reported yet, so that each is reported once.
  // No more can wait than the remote has credits for.
  localparam int COUNT_WIDTH = 6;
  localparam int KINDS = 7, FIRST_WIRE = 4;
  wire error_message = rx_done && !rx_parity_error && !rx_astray &&
    opcode(rx_packet) == OP_MESSAGE && msgcode(rx_packet) == CODE_ERROR;
  wire [7:0] error_kind = msgsubcode(rx_packet);
  localparam logic [7:0] KIND_CORRECTABLE = 8'h00, KIND_NONFATAL = 8'h01,
    KIND_FATAL = 8'h02;
  logic [KINDS-1:0] level_q;

  // Pulse on one of the three PHY wires is one event, whatever its length
  wire [KINDS-1:0] in_level = {rdi_trainerror, rdi_nferror, rdi_cerror, 4'b0};

  // Unused opcode doesn't define the length of the packet. With a correct
  // control parity its data parity therefore can't be checked.
  wire rx_parity = rx_done && rx_parity_error && !rx_odd;
  wire [KINDS-1:0] came = {in_level[6:4] & ~level_q[6:4],
    error_message && error_kind == KIND_FATAL,
    error_message && error_kind == KIND_NONFATAL,
    error_message && error_kind == KIND_CORRECTABLE,
    rx_parity || fdi_parity_error};
  wire [KINDS-1:0] shown_level = {phy_fatal, phy_nonfatal, phy_correctable,
    4'b0};
  logic [KINDS-1:0] shown_q;

  // The two that are pulses are high for one clock per event, so a longer pulse
  // would count as two
  wire [KINDS-1:0] reported = {shown_level[6] && !shown_q[6], shown_level[5:4],
    message_fatal, message_nonfatal, message_correctable, parity_event};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {level_q, shown_q} <= '0;
    else {level_q, shown_q} <= {in_level, shown_level};
  end

  for (genvar i = 0; i < KINDS; i++) begin : g_kind
    logic [COUNT_WIDTH-1:0] waiting;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) waiting <= '0;
      else if (waiting != '1 || reported[i]) begin
        waiting <= waiting + COUNT_WIDTH'(came[i]) - COUNT_WIDTH'(reported[i]);
      end
    end

    assert_adapter_errors_reported_real: assert property (
        reported[i] |-> waiting != '0 || came[i]
    );

    // One event can cover a bad packet on RDI and one on FDI
    if (i == 0) begin : g_parity
      assert_adapter_errors_event_eventually_reported: assert property (
          came[i] |-> s_eventually reported[i]
      );
    end else if (i < FIRST_WIRE) begin : g_each
      assert_adapter_errors_event_eventually_reported: assert property (
          waiting != '0 |-> s_eventually reported[i]
      );
    end else if (i < KINDS - 1) begin : g_at_once
      // Nothing waits here, as the PHY wires are reported in the same clock
      assert_adapter_errors_event_eventually_reported: assert property (came[i] |-> reported[i]);
    end

    cover_adapter_errors_reported_twice: cover property (reported[i] ##[1:$]
      reported[i]);
  end

  // Such a packet is still reported if its control parity is wrong
  cover_adapter_errors_unused_parity: cover property (
      rx_done && !is_known_opcode(opcode(rx_packet)) && rx_parity &&
        !fdi_parity_error ##1 parity_event
  );

  // The three PHY wires reach the registers in every state, and the registers
  // decide what happens next. The event is the rising edge, whatever "the
  // length of the pulse".
  for (genvar i = FIRST_WIRE; i < KINDS; i++) begin : g_wire
    assert_adapter_errors_wire_reported: assert property (
        came[i] |-> s_eventually reported[i]
    );

    cover_adapter_errors_wire_in_linkerror: cover property (
        came[i] && rdi_in_linkerror ##0 reported[i]
    );

    // No event is in flight between the two, so a lost event can't excuse a
    // later report without a cause
    assert_adapter_errors_wire_exact: assert property (reported[i] == came[i]);
  end

  // The same for bad packets. Two in one clock, on RDI and FDI, are one event.
  localparam int PARITY_SHOWN_AFTER = 1;

  assert_adapter_errors_parity_each_shown: assert property (
      came[0] |-> ##PARITY_SHOWN_AFTER reported[0]
  );

  assert_adapter_errors_parity_none_added: assert property (
      reported[0] |-> $past(came[0], PARITY_SHOWN_AFTER)
  );

  cover_adapter_errors_parity_back_to_back: cover property (
      came[0] ##1 came[0] ##1 reported[0]
  );

  // No sender exceeds the space that it was given, so nothing is lost
  assert_adapter_errors_nothing_lost: assert property (
      !fdi_queue_lost && !rdi_queue_lost
  );

  /////////////////////
  // LinkError entry //
  /////////////////////
  // A handshake without an answer. Register accesses have a signal of their
  // own.
  localparam logic [3:0] TIMEOUT_EXCHANGE = 4'b0001,
    TIMEOUT_RESPONSE = 4'b0010, TIMEOUT_ACTIVE = 4'b0011;

  assert_adapter_errors_timeout_code: assert property (
      timeout_valid |-> timeout_code inside {TIMEOUT_EXCHANGE, TIMEOUT_RESPONSE,
                                             TIMEOUT_ACTIVE}
  );

  // `pl_trainerror` "remains asserted until RDI exits the LinkError state to
  // Reset state", so in the first cycle after that it still shows the old error
  logic linkerror_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) linkerror_q <= 1'b0;
    else linkerror_q <= rdi_in_linkerror;
  end
  wire packet_error = rx_astray || rx_undefined || rx_odd || fdi_odd ||
    rx_done && rx_parity_error || fdi_parity_error;
  wire own_error = internal_fatal || timeout_valid || access_timeout ||
    exchange_invalid || link_down_error;
  wire phy_error = rdi_trainerror && !linkerror_q;
  wire fatal_now = fdi_linkerror || own_error || packet_error || phy_error;

  assert_adapter_errors_fatal_to_rdi: assert property (
      fatal_now && !rdi_in_linkerror |-> s_eventually
        (rdi_linkerror || rdi_in_linkerror)
  );

  // Spec has no timeout for a stall, so this cause is a choice of this
  // design. A rule below requires the reaction, so this cause can't excuse
  // later ones forever.
  wire may_be_fatal = stall_timeout;

  // Adapter "must OR internal error conditions with lp_linkerror received
  // from Protocol Layer". The request of the Protocol Layer passes in the same
  // clock, and an internal error can raise `lp_linkerror` later.
  //
  // RDI may leave LinkError without a request in the clock after the error, so
  // leaving LinkError doesn't settle the error. It is settled when an
  // `lp_linkerror` that was high after the error falls, or when RDI is in
  // LinkError after the error. A bad packet is first reported to the registers,
  // so LinkError settles it only after that report.
  wire packet_told = parity_event || route_event;
  logic error_owed, error_passed_on, packet_untold;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) packet_untold <= 1'b0;
    else packet_untold <= packet_error || packet_untold && !packet_told;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {error_owed, error_passed_on} <= '0;
    else if (own_error || packet_error || packet_told || phy_error ||
             may_be_fatal) begin
      {error_owed, error_passed_on} <= 2'b10;
    end else if (rdi_in_linkerror && !packet_untold ||
             error_passed_on && !rdi_linkerror) begin
      {error_owed, error_passed_on} <= '0;
    end else begin
      error_passed_on <= error_owed && rdi_linkerror;
    end
  end

  assert_adapter_errors_linkerror_cause: assert property (
      $rose(rdi_linkerror) |-> error_owed || fatal_now || may_be_fatal
  );

  // Each error is answered whatever RDI does, so none stays open and excuses a
  // later rise. The time limits are a choice of this checker, as the spec has
  // none.
  localparam int ANSWERED_WITHIN = 2, TOLD_WITHIN = 8;

  assert_adapter_errors_error_answered: assert property (
      own_error || packet_told |->
        ##[1:ANSWERED_WITHIN] rdi_linkerror || rdi_in_linkerror
  );

  // Stall without an answer would otherwise block the Link forever
  assert_adapter_errors_stall_timeout_answered: assert property (
      stall_timeout |->
        ##[1:ANSWERED_WITHIN] rdi_linkerror || rdi_in_linkerror
  );

  assert_adapter_errors_packet_notified: assert property (
      packet_error |-> ##[1:TOLD_WITHIN] packet_told
  );

  // Error in the last clock of LinkError still takes the Link down again
  cover_adapter_errors_error_as_linkerror_ends: cover property (
      rdi_in_linkerror && own_error ##1 !rdi_in_linkerror ##[0:$]
        $rose(rdi_linkerror) && error_owed && !fatal_now
  );

  cover_adapter_errors_stall_timeout: cover property (
      !error_owed && !fatal_now && stall_timeout ##[1:$] rdi_linkerror
  );

  // Protocol Layer may request LinkError for a single cycle, in any state
  assert_adapter_errors_pulse_reaches_linkerror: assert property (
      fdi_linkerror && !fdi_in_linkerror |-> s_eventually fdi_in_linkerror
  );

  cover_adapter_errors_access_timeout: cover property (
      access_timeout ##[1:$] rdi_in_linkerror
  );

  cover_adapter_errors_fdi_parity: cover property (
      fdi_parity_error ##[1:$] rdi_linkerror
  );

  cover_adapter_errors_linkerror_request_pulse: cover property (
      !fdi_linkerror && !fdi_in_linkerror ##1 fdi_linkerror ##1
        !fdi_linkerror ##[0:$] fdi_in_linkerror
  );

  // `lp_linkerror` stays high until RDI is in LinkError, and as long as the
  // Protocol Layer requests it
  assert_adapter_errors_linkerror_held: assert property (
      $past(rdi_linkerror) && !rdi_linkerror |->
        $past(rdi_in_linkerror) && !fdi_linkerror
  );

  // PHY holds `pl_trainerror` until LinkError is left, so waiting for its
  // fall would keep the Link in LinkError forever. Only the causes listed here
  // may do that.
  assert_adapter_errors_linkerror_released: assert property (
      rdi_in_linkerror |-> s_eventually (!rdi_linkerror || fdi_linkerror ||
        internal_fatal || link_down_error || !rdi_in_linkerror)
  );

  cover_adapter_errors_trainerror_lasts: cover property (
      rdi_trainerror && linkerror_q && !rdi_in_linkerror
  );

  cover_adapter_errors_trainerror_linkerror_ends: cover property (
      rdi_trainerror && !rdi_in_linkerror ##[1:$] rdi_in_linkerror ##[1:$]
        !rdi_in_linkerror
  );

  cover_adapter_errors_fatal_in_reset: cover property (
      internal_fatal && !rdi_in_linkerror ##[1:$] rdi_in_linkerror
  );

  //////////////////////////////////
  // Errors to the Protocol Layer //
  //////////////////////////////////
  // Only errors that pass the masks of the registers are reported. `pl_cerror`
  // and `pl_trainerror` of the PHY go through the registers and can't bypass
  // the mask. `pl_nferror` can, as the Adapter forwards it "ORed" with its own.
  localparam int UP_KINDS = 3, UP_FATAL = 2;
  wire [UP_KINDS-1:0] up_in = {internal_fatal, rdi_nferror ||
    internal_nonfatal, internal_correctable};
  wire [UP_KINDS-1:0] up_out = {fdi_trainerror, fdi_nferror, fdi_cerror};
  for (genvar i = 0; i < UP_KINDS; i++) begin : g_up
    logic up_waiting;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) up_waiting <= 1'b0;
      else up_waiting <= up_in[i] || up_waiting && !up_out[i];
    end

    assert_adapter_errors_upstream_error_eventually_shown: assert property (
        up_in[i] |-> s_eventually up_out[i]
    );

    assert_adapter_errors_shown_real: assert property (
        $rose(up_out[i]) |-> up_waiting || up_in[i] || i == UP_FATAL &&
          (link_down_error || $past(link_down_error))
    );

    cover_adapter_errors_upstream_error_shown: cover property ($rose(up_out[i]));

    // Each rise is an event, so a pin that stays high would hide the next one
    if (i != UP_FATAL) begin : g_pulse
      assert_adapter_errors_shown_falls: assert property (
          up_out[i] && !up_in[i] |-> s_eventually (!up_out[i] || up_in[i])
      );

      cover_adapter_errors_shown_twice: cover property (
          $rose(up_out[i]) ##[1:$] $rose(up_out[i])
      );
    end
  end

  assert_adapter_errors_fatal_with_linkerror: assert property (
      fdi_trainerror |-> s_eventually fdi_in_linkerror
  );

  // Error can arrive while the pin is still high for the last one, also in
  // the clock in which FDI is about to leave LinkError. That error takes the
  // Link to LinkError again, so the pin has to be high after it too.
  localparam int SHOWN_WITHIN = 2;

  assert_adapter_errors_fatal_shown_after: assert property (
      internal_fatal |-> ##[1:SHOWN_WITHIN] fdi_trainerror
  );

  cover_adapter_errors_fatal_at_exit: cover property (
      internal_fatal && fdi_trainerror && fdi_in_linkerror ##1
        !fdi_in_linkerror ##1 fdi_trainerror
  );

endmodule

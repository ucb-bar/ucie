// Reference model of a receiver's state on the remote's sequence numbers, by
// the rules of the spec. It takes each flit as it ends and reports what has to
// be done with it.

module retry_receive_model
  import spec_retry_pkg::*;
(
  input logic clk,

  // New Link and new time in Active
  input logic number_rst,
  input logic active_rst,
  input logic flit_ends,
  input logic is_valid,
  input logic is_nop,
  input command_t command,
  input number_t number,

  output logic takes,
  output logic nak_next,
  output logic in_step_next,
  output logic is_duplicate,
  output number_t expected,
  output number_t expected_next,
  output logic nak_scheduled,
  output number_t count,
  output logic in_step
);

  logic is_explicit, sets_count, no_number, looked_at, is_next;
  number_t count_next;
  int behind;
  assign is_explicit = command == EXPLICIT;
  assign no_number = is_explicit && number == 0;
  assign sets_count = is_valid && is_explicit && number != 0;
  assign in_step_next = in_step || sets_count;

  // Count updates first, and all other logic uses the new value
  always_comb begin
    count_next = count;
    if (sets_count) count_next = number;
    else if (in_step && !is_valid) count_next = plus(count, 1);
    else if (in_step && is_valid && !is_nop && !is_explicit) begin
      count_next = plus(count, 1);
    end
  end

  assign looked_at = is_valid && !no_number && in_step_next;
  assign behind = ahead(count_next, expected);
  assign is_next = count_next == expected;
  assign is_duplicate = looked_at && !is_nop && behind >= 1 && behind <= 127;

  always_comb begin
    takes = 1'b0;
    nak_next = nak_scheduled;
    if (!is_valid) nak_next = nak_scheduled || in_step;
    else if (looked_at && nak_scheduled) begin
      if (is_nop) nak_next = !(is_explicit && behind == 1);
      else if (is_explicit && is_next) begin takes = 1'b1; nak_next = 1'b0; end
    end else if (looked_at) begin
      if (is_nop) nak_next = !(behind >= 1 && behind <= 127);
      else if (is_next) takes = 1'b1;
      else nak_next = behind > 127;
    end
  end
  assign expected_next = takes ? plus(expected, 1) : expected;

  always_ff @(posedge clk or posedge number_rst) begin
    if (number_rst) begin
      expected <= 8'd1;
      count <= 8'd255;
      nak_scheduled <= 1'b0;
    end else if (flit_ends) begin
      expected <= expected_next;
      count <= count_next;
      nak_scheduled <= nak_next;
    end
  end
  always_ff @(posedge clk or posedge active_rst) begin
    if (active_rst) in_step <= 1'b0;
    else if (flit_ends) in_step <= in_step_next;
  end

endmodule

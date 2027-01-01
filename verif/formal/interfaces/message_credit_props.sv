// How soon the Adapter returns the RDI credit of a sideband message. The
// Adapter is under test in d2d_adapter, and the logic that waits for the credit
// is in logphy_sideband_channel.

module message_credit_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,

  // Cycles from the first phase of a message to its credit, or from one such
  // credit to the next while more are owed
  parameter int MAX_CREDIT_RETURN_CYCLES = 64,
  parameter int CREDITS = 4
) (
  input logic clk,
  input logic rst,

  // First phase of a message
  input logic message,
  input logic credit_return,

  // Returned credit belongs to a message, not to a request. The bus doesn't
  // identify the owner, so this is free where the Adapter is not under test.
  input logic credit_for_message
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int OWED_WIDTH = $clog2(CREDITS + 1);
  localparam int AGE_WIDTH = $clog2(MAX_CREDIT_RETURN_CYCLES + 1);

  wire message_credit_returned = credit_return && credit_for_message;
  logic [OWED_WIDTH-1:0] credits_pending;
  logic [AGE_WIDTH-1:0] cycles_since_credit;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      credits_pending <= '0;
      cycles_since_credit <= '0;
    end else begin
      credits_pending <=
          credits_pending + OWED_WIDTH'(message) -
          OWED_WIDTH'(message_credit_returned);
      if (credits_pending == '0 || message_credit_returned) begin
        cycles_since_credit <= '0;
      end else if (cycles_since_credit != AGE_WIDTH'(MAX_CREDIT_RETURN_CYCLES)) begin
        cycles_since_credit <= cycles_since_credit + 1'b1;
      end
    end
  end

  property p_only_for_pending_message;
    message_credit_returned |-> credits_pending != '0;
  endproperty
  property p_returned_within_limit;
    cycles_since_credit != AGE_WIDTH'(MAX_CREDIT_RETURN_CYCLES);
  endproperty

  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_message_credit_only_for_pending_message: assert property (
        p_only_for_pending_message
    );

    assert_message_credit_returned_within_limit: assert property (
        p_returned_within_limit
    );
  end else begin : g_channel
    assume_message_credit_only_for_pending_message: assume property (
        p_only_for_pending_message
    );

    assume_message_credit_returned_within_limit: assume property (
        p_returned_within_limit
    );
  end

  cover_message_credit_returned: cover property (message_credit_returned);

  cover_message_credit_two_messages_pending: cover property (
      credits_pending > OWED_WIDTH'(1)
  );

endmodule

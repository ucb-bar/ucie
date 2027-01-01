// Adapter's messages have priority over its register requests and
// completions, so they must leave room on lp_cfg. The Adapter is under test in
// d2d_adapter. The PHY's sideband channel needs the pauses for all less urgent
// traffic.

module message_pause_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,

  // Most messages that start without new input from RDI or from the other die.
  // The spec has one {AdvCap.Adapter} for a Link, and "one outstanding message
  // per 'Link Management Request' MsgCode encoding". Of those codes the Adapter
  // uses only that of the state requests. All other messages are answers.
  parameter int MOST_IN_A_ROW = 2
) (
  input logic clk,
  input logic rst,

  // First phase of a message on lp_cfg
  input logic message_starts,

  // Last phase of a message of the other die's Adapter on pl_cfg. It gets
  // one answer at most.
  input logic message_comes,

  // pl_state_sts or pl_inband_pres differs from the previous cycle
  input logic link_changes
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Answers may be delayed while more messages arrive, so these counts go
  // higher. A new Link brings new messages of this die but doesn't settle an
  // answer that is still owed, so answers are counted separately. The bus
  // doesn't indicate which messages need an answer, so `owed` also counts those
  // that don't, and this rule alone doesn't catch every excess message.
  localparam int WIDTH = 8;
  localparam logic [WIDTH-1:0] FULL = '1, ALL = WIDTH'(MOST_IN_A_ROW);
  logic [WIDTH-1:0] fresh, owed;
  wire [WIDTH-1:0] fresh_now = link_changes ? ALL : fresh;
  wire [WIDTH-1:0] owed_now =
    message_comes && owed != FULL ? owed + 1'b1 : owed;
  wire takes_fresh = message_starts && fresh_now != '0;
  wire takes_owed = message_starts && fresh_now == '0 && owed_now != '0;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      fresh <= ALL;
      owed <= '0;
    end else begin
      fresh <= fresh_now - WIDTH'(takes_fresh);
      owed <= owed_now - WIDTH'(takes_owed);
    end
  end

  property p_pauses;
    message_starts |-> fresh_now != '0 || owed_now != '0;
  endproperty
  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_message_pause_message_starts_only_if_pending: assert property (p_pauses);
  end else begin : g_channel
    assume_message_pause_message_starts_only_if_pending: assume property (p_pauses);
  end
  wire none_left = fresh == '0 && owed == '0;

  cover_message_pause_none_left: cover property (none_left);

  cover_message_pause_new_message_after_all_sent: cover property (
      none_left && message_comes ##[1:$] message_starts
  );

  // Third message on a Link, with an answer owed from before it
  logic owed_before;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) owed_before <= '0;
    else if (link_changes) owed_before <= owed != '0;
    else if (message_comes || takes_owed) owed_before <= '0;
  end

  cover_message_pause_answer_kept: cover property (
      owed_before && !link_changes && !message_comes && takes_owed
  );

endmodule

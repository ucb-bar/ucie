typedef enum int {
  ProtocolHandshakeStallAnswered,
  ProtocolHandshakeClockRequestAnswered,
  ProtocolHandshakeClockRequestAnsweredInTime,
  ProtocolHandshakeReceiverOpensEventually,
  ProtocolHandshakeReceiverClosesEventually
} protocol_handshake_rule_e;

// Checks that every handshake of the Adapter gets a response. The shared FDI
// checkers check the order.
class protocol_handshake_checker extends
    protocol_checker #(protocol_handshake_rule_e);
  `uvm_component_utils(protocol_handshake_checker)

  // Adapter may rely on this limit, which is stricter than the spec
  localparam int unsigned CLOCK_ANSWER_MOST = 2;

  local int unsigned clocks_asked;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(protocol_handshake_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    super.restart();
    clocks_asked = 0;
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    layer_pins_s pins = now.fdi;

    // Offered word has to be accepted first, which only the Adapter can do
    await(ProtocolHandshakeStallAnswered, pins.pl_stallreq, pins.lp_stallack,
          "lp_stallack after pl_stallreq");
    await(ProtocolHandshakeClockRequestAnswered, pins.pl_clk_req, pins.lp_clk_ack,
          "lp_clk_ack after pl_clk_req");
    await(ProtocolHandshakeReceiverOpensEventually, pins.pl_rx_active_req,
          pins.lp_rx_active_sts, "lp_rx_active_sts to rise");
    await(ProtocolHandshakeReceiverClosesEventually, !pins.pl_rx_active_req,
          !pins.lp_rx_active_sts, "lp_rx_active_sts to fall");
    if (!pins.pl_clk_req) clocks_asked = 0;
    else begin
      if (clocks_asked == CLOCK_ANSWER_MOST)
        `AGENT_CHECK_RULE(ProtocolHandshakeClockRequestAnsweredInTime, pins.lp_clk_ack,
                    ("expected lp_clk_ack within %0d clocks, actual none",
                     CLOCK_ANSWER_MOST))
      clocks_asked++;
    end
  endfunction
endclass

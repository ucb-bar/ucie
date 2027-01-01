// Compares two consecutive clocks. The pins of a layer may depend on what it
// sampled in this clock or in the previous one.
virtual class layer_pin_checker #(type rule_t = no_rule_e) extends
    protocol_rule_checker #(rule_t) implements layer_pin_watcher;
  layer_config cfg;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void restart();
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
  endfunction

  virtual function void check_transmit_clock(layer_pins_s past,
                                             layer_pins_s now);
  endfunction

  virtual function void check_receive_clock(layer_pins_s past,
                                            layer_pins_s now);
  endfunction

  // Acknowledge from another clock can change between two samples, so only
  // its order with the request can be checked. A request that only needs a low
  // acknowledge may rise in the clock in which the acknowledge falls.
  protected function void check_handshake(
      string pin, rule_t request_rise, rule_t request_fall,
      rule_t acknowledge_rise, rule_t acknowledge_fall,
      logic request_before, logic request_now,
      logic acknowledge_before, logic acknowledge_now,
      bit has_other_clock = 0, bit may_rise_at_once = 0);
    logic request_seen = has_other_clock ? request_now : request_before;
    logic blocker = acknowledge_before && (acknowledge_now ||
                                           !may_rise_at_once);
    if (request_now && !request_before)
      `AGENT_CHECK_RULE(request_rise, !blocker,
                  ("%s expected its acknowledge 0 as it rises, actual 1", pin))
    if (!request_now && request_before)
      `AGENT_CHECK_RULE(request_fall, acknowledge_before,
                  ("%s expected its acknowledge 1 before it falls, actual 0",
                   pin))
    if (acknowledge_now && !acknowledge_before)
      `AGENT_CHECK_RULE(acknowledge_rise, request_seen,
                  ("acknowledge of %s expected a clock after it, actual 0b%0b",
                   pin, request_seen))
    if (!acknowledge_now && acknowledge_before)
      `AGENT_CHECK_RULE(acknowledge_fall, !request_seen,
                  ("acknowledge of %s expected to fall after it, actual 0b%0b",
                   pin, request_seen))
  endfunction
endclass

// Checks the pins at the end of reset, and that no pin is unknown
class layer_reset_checker extends layer_checker;
  `uvm_component_utils(layer_reset_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Clock requests may be tied high, and their acknowledges then follow. With
  // separate clocks the data pins are checked at their own clock edges.
  function void check_reset_exit(layer_pins_s now,
                                 logic [DATA_BITS_MAX-1:0] lp_data,
                                 logic [DATA_BITS_MAX-1:0] pl_data);
    layer_pins_s pins = now;
    pins.lp_wake_req = 0;
    pins.pl_wake_ack = 0;
    pins.pl_clk_req = 0;
    pins.lp_clk_ack = 0;
    if (!cfg.has_separate_clocks) begin
      check_transmit_reset_exit(now, lp_data);
      check_receive_reset_exit(now, pl_data);
    end
    pins.lp_valid = 0;
    pins.lp_irdy = 0;
    pins.lp_stream = 0;
    pins.pl_valid = 0;
    pins.pl_stream = 0;
    `AGENT_CHECK_RULE(LayerPinsLowOutOfReset, pins === '0,
                ("expected all pins 0 at the end of reset, actual %0p", pins))
  endfunction

  function void check_transmit_reset_exit(layer_pins_s now,
                                          logic [DATA_BITS_MAX-1:0] lp_data);
    `AGENT_CHECK_RULE(LayerPinsLowOutOfReset,
                now.lp_valid === 0 && now.lp_irdy === 0 &&
                is_low_stream(now.lp_stream) && is_low(lp_data),
                ("expected lp_ data pins 0 at the end of reset, actual %0p, %s",
                 now, $sformatf("lp_data low 0b%0b", is_low(lp_data))))
  endfunction

  function void check_receive_reset_exit(layer_pins_s now,
                                         logic [DATA_BITS_MAX-1:0] pl_data);
    `AGENT_CHECK_RULE(LayerPinsLowOutOfReset,
                now.pl_valid === 0 && is_low_stream(now.pl_stream) &&
                is_low(pl_data),
                ("expected pl_ data pins 0 at the end of reset, actual %0p, %s",
                 now, $sformatf("pl_data low 0b%0b", is_low(pl_data))))
  endfunction

  // Design with one stream may tie the pin to the ID of that stream
  local function bit is_low_stream(logic [7:0] stream);
    return stream === 0 || stream === STREAM_STACK_0_STREAMING;
  endfunction

  local function bit is_low(logic [DATA_BITS_MAX-1:0] data);
    for (int unsigned i = 0; i < cfg.data_bytes; i++)
      if (data[BITS_PER_BYTE*i+:BITS_PER_BYTE] !== 0) return 0;
    return 1;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    layer_pins_s pins = now;
    if (now.lp_cfg_vld === 0) pins.lp_cfg = 0;
    if (now.pl_cfg_vld === 0) pins.pl_cfg = 0;
    `AGENT_CHECK_RULE(LayerPinsKnown, !$isunknown(pins),
                ("expected 0 or 1 on every pin, actual %0p", pins))
  endfunction

  // Flits are stored as two-state values, which would hide an unknown bit
  function void check_beat(layer_direction_e direction,
                           logic [DATA_BITS_MAX-1:0] data);
    int unsigned unknown_bytes;
    for (int unsigned i = 0; i < cfg.data_bytes; i++)
      unknown_bytes += $isunknown(data[BITS_PER_BYTE*i+:BITS_PER_BYTE]);
    `AGENT_CHECK_RULE(LayerDataKnown, unknown_bytes == 0,
                ("expected 0 or 1 on every data bit %s, actual %0d %s",
                 direction.name(), unknown_bytes, "bytes with another value"))
  endfunction
endclass

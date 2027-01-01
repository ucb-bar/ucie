// Functions through which the monitor passes each clock to a checker. Each
// data direction may have its own clock. With one clock, all three functions
// receive the same pins.
interface class layer_pin_watcher;
  // Called in reset, which clears the whole history
  pure virtual function void restart();
  pure virtual function void check_clock(layer_pins_s past, layer_pins_s now);
  pure virtual function void check_transmit_clock(layer_pins_s past,
                                                  layer_pins_s now);
  pure virtual function void check_receive_clock(layer_pins_s past,
                                                 layer_pins_s now);
endclass

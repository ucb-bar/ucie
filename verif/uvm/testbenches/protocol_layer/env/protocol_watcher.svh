// Callbacks of the block's monitor, for each of the three clocks. The past
// sample is from the previous edge of the same clock.
interface class protocol_watcher;
  // Clears all state after a reset of the block
  pure virtual function void restart();

  // First edge after a reset, in the control clock and in the transmit
  // clock
  pure virtual function void check_reset_exit(protocol_pins_s now);
  pure virtual function void check_transmit_reset_exit(protocol_pins_s now,
                                                       protocol_words_s words);

  pure virtual function void check_clock(protocol_pins_s past,
                                         protocol_pins_s now);
  pure virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
  pure virtual function void check_receive_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s words);

  // Called once at the end of a run that was not cut short
  pure virtual function void check_end();
endclass

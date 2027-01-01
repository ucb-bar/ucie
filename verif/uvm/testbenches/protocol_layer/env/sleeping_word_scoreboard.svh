// Faulty scoreboard that ignores all words after a second reset
class sleeping_word_scoreboard extends protocol_word_scoreboard;
  local int unsigned resets;

  `uvm_component_utils(sleeping_word_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void restart();
    super.restart();
    resets++;
  endfunction

  virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
    if (resets < 2) super.check_transmit_clock(past, now, past_words, words);
  endfunction

  virtual function void check_receive_clock(protocol_pins_s past,
                                            protocol_pins_s now,
                                            protocol_words_s words);
    if (resets < 2) super.check_receive_clock(past, now, words);
  endfunction
endclass

// Corner cases, followed by words that still arrive after LinkError has
// begun
class protocol_late_word_sequence extends protocol_corner_sequence;
  localparam int unsigned TRIES_MOST = 40;
  localparam int unsigned LATE_WORDS = 20;
  localparam int unsigned HEAD_START_MOST = 10;

  `uvm_object_utils(protocol_late_word_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    super.body();

    // Receiver only stays open for the first few clocks of LinkError
    p_sequencer.fdi_sequencer.cfg.valid_percent = 100;
    p_sequencer.fdi_sequencer.cfg.gap_delay.set_range(0, 0);
    for (int unsigned i = 0; i < TRIES_MOST; i++) begin
      if (has_word_in_linkerror()) break;
      enter_linkerror_with_words();
      settle();
    end
    if (!has_word_in_linkerror())
      `uvm_error("scene_missed", $sformatf(
          "expected a word in LinkError, actual none in %0d tries", TRIES_MOST))
  endtask

  // Adapter may enter LinkError late, so the words continue until then
  local task enter_linkerror_with_words();
    bit is_there;
    fork
      do send_adapter_words(LATE_WORDS); while (!is_there);
      begin
        #($urandom_range(HEAD_START_MOST) * 1ns);
        command_adapter(StatusLinkError);
        is_there = 1;
      end
    join
  endtask

  local function bit has_word_in_linkerror();
    return p_sequencer.scenes.has_word_in(StatusLinkError);
  endfunction
endclass

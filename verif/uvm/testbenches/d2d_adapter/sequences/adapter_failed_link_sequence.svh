// Link fails repeatedly while the Protocol Layer offers words, so that a
// word or lp_irdy is high at the start of LinkError
class adapter_failed_link_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 16;
  localparam int unsigned ROUNDS_MOST = 80;
  localparam int unsigned WORDS = 60;
  localparam int unsigned FAILS_WITHIN = 300;

  `uvm_object_utils(adapter_failed_link_sequence)

  // Set by the test, which needs a word that is held into the Reset
  failed_link_coverage held;

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    for (int unsigned i = 0; is_needed(i); i++) begin
      state_status_e reached;
      request_state(RequestActive, reached);
      fork
        send_words(p_sequencer.fdi_sequencer);
        send_burst(p_sequencer.rdi_sequencer);
        begin
          #($urandom_range(FAILS_WITHIN) * 1ns);

          // Caused by the PHY or by the Protocol Layer
          if ($urandom_range(1)) take_link_down();
          else raise_link_error();
        end
      join
    end
    settle();
  endtask

  local function bit is_needed(int unsigned round);
    if (round < ROUNDS) return 1;
    return round < ROUNDS_MOST &&
           (held.words_held == 0 || held.held_into_reset == 0);
  endfunction

  // More words than the PHY accepts before the link fails
  local task send_words(layer_sequencer sequencer);
    layer_data_sequence burst = layer_data_sequence::type_id::create("burst");
    burst.flits = WORDS;
    burst.start(sequencer, this);
  endtask
endclass

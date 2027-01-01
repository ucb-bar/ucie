// Sends one corrupted word as soon as the link is up, and no other word
class protocol_early_word_sequence extends protocol_base_sequence;
  `uvm_object_utils(protocol_early_word_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    set_enables('1);
    set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);
    give_word(1);
    #(2 * p_sequencer.cfg.patience());
  endtask
endclass

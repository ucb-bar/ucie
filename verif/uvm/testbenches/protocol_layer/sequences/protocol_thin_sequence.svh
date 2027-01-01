// Shortest complete test, which consists of a bring-up, one word in each
// direction and a stall
class protocol_thin_sequence extends protocol_base_sequence;
  `uvm_object_utils(protocol_thin_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    set_enables('1);
    wait_for_status(StatusActive);
    exchange_words(1, 1);
    stall();
    exchange_words(1, 1);
    settle();
  endtask
endclass

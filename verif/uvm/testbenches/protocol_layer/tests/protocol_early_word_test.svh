// Violates a requirement of the design on its environment. The first word after
// a reset is corrupted and arrives with the first edge of the receive clock, so
// its report is lost.
class protocol_early_word_test extends protocol_base_test;
  `uvm_component_utils(protocol_early_word_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void set_up_receive_clock();

    // Control run has a normal clock
    if (leaves_fault_out) begin
      super.set_up_receive_clock();
      return;
    end
    park_receive_clock();
    receive_clock.runs_for_words_only = 1;
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_early_word_sequence::type_id::create("stimulus");
  endfunction
endclass

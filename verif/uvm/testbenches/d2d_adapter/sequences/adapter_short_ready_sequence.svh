// The PHY stalls RDI, stays in Active and raises pl_trdy for a single clock.
// After that it waits for a word, so an Adapter that missed it would keep FDI
// stalled and never send one
class adapter_short_ready_sequence extends adapter_lone_stall_sequence;
  `uvm_object_utils(adapter_short_ready_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    bit is_over;
    settle();
    repeat (ROUNDS) begin
      // Words may wait on FDI, or the Adapter has nothing to offer
      fork
        if ($urandom_range(1)) exchange_words();
      join_none
      #($urandom_range(REST_CLOCKS) * 1ns);
      stall_only();
      wait_for_stall_end(is_over);

      // Rules report at the end of the run what is still missing
      if (!is_over) return;
      if ($urandom_range(1)) exchange_words();
    end
    settle();
  endtask
endclass

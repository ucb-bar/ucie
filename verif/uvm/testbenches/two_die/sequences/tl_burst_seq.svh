// Sends bursts of a few writes with idle times from zero up to well past the
// postamble. The sequence doesn't wait for answers between bursts.
class tl_burst_seq extends uvm_sequence #(tl_seq_item);
  int unsigned num_bursts = 100;
  int unsigned max_words  = 4;

  // In chip clock cycles
  int unsigned short_gap = 8;
  int unsigned long_gap  = 200;

  local int unsigned sent;
  local int unsigned answers;

  `uvm_object_utils(tl_burst_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    use_response_handler(1);
    repeat (num_bursts) begin
      int unsigned words = $urandom_range(max_words, 1);
      for (int i = 0; i < words; i++) send_write(i == 0);
    end
    wait (answers == sent);
  endtask

  local task send_write(bit first);
    tl_seq_item item = tl_seq_item::type_id::create("item");
    start_item(item);
    if (!item.randomize() with {
          opcode == TlAOpcodePutFull;
          address < (1 << REQ_ADDR_W);
          if (local::first)
            gap dist {[0:local::short_gap] :/ 1,
                      [local::short_gap + 1:local::long_gap] :/ 1};
          else gap == 0;
        }) `uvm_fatal("randomize_failed", "no legal write")
    finish_item(item);
    sent++;
  endtask

  function void response_handler(uvm_sequence_item response);
    answers++;
  endfunction
endclass

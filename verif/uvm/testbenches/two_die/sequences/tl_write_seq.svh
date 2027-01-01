// Sends a burst of writes back to back, and ends when every answer has arrived
class tl_write_seq extends uvm_sequence #(tl_seq_item);
  int unsigned num_words = 1;

  // Set once the last write has been sent
  bit          all_sent;

  local int unsigned answers;

  `uvm_object_utils(tl_write_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    use_response_handler(1);
    answers  = 0;
    all_sent = 0;
    repeat (num_words) begin
      tl_seq_item item = tl_seq_item::type_id::create("item");
      start_item(item);
      if (!item.randomize() with {
            opcode == TlAOpcodePutFull;
            address < (1 << REQ_ADDR_W);
            gap == 0;
          }) `uvm_fatal("randomize_failed", "no legal write")
      finish_item(item);
    end
    all_sent = 1;
    wait (answers == num_words);
  endtask

  function void response_handler(uvm_sequence_item response);
    answers++;
  endfunction
endclass

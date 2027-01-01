// Writes random words over the link and reads each one back
class tl_traffic_seq extends uvm_sequence #(tl_seq_item);
  rand int unsigned num_words = 256;

  // Longest idle time between two requests, in chip clock cycles
  int unsigned      max_gap = 0;

  local int unsigned answers;

  `uvm_object_utils(tl_traffic_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    logic [TL_ADDR_W-1:0] used [$];
    use_response_handler(1);
    answers = 0;
    repeat (num_words) begin
      tl_seq_item item = tl_seq_item::type_id::create("item");
      start_item(item);
      if (!item.randomize() with {
            opcode inside {TlAOpcodePutFull, TlAOpcodePutPartial};
            address < (1 << REQ_ADDR_W);
            gap <= local::max_gap;
            soft gap dist {0 :/ 1, [0:local::max_gap] :/ 1};
          }) `uvm_fatal("randomize_failed", "no legal write")
      finish_item(item);
      used.push_back(item.address);
    end
    foreach (used[i]) begin
      tl_seq_item item = tl_seq_item::type_id::create("item");
      start_item(item);
      if (!item.randomize() with {
            opcode == TlAOpcodeGet;
            size == TL_WORD_SIZE;
            address == (local::used[i] & ~(TL_MASK_W - 1));
            gap <= local::max_gap;
          }) `uvm_fatal("randomize_failed", "no legal read")
      finish_item(item);
    end
    wait (answers == 2 * num_words);
  endtask

  function void response_handler(uvm_sequence_item response);
    answers++;
  endfunction
endclass

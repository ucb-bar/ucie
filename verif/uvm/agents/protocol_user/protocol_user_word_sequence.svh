// Sends a burst of words. A reset may drop some of them.
class protocol_user_word_sequence extends uvm_sequence #(protocol_user_item);
  rand int unsigned words;
  constraint short_burst_c { words inside {[1:20]}; }

  int unsigned lost;

  `uvm_object_utils(protocol_user_word_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    protocol_user_item items[$];
    repeat (words) begin
      protocol_user_item item = protocol_user_item::type_id::create("item");
      start_item(item);
      if (!item.randomize() with {operation == UserOperationSendWord;})
        `uvm_fatal("randomize", "word")
      finish_item(item);
      items.push_back(item);
    end
    foreach (items[i]) begin
      items[i].wait_finished();
      lost += items[i].was_aborted;
    end
  endtask
endclass

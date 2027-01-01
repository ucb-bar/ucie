// Words that toggle every bit. Each bit is the only one at one once, and the
// only one at zero once, between words of random bits.
class word_traffic_seq extends uvm_sequence #(word_item);
  int unsigned random_words = 256;
  bit          bits_alone   = 1;

  `uvm_object_utils(word_traffic_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int places [] = new[WORD_BITS];
    foreach (places[i]) places[i] = i;
    places.shuffle();
    if (bits_alone) foreach (places[i]) begin
      send_alone(places[i], 1);
      send_alone(places[i], 0);
    end
    repeat (random_words) begin
      word_item item = word_item::type_id::create("item");
      start_item(item);
      if (!item.randomize()) `uvm_fatal("randomize_failed", "no random word")
      finish_item(item);
    end
  endtask

  local task send_alone(int place, bit level);
    word_item item = word_item::type_id::create("item");
    start_item(item);
    if (!item.randomize() with {
          data == (level ? WORD_BITS'(1) << place : ~(WORD_BITS'(1) << place));
        })
      `uvm_fatal("randomize_failed", "no word with one bit alone")
    finish_item(item);
  endtask
endclass

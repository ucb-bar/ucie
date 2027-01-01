// Compares the words of the word agents from one controller to the other. A
// word that is lost, changed or out of order is an error.
`uvm_analysis_imp_decl(_word_sent)
`uvm_analysis_imp_decl(_word_arrived)

class word_scoreboard extends uvm_scoreboard;
  uvm_analysis_imp_word_sent    #(word_item, word_scoreboard) sent_export;
  uvm_analysis_imp_word_arrived #(word_item, word_scoreboard) arrived_export;

  int unsigned words_checked;

  local word_item waiting [$];

  // Set by a test that corrupts a word on the wires. The words from there up to
  // the retrain may be lost, but the later ones still have to be correct.
  local bit          may_lose;
  local int unsigned lost;
  local int unsigned places;

  `uvm_component_utils(word_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_export    = new("sent_export", this);
    arrived_export = new("arrived_export", this);
  endfunction

  function int unsigned on_the_way();
    return waiting.size();
  endfunction

  function void allow_loss(bit enable);
    may_lose = enable;
    lost     = 0;
    places   = 0;
  endfunction

  function bit may_be_lost();
    return may_lose;
  endfunction

  // Called once no more words can arrive
  function void end_loss(output int unsigned words, output int unsigned position);
    if (waiting.size() > 0) begin
      places++;
      lost += waiting.size();
      waiting.delete();
    end
    words    = lost;
    position = places;
    allow_loss(0);
  endfunction

  local function void skip_lost(word_item item);
    int found [$] = waiting.find_first_index(w) with (w.data == item.data);
    if (found.size() == 0 || found[0] == 0) return;
    places++;
    repeat (found[0]) begin
      void'(waiting.pop_front());
      lost++;
    end
  endfunction

  function void write_word_sent(word_item item);
    waiting.push_back(item);
  endfunction

  function void write_word_arrived(word_item item);
    word_item want;
    if (waiting.size() == 0) begin
      `uvm_error("word_extra", $sformatf("word 0x%0h arrived but was never sent",
                                         item.data))
      return;
    end
    if (may_lose) skip_lost(item);
    want = waiting.pop_front();
    if (want.data != item.data)
      `uvm_error("word_changed", $sformatf(
        "expected word 0x%0h, actual 0x%0h, the bits that differ are 0x%0h", want.data,
        item.data, want.data ^ item.data))
    words_checked++;
  endfunction

  function void check_phase(uvm_phase phase);
    if (waiting.size() > 0)
      `uvm_error("word_lost", $sformatf(
        "expected every word to arrive, %0d did not", waiting.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    if (words_checked > 0)
      `uvm_info("words_compared", $sformatf("%0d words checked", words_checked),
                UVM_LOW)
  endfunction
endclass

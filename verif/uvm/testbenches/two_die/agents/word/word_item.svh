// One word and the idle clocks ahead of it
class word_item extends uvm_sequence_item;
  rand bit [WORD_BITS-1:0] data;
  rand int unsigned        rest;

  // Mostly back to back, so that both a full and an idle link are covered
  constraint c_rest_c {rest dist {0 := 90, [1:8] :/ 8, [9:64] :/ 2};}

  `uvm_object_utils(word_item)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf("%h", data);
  endfunction
endclass

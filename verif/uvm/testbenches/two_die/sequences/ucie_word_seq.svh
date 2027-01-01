// Writes one word of a die
class ucie_word_seq extends ucie_sw_seq;
  string         word;
  uvm_reg_data_t value;

  `uvm_object_utils(ucie_word_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    write_word(word, value);
  endtask
endclass

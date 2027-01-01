// Requests a retrain, whatever the state of the last one, and keeps the status
// read just before. With `waits` set it first reads until that retrain is over.
class ucie_second_retrain_seq extends ucie_sw_seq;
  localparam string LINK_CTRL  = "raw_format_enable";
  localparam int    MOST_READS = 65536;

  bit waits;

  // Link was up and no longer in training
  bit read_end;

  // Shows a planted fault which of the requests may not be lost
  static event asks_after_end;

  `uvm_object_utils(ucie_second_retrain_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t word;
    int            reads = 0;
    do begin
      read_word(LINK_CTRL, word);
      read_end = field_of(word, LINK_CTRL, "link_status") &&
                 !field_of(word, LINK_CTRL, "link_training");
      reads++;
    end while (waits && !read_end && reads < MOST_READS);
    if (read_end) -> asks_after_end;
    write_word(LINK_CTRL,
               regs.word(LINK_CTRL).insert(word, "retrain_link", 1));
  endtask
endclass

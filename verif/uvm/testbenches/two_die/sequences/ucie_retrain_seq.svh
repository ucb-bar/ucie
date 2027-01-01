// Serves a retrain of a link that is up. One die's software requests it, and
// the other's detects that the link leaves ACTIVE.
class ucie_retrain_seq extends ucie_basic_trainer_seq;
  localparam int START_POLLS = 4096;

  bit ask = 1;

  `uvm_object_utils(ucie_retrain_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task configure();
  endtask

  protected virtual function bit starts_over();
    return 0;
  endfunction

  virtual task start_training();
    uvm_reg_data_t word;
    bit left_active = 0;

    // Software that requests a retrain empties the queue of test results first.
    // The other die detects the retrain too late for this and only checks its
    // results.
    if (ask) begin
      read_word(TRAIN_CTRL, word);
      drop_results(word);
      read_word(LINK_CTRL, word);
      word = regs.word(LINK_CTRL).insert(word, "retrain_link", 1);
      write_word(LINK_CTRL, word);
    end

    // Without this a link that never left ACTIVE would look like one that
    // came back
    for (int i = 0; i < START_POLLS && !left_active; i++) begin
      read_word(LINK_CTRL, word);
      left_active = field_of(word, LINK_CTRL, "link_training");
    end
    if (!left_active)
      `uvm_error("no_retrain", "the link stayed in ACTIVE after the request")
  endtask
endclass

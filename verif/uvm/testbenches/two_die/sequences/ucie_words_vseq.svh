// Whole words in both directions at the same time, before and after a retrain
class ucie_words_vseq extends ucie_link_vseq;
  `uvm_object_utils(ucie_words_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    super.body();
    if (links_up()) send_words();
    for (int asks = 0; asks < NUM_DIES && links_up(); asks++) begin
      fork
        serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
        serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
      join
      if (links_up()) send_words();
    end
  endtask
endclass

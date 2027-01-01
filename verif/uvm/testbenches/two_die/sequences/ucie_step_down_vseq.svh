// Makes the link step down to a lower rate. The Valid wire out of one die is
// cut while the link checks its speed, until it runs at the requested rate.
class ucie_step_down_vseq extends ucie_link_vseq;
  localparam realtime POLL = 10ns;

  // If clear, the link trains at the requested rate
  protected bit cuts = 1;

  `uvm_object_utils(ucie_step_down_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task train_links(bit again);
    fork begin
      fork
        super.train_links(again);
        if (cuts) cut_above(cfg.step_down_to);
        else forever #(POLL);
      join_any
      disable fork;
    end join
  endtask

  virtual function rate_e expected_rate();
    return cuts ? cfg.step_down_to : cfg.rate;
  endfunction

  // Link goes down one rate for each speed check that fails
  local task cut_above(rate_e lowest);
    int             die      = $urandom_range(NUM_DIES - 1);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    for (int rate = cfg.rate; rate > lowest; rate--) begin
      while (cfg.log[die].state() != LtsmStateLinkSpeed) #(POLL);
      link_vif.cut(1);
      while (cfg.log[die].state() == LtsmStateLinkSpeed) #(POLL);
      link_vif.cut(0);
    end
    forever #(POLL);
  endtask
endclass

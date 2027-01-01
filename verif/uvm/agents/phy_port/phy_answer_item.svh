// Random delays of the PHY for one response
class phy_answer_item extends uvm_sequence_item;
  phy_port_cfg      cfg;

  // Time until the PHY leaves the old rate, and from there until it responds
  rand int unsigned take_ns;
  rand int unsigned answer_ns;

  // Time from the response until the PHY reports its lock
  rand int unsigned lock_ns;

  // Time from the end of the request to the end of the response
  rand int unsigned drop_ns;

  // Time for the switch of the receive clock in either direction
  rand int unsigned switch_ns;

  // Index of the one time that may be long, or 0 if all are short
  rand int unsigned slow;

  constraint slow_c {
    if (cfg.always_slow > 0) slow == cfg.always_slow;
    else slow dist {0 :/ 100 - cfg.long_percent, [1:4] :/ cfg.long_percent};
  }
  constraint times_c {
    take_ns   inside {[0 : slow == 1 ? cfg.long_ns : cfg.short_ns]};
    answer_ns inside {[0 : slow == 2 ? cfg.long_ns : cfg.short_ns]};
    lock_ns   inside {[0 : slow == 3 ? cfg.long_ns : cfg.short_ns]};
    drop_ns   inside {[0 : slow == 4 ? cfg.long_ns : cfg.short_ns]};

    // Often zero, because a PHY may respond immediately. The first word of the
    // new clock may still be in flight at that time
    switch_ns dist {0 :/ 40, [1:40] :/ 40, [41:200] :/ 20};
    switch_ns <= cfg.short_ns;
    solve slow before take_ns, answer_ns, lock_ns, drop_ns;
  }

  `uvm_object_utils(phy_answer_item)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf(
      {"taken after %0d ns, answered after %0d more, lock shown %0d ns later, ",
       "response ended %0d ns after the request"},
      take_ns, answer_ns, lock_ns, drop_ns);
  endfunction
endclass

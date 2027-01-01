// Base class of the checkers that observe both sides of the block
virtual class protocol_checker #(type rule_t = int) extends
    protocol_rule_checker #(rule_t) implements protocol_watcher;
  protocol_env_config cfg;

  local awaited_event awaited[rule_t];

  // Number of events that were still due when their cause ended, which is
  // neither a pass nor a failure
  local int unsigned undecided[rule_t];

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void restart();
    drop_undecided();
    awaited.delete();
  endfunction

  local function void drop_undecided();
    foreach (awaited[rule]) if (awaited[rule].is_undecided()) undecided[rule]++;
  endfunction

  virtual function void check_reset_exit(protocol_pins_s now);
  endfunction

  virtual function void check_transmit_reset_exit(protocol_pins_s now,
                                                  protocol_words_s words);
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
  endfunction

  virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
  endfunction

  virtual function void check_receive_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s words);
  endfunction

  virtual function void check_end();
  endfunction

  // For an event that has to follow eventually. The event is due as long as its
  // cause lasts, and each occurrence counts once. The spec sets no time limit,
  // so if the cause ends first this isn't an error of the block, and the case
  // is counted separately.
  protected function void await(rule_t rule, bit is_owed, bit has_come,
                                string expected);
    if (!awaited.exists(rule)) awaited[rule] = new();
    case (awaited[rule].step(is_owed, has_come, cfg.patience()))
      AwaitedResultMet: void'(evaluate(rule, 1));
      AwaitedResultOverdue: begin
        void'(evaluate(rule, 0));
        report_violation(rule, $sformatf("expected %s, actual none in %0t",
                                         expected, cfg.patience()));
      end
      AwaitedResultUndecided: undecided[rule]++;
      default: ;
    endcase
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    drop_undecided();
    foreach (undecided[rule])
      `uvm_info("rule_dropped", $sformatf("%s dropped %0d", rule_id(rule),
                                         undecided[rule]), UVM_LOW)
  endfunction
endclass

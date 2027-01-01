// The PHY reports an error in the clocks around the one in which LinkError
// ends. Software made it a fatal one, and the pin of an old one may just fall
class register_exit_error_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned CLOCKS_BEFORE = 6;
  localparam int unsigned CLOCKS_AFTER = 4;

  // Checker can't distinguish a clear from an error in the same clocks, so
  // this exceeds the time that it allows for that
  localparam int unsigned CLOCKS_TO_CLEAR = 120;

  // Off for a round that only checks how the pin of the first error ends
  bit reports_at_end = 1;

  // On to raise the pin of a first error each time
  bit starts_with_pin = 0;

  // On to aim at the exact clock in which FDI leaves each time. The error shows
  // two clocks after its command
  bit meets_exit = 0;
  localparam int unsigned CLOCKS_TO_SHOW = 2;

  // Percentage of the other rounds in which it directly follows the exit of RDI
  localparam int unsigned FOLLOW_PERCENT = 25;

  // Longer than the checker waits for a pin
  localparam realtime ERROR_TIME = 1us;

  `uvm_object_utils(register_exit_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    int unsigned length = 0;
    settle();
    write(model.uncorrectable_severity, ALL_ERRORS);
    write(model.correctable_mask, ALL_ERRORS);
    write(model.uncorrectable_mask, ALL_ERRORS & ~(1 << NONFATAL_MESSAGE));
    repeat (ROUNDS) begin
      write(model.uncorrectable_status, ALL_ERRORS);
      #ERROR_TIME;
      fork
        begin
          wait (p_sequencer.rdi_sequencer.link.status === StatusLinkError);
          fork
            report_at_end(length);
            measure(length);
          join
        end
        begin
          enter_link_error();
          wait_clocks(CLOCKS_TO_CLEAR);
          write(model.uncorrectable_status, ALL_ERRORS);
        end
      join
      #ERROR_TIME;
      look();
      settle();
    end
  endtask

  // With the fatal pin high from the start or not
  local task enter_link_error();
    if (!starts_with_pin && $urandom_range(1)) take_link_down();
    else begin
      report_error();
      wait (p_sequencer.rdi_sequencer.link.status === StatusLinkError);
    end
  endtask

  // Each LinkError lasts about as long as the one before
  local task report_at_end(int unsigned length);
    if (length <= CLOCKS_BEFORE || !reports_at_end) return;
    if (meets_exit)
      wait_clocks(length - $urandom_range(CLOCKS_TO_SHOW + 1,
                                          CLOCKS_TO_SHOW - 1));
    else if (happens(FOLLOW_PERCENT))
      wait (p_sequencer.rdi_sequencer.link.status !== StatusLinkError);
    else
      wait_clocks(length - CLOCKS_BEFORE +
                  $urandom_range(CLOCKS_BEFORE + CLOCKS_AFTER));
    report_error();
  endtask

  local task measure(output int unsigned length);
    length = 0;
    while (p_sequencer.rdi_sequencer.link.status === StatusLinkError) begin
      wait_clocks(1);
      length++;
    end
  endtask

  local task write(link_register register, word_t data);
    access(1, register.get_address(), data);
  endtask

  local task look();
    word_t word;
    access(0, model.uncorrectable_status.get_address(), word);
  endtask

  local task report_error();
    layer_report_sequence report =
        layer_report_sequence::type_id::create("report");
    report.reported_error = LayerReportedErrorNonfatal;
    report.start(p_sequencer.rdi_sequencer, this);
  endtask
endclass

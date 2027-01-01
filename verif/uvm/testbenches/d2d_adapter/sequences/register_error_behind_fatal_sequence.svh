// Correctable error occurs while pl_trainerror is high for a fatal one, or is
// about to rise for it. Software has cleared the status of the fatal one by
// then, so only the pin still shows it
class register_error_behind_fatal_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 12;

  // LinkError lasts longer than the time in which the checker accepts the fatal
  // error as a cause
  localparam int unsigned RESIDENCY_CLOCKS = 3000;

  // PHY needs this long to enter LinkError, so software is faster
  localparam int unsigned SLOW_CLOCKS = 450;
  localparam int unsigned USUAL_CLOCKS = 40;

  // Checker can't distinguish a clear from an error in the same clocks
  localparam int unsigned CLOCKS_TO_CLEAR = 120;
  localparam int unsigned GAP_LEAST = 20;
  localparam int unsigned GAP_MOST = 120;

  // Longer than the checker waits for a pin
  localparam realtime ERROR_TIME = 1us;

  `uvm_object_utils(register_error_behind_fatal_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual_residency = phy.linkerror_residency;
    settle();
    write(model.uncorrectable_severity, ALL_ERRORS);
    write(model.uncorrectable_mask, ALL_ERRORS & ~(1 << NONFATAL_MESSAGE));
    repeat (ROUNDS) begin
      write(model.correctable_mask, $urandom_range(1) ? ALL_ERRORS : 0);
      clear_status();
      #ERROR_TIME;
      phy.linkerror_residency = RESIDENCY_CLOCKS;
      if ($urandom_range(1)) report_with_pin_up();
      else report_before_rise(phy);
      #ERROR_TIME;
      look();
      phy.linkerror_residency = usual_residency;
      settle();
    end
  endtask

  local task report_with_pin_up();
    report(LayerReportedErrorNonfatal);
    wait (p_sequencer.rdi_sequencer.link.status === StatusLinkError);
    wait_clocks(CLOCKS_TO_CLEAR);
    clear_status();
    #ERROR_TIME;
    report(LayerReportedErrorCorrectable);
  endtask

  local task report_before_rise(layer_config phy);
    phy.transition_delay.set_range(SLOW_CLOCKS, SLOW_CLOCKS);
    report(LayerReportedErrorNonfatal);
    clear_status();
    wait_clocks($urandom_range(GAP_MOST, GAP_LEAST));
    report(LayerReportedErrorCorrectable);
    wait (p_sequencer.rdi_sequencer.link.status === StatusLinkError);
    phy.transition_delay.set_range(0, USUAL_CLOCKS);
  endtask

  local task clear_status();
    write(model.uncorrectable_status, ALL_ERRORS);
    write(model.correctable_status, ALL_ERRORS);
  endtask

  local task write(link_register register, word_t data);
    access(1, register.get_address(), data);
  endtask

  local task look();
    word_t word;
    access(0, model.uncorrectable_status.get_address(), word);
    access(0, model.correctable_status.get_address(), word);
  endtask

  local task report(layer_reported_error_e error);
    layer_report_sequence item = layer_report_sequence::type_id::create("item");
    item.reported_error = error;
    item.start(p_sequencer.rdi_sequencer, this);
  endtask
endclass

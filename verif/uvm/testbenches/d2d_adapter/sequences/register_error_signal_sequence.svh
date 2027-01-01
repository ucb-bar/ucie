// Software masks some errors and sets others to fatal, then one error occurs,
// with a link or without. Some of these settings change with the error still
// logged
class register_error_signal_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned WITHOUT_LINK_PERCENT = 25;
  localparam int unsigned LATE_CHANGE_PERCENT = 40;

  // Error lasts longer than software takes to clear the status bit
  localparam int unsigned OUTLASTS_PERCENT = 50;
  localparam int unsigned LONG_PULSE_CLOCKS = 1500;
  localparam realtime CLEARED_AFTER = 300ns;

  // Another error follows directly, and may occur before the PHY has entered
  // LinkError
  localparam int unsigned SECOND_PERCENT = 35;
  localparam int unsigned SECOND_CLOCKS = 40;
  localparam int unsigned SLOW_PERCENT = 30;
  localparam int unsigned SLOW_CLOCKS = 700;
  localparam int unsigned USUAL_CLOCKS = 40;

  // Longer than the checker waits for a pin
  localparam realtime ERROR_TIME = 1us;

  typedef enum int {
    ErrorPhyCorrectable, ErrorPhyNonfatal, ErrorPhyFatal, ErrorPhyLinkError, ErrorPhyRetrain,
    ErrorMessageCorrectable, ErrorMessageNonfatal, ErrorMessageFatal
  } error_e;

  `uvm_object_utils(register_error_signal_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      error_e error;
      bit has_link = !happens(WITHOUT_LINK_PERCENT);
      if (!has_link) take_link_down();
      clear_all();
      choose_escalation();
      #ERROR_TIME;

      // Without a link only the PHY can report an error
      if (!std::randomize(error) with {
            !has_link -> error inside {ErrorPhyCorrectable, ErrorPhyNonfatal,
                                       ErrorPhyFatal};
            error dist {ErrorMessageNonfatal := 2, ErrorMessageFatal := 3,
                        [ErrorPhyCorrectable:ErrorMessageCorrectable] := 1};
          }) `uvm_fatal("randomize", "error")
      `uvm_info("raises", $sformatf("%s, link 0b%0b", error.name(), has_link),
                UVM_LOW)
      if (has_link && happens(SECOND_PERCENT)) raise_two(error);
      else if (error inside {ErrorPhyCorrectable, ErrorPhyNonfatal} &&
          happens(OUTLASTS_PERCENT)) clear_in_pulse(error);
      else if (error inside {ErrorPhyFatal, ErrorPhyLinkError} &&
               happens(OUTLASTS_PERCENT)) clear_in_link_error(error);
      else raise(error);
      #ERROR_TIME;
      look();
      if (happens(LATE_CHANGE_PERCENT)) begin
        choose_escalation();
        #ERROR_TIME;
        look();
      end

      // Fatal error that stays enabled may keep the link down
      mask_all_errors();
      clear_all();
      settle();
    end
  endtask

  local task raise_two(error_e error);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    error_e second;
    bit is_slow = happens(SLOW_PERCENT);
    if (!std::randomize(second) with {
          second inside {ErrorMessageCorrectable, ErrorMessageNonfatal, ErrorMessageFatal};
          second != error;
        }) `uvm_fatal("randomize", "second error")
    `uvm_info("raises", $sformatf("%s behind it, slow PHY 0b%0b", second.name(),
                                  is_slow), UVM_LOW)
    if (is_slow) phy.transition_delay.set_range(SLOW_CLOCKS, SLOW_CLOCKS);
    fork
      raise(error);
      begin
        wait_clocks($urandom_range(SECOND_CLOCKS));
        raise(second);
      end
    join
    if (is_slow) wait_clocks(SLOW_CLOCKS);
    phy.transition_delay.set_range(0, USUAL_CLOCKS);
  endtask

  local task clear_in_pulse(error_e error);
    p_sequencer.rdi_sequencer.cfg.error_pulse_least = LONG_PULSE_CLOCKS;
    raise(error);
    p_sequencer.rdi_sequencer.cfg.error_pulse_least = 1;
    clear_and_look();
  endtask

  // Training error stays high until RDI has left LinkError
  local task clear_in_link_error(error_e error);
    int unsigned usual = p_sequencer.rdi_sequencer.cfg.linkerror_residency;
    p_sequencer.rdi_sequencer.cfg.linkerror_residency = LONG_PULSE_CLOCKS;
    raise(error);
    clear_and_look();
    p_sequencer.rdi_sequencer.cfg.linkerror_residency = usual;
  endtask

  local task clear_and_look();
    #CLEARED_AFTER;
    look();
    clear_all();
    #CLEARED_AFTER;
    look();
  endtask

  local task write(link_register register, word_t data);
    access(1, register.get_address(), data);
  endtask

  local task clear_all();
    write(model.uncorrectable_status, ALL_ERRORS);
    write(model.correctable_status, ALL_ERRORS);
    write(model.link_status, '1);
  endtask

  local task look();
    word_t word;
    access(0, model.uncorrectable_status.get_address(), word);
    access(0, model.correctable_status.get_address(), word);
    access(0, model.link_status.get_address(), word);
  endtask

  local task raise(error_e error);
    case (error)
      ErrorPhyCorrectable:     report_from_phy(LayerReportedErrorCorrectable);
      ErrorPhyNonfatal:        report_from_phy(LayerReportedErrorNonfatal);
      ErrorPhyFatal:           report_from_phy(LayerReportedErrorTraining);
      ErrorPhyLinkError:       command_phy(StatusLinkError);
      ErrorPhyRetrain:         command_phy(StatusRetrain);
      ErrorMessageCorrectable: send(SidebandMsgErrMsgCorrectable);
      ErrorMessageNonfatal:    send(SidebandMsgErrMsgNonFatal);
      default:                 send(SidebandMsgErrMsgFatal);
    endcase
  endtask

  local task report_from_phy(layer_reported_error_e error);
    layer_report_sequence report =
        layer_report_sequence::type_id::create("report");
    report.reported_error = error;
    report.start(p_sequencer.rdi_sequencer, this);
  endtask

  local task send(sideband_msg_e message);
    sideband_message_sequence report =
        sideband_message_sequence::type_id::create("report");
    report.message = message;
    report.start(p_sequencer.remote_sequencer, this);
  endtask
endclass

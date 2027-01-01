// Error occurs again in the clocks around the one in which software clears
// its bit, or an error of another kind occurs there. Later the kind that is
// still missing occurs, which must not replace it
class register_first_fatal_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned CLOCKS_MOST = 10;
  localparam realtime ERROR_TIME = 1us;
  localparam int unsigned RESET_PERCENT = 25;

  typedef enum int {ErrorPhy, ErrorFatalMessage, ErrorNonfatalMessage} error_e;

  `uvm_object_utils(register_first_fatal_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    word_t severity = ALL_ERRORS;
    expect_reset_with("first_fatal_logged");
    settle();
    access(1, model.uncorrectable_severity.get_address(), severity);
    repeat (ROUNDS) begin
      error_e error, other, fresh;
      if (!std::randomize(error, other) with {
            (error == ErrorFatalMessage) != (other == ErrorFatalMessage);
            error dist {ErrorPhy := 3, ErrorFatalMessage := 1,
                        ErrorNonfatalMessage := 1};
          }) `uvm_fatal("randomize", "errors")
      clear_all();
      look();
      raise(error);
      look();
      if (happens(RESET_PERCENT)) begin
        reset_controller("first_fatal_logged");
        look();
        settle();
      end
      fresh = $urandom_range(1) ? error : other;
      fork
        clear_all();
        begin
          wait_clocks($urandom_range(CLOCKS_MOST));
          raise(fresh);
        end
      join
      look();
      raise(fresh == error ? other : error);
      look();
    end
    clear_all();
    settle();
  endtask

  local task clear_all();
    word_t errors = ALL_ERRORS;
    access(1, model.uncorrectable_status.get_address(), errors);
  endtask

  local task look();
    word_t word;
    #ERROR_TIME;
    access(0, model.uncorrectable_status.get_address(), word);
    access(0, model.header_log_2.get_address(), word);
  endtask

  // Non-fatal error of the PHY counts as a message of that kind
  local task raise(error_e error);
    sideband_message_sequence message =
        sideband_message_sequence::type_id::create("message");
    layer_report_sequence report =
        layer_report_sequence::type_id::create("report");
    `uvm_info("raises", error.name(), UVM_LOW)
    if (error == ErrorPhy) begin
      report.reported_error = LayerReportedErrorNonfatal;
      report.start(p_sequencer.rdi_sequencer, this);
      return;
    end
    message.message = error == ErrorFatalMessage ? SidebandMsgErrMsgFatal
                                                  : SidebandMsgErrMsgNonFatal;
    message.start(p_sequencer.remote_sequencer, this);
  endtask
endclass

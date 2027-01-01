// Software changes the severity of an error just as that error occurs. All of
// them are masked, so that the link stays up
class register_severity_race_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned SETTLED_CLOCKS = 150;

  // Clocks between the two, in either order
  localparam int unsigned APART_MOST = 16;

  `uvm_object_utils(register_severity_race_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      word_t before_it = $urandom_range(ALL_ERRORS);
      word_t after_it = ~before_it & ALL_ERRORS;
      word_t every_bit = '1;
      word_t word;
      mask_all_errors();
      access(1, model.uncorrectable_severity.get_address(), before_it);
      access(1, model.uncorrectable_status.get_address(), every_bit);
      access(1, model.link_status.get_address(), every_bit);
      wait_clocks(SETTLED_CLOCKS);
      access(0, model.link_status.get_address(), word);
      fork
        begin
          wait_clocks($urandom_range(APART_MOST));
          raise();
        end
        begin
          wait_clocks($urandom_range(APART_MOST));
          access(1, model.uncorrectable_severity.get_address(), after_it);
        end
      join
      wait_clocks(SETTLED_CLOCKS);
      access(0, model.uncorrectable_status.get_address(), word);
      access(0, model.link_status.get_address(), word);
      access(0, model.header_log_2.get_address(), word);
    end
    settle();
  endtask

  local task raise();
    sideband_message_sequence message =
        sideband_message_sequence::type_id::create("message");
    layer_report_sequence report =
        layer_report_sequence::type_id::create("report");
    message.message = $urandom_range(1) ? SidebandMsgErrMsgFatal : SidebandMsgErrMsgNonFatal;
    report.reported_error = LayerReportedErrorNonfatal;
    if ($urandom_range(2) != 0) message.start(p_sequencer.remote_sequencer, this);
    else report.start(p_sequencer.rdi_sequencer, this);
  endtask
endclass

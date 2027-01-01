// Creates every error that the Adapter can report, alone and close together,
// with the reports enabled or disabled
class protocol_error_sequence extends protocol_base_sequence;
  rand int unsigned rounds;
  constraint a_few_c { rounds inside {[4:10]}; }

  localparam int unsigned REPORTS_MOST = 12;
  localparam int unsigned DISTANCE_MOST = 10;
  localparam int unsigned WORDS_MOST = 12;
  localparam int unsigned BAD_PERCENT = 40;
  localparam int unsigned ALL_ENABLED_PERCENT = 60;
  localparam int unsigned TRAINING_ERROR_PERCENT = 20;

  `uvm_object_utils(protocol_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    set_request(UserRequestActive, 1);
    repeat (rounds) begin
      wait_for_status(StatusActive);
      set_enables(happens(ALL_ENABLED_PERCENT) ? '1
                                               : report_enables_s'($urandom));
      fork
        send_bad_words();
        send_words($urandom_range(WORDS_MOST, 1));
        repeat ($urandom_range(REPORTS_MOST)) show_error();
      join
      if (happens(TRAINING_ERROR_PERCENT)) report_error(LayerReportedErrorTraining);
    end
    settle();
  endtask

  // Legal words between them all have to arrive
  local task send_bad_words();
    layer_seq_item last;
    int unsigned bytes = p_sequencer.fdi_sequencer.cfg.flit_bytes();
    repeat ($urandom_range(WORDS_MOST, 1)) begin
      last = layer_seq_item::type_id::create("last");
      if (!last.randomize() with {operation == LayerOperationSendData;
                                  data.size() == bytes;})
        `uvm_fatal("randomize", "word")
      last.has_error = happens(BAD_PERCENT);
      give(last, 0);
    end
    last.wait_finished();
  endtask

  // Two errors may occur in the same clock or in consecutive clocks
  local task show_error();
    layer_reported_error_e error;
    if (!std::randomize(error) with {
          error dist {LayerReportedErrorCorrectable := 4, LayerReportedErrorNonfatal := 4,
                      LayerReportedErrorFraming := 1, LayerReportedErrorTraining := 0};})
      `uvm_fatal("randomize", "error")
    #($urandom_range(DISTANCE_MOST) * 1ns);
    report_error(error);
  endtask
endclass

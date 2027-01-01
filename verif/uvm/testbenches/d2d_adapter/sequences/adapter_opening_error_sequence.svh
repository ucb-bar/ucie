// PHY has a framing error in the first clocks of an open receiver, and
// retrains after it. No word is in flight by then
class adapter_opening_error_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;

  // One more than the clocks that the receive clock may take from edge to edge
  localparam int unsigned ANSWERS = 8;

  // Set by the test in which a round has to be the one with the early error
  opening_error_driver driver;
  local int unsigned rounds_played;

  `uvm_object_utils(adapter_opening_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) play_round("");
    finish_scene("error_while_opening");
    command_phy(StatusRetrain);
    settle();
  endtask

  // With a slow receive clock few openings have an edge before the Adapter
  // samples them, so none of those may be used for another case
  protected virtual task play_round(string scene);
    state_status_e reached;
    if (scene != "") driver.aims_at_opening = 1;
    if (driver != null) vary_answer();
    command_phy(StatusRetrain);
    fork
      request_state(RequestActive, reached);
      begin
        // Receiver may still be open from before the Retrain
        wait (p_sequencer.fdi_sequencer.link.status != StatusActive);
        p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
        report_error();
      end
    join
    #QUIET_TIME;
  endtask

  // The Adapter requests the receiver a fixed time after an edge of a slow
  // receive clock. With the same answer in each round the next edge would
  // always be too late, or always in time
  local function void vary_answer();
    int unsigned clocks = opening_error_driver::ANSWER_CLOCKS +
                          rounds_played % ANSWERS;
    driver.answer_clocks = clocks;
    p_sequencer.fdi_sequencer.cfg.acknowledge_delay.set_range(clocks, clocks);
    rounds_played++;
  endfunction

  local task report_error();
    layer_report_sequence report =
        layer_report_sequence::type_id::create("report");
    report.reported_error = LayerReportedErrorFraming;

    // Right after the change of state the PHY is still busy with it
    do begin
      #1ns;
      report.start(p_sequencer.rdi_sequencer, this);
    end while (report.was_dropped);
  endtask
endclass

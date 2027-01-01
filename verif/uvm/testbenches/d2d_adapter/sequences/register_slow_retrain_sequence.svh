// PHY has returned from a Retrain, and the Protocol Layer is slow to open
// its receiver, so that FDI follows late. Software reads Link Status
// continuously, which must not show the Retrain as complete before FDI has
// returned
class register_slow_retrain_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 6;

  // Reads with only FDI in Retrain, each long enough after the last change
  localparam int unsigned READS_MOST = 4;
  localparam int unsigned SETTLED_CLOCKS = 40;

  // Set by the test
  sideband_link_checker link_checker;

  `uvm_object_utils(register_slow_retrain_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("read_before_fdi_is_back");
    repeat (ROUNDS) begin
      settle();
      look();
      retrain_slowly();
      settle();
      look();
    end
  endtask

  local task retrain_slowly();
    layer_config above = p_sequencer.fdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    above.keeps_receiver_shut = 1;
    command_phy(StatusRetrain);
    rdi.wait_for_status(StatusRetrain);
    while (rdi.status == StatusRetrain) look();
    repeat ($urandom_range(READS_MOST, 1)) begin
      wait_clocks(SETTLED_CLOCKS);
      look();
      if (fdi.status == StatusRetrain && rdi.status == StatusActive)
        situation_log::note("read_before_fdi_is_back");
    end
    above.keeps_receiver_shut = 0;

    // Our answer for Active waited for the Protocol Layer, which has no limit
    link_checker.restart_response_times();

    // Until FDI has returned, and once right after that
    while (fdi.status == StatusRetrain) look();
    look();
  endtask

  local task look();
    word_t data;
    access(0, model.link_status.get_address(), data);
  endtask
endclass

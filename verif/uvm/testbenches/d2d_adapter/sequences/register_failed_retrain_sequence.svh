// Retrain fails. The training of the PHY ends before RDI leaves Retrain for
// LinkError, and software that reads Link Status in between must not get the
// end of a good Retrain. Once RDI and FDI have left Retrain, it has ended
class register_failed_retrain_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 8;
  localparam int unsigned STEP_MOST = 40;

  // Read is judged once nothing has changed for as long as the design may
  // take to react
  localparam int unsigned SETTLED_CLOCKS = 110;

  local virtual training_state_if training_state_vif;

  `uvm_object_utils(register_failed_retrain_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (!uvm_config_db #(virtual training_state_if)::get(
            null, "", "training_states", training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
    situation_log::expect_one("read_in_failure_with_rdi_in_retrain");
    situation_log::expect_one("read_behind_failed_retrain");
    repeat (ROUNDS) begin
      settle();
      look();
      fail_retrain();
    end
    settle();
    look();
  endtask

  local task fail_retrain();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    phy.holds_training = 1;
    command_phy(StatusRetrain);
    rdi.wait_for_status(StatusRetrain);
    wait (training_state_vif.state inside {MainStatePhyRetrain, MainStateMbTrain});
    wait_clocks(SETTLED_CLOCKS + $urandom_range(STEP_MOST));
    training_state_vif.fail_and_stay();

    // At once, and again after some clocks without a change
    look();
    wait_clocks($urandom_range(STEP_MOST));
    look();
    command_phy(StatusLinkError);
    rdi.wait_for_status(StatusLinkError);
    training_state_vif.end_failure();
    phy.holds_training = 0;
    wait (fdi.status !== StatusRetrain);
    wait_clocks(SETTLED_CLOCKS);
    look();
    if (is_link_down(rdi.status) && is_link_down(fdi.status) &&
        training_state_vif.state inside {MainStateTrainError, MainStateReset})
      situation_log::note("read_behind_failed_retrain");
  endtask

  local task look();
    word_t data;
    access(0, model.link_status.get_address(), data);
  endtask
endclass

// Software reads Link Status while the PHY stays in one state of the training.
// The usual training leaves these states sooner than the checker can judge
class register_training_read_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned STAY_CLOCKS = 200;
  localparam int unsigned READS = 3;

  local virtual training_state_if training_state_vif;

  `uvm_object_utils(register_training_read_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (!uvm_config_db #(virtual training_state_if)::get(
            null, "", "training_states", training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
    repeat (ROUNDS) begin
      settle();
      read_in_training(MainStateSbInit);
      read_in_training(MainStateMbInit);
      read_in_retrain();
    end
  endtask

  local task read_in_training(main_state_e state);
    take_link_down();
    hold(state);
    fork
      settle();
      read_and_release();
    join
  endtask

  local task read_in_retrain();
    hold(MainStatePhyRetrain);
    fork
      command_phy(StatusRetrain);
      read_and_release();
    join
    settle();
  endtask

  local task hold(main_state_e state);
    training_state_vif.held_state = state;
    training_state_vif.holds_state = 1;
    p_sequencer.rdi_sequencer.cfg.holds_training = 1;
  endtask

  local task read_and_release();
    word_t data;
    wait (training_state_vif.state == training_state_vif.held_state);
    wait_clocks(STAY_CLOCKS);
    repeat (READS) access(0, model.link_status.get_address(), data);
    training_state_vif.holds_state = 0;
    p_sequencer.rdi_sequencer.cfg.holds_training = 0;
  endtask
endclass

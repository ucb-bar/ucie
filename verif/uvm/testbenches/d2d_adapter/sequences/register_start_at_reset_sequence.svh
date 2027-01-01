// Software requests a repair in the clocks around a reset of the controller
// that ends the earlier attempt
class register_start_at_reset_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 30;

  // For the first request to show, and from the second one to the reset
  localparam int unsigned SHOWN_CLOCKS = 20;
  localparam int unsigned AROUND_MOST = 16;

  virtual training_state_if training_state_vif;

  `uvm_object_utils(register_start_at_reset_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    expect_reset_with("repair_tried");
    repeat (ROUNDS) begin
      settle();
      start_repair();
      p_sequencer.rdi_sequencer.cfg.holds_training = 1;
      command_phy(StatusRetrain);
      wait (training_state_vif.state == MainStatePhyRetrain);
      wait_clocks(SHOWN_CLOCKS);
      fork
        start_repair();
        begin
          wait_clocks($urandom_range(AROUND_MOST));
          reset_controller("repair_tried");
        end
      join
      p_sequencer.rdi_sequencer.cfg.holds_training = 0;
    end
    settle();
  endtask

  local task start_repair();
    word_t data = 1 << LINK_TEST_START | $urandom() & LINK_TEST_FIELDS;
    access(1, model.link_test_control.get_address(), data);
  endtask
endclass

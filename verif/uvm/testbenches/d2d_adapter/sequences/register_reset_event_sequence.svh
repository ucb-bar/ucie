// Software resets the controller while the link is up. That ends the link, so
// the bit of a change has to be set, and its interrupt is raised if it is
// enabled. A second reset occurs with the link down and changes nothing
class register_reset_event_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 8;
  localparam int unsigned RESET_CLOCKS_LEAST = 4;
  localparam int unsigned RESET_CLOCKS_MOST = 20;

  // Longer than the checkers wait before they judge a bit
  localparam int unsigned SHOW_CLOCKS = 120;
  localparam int unsigned ENABLED_PERCENT = 70;
  localparam bit [31:0] REASONS = 'h3E_0000;

  `uvm_object_utils(register_reset_event_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      choose_enable();
      clear_reasons();
      look();
      reset_controller();
      look();
      if ($urandom_range(1)) begin
        clear_reasons();
        reset_controller();
        look();
      end
    end
    settle();
  endtask

  local task choose_enable();
    word_t data = $urandom();
    data[0] = happens(ENABLED_PERCENT);
    access(1, model.notification_control.get_address(), data);
  endtask

  local task clear_reasons();
    word_t data = REASONS;
    access(1, model.link_status.get_address(), data);
    wait_clocks(SHOW_CLOCKS);
  endtask

  local task reset_controller();
    clock_reset_vif.apply_controller_reset(
        $urandom_range(RESET_CLOCKS_MOST, RESET_CLOCKS_LEAST));
    wait_clocks(SHOW_CLOCKS);
  endtask

  // Checkers compare the bits with the link, and the interrupt with both
  local task look();
    word_t data;
    access(0, model.notification_control.get_address(), data);
    access(0, model.link_status.get_address(), data);
  endtask
endclass

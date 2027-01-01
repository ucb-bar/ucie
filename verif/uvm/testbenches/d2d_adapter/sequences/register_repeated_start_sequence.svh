// Software writes Start repeatedly while the PHY retrains, fails or is reset.
// So one write occurs around each end of an attempt, and one around its start
class register_repeated_start_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 30;
  localparam int unsigned PAUSE_MOST = 3;
  localparam int unsigned LEAD_MOST = 20;
  localparam int unsigned RETRAIN_MOST = 80;

  local bit is_over;

  `uvm_object_utils(register_repeated_start_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      is_over = 0;
      fork
        while (!is_over) ask_again();
        begin
          wait_clocks($urandom_range(LEAD_MOST));
          disturb();
          settle();
          is_over = 1;
        end
      join
      look();
    end
    settle();
  endtask

  local task disturb();
    command_phy(StatusRetrain);
    wait_clocks($urandom_range(RETRAIN_MOST));
    randcase
      2: ;
      1: take_link_down();
      1: raise_link_error();
      1: command_phy(StatusLinkReset);
      1: command_phy(StatusDisabled);
      2: reset_controller("repair_tried");
    endcase
  endtask

  local task ask_again();
    word_t data = 1 << LINK_TEST_START | $urandom() & LINK_TEST_FIELDS;
    access(1, model.link_test_control.get_address(), data);
    wait_clocks($urandom_range(PAUSE_MOST));
  endtask

  local task look();
    word_t data;
    access(0, model.link_test_status.get_address(), data);
    access(0, model.link_test_control.get_address(), data);
  endtask
endclass

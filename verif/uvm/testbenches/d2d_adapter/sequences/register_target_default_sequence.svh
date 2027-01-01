// Firmware sets the capability of the die before the first write to the target
// of the link, and again after one by software. Writes to the other bytes of
// Link Control don't choose a target, but one half of the speed does
class register_target_default_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned CHANGES = 5;
  localparam bit [BYTES-1:0] LOWEST_BYTE = 1;
  localparam bit [BYTES-1:0] SECOND_BYTE = 2;
  localparam bit [BYTES-1:0] UPPER_BYTES = '1 << 2;
  localparam bit [2:0] WIDTHS[] = '{0, 1, 2, 3, 4, 7};

  // Set by the test. This driver writes its settings only when it is permitted
  // to
  software_register_driver software;

  `uvm_object_utils(register_target_default_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    software.holds_settings = 1;
    phy.holds_training = 1;
    for (int unsigned round = 0; round < ROUNDS; round++) begin
      if (round != 0) clock_reset_vif.apply_reset();
      p_sequencer.rdi_sequencer.link.wait_for_reset_exit();
      change_capability();
      write_control(UPPER_BYTES);
      change_capability();

      // This byte holds the whole width and half of the speed
      write_control(LOWEST_BYTE);
      change_capability();
      write_control('1);
      change_capability();
      write_control(SECOND_BYTE);
      read_control();
    end
    software.holds_settings = 0;
    phy.holds_training = 0;
    settle();
  endtask

  local task change_capability();
    read_control();
    repeat (CHANGES) begin
      word_t data;
      link_capability_s capability;
      access(0, model.link_capability.get_address(), data);
      capability = data;
      capability.max_speed = 4'($urandom_range(32'(SPEED_32)));
      capability.max_width = WIDTHS[$urandom_range(WIDTHS.size() - 1)];
      data = capability;
      access(1, model.link_capability.get_address(), data);
      access(0, model.link_capability.get_address(), data);
      read_control();
    end
  endtask

  local task read_control();
    word_t data;
    access(0, model.link_control.get_address(), data);
  endtask

  local task write_control(bit [BYTES-1:0] enables);
    word_t data;
    link_control_s control;
    access(0, model.link_control.get_address(), data);
    control = data;
    control.target_speed = 4'($urandom_range(32'(FASTEST_SPEED)));
    control.target_width = 4'($urandom_range(6, 1));
    control.start_training = 0;
    control.retrain = 0;
    data = control;
    access(1, model.link_control.get_address(), data, enables);
  endtask
endclass

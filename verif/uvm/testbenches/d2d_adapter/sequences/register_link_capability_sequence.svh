// Every side writes the capability of the die, in short and long accesses, and
// only this die may change it. The rate and the clock that the PHY receives
// have to follow
class register_link_capability_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 2;
  localparam int unsigned WRITES = 16;
  localparam int unsigned WHOLE_PERCENT = 60;
  localparam int unsigned NEW_SPEED_PERCENT = 50;
  localparam int unsigned HALF_WIDTH_PERCENT = 50;
  localparam int unsigned RESET_CLOCKS_LEAST = 4;
  localparam int unsigned RESET_CLOCKS_MOST = 20;

  `uvm_object_utils(register_link_capability_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      p_sequencer.rdi_sequencer.link.wait_for_reset_exit();
      read_all();
      settle();
      ask_for_quadrature_clock();
      repeat (WRITES) begin
        write_any();
        if (happens(NEW_SPEED_PERCENT)) choose_speed();
        read_all();
      end
      write_fitting_value();
      read_all();
      read_over(p_sequencer.remote_sequencer);
      read_over(p_sequencer.software_sequencer);
      clock_reset_vif.apply_controller_reset(
          $urandom_range(RESET_CLOCKS_MOST, RESET_CLOCKS_LEAST));
    end
    p_sequencer.rdi_sequencer.link.wait_for_reset_exit();
    read_all();
    settle();
    read_over(p_sequencer.remote_sequencer);
  endtask

  // Then its request only depends on the rate
  local task ask_for_quadrature_clock();
    word_t data = 1 << CLOCK_PHASE_LSB;
    access(1, PART_CAPABILITY, data);
    data = 1 << CLOCK_PHASE_SELECT;
    access(1, model.phy_control.get_address(), data);
  endtask

  local task write_any();
    bit [BYTES-1:0] enables = happens(WHOLE_PERCENT) ? '1
                                  : $urandom_range((1 << BYTES) - 1, 1);
    word_t data = $urandom();
    randcase
      1: access(1, model.link_capability.get_address(), data, enables);
      2: write_over(p_sequencer.remote_sequencer, model.link_capability, enables,
                    $urandom_range(1));
      2: write_over(p_sequencer.software_sequencer, model.link_capability, enables,
                    $urandom_range(1));
    endcase
  endtask

  // Random writes may all hold a speed or a width that this die drops
  local task write_fitting_value();
    byte_write_sequence item = byte_write_sequence::type_id::create("item");
    word_t data;
    link_capability_s capability;
    access(0, model.link_capability.get_address(), data);
    capability = data;
    capability.max_speed =
        4'((capability.max_speed + $urandom_range(32'(SPEED_32), 1)) %
           (SPEED_32 + 1));
    capability.max_width =
        IS_X8_MODULE || happens(HALF_WIDTH_PERCENT) ? MAX_X8 : MAX_X16;
    if (!item.randomize()) `uvm_fatal("randomize", "write of the capability")
    item.model = model;
    item.address = model.link_capability.get_address();
    item.enables = '1;
    item.has_data = 1;
    item.data = capability;
    item.start(p_sequencer.software_sequencer, this);
  endtask

  // Link continues unchanged
  local task choose_speed();
    word_t data;
    link_control_s control;
    access(0, model.link_control.get_address(), data);
    control = data;
    control.target_speed = $urandom();
    control.start_training = 0;
    control.retrain = 0;
    data = control;
    access(1, model.link_control.get_address(), data);
  endtask

  // Checker compares each read
  local task read_all();
    link_register registers[$] = '{model.link_capability, model.link_control,
                                   model.phy_capability, model.phy_control};
    registers.shuffle();
    foreach (registers[i]) begin
      word_t data;
      access(0, registers[i].get_address(), data);
    end
  endtask

  local task read_over(sideband_sequencer side);
    register_read_sequence reads =
        register_read_sequence::type_id::create("reads");
    reads.model = model;
    reads.targets = '{model.link_capability, model.link_control};
    reads.start(side, this);
  endtask
endclass

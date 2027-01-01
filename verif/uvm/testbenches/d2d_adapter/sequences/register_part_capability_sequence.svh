// Software describes the PHY in the vendor's own register, and the remote tries
// the same. The capability of the PHY has to follow. A reset of the link keeps
// all of it and a domain reset doesn't
class register_part_capability_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 2;
  localparam int unsigned WRITES_AFTER = 4;
  localparam int unsigned DESCRIPTIONS = 3;
  localparam int unsigned RESET_CLOCKS_LEAST = 4;
  localparam int unsigned RESET_CLOCKS_MOST = 20;

  `uvm_object_utils(register_part_capability_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      p_sequencer.rdi_sequencer.link.wait_for_reset_exit();
      read_all();
      settle();
      describe_around_control();
      write_all_bytes();
      act_as_software(AdapterRegisterOperationLinkReset);
      read_all();
      describe_around_control();
      settle();
      repeat (WRITES_AFTER) write_any();
      clock_reset_vif.apply_controller_reset(
          $urandom_range(RESET_CLOCKS_MOST, RESET_CLOCKS_LEAST));
      read_all();
      settle();
      read_from_everywhere();
      write_any();
      clock_reset_vif.apply_reset();
    end
    p_sequencer.rdi_sequencer.link.wait_for_reset_exit();
    read_all();
    settle();
    read_from_everywhere();
  endtask

  // Two bits of PHY Control follow the capability of the part, one of them
  // until software writes it. Firmware describes the part before and after that
  local task describe_around_control();
    describe_part();
    write_control($urandom_range((1 << BYTES) - 1) & ~1);
    describe_part();
    write_control($urandom_range((1 << BYTES) - 1) | 1);
    describe_part();
  endtask

  local task describe_part();
    repeat (DESCRIPTIONS) begin
      word_t data = $urandom();
      access(1, PART_CAPABILITY, data);
      read_all();
    end
  endtask

  local task write_control(bit [BYTES-1:0] enables);
    word_t data = $urandom();
    access(1, model.phy_control.get_address(), data, enables);
    read_all();
  endtask

  // Each side writes with each set of bytes
  local task write_all_bytes();
    int unsigned enables[$];
    for (int unsigned i = 1; i < 1 << BYTES; i++) enables.push_back(i);
    enables.shuffle();
    foreach (enables[i]) begin
      write_part(enables[i]);
      write_over(p_sequencer.remote_sequencer, model.phy_capability, enables[i]);
      read_all();
    end
  endtask

  local task write_any();
    write_part($urandom_range((1 << BYTES) - 1, 1));
    read_all();
  endtask

  local task write_part(int unsigned enables);
    link_register part = model.find(PART_CAPABILITY);
    word_t data = $urandom();
    access(1, PART_CAPABILITY, data, enables);
    read_all();
    write_over(p_sequencer.remote_sequencer, part, enables, $urandom_range(1));
    read_all();
    write_over(p_sequencer.software_sequencer, part, enables, $urandom_range(1));
    data = $urandom();
    access(1, model.phy_control.get_address(), data);
    data = $urandom();
    access(1, model.phy_capability.get_address(), data, enables);
  endtask

  // Checker compares each read
  local task read_all();
    link_register registers[$] = '{model.phy_capability, model.phy_control,
                                   model.link_capability,
                                   model.find(PART_CAPABILITY)};
    registers.shuffle();
    foreach (registers[i]) begin
      word_t data;
      access(0, registers[i].get_address(), data);
    end
  endtask

  local task read_from_everywhere();
    read_over(p_sequencer.remote_sequencer);
    read_over(p_sequencer.software_sequencer);
  endtask

  local task read_over(sideband_sequencer side);
    register_read_sequence reads =
        register_read_sequence::type_id::create("reads");
    reads.model = model;
    reads.targets = '{model.phy_capability, model.phy_control,
                      model.find(PART_CAPABILITY)};
    reads.start(side, this);
  endtask
endclass

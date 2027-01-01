// Reads every register after a domain reset and before the first write to any
// of them, first over the bus and then from the remote. The second time the
// reset has to undo the writes of software
class register_reset_value_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 2;
  localparam int unsigned REMOTE_ACCESSES = 150;

  // Set by the test. This driver writes its settings only when it is permitted
  // to
  software_register_driver software;

  `uvm_object_utils(register_reset_value_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_link_status link = p_sequencer.rdi_sequencer.link;
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    for (int unsigned round = 0; round < ROUNDS; round++) begin
      software.holds_settings = 1;
      phy.holds_training = 1;
      if (round != 0) reset_after_write();
      link.wait_for_reset_exit();
      read_all();
      link.wait_for_training();
      read_defaults_from_remote();
      software.holds_settings = 0;
      phy.holds_training = 0;
      settle();
      access_from_remote(REMOTE_ACCESSES, 1);
      read_all();
      settle();
    end
  endtask

  // Bits that start an action keep their value, so that nothing else
  // disturbs the link in the clocks before the reset
  local task reset_after_write();
    link_control_s wanted = $urandom;
    word_t word;
    wanted.start_training = 0;
    wanted.retrain = 0;
    wanted.raw_format_enable = 1;
    word = wanted;
    access(1, model.link_control.get_address(), word);
    clock_reset_vif.apply_reset();
  endtask

  local task read_defaults_from_remote();
    link_default_sequence reads =
        link_default_sequence::type_id::create("reads");
    reads.model = model;
    reads.start(p_sequencer.remote_sequencer, this);
  endtask

  local task read_all();
    uvm_reg registers[$];
    model.get_registers(registers);
    registers.shuffle();
    foreach (registers[i]) begin
      word_t data;
      access(0, registers[i].get_address(), data);
    end
  endtask
endclass

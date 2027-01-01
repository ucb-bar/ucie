// All four neighbors of the Adapter change the state at random, with words in
// both directions. The Protocol Layer uses registers in all of these states
class adapter_random_sequence extends adapter_base_sequence;
  localparam int unsigned PROTOCOL_SLEEP_MOST = 1000;
  localparam int unsigned STATE_SLEEP_MOST = 8000;
  localparam int unsigned ACCESS_SLEEP_MOST = 300;
  localparam int unsigned BROKEN_PERCENT = 20;

  // Off where a write could change the behavior of the design
  bit may_write;

  local bit is_finished;

  `uvm_object_utils(adapter_random_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    fdi_random_protocol_sequence protocol =
        fdi_random_protocol_sequence::type_id::create("protocol");
    rdi_random_phy_sequence phy =
        rdi_random_phy_sequence::type_id::create("phy");
    remote_adapter_sequence remote =
        remote_adapter_sequence::type_id::create("remote");
    adapter_register_sequence registers =
        adapter_register_sequence::type_id::create("registers");
    if (!protocol.randomize()) `uvm_fatal("randomize", "protocol")
    protocol.has_config = 0;
    protocol.has_power_management = 0;
    protocol.sleep_most = PROTOCOL_SLEEP_MOST;
    phy.has_config = 0;
    phy.state_sleep_most = STATE_SLEEP_MOST;
    remote.partner = p_sequencer.partner;
    remote.rdi = p_sequencer.rdi_sequencer.link;
    registers.link = p_sequencer.fdi_sequencer.link;
    is_finished = 0;
    fork
      while (!is_finished) use_registers();
      phy.start(p_sequencer.rdi_sequencer, this);
      remote.start(p_sequencer.remote_sequencer, this);
      registers.start(p_sequencer.register_sequencer, this);
      begin
        protocol.start(p_sequencer.fdi_sequencer, this);
        phy.stop();
        remote.stop();
        registers.stop();
        is_finished = 1;
      end
    join
    settle();
  endtask

  local task use_registers();
    sideband_register_sequence traffic =
        sideband_register_sequence::type_id::create("traffic");
    #($urandom_range(ACCESS_SLEEP_MOST) * 1ns);

    // Request that is sent during a reset is lost and gets no answer
    p_sequencer.fdi_sequencer.link.wait_for_reset_exit();
    if (!traffic.randomize()) `uvm_fatal("randomize", "register accesses")
    traffic.only_reads = !may_write;
    traffic.only_near_offsets = $urandom_range(1);
    if (p_sequencer.software_sequencer.cfg.error_injection_enabled)
      traffic.broken_percent = BROKEN_PERCENT;
    traffic.start(p_sequencer.software_sequencer, this);
  endtask
endclass

// Register requests can't leave for lack of a credit or a clock, and software
// resets the link while they wait. The accesses after them work as usual
class register_held_access_sequence extends register_base_sequence;
  // PHY withholds the credits of the bus, the remote those of its registers
  typedef enum int {HolderPhy, HolderRemote, HolderPhyAndRemote} holder_e;

  localparam int unsigned ROUNDS = 5;
  localparam int unsigned EARLY_PERCENT = 40;
  localparam int unsigned RESET_PERCENT = 70;
  localparam int unsigned HELD_MOST = 4;
  localparam int unsigned ACCESSES_AFTER = 2;

  // "The Adapter credit counters for register access request are initialized to
  // 4"
  localparam int unsigned REMOTE_CREDITS = 4;

  localparam int unsigned CLOCKS_LONGER = 40;

  `uvm_object_utils(register_held_access_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (p_sequencer.rdi_sequencer.cfg.withholds_wake) hold_in_reset();
    for (int i = 0; i < ROUNDS && !mailbox_is_stuck; i++) begin
      holder_e holder;
      if (!std::randomize(holder)) `uvm_fatal("randomize", "holder")
      `uvm_info("holder", holder.name(), UVM_HIGH)
      settle();
      use_up_credits(holder);
      hold_accesses();
      if ($urandom_range(1)) settle();
      repeat (ACCESSES_AFTER) use_mailbox(1);
    end
    settle();
  endtask

  // Only the first link after a reset has to wake the PHY
  local task hold_in_reset();
    `uvm_info("holder", "HolderWake", UVM_HIGH)
    fork
      settle();
      hold_accesses();
    join
    repeat (ACCESSES_AFTER) use_mailbox(1);
  endtask

  // First one may wait elsewhere in the Adapter than those behind it
  local task hold_accesses();
    int unsigned count = $urandom_range(HELD_MOST, 1);
    for (int unsigned left = count; left > 0; left--) hold_access(left == 1);
  endtask

  // Access uses one credit of each kind
  local task use_up_credits(holder_e holder);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned kept = holder == HolderPhyAndRemote ? REMOTE_CREDITS : 0;
    if (holder != HolderRemote) begin
      phy.withholds_credits = 1;
      while (!mailbox_is_stuck &&
             p_sequencer.rdi_sequencer.link.credits_owed + kept <
             phy.lower_config_credits) use_mailbox(1);
    end
    if (holder == HolderPhy) return;
    p_sequencer.remote_sequencer.cfg.withholds_credits = 1;
    repeat (REMOTE_CREDITS) use_mailbox(1);
  endtask

  local task return_credits();
    p_sequencer.rdi_sequencer.cfg.withholds_credits = 0;
    p_sequencer.rdi_sequencer.cfg.withholds_wake = 0;
    p_sequencer.remote_sequencer.cfg.withholds_credits = 0;
  endtask

  // Software may trigger the next access before the time of the last one ends
  local task hold_access(bit is_last);
    bit is_long = is_last || $urandom_range(1);
    int unsigned clocks = happens(EARLY_PERCENT) ?
        $urandom_range(timeout_cycles - CLOCKS_AROUND) :
        $urandom_range(timeout_cycles + CLOCKS_AROUND,
                       timeout_cycles - CLOCKS_AROUND);
    fork
      use_mailbox(1);
      begin
        @triggered;
        fork
          if (happens(RESET_PERCENT)) begin
            wait_clocks(clocks);
            act_as_software(AdapterRegisterOperationLinkReset);
          end
          if (is_long)
            wait_clocks(timeout_cycles +
                        $urandom_range(CLOCKS_LONGER, CLOCKS_AROUND));
        join

        // Settings have been restored by now, and the link may use the
        // credits again
        if (is_last) return_credits();
      end
    join
  endtask
endclass

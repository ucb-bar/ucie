// Coverage of the accesses that software requests through the mailbox and of
// their results
class mailbox_coverage extends uvm_subscriber #(mailbox_access);
  typedef enum int {BlockKnown, BlockShadowed, BlockReserved} block_e;

  // Consecutive accesses without success, including this one
  local int unsigned failures;

  uvm_analysis_imp_reset #(mailbox_access, mailbox_coverage) reset_imp;

  `uvm_component_utils(mailbox_coverage)

  covergroup accesses with function sample(mailbox_access access,
                                           block_e target);
    option.per_instance = 1;
    option.comment = "MBX-01 to 05, mailbox index, control and status";
    opcodes: coverpoint access.opcode {
      bins each[] = {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                     SidebandOpcodeConfigurationRead32,
                     SidebandOpcodeConfigurationWrite32, SidebandOpcodeMemoryRead64,
                     SidebandOpcodeMemoryWrite64,
                     SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite64};
    }
    results: coverpoint access.result.status {
      bins each[] = {MailboxStatusAborted, MailboxStatusUnsupported, MailboxStatusSuccess};
    }
    targets: coverpoint target;
    outcome: cross opcodes, results;
  endgroup

  covergroup malformed_accesses with function sample(mailbox_flaw_e flaw);
    option.per_instance = 1;
    option.comment = "opcode, address and reserved fields";
    flaws: coverpoint flaw {ignore_bins none = {MailboxFlawNone};}
  endgroup

  covergroup failure_runs with function sample(int unsigned length);
    option.per_instance = 1;
    option.comment = "ERG-10, threshold of remote access timeouts";
    lengths: coverpoint length {
      bins one = {1};
      bins few = {[2:3]};
      bins many = {[4:$]};
    }
  endgroup

  // Request waits for a credit, and the reset arrives near its timeout
  covergroup resets_in_wait with function sample(int signed clocks_left);
    option.per_instance = 1;
    option.comment = "MBX-02, timeout of 8 ms and the trigger's clear";
    left: coverpoint clocks_left {
      bins well_before = {[21:$]};
      bins close = {[5:20]};
      bins around[] = {[-4:4]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    accesses = new();
    malformed_accesses = new();
    failure_runs = new();
    resets_in_wait = new();
    reset_imp = new("reset_imp", this);
  endfunction

  virtual function void write(mailbox_access t);
    block_e target = BlockReserved;
    if (t.find_flaw() != MailboxFlawNone)
      malformed_accesses.sample(t.find_flaw());
    if (t.is_malformed()) return;
    if (t.is_for_known_block()) target = BlockKnown;
    else if (t.address[23:20] == mailbox_access::SHADOWED_REGISTERS)
      target = BlockShadowed;
    accesses.sample(t, target);
    failures = t.result.status == MailboxStatusSuccess ? 0 : failures + 1;
    if (failures != 0) failure_runs.sample(failures);
  endfunction

  virtual function void write_reset(mailbox_access access);
    resets_in_wait.sample(access.clocks_left);
  endfunction
endclass

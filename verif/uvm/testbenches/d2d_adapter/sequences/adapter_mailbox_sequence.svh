// Software uses the mailbox continuously, while the remote and the Protocol
// Layer may use registers too
class adapter_mailbox_sequence extends adapter_base_sequence;
  rand int unsigned accesses;
  constraint many_accesses_c { accesses inside {[10:40]}; }

  rand bit remote_is_busy;
  rand bit software_is_busy;

  // Set by the test
  bit only_good_requests;

  // For a design with its registers, where a random write would change a
  // register and with it the expected values
  bit only_reads;

  local bit is_finished;

  `uvm_object_utils(adapter_mailbox_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    is_finished = 0;
    fork
      begin
        repeat (accesses) use_mailbox();
        is_finished = 1;
      end
      while (remote_is_busy && !is_finished)
        access_registers(p_sequencer.remote_sequencer);
      while (software_is_busy && !is_finished)
        access_registers(p_sequencer.software_sequencer);
    join
    settle();
  endtask

  // Too many lost accesses take the link down, and it comes up again without a
  // request
  local task use_mailbox();
    mailbox_access access = mailbox_access::type_id::create("access");
    if ($urandom_range(1)) wait (p_sequencer.rdi_sequencer.link.status == StatusActive);
    start_item(access, -1, p_sequencer.mailbox_sequencer);
    if (!access.randomize() with {
          only_good_requests -> flaw == MailboxFlawNone;
        }) `uvm_fatal("randomize", "mailbox access")
    finish_item(access);
  endtask

  local task access_registers(sideband_sequencer side);
    sideband_register_sequence traffic =
        sideband_register_sequence::type_id::create("traffic");
    traffic.only_reads = only_reads;
    if (side == p_sequencer.remote_sequencer)
      wait (is_finished || p_sequencer.rdi_sequencer.link.status == StatusActive);
    if (is_finished) return;
    if (!traffic.randomize()) `uvm_fatal("randomize", "register accesses")
    traffic.start(side, this);
  endtask
endclass

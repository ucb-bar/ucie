// Software reads and writes the registers of the remote through the mailbox,
// one access after the other
class register_mailbox_sequence extends register_base_sequence;
  rand int unsigned accesses;
  constraint many_accesses_c { accesses inside {[10:30]}; }

  rand bit remote_is_busy;

  local bit is_finished;

  localparam int unsigned REMOTE_ACCESSES = 10;

  // Number of times that software reads the trigger after the result, and the
  // pause before each
  localparam int unsigned LOOKS_MOST = 2;
  localparam int unsigned PAUSE_MOST = 50;

  `uvm_object_utils(register_mailbox_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    is_finished = 0;
    fork
      begin
        repeat (accesses) begin
          if ($urandom_range(1))
            wait (p_sequencer.rdi_sequencer.link.status == StatusActive);
          use_mailbox();
          repeat ($urandom_range(LOOKS_MOST)) look_at_trigger();
        end
        is_finished = 1;
      end
      while (remote_is_busy && !is_finished) begin
        wait (is_finished || p_sequencer.rdi_sequencer.link.status == StatusActive);
        if (!is_finished) access_from_remote(REMOTE_ACCESSES, 1);
      end
    join
    settle();
  endtask

  local task look_at_trigger();
    word_t word;
    wait_clocks($urandom_range(PAUSE_MOST));
    access(0, model.mailbox_control.get_address(), word);
  endtask
endclass

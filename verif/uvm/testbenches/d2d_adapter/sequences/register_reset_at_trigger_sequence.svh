// Software triggers the mailbox in one of the clocks around a short link reset
class register_reset_at_trigger_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 40;

  // Reset ends about as long after its start as the trigger takes effect
  // after its write has begun
  localparam int unsigned APART_MOST = 3;

  `uvm_object_utils(register_reset_at_trigger_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      use_mailbox(1, 1);
      wait fork;
      if (mailbox_is_stuck) return;
      settle();
    end
  endtask

  protected virtual task act_before_trigger();
    fork
      reset_link(1);
    join_none
    wait_clocks($urandom_range(APART_MOST));
  endtask
endclass

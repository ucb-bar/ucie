// Remote withholds its credits until accesses have timed out, and returns
// them at some time around the next ones. No access waits for the old requests
// any more, so none of them may leave then
class register_withdrawn_request_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned DEAD_PERCENT = 100;

  // More than the credits of the remote, less than the highest threshold
  localparam int unsigned REQUESTS_AFTER = 6;
  localparam int unsigned PAUSE_MOST = 200;

  `uvm_object_utils(register_withdrawn_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      ask_in_vain();

      // Next link starts with all credits and no timeouts
      take_link_down();
    end
    settle();
  endtask

  local task ask_in_vain();
    sideband_config remote = p_sequencer.remote_sequencer.cfg;
    int unsigned usual_silence = remote.silent_percent;
    spend_credits();

    // One of two remotes is only slow with its credits, and answers late
    if ($urandom_range(1)) remote.silent_percent = DEAD_PERCENT;
    remote.withholds_credits = 1;
    use_mailbox(1, 1);
    wait_clocks($urandom_range(PAUSE_MOST));
    let_go();
    wait_clocks($urandom_range(PAUSE_MOST));
    repeat (REQUESTS_AFTER) use_mailbox(1, 1);
    remote.withholds_credits = 0;
    remote.silent_percent = usual_silence;
  endtask
endclass

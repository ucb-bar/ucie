// Software resets the link while its request waits behind other packets or has
// just left, and starts a second access at once. The Adapter accepts the second
// access once the time of the first request has ended. The remote answers the
// first request after that, and the second access still has to get its own
// answer
class adapter_answer_after_reset_sequence
    extends adapter_canceled_request_sequence;

  // Clocks after the end of the time, and clocks for the second request
  localparam int unsigned LATE_LEAST = 8;
  localparam int unsigned LATE_MOST = 40;
  localparam int unsigned SECOND_LEAST = 20;
  localparam int unsigned SECOND_MOST = 80;

  localparam int unsigned LATEST_RESET = 24;

  // Clocks until the first request has reached the remote
  localparam int unsigned WAY_CLOCKS = 60;

  local bit is_over;

  `uvm_object_utils(adapter_answer_after_reset_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    sideband_config remote = p_sequencer.remote_sequencer.cfg;
    random_delay usual_delay = remote.access_delay;
    int unsigned usual_silence = remote.silent_percent;
    situation_log::expect_one("request_leaves_after_reset");
    situation_log::expect_one("answer_after_reset_in_next_access");
    settle();
    remote.silent_percent = 0;
    remote.access_delay = random_delay::type_id::create("access_delay");
    repeat (ROUNDS) begin
      remote.access_delay.set_range(timeout_cycles + LATE_LEAST,
                                    timeout_cycles + LATE_MOST);
      fork
        if ($urandom_range(1)) ask_adapter();
        begin
          wait_clocks($urandom_range(HEAD_START_MOST));
          ask_twice();
        end
      join
      wait_clocks(CLOCKS_BETWEEN);
    end
    remote.access_delay = usual_delay;
    remote.silent_percent = usual_silence;
    settle();
  endtask

  local task ask_twice();
    is_over = 0;
    fork
      begin
        repeat (2) send_good_access();
        is_over = 1;
      end
      begin
        wait_clocks($urandom_range(LATEST_RESET, 1));
        reset_link(1);
        watch_second_access();
        wait_clocks(WAY_CLOCKS);
        p_sequencer.remote_sequencer.cfg.access_delay.set_range(SECOND_LEAST,
                                                      SECOND_MOST);
      end
    join
  endtask

  // Adapter may finish the first access before it accepts the second one,
  // and each has its full time
  local task watch_second_access();
    realtime patience = 2 * cfg.latest(cfg.access_timeout) + QUIET_TIME;
    fork
      begin
        fork
          wait (is_over);
          #patience;
        join_any
        disable fork;
        if (!is_over)
          `uvm_error("access_kept_open", $sformatf(
              "expected the next access over within %0t of the reset, %s",
              patience, "actual still open"))
      end
    join_none
  endtask
endclass

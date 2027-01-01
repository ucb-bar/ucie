// The Adapter answers the remote, so that the request of software has to wait
// in its queue. The timeout of the access is a few clocks, and software resets
// the link in the meantime. So no access waits for the request any more when
// its time ends
class adapter_canceled_request_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 40;

  // All clocks below are for the widest sideband

  // One for each credit of the remote
  localparam int unsigned OTHERS = 4;

  // First answer leaves within this time, and each takes four clocks
  localparam int unsigned HEAD_START_LEAST = 8;
  localparam int unsigned HEAD_START_MOST = 40;

  // Clocks for the access, and clocks until the reset
  localparam int unsigned SHORTEST = 3;
  localparam int unsigned LONGEST = 12;
  localparam int unsigned RESET_AFTER_MOST = 6;

  localparam int unsigned CLOCKS_BETWEEN = 60;

  // Set by the test
  adapter_register_driver settings;
  adapter_env_config cfg;
  int unsigned timeout_cycles;

  `uvm_object_utils(adapter_canceled_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("request_leaves_after_reset");
    settle();
    repeat (ROUNDS) begin
      bring_back_link();
      choose_time(scale_to_sideband($urandom_range(LONGEST, SHORTEST)));
      fork
        ask_adapter();
        begin
          wait_clocks(scale_to_sideband(
              $urandom_range(HEAD_START_MOST, HEAD_START_LEAST)));
          fork
            send_good_access();
            begin
              wait_clocks(scale_to_sideband(
                  $urandom_range(RESET_AFTER_MOST, 1)));
              reset_link(1);
            end
          join
        end
      join
      wait_clocks(scale_to_sideband(CLOCKS_BETWEEN));
    end
    choose_time(timeout_cycles);
    settle();
  endtask

  // Handshakes of a new link need the usual timeout
  local task bring_back_link();
    if (p_sequencer.fdi_sequencer.link.status == StatusActive) return;
    choose_time(timeout_cycles);
    settle();
  endtask

  local task choose_time(int unsigned clocks);
    cfg.set_timeouts(clocks);
    settings.set_timeout(clocks);
    wait_clocks(CLOCKS_BETWEEN);
  endtask

  // All requests at the same time, so that the answers follow each other
  protected task ask_adapter();
    repeat (OTHERS)
      fork
        begin
          sideband_register_sequence request =
              sideband_register_sequence::type_id::create("request");
          if (!request.randomize() with {accesses == 1;})
            `uvm_fatal("randomize", "register access")
          request.only_reads = 1;
          request.start(p_sequencer.remote_sequencer, this);
        end
      join_none
    wait fork;
  endtask
endclass

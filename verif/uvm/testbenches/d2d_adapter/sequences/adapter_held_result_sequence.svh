// Software resets the link a few clocks after the longest time that an access
// may take, with its request still waiting for a credit. This detects a design
// that delays the result until then
class adapter_held_result_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 5;

  // Request may be a write, which takes the longest to leave
  localparam int unsigned REQUEST_BITS_MOST = 128;

  // Clocks from the end of that time to the reset. The Adapter accepts the
  // access up to three clocks after the count begins
  localparam int unsigned CLOCKS_BEYOND_LEAST = 5;
  localparam int unsigned CLOCKS_BEYOND_MOST = 9;

  // Set by the test
  adapter_env_config cfg;

  `uvm_object_utils(adapter_held_result_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      spend_credits();
      fork
        send_good_access();
        begin
          wait_clocks(clocks_until_reset());
          reset_link(1);
        end
      join
      let_go();
    end
    settle();
  endtask

  local function int unsigned clocks_until_reset();
    return $rtoi(cfg.latest(cfg.access_timeout) / cfg.clock_period) +
           REQUEST_BITS_MOST / cfg.m_rdi_agent_cfg.config_width +
           $urandom_range(CLOCKS_BEYOND_MOST, CLOCKS_BEYOND_LEAST);
  endfunction
endclass

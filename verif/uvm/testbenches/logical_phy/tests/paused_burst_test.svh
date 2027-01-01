// Remote sends a few words in Active, pauses for much longer than the clock
// domain crossings take, and sends the next ones. Its clock stops during the
// pause unless it is free-running. Each word has to arrive unchanged
class paused_burst_test extends every_rate_test;
  localparam int unsigned BURSTS_OF_REMOTE = 60;
  localparam int unsigned WORDS_MOST = 6;
  localparam int unsigned PAUSE_LEAST = 96;
  localparam int unsigned PAUSE_MOST = 400;

  local virtual word_port_if word_port_vif;
  local int unsigned pauses;
  local int unsigned stops;
  local int unsigned words_sent;

  `uvm_component_utils(paused_burst_test)

  covergroup rests with function sample(int unsigned clocks, bit is_stopped,
                                        int unsigned words_queued_before);
    option.per_instance = 1;
    option.comment = "ACTIVE, a clock that rests between bursts of data";
    length: coverpoint clocks {
      bins short_ones = {[PAUSE_LEAST:PAUSE_LEAST+99]};
      bins between = {[PAUSE_LEAST+100:PAUSE_MOST-101]};
      bins long_ones = {[PAUSE_MOST-100:PAUSE_MOST]};
    }
    word_port_vif: coverpoint words_queued_before {bins count[] = {[1:WORDS_MOST]};}
    stops: coverpoint is_stopped;
    length_and_stop: cross length, stops;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rests = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual word_port_if)::get(this, "", "words", word_port_vif))
      `uvm_fatal("missing_interface", "no word_port_if named words")
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.idle_groups.set_range(0, 0);
    cfg.post_randomize();
  endfunction

  // Design sends at the same time in every other run, so that its own words
  // also cross during the pauses
  virtual task run_stimulus();
    int unsigned seed = $get_initial_random_seed();
    super.run_stimulus();
    fork
      send_with_pauses();
      if (seed[0]) send_both_ways();
    join
    wait_for_arrival();
    check_link();
  endtask

  local task send_with_pauses();
    repeat (BURSTS_OF_REMOTE) begin
      int unsigned count = $urandom_range(WORDS_MOST, 1);
      int unsigned clocks = $urandom_range(PAUSE_MOST, PAUSE_LEAST);
      bit is_stopped;
      env.remote.data_source.send_words(count);
      words_sent += count;
      env.remote.transmitter.wait_until_sent();
      rest_for(clocks, is_stopped);
      pauses++;
      stops += 32'(is_stopped);
      rests.sample(clocks, is_stopped, count);
    end
  endtask

  // Words that the PHY still holds arrive in the first part of the pause
  local task rest_for(int unsigned clocks, output bit is_stopped);
    int unsigned edges = 0;
    fork
      begin
        fork
          begin
            #(clocks / 2 * logical_phy_config::CLOCK_PERIOD);
            edges = 0;
            #((clocks - clocks / 2) * logical_phy_config::CLOCK_PERIOD);
          end
          forever @(posedge word_port_vif.receive_clock) edges++;
        join_any
        disable fork;
      end
    join
    is_stopped = edges == 0;
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("paused_bursts", $sformatf(
        "%0d words in %0d bursts at %s, the clock stood in %0d pauses",
        words_sent, pauses, env.remote.status.rate.name(), stops), UVM_LOW)
    if (stops != (cfg.requests_running_clock ? 0 : pauses) || pauses == 0)
      `uvm_error("paused_bursts", $sformatf(
          "expected %0d pauses with a clock that %s, actual %0d stops", pauses,
          cfg.requests_running_clock ? "runs" : "stands", stops))
  endfunction
endclass

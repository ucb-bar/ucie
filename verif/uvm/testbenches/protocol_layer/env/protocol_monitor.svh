// Samples both sides of the block together, so no checker has to order the
// samples of two monitors. Each clock is observed separately.
class protocol_monitor extends uvm_monitor;
  virtual fdi_if fdi_vif;
  virtual protocol_user_if protocol_user_vif;
  protocol_env_config cfg;
  protocol_watcher watchers[$];

  local bit in_reset = 1;

  // With one clock all three processes use the same edge, and the state has to
  // be processed first
  typedef enum int unsigned {TurnControl = 1, TurnTransmit, TurnReceive} turn_e;

  // Number of resets, because a stopped clock can miss a whole reset
  local int unsigned resets;

  `uvm_component_utils(protocol_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
    if (!uvm_config_db #(virtual protocol_user_if)::get(this, "", "vif",
                                                        protocol_user_vif))
      `uvm_fatal("no_interface", "no protocol_user_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      watch_control();
      watch_transmit();
      watch_receive();
    join
  endtask

  // After the first NBA region every clocking block of this edge has its sample
  local task wait_turn(turn_e turn);
    repeat (turn) uvm_wait_for_nba_region();
  endtask

  local task watch_control();
    protocol_pins_s past;
    forever begin
      protocol_pins_s now;
      @(protocol_user_vif.monitor_cb);
      wait_turn(TurnControl);
      now.fdi = protocol_user_vif.monitor_cb.reset === 0 ? fdi_vif.monitor_cb.pins : '0;
      now.user = protocol_user_vif.monitor_cb.pins;
      if (protocol_user_vif.monitor_cb.reset !== 0) begin
        if (!in_reset) resets++;
        in_reset = 1;
      end else begin
        if (in_reset) begin
          foreach (watchers[i]) watchers[i].restart();
          foreach (watchers[i]) watchers[i].check_reset_exit(now);
          past = '0;
          in_reset = 0;
        end
        foreach (watchers[i]) watchers[i].check_clock(past, now);
        past = now;
      end
    end
  endtask

  local task watch_transmit();
    protocol_pins_s past;
    protocol_words_s past_words;
    int unsigned past_resets;
    int unsigned resets_left;
    bit was_in_reset = 1;
    forever begin
      protocol_pins_s now;
      protocol_words_s words;
      @(protocol_user_vif.monitor_transmit_cb);
      wait_turn(TurnTransmit);
      now.fdi = fdi_vif.monitor_transmit_cb.pins;
      now.user = protocol_user_vif.monitor_transmit_cb.pins;
      words.fdi = to_word(fdi_vif.monitor_transmit_cb.lp_data);
      words.user = protocol_user_vif.monitor_transmit_cb.word;

      // First edge after a reset counts, even if no edge occurred during
      // the reset
      if (protocol_user_vif.monitor_transmit_cb.reset !== 0) was_in_reset = 1;
      else if (was_in_reset || resets_left != resets) begin
        was_in_reset = 0;
        resets_left = resets;
        foreach (watchers[i]) watchers[i].check_transmit_reset_exit(now, words);
      end
      if (in_reset || was_in_reset) continue;
      if (past_resets != resets) past = '0;
      past_resets = resets;
      foreach (watchers[i])
        watchers[i].check_transmit_clock(past, now, past_words, words);
      past = now;
      past_words = words;
    end
  endtask

  // FDI uses the clock before its gate, so a word is visible there together
  // with its first edge
  local task watch_receive();
    protocol_pins_s past;
    int unsigned past_resets;
    forever begin
      protocol_pins_s now;
      protocol_words_s words;
      @(protocol_user_vif.monitor_receive_cb);
      wait_turn(TurnReceive);
      now.fdi = fdi_vif.monitor_receive_cb.pins;
      now.user = protocol_user_vif.monitor_receive_cb.pins;
      words.fdi = to_word(fdi_vif.monitor_receive_cb.pl_data);
      words.user = protocol_user_vif.monitor_receive_cb.received_word;
      if (in_reset || protocol_user_vif.monitor_receive_cb.reset !== 0) continue;
      if (past_resets != resets) past = '0;
      past_resets = resets;
      foreach (watchers[i]) watchers[i].check_receive_clock(past, now, words);
      past = now;
    end
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (cfg.was_cut_short) return;

    // Checks at the end need a link, so without this error the run would
    // pass unchecked
    if (in_reset) begin
      `uvm_error("ends_in_reset",
                 "expected the reset over before the run ends, actual still on")
      return;
    end
    foreach (watchers[i]) watchers[i].check_end();
  endfunction
endclass

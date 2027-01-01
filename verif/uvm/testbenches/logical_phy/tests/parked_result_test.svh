// Remote loses its power in MBTRAIN.RXCLKCAL, a few words after its clock
// started. In that word the design may be about to store the result of its last
// pattern, and that logic stops until the next clock edge. Software skips the
// check of the clock, so the next clock belongs to the pattern on Valid. That
// pattern starts with the next word, with exactly enough good iterations or one
// too few, and its result has to be independent of the old one
class parked_result_test extends power_loss_test;
  // Design detects the end of a pattern some words after the clock has
  // returned
  localparam int unsigned FEWEST_WORDS = 3;
  localparam int unsigned MOST_WORDS = 6;
  localparam int unsigned CHOICES = MOST_WORDS - FEWEST_WORDS + 1;
  localparam int unsigned RESULTS = 2 * CHOICES;
  localparam int unsigned ENOUGH = pattern_judge::ITERATIONS_TO_DETECT;

  local int unsigned round;
  local virtual word_port_if received_words_vif;

  `uvm_component_utils(parked_result_test)

  covergroup parks with function sample(int unsigned words, bit is_good);
    option.per_instance = 1;
    option.comment = "the clock stops as the design ends a pattern";
    words_before: coverpoint words {bins count[] = {[FEWEST_WORDS:MOST_WORDS]};}
    next_is_good: coverpoint is_good;
    both: cross words_before, next_is_good;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    parks = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual word_port_if)::get(this, "", "words",
                                                    received_words_vif))
      `uvm_fatal("missing_interface", "no word_port_if named words")
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.skips_clock_check = 1;
    cfg.remote.repair_percent = 0;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    prepare_faults();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    exchange_data();
    repeat (RESULTS) run_episode();
    exchange_data();
  endtask

  // Each run covers each number of words with both results
  protected virtual task run_episode();
    int unsigned words = round % CHOICES + FEWEST_WORDS;
    bit is_good = round / CHOICES % 2;
    round++;
    end_link();
    catcher.start_fault();
    fork
      begin
        fork
          power_loss_delay(words, is_good);
        join_none
        bring_up_link();
        disable fork;
      end
    join
    cfg.phy.valid_script = null;
  endtask

  local task power_loss_delay(int unsigned words, bit is_good);
    valid_lane_script script;
    wait (env.remote.status.state == StateMbTrainRxClkCal);
    repeat (words) @(posedge received_words_vif.receive_clock);
    spoiler.note_fault(MessageFaultPowerLoss, StateMbTrainRxClkCal);
    env.remote.power.cut_at_once();
    parks.sample(words, is_good);
    `uvm_info("link_error_episode", $sformatf(
        "power lost %0d words after the clock came on, then a %s pattern",
        words, is_good ? "good" : "bad"), UVM_LOW)
    script = valid_lane_script::type_id::create("script");
    script.draw(is_good ? ENOUGH : ENOUGH - 1);
    cfg.phy.valid_script = script;
    wait (env.remote.status.state == StateMbInitRepairVal);
    script.is_running = 1;
    wait (env.remote.status.state != StateMbInitRepairVal);
    cfg.phy.valid_script = null;
  endtask
endclass

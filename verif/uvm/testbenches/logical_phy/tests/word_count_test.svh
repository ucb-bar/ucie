// Software writes another number of words that the PHY may hold, after a result
// or during a pattern. Each test uses the value at its request. The PHY holds
// no more than the smallest of these numbers, so good tests have to pass. A
// number of missing words that is too large for the smallest value may be
// allowed for the largest
class word_count_test extends too_many_words_test;
  // With fewer words the postamble may push the whole pattern out
  localparam int unsigned WORDS_LEAST =
      2 + (HALF_RATE_POSTAMBLE + WORD_UI - 1) / WORD_UI;
  localparam int unsigned CHANGES_LEAST = 4;

  // Enough tests that some of them exceed the count that is active at that time
  localparam int unsigned TESTS_PER_STEP = 16;

  int unsigned changes_after_result;
  int unsigned changes_in_pattern;

  local uvm_tlm_analysis_fifo #(sideband_packet) messages;

  `uvm_component_utils(word_count_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    messages = new("messages", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.heard.message_received_port.connect(messages.analysis_export);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.phy.words_wanted = WORDS_LEAST;
    cfg.remote.fewest_tests = TESTS_PER_STEP;
    cfg.remote.most_tests = TESTS_PER_STEP;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    fork
      change_counts();
    join_none
    super.run_stimulus();
  endtask

  // Design's response to the clear request shows that the count was
  // captured. The result is reported after the end of the test
  local task change_counts();
    forever begin
      sideband_packet message;
      messages.get(message);
      if (message.direction != SidebandDirectionToRemote) continue;
      case (message.message)
        SidebandMsgTxInitDToCResultsResp:
          if (env.test_errors.is_failure_due()) write_least();
          else if ($urandom_range(1)) begin
            write_count();
            changes_after_result++;
          end
        SidebandMsgLfsrClearErrorResp:
          if (env.test_errors.is_failure_due()) write_least();
          else if ($urandom_range(1)) begin
            write_count();
            changes_in_pattern++;
          end
        default: ;
      endcase
    end
  endtask

  // With a higher count the PHY may hold all the missing words, and no test
  // would have to fail
  local function void write_least();
    control_vif.words_held_most = 4'(WORDS_LEAST);
  endfunction

  local function void write_count();
    int unsigned last = 32'(control_vif.words_held_most);
    int unsigned count;
    do count = $urandom_range(cfg.phy.words_held_most, WORDS_LEAST);
    while (count == last);
    control_vif.words_held_most = 4'(count);
    `uvm_info("word_count", $sformatf("%0d words, %0d before", count, last),
              UVM_MEDIUM)
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("word_count", $sformatf(
        "%0d changes after a result and %0d in a pattern",
        changes_after_result, changes_in_pattern), UVM_LOW)
    if (changes_after_result < CHANGES_LEAST ||
        changes_in_pattern < CHANGES_LEAST)
      `uvm_error("word_count", "expected more changes of the count")
  endfunction
endclass

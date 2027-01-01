// Checks what one die requests of its remote for each test of the clock against
// the data. For each training step the spec defines the pattern, its length,
// the kind of comparison and the die that starts the test. The error threshold
// is set by software.
class test_request_checker extends uvm_subscriber #(sb_packet);
  // Pattern of a step, and the die that requests it
  typedef enum int {TestPatternNoTest, TestPatternLaneNumbers, TestPatternValidAlone,
      TestPatternScrambled} test_pattern_e;

  localparam string TX_TESTS [] = '{
    "Start Tx Init D to C point test req",
    "Start Tx Init D to C eye sweep req"};
  localparam string RX_TESTS [] = '{
    "Start Rx Init D to C point test req",
    "Start Rx Init D to C eye sweep req"};

  localparam logic [3:0] LAST_EDGE = 4'd2;

  // 128 times the Lane number pattern or the Valid pattern, or 4K UI
  localparam int LANE_NUMBERS_UI = 128 * 16;
  localparam int VALID_UI        = 128 * 8;
  localparam int SCRAMBLED_UI    = 4096;

  ucie_env_cfg cfg;

  // Log of the requesting die
  train_log    log;

  int unsigned requests [ltsm_state_e];

  `uvm_component_utils(test_request_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void write(sb_packet t);
    ltsm_state_e   state     = log.state_of(t);
    test_pattern_e kind;
    bit            by_receiver;
    string         side_name = "transmitter";
    test_request_t asked;
    if (!t.is_message()) return;
    if (!(t.msg_name() inside {TX_TESTS, RX_TESTS})) return;
    asked = t.data;
    kind  = pattern_of(state, by_receiver);
    requests[state]++;
    if (kind == TestPatternNoTest) begin
      `uvm_error("test_request_state", $sformatf(
        "expected no test in %s, actual %s, begun at %0.2f ns", state.name(),
        t.msg_name(), t.start_time / 1ns))
      return;
    end
    if (cfg.debug_test[log.die_index].runs) begin
      if (asked != cfg.debug_test[log.die_index].request)
        `uvm_error("test_request_debug", $sformatf(
          "expected a debug test %p in %s from %s, actual %p",
          cfg.debug_test[log.die_index].request, state.name(), log.get_name(),
          asked))
      return;
    end
    if (by_receiver) side_name = "receiver";
    if (by_receiver != (t.msg_name() inside {RX_TESTS}))
      `uvm_error("test_request_side", $sformatf(
        "expected the %s to start the test in %s, actual %s",
        side_name, state.name(), t.msg_name()))
    check_field(state, "the reserved bits", 0, asked.reserved);
    check_field(state, "aggregate comparison", cfg.aggregate[log.die_index],
                asked.aggregate);
    check_field(state, "burst mode", 0, asked.burst_mode);
    check_field(state, "UI of the pattern", length_of(kind), asked.burst);
    check_field(state, "UI of idle time", 0, asked.idle);
    check_field(state, "iterations", 1, asked.iterations);
    check_field(state, "the Valid pattern", 0, asked.valid_pattern);

    // Without data on the Lanes the pattern field has no meaning
    if (kind != TestPatternValidAlone)
      check_field(state, "the data pattern",
                  kind == TestPatternLaneNumbers ? PATTERN_LANE_ID : PATTERN_LFSR,
                  asked.data_pattern);
    if (asked.clock_phase > LAST_EDGE)
      `uvm_error("test_request_phase", $sformatf(
        "expected a clock phase up to %0d in %s, actual %0d", LAST_EDGE,
        state.name(), asked.clock_phase))

    // Lane number test compares without an error threshold
    if (kind != TestPatternLaneNumbers)
      check_field(state, "errors to let pass", cfg.lane_errors[log.die_index],
                  t.msginfo());
  endfunction

  local function void check_field(
    ltsm_state_e state, string field_name, int expected, int actual
  );
    if (actual != expected)
      `uvm_error("test_request_form", $sformatf(
        "expected %0d for %s in %s from %s, actual %0d", expected, field_name,
        state.name(), log.get_name(), actual))
  endfunction

  local static function test_pattern_e pattern_of(
    ltsm_state_e state, output bit by_receiver
  );
    by_receiver = state inside {LtsmStateValVref, LtsmStateDataVref, LtsmStateValTrainVref,
                                LtsmStateDataTrainVref, LtsmStateRxDeskew};
    case (state)
      LtsmStateRepairMb:         return TestPatternLaneNumbers;
      LtsmStateValVref,
      LtsmStateValTrainCenter,
      LtsmStateValTrainVref:     return TestPatternValidAlone;
      LtsmStateDataVref,
      LtsmStateDataTrainCenter1,
      LtsmStateDataTrainVref,
      LtsmStateRxDeskew,
      LtsmStateDataTrainCenter2,
      LtsmStateLinkSpeed:        return TestPatternScrambled;
      default:             return TestPatternNoTest;
    endcase
  endfunction

  static function bit is_for_valid(ltsm_state_e state);
    bit by_receiver;
    return pattern_of(state, by_receiver) == TestPatternValidAlone;
  endfunction

  local static function int length_of(test_pattern_e kind);
    case (kind)
      TestPatternLaneNumbers: return LANE_NUMBERS_UI;
      TestPatternValidAlone:  return VALID_UI;
      default:      return SCRAMBLED_UI;
    endcase
  endfunction

  function void report_phase(uvm_phase phase);
    string text = "tests requested";
    foreach (requests[state])
      text = {text, $sformatf(", %0d in %s", requests[state], state.name())};
    `uvm_info("test_requests", text, UVM_LOW)
  endfunction
endclass

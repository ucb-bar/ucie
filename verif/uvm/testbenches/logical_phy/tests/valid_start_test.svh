// Errors on Valid exactly where the Receiver searches for the start of a burst.
// One of them counts like any other. Two at the first burst may cause the
// design to count the rest of the burst incorrectly. Such a test may fail
// within its threshold, but must not pass above it
class valid_start_test extends every_rate_test;
  localparam int unsigned TESTS = 10;
  localparam int unsigned FRAMES_LEAST = 8;
  localparam int unsigned FRAMES_MOST = 32;
  localparam int unsigned WORDS_MOST = 7;
  localparam int unsigned BURSTS_LEAST = 14;
  localparam int unsigned BURSTS_MOST = 20;
  localparam int unsigned IDLE_LEAST = 32;
  localparam int unsigned IDLE_MOST = 256;

  // With this few errors the errors alone may exceed the threshold
  localparam int unsigned FEW_ERRORS = 3;

  // Between the errors of an idle word and those of a first word with only four
  // correct UI. That word is lost only if it is aligned to a word of the PHY,
  // so this requires more tests
  localparam int unsigned WORD_ERRORS_LEAST = WORD_UI / 2;
  localparam int unsigned WORD_ERRORS_MOST = WORD_UI - 6;
  localparam int unsigned WORD_TESTS = 14;

  typedef enum int {ErrorThresholdFew, ErrorThresholdOneBurst,
      ErrorThresholdOneWord} error_threshold_e;
  local error_threshold_e allowed;

  `uvm_component_utils(valid_start_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // If the threshold equals the errors of one burst, a test still has to pass
  // when only that burst is miscounted
  protected virtual function void adjust_config();
    pattern_settings settings = pattern_settings::continuous(PatternKindLfsr);
    int unsigned tests = TESTS;
    super.adjust_config();
    allowed = error_threshold_e'($get_initial_random_seed() % allowed.num());
    settings.is_burst_mode = 1;
    settings.burst_ui =
        16'($urandom_range(FRAMES_MOST, FRAMES_LEAST) * GROUP_UI);
    settings.idle_ui = 16'($urandom_range(IDLE_MOST, IDLE_LEAST));
    settings.iterations = 16'($urandom_range(BURSTS_MOST, BURSTS_LEAST));
    case (allowed)
      ErrorThresholdOneBurst: cfg.remote.error_threshold = settings.burst_ui;
      ErrorThresholdOneWord: begin
        settings.burst_ui -= settings.burst_ui % WORD_UI;
        cfg.remote.error_threshold =
            16'($urandom_range(WORD_ERRORS_MOST, WORD_ERRORS_LEAST));
        tests = WORD_TESTS;
      end
      default: cfg.remote.error_threshold = 16'($urandom_range(FEW_ERRORS, 1));
    endcase
    cfg.remote.debug_settings = settings;
    cfg.remote.sends_valid_in_bursts = 1;
    if (allowed == ErrorThresholdFew) draw_ends(settings);
    cfg.remote.shows_leading_ui = 1;
    cfg.remote.fewest_tests = tests;
    cfg.remote.most_tests = tests;
    cfg.spoiled_tests_percent = PERCENT;
    cfg.post_randomize();
  endfunction

  // Bursts that end 8 UI into a word, because a single wrong UI may hide some
  // of these ends. Only Valid has them, because a Lane ID wouldn't fit
  local function void draw_ends(pattern_settings settings);
    cfg.remote.valid_settings =
        pattern_settings::type_id::create("valid_settings");
    cfg.remote.valid_settings.copy(settings);
    randcase
      1: cfg.remote.valid_settings.burst_ui = 16'(GROUP_UI);
      1: cfg.remote.valid_settings.burst_ui = 16'(
             $urandom_range(WORDS_MOST, 1) * WORD_UI + GROUP_UI);
      2: ;
    endcase
  endfunction

  virtual task run_stimulus();
    env.test_errors.spoils_starts = 1;
    env.test_errors.spoils_first_words = allowed == ErrorThresholdOneWord;
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.test_errors.starts_spoiled == 0)
      `uvm_error("start_errors_injected", "expected wrong UI at a start, actual none")
  endfunction
endclass

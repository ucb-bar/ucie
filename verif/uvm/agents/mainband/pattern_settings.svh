// Pattern of a test and the criteria for its result, as in the start request
class pattern_settings extends uvm_object;
  // Bursts that end within a word, and with 0 any number of whole words. A
  // burst of Lane IDs contains whole Lane IDs
  typedef struct {
    pattern_kind_e kind;
    bit [15:0]     ui;
  } burst_s;

  // Count that uses most of the bits of its field
  typedef enum int {MaximizedCountIterations, MaximizedCountBurstUi, MaximizedCountIdleUi,
      MaximizedCountBursts} maximized_count_e;

  localparam int unsigned BURST_CHOICES = 9;
  localparam burst_s BURSTS[BURST_CHOICES] = '{
      '{PatternKindLfsr, 0}, '{PatternKindLfsr, 8}, '{PatternKindLfsr, 16},
      '{PatternKindLfsr, 24}, '{PatternKindLfsr, 40}, '{PatternKindLfsr, 48},
      '{PatternKindLaneId, 0}, '{PatternKindLaneId, 16}, '{PatternKindLaneId, 48}};

  rand pattern_kind_e kind;
  rand bit            is_burst_mode;
  rand bit [15:0]     burst_ui;
  rand bit [15:0]     idle_ui;
  rand bit [15:0]     iterations = 1;
  bit [15:0]     error_threshold;
  bit            is_aggregate;
  bit [3:0]      clock_phase;

  // No message transmits this setting. The spec doesn't define the scrambler
  // between two bursts. By default the scrambler is stopped, and a test may
  // select the other interpretation
  bit            scrambles_idle;

  // Whether the sender completes a frame that the count cuts. The spec doesn't
  // define such a count, so both are allowed
  bit            fills_frames;

  // For a Lane ID pattern with this many consecutive good iterations from this
  // one on, and errors directly before and after them on these Lanes. 0 selects
  // a pattern without errors
  int unsigned   clean_iterations;
  int unsigned   first_clean_iteration;
  lane_set_t     spoiled_lanes;

  // The same with separate good iterations for each Lane, or null
  lane_id_script lane_ids;

  localparam bit [15:0] LFSR_UI = 4096;
  localparam bit [15:0] LANE_ID_UI = 2048;
  localparam bit [15:0] VALID_UI = 1024;

  localparam int unsigned LANE_ID_BITS = 16;
  localparam int unsigned IDLE_UI_LEAST = 4;
  localparam int unsigned UI_TO_DETECT = 512;
  localparam int unsigned UI_MOST = 8192;
  localparam int unsigned MAX_COUNT = 65535;
  localparam int unsigned UI_MOST_WIDE = 140000;
  localparam int unsigned UI_MOST_IN_BURSTS = 1200000;

  // Lane ID in the data field. All other patterns send the LFSR or no data
  localparam bit [2:0] LFSR_CODE = 3'h0;
  localparam bit [2:0] LANE_ID_CODE = 3'h1;

  `uvm_object_utils_begin(pattern_settings)
    `uvm_field_enum(pattern_kind_e, kind, UVM_DEFAULT)
    `uvm_field_int(is_burst_mode, UVM_DEFAULT)
    `uvm_field_int(burst_ui, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(idle_ui, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(iterations, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(error_threshold, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(is_aggregate, UVM_DEFAULT)
    `uvm_field_int(clock_phase, UVM_DEFAULT)
    `uvm_field_int(fills_frames, UVM_DEFAULT)
  `uvm_object_utils_end

  function new(string name = "");
    super.new(name);
  endfunction

  static function pattern_settings continuous(pattern_kind_e kind);
    pattern_settings settings =
        pattern_settings::type_id::create("settings");
    settings.kind = kind;
    settings.burst_ui = length_of(kind);
    return settings;
  endfunction

  // Settings that the software of a die may request in a debug test. Each burst
  // contains whole patterns, and the number of bursts is sufficient for a
  // detection. The caller selects which of the bursts below is used, so that a
  // few runs cover all of them
  function void draw_bursts(int unsigned words_most, int unsigned idle_most,
                            int unsigned choice);
    burst_s wanted = BURSTS[choice % BURST_CHOICES];
    if (!this.randomize() with {
          kind == wanted.kind;
          is_burst_mode == 1;
          burst_ui % GROUP_UI == 0;
          wanted.ui != 0 -> burst_ui == wanted.ui;
          wanted.ui == 0 -> burst_ui % WORD_UI == 0 &&
                            burst_ui inside {[WORD_UI:words_most * WORD_UI]};
          idle_ui inside {[IDLE_UI_LEAST:idle_most]};

          // Design requires idle time for the remainder of a word that a
          // burst doesn't fill. This is a known deviation
          burst_ui % WORD_UI != 0 -> idle_ui >= WORD_UI - burst_ui % WORD_UI;
          iterations * burst_ui >= UI_TO_DETECT;
          iterations * (burst_ui + idle_ui) <= UI_MOST;
        })
      `uvm_fatal("randomize_failed", "bursts")
  endfunction

  // The other setting that software may request, one pattern of any length. The
  // pattern may be longer than the usual one and may end inside a word
  function void draw_length(pattern_kind_e wanted, bit is_long,
                            bit ends_in_word);

    // Only if it repeats in less than a word
    bit can_end_in_word =
        WORD_UI > (wanted == PatternKindLaneId ? LANE_ID_BITS : GROUP_UI);
    if (!this.randomize() with {
          kind == wanted;
          is_burst_mode == 0;
          idle_ui == 0;
          iterations == 1;
          burst_ui inside {[UI_TO_DETECT:UI_MOST]};
          burst_ui % GROUP_UI == 0;
          kind == PatternKindLaneId -> burst_ui % LANE_ID_BITS == 0;
          (burst_ui > length_of(kind)) == is_long;
          (burst_ui % WORD_UI != 0) == (ends_in_word && can_end_in_word);

          // Tests of Valid may have this length as well
          kind == PatternKindLaneId && !is_long -> burst_ui <= VALID_UI;
        })
      `uvm_fatal("randomize_failed", "length")
  endfunction

  // Pattern that ends inside a word, once or in bursts. Each following burst
  // starts at a word boundary, which is a known deviation of the design
  function void draw_short(int unsigned ui, bit in_bursts,
                           int unsigned idle_most);
    if (!this.randomize() with {
          kind == PatternKindLfsr;
          is_burst_mode == in_bursts;
          burst_ui == ui;
          !in_bursts -> idle_ui == 0 && iterations == 1;
          in_bursts -> idle_ui inside {[WORD_UI - ui % WORD_UI:idle_most]} &&
                       iterations * burst_ui >= UI_TO_DETECT &&
                       iterations * (burst_ui + idle_ui) <= UI_MOST;
        })
      `uvm_fatal("randomize_failed", "short pattern")
  endfunction

  // Any value that fits into the fields of a start request. One of the counts
  // is far above the values of the training states, and the caller selects
  // which one. A pattern without bursts has no idle time and one repetition
  function void draw_wide(maximized_count_e wide);
    int unsigned most = wide == MaximizedCountBursts ? UI_MOST_IN_BURSTS : UI_MOST_WIDE;
    if (!this.randomize() with {
          kind inside {PatternKindLfsr, PatternKindLaneId};
          is_burst_mode == (wide != MaximizedCountIterations);
          burst_ui % GROUP_UI == 0;
          kind == PatternKindLaneId -> burst_ui % LANE_ID_BITS == 0;
          !is_burst_mode -> idle_ui == 0 && iterations == 1 &&
                            burst_ui >= LFSR_UI;
          is_burst_mode -> idle_ui >= IDLE_UI_LEAST;

          // Same deviation
          is_burst_mode && burst_ui % WORD_UI != 0 ->
              idle_ui >= WORD_UI - burst_ui % WORD_UI;
          wide == MaximizedCountBurstUi -> burst_ui >= LFSR_UI && iterations <= 4;
          wide == MaximizedCountIdleUi -> idle_ui >= LFSR_UI && iterations <= 4;
          wide == MaximizedCountBursts -> iterations >= LFSR_UI;
          burst_ui > 0;
          iterations > 0;
          64'(iterations) * 64'(burst_ui) >= UI_TO_DETECT;
          64'(iterations) * (64'(burst_ui) + 64'(idle_ui)) <= most;
        })
      `uvm_fatal("randomize_failed", "wide settings")
  endfunction

  // Counts that aren't a multiple of a whole frame
  typedef enum int {PartialFrameLengthBelowOneFrame, PartialFrameLengthFewFrames,
      PartialFrameLengthManyFrames, PartialFrameLengthAllBitsSet} partial_frame_length_e;

  function void draw_cut(pattern_kind_e wanted, partial_frame_length_e cut);
    kind = wanted;
    is_burst_mode = 0;
    idle_ui = 0;
    iterations = 1;
    burst_ui = draw_cut_ui(frame_ui(), cut);
  endfunction

  static function bit [15:0] draw_cut_ui(int unsigned frame, partial_frame_length_e cut);
    int unsigned rest = $urandom_range(frame - 1, 1);
    case (cut)
      PartialFrameLengthBelowOneFrame: return 16'(rest);
      PartialFrameLengthFewFrames:     return 16'($urandom_range(4, 1) * frame + rest);
      PartialFrameLengthManyFrames:    return 16'($urandom_range(UI_MOST / frame, 32) * frame +
                                 rest);
      default:        return 16'(MAX_COUNT - frame + 1 + rest);
    endcase
  endfunction

  static function bit [15:0] draw_valid_length(bit is_long, bit ends_in_word);
    int unsigned least = is_long ? 32'(VALID_UI) + WORD_UI : UI_TO_DETECT;
    int unsigned most = is_long ? UI_MOST : 32'(VALID_UI);
    int unsigned ui = $urandom_range(most / WORD_UI, least / WORD_UI) * WORD_UI;
    return ends_in_word ? ui - GROUP_UI : ui;
  endfunction

  // Inserts this many good iterations into the pattern, from an iteration that
  // the test selects, or 0 for a random one
  function void spoil_around(int unsigned clean_iterations,
                             lane_set_t spoiled_lanes,
                             int unsigned first = 0);
    int unsigned iterations_sent = burst_ui / LANE_ID_BITS;
    this.clean_iterations = clean_iterations;
    this.spoiled_lanes = spoiled_lanes;
    first_clean_iteration = first > 0 ? first :
        $urandom_range(iterations_sent - clean_iterations - 1, 1);
    `uvm_info("run_without_errors", $sformatf(
        "%0d iterations from %0d on, others spoiled on %04h",
        clean_iterations, first_clean_iteration, spoiled_lanes), UVM_LOW)
  endfunction

  static function bit [15:0] length_of(pattern_kind_e kind);
    case (kind)
      PatternKindLfsr:   return LFSR_UI;
      PatternKindLaneId: return LANE_ID_UI;
      PatternKindValid:  return VALID_UI;
      default:           return 0;
    endcase
  endfunction

  function bit [63:0] to_data();
    bit [63:0] data = '0;
    data[59] = is_aggregate;
    data[58:43] = iterations;
    data[42:27] = idle_ui;
    data[26:11] = burst_ui;
    data[10] = is_burst_mode;
    data[9:6] = clock_phase;
    data[2:0] = kind == PatternKindLaneId ? LANE_ID_CODE : LFSR_CODE;
    return data;
  endfunction

  // Smallest unit of a pattern without bursts
  function int unsigned frame_ui();
    return kind == PatternKindLaneId ? LANE_ID_BITS : GROUP_UI;
  endfunction

  // Without a whole frame in the count, both sides use the usual length
  function int unsigned named_ui();
    return 32'(burst_ui) < frame_ui() ? 32'(length_of(kind)) : 32'(burst_ui);
  endfunction

  function int unsigned sent_ui();
    int unsigned rest = named_ui() % frame_ui();
    return named_ui() + (fills_frames && rest != 0 ? frame_ui() - rest : 0);
  endfunction

  // For the local comparison, which excludes a frame that the count cuts
  function void keep_whole_frames();
    if (is_burst_mode) return;
    if (32'(burst_ui) < frame_ui()) burst_ui = length_of(kind);
    burst_ui -= 16'(32'(burst_ui) % frame_ui());
  endfunction

  virtual function string convert2string();
    return $sformatf(
        {"%s, %s, burst %0d UI, idle %0d, %0d times, threshold %0d %s, ",
         "phase %0d"},
        kind.name(), is_burst_mode ? "bursts" : "continuous", burst_ui, idle_ui,
        iterations, error_threshold, is_aggregate ? "together" : "each",
        clock_phase);
  endfunction

  // Test in a step that trains only Valid sends no data. The message has no
  // field for this, so the step provides it
  static function pattern_settings from_message(bit [15:0] info,
                                                bit [63:0] data,
                                                bit trains_valid);
    pattern_settings settings =
        pattern_settings::type_id::create("settings");
    settings.error_threshold = info;
    settings.is_aggregate = data[59];
    settings.iterations = data[58:43];
    settings.idle_ui = data[42:27];
    settings.burst_ui = data[26:11];
    settings.is_burst_mode = data[10];
    settings.clock_phase = data[9:6];
    settings.kind = trains_valid ? PatternKindValid :
                    data[2:0] == LANE_ID_CODE ? PatternKindLaneId : PatternKindLfsr;
    return settings;
  endfunction
endclass

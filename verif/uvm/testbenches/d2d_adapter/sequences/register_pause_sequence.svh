// PHY pauses its training twice in each round, and software writes Resume
// Training before the first pause, in it, right around its end or after it.
// Only a write of its own may end the second pause
class register_pause_sequence extends register_base_sequence;
  typedef enum int {PlaceWellBefore, PlaceInPause, PlaceAroundTheEnd, PlaceWellAfter} place_e;

  localparam int unsigned ROUNDS = 40;
  localparam int unsigned APART_LEAST = 12;
  localparam int unsigned APART_MOST = 40;

  // Longer than the checker observes the start of a pause
  localparam int unsigned PAUSE_LEAST = 20;
  localparam int unsigned PAUSE_MOST = 60;

  // Clocks by which the write starts before the end of the pause. The write
  // itself takes a few clocks to start, so the pause can also end first
  localparam int unsigned HEAD_START_MOST = 8;
  localparam int unsigned WRITE_WAITS = 2;
  localparam int unsigned RESUME = 5;
  localparam int unsigned STATES_MOST = 4;

  virtual phy_setting_if phy_setting_vif;

  // Each head start is used once before any is repeated
  local int unsigned head_starts[$];

  `uvm_object_utils(register_pause_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  static function void expect_each();
    situation_log::expect_one("resume_a_clock_before_the_last");
    situation_log::expect_one("resume_in_the_last_clock_of_a_pause");
    situation_log::expect_one("resume_a_clock_after_a_pause");
  endfunction

  virtual task body();
    settle();
    look();
    phy_setting_vif.goes_on_when_told = 1;
    repeat (ROUNDS) begin
      place_e place;
      if (!std::randomize(place) with {
            place dist {PlaceAroundTheEnd := 3,
                        [PlaceWellBefore:PlaceInPause] := 1, PlaceWellAfter := 1};
          }) `uvm_fatal("randomize", "place")
      pause_and_write(place);
      pause_again();
    end
    finish_scene("resume_a_clock_before_the_last");
    finish_scene("resume_in_the_last_clock_of_a_pause");
    finish_scene("resume_a_clock_after_a_pause");
    phy_setting_vif.goes_on_when_told = 0;
    settle();
  endtask

  protected virtual task play_round(string scene);
    pause_and_write(PlaceAroundTheEnd);
    pause_again();
  endtask

  local function int unsigned draw_head_start();
    if (head_starts.size() == 0) begin
      for (int unsigned i = 0; i <= HEAD_START_MOST; i++)
        head_starts.push_back(i);
      head_starts.shuffle();
    end
    return head_starts.pop_front();
  endfunction

  local task pause_and_write(place_e place);
    `uvm_info("resume", place.name(), UVM_LOW)
    if (place == PlaceWellBefore) begin
      resume();
      wait_clocks($urandom_range(APART_MOST, APART_LEAST));
    end
    phy_setting_vif.start_pause();
    wait_clocks($urandom_range(PAUSE_MOST, PAUSE_LEAST));
    case (place)
      PlaceInPause: begin
        resume();
        wait_clocks(APART_LEAST);
      end
      PlaceAroundTheEnd:
        fork
          begin
            wait_clocks(WRITE_WAITS);
            resume();
          end
          begin
            wait_clocks(draw_head_start());
            phy_setting_vif.end_pause_by_remote();
          end
        join
      default: ;
    endcase
    if (phy_setting_vif.is_paused) phy_setting_vif.end_pause_by_remote();
    if (place == PlaceWellAfter) begin
      wait_clocks($urandom_range(APART_MOST, APART_LEAST));
      resume();
    end
  endtask

  local task pause_again();
    wait_clocks($urandom_range($urandom_range(1) ? 2 : APART_MOST));
    phy_setting_vif.start_pause();
    wait_clocks($urandom_range(PAUSE_MOST, PAUSE_LEAST));
    look();
    if ($urandom_range(1)) resume();
    wait_clocks(APART_LEAST);
    if (phy_setting_vif.is_paused) phy_setting_vif.end_pause_by_remote();
    wait_clocks(APART_MOST);
  endtask

  // The other field of the register changes in the same write
  local task resume();
    word_t data = 1 << RESUME | $urandom_range(STATES_MOST);
    access(1, SETTING_WORDS[SettingWordInitialization], data);
  endtask

  local task look();
    word_t data;
    access(0, SETTING_WORDS[SettingWordInitialization], data);
  endtask
endclass

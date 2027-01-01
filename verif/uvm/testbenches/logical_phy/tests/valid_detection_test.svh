// Valid is good after 16 consecutive iterations of its pattern, for each
// alignment of the first one to a word and regardless of preceding noise on an
// undriven Lane. With 15 iterations it is bad
class valid_detection_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 16000;
  localparam int unsigned LINKS = 8;
  localparam int unsigned ENOUGH = pattern_judge::ITERATIONS_TO_DETECT;

  local valid_lane_script script;
  local bit is_restored;

  `uvm_component_utils(valid_detection_test)

  covergroup detections with function sample(valid_lane_script script);
    option.per_instance = 1;
    option.comment = "MBI-RVAL iterations that Valid needs after noise";
    in_a_row: coverpoint script.good_iterations {
      bins count[] = {ENOUGH - 1, ENOUGH};
    }
    start_place: coverpoint script.place {bins places[] = {[0:WORD_UI-1]};}
    noise: coverpoint script.noise iff (script.noise_ui > 0);
    noise_length: coverpoint script.noise_ui {
      bins none = {0};
      bins part_of_iteration = {[1:GROUP_UI-1]};
      bins part_of_word = {[GROUP_UI:WORD_UI-1]};
      bins words = {[WORD_UI:$]};
    }
    everywhere: cross in_a_row, start_place;
    behind: cross in_a_row, noise;
    behind_length: cross in_a_row, noise_length;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    detections = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;

    // Mask selects data Lanes and has no effect on the other Lanes
    if ($get_initial_random_seed() % 2 == 0) cfg.masked_lanes = '1;
    cfg.post_randomize();
  endfunction

  // Training with too few iterations fails, and the local Adapter keeps its
  // request until one has enough
  virtual task run_stimulus();
    fork
      run_scripts();
    join_none
    super.run_stimulus();
    repeat (LINKS - 1) begin
      end_link();
      bring_up_link();
    end
    exchange_data();
  endtask

  protected virtual function void restore_remote_lanes();
    super.restore_remote_lanes();
    is_restored = 1;
    draw_script();
  endfunction

  local function void draw_script();
    script = valid_lane_script::type_id::create("script");
    script.draw(is_restored ? ENOUGH : $urandom_range(ENOUGH, ENOUGH - 1));
    cfg.phy.valid_script = script;
  endfunction

  local task run_scripts();
    forever begin
      draw_script();
      wait (env.remote.status.state == StateMbInitRepairVal);
      script.is_running = 1;
      wait (env.remote.status.state != StateMbInitRepairVal);
      cfg.phy.valid_script = null;
      `uvm_info("valid_lane", $sformatf("%s from UI %0d of a word on",
          script.convert2string(), script.place), UVM_LOW)
      if (script.has_begun) detections.sample(script);
    end
  endtask
endclass

// Software of either die requests patterns that end within their second word,
// once or in bursts, for the tests of the data and of Valid. The complete
// pattern has to be compared and nothing after it
class short_pattern_test extends every_rate_test;
  localparam int unsigned LENGTHS = 3;
  localparam int unsigned SHORTEST_UI = 40;
  localparam int unsigned GROUP_UI = 8;
  localparam int unsigned IDLE_UI_MOST = 200;
  localparam logic [3:0] MBTRAIN_CODE = 3;
  localparam int unsigned ONLY_WE = 0;
  localparam int unsigned ONLY_THE_REMOTE = 1;
  localparam int unsigned SIDES = 3;

  // Applied after MBINIT
  local bit overrides_local_settings;
  local pattern_settings of_the_remote;
  local bit sends_valid_in_bursts;
  local bit [15:0] valid_ui;

  `uvm_component_utils(short_pattern_test)

  covergroup shorts with function sample(bit [15:0] ui, bit in_bursts,
                                         bit is_from_remote);
    option.per_instance = 1;
    option.comment = "D2C patterns of less than two words";
    length: coverpoint ui {bins lengths[] = {40, 48, 56};}
    bursts: coverpoint in_bursts;
    sender: coverpoint is_from_remote;
    all: cross length, bursts, sender;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    shorts = new();
  endfunction

  // Seed selects the length, the die and burst mode, so that 18 consecutive
  // seeds cover all of them
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    int unsigned ui = SHORTEST_UI + seed % LENGTHS * GROUP_UI;
    int unsigned requester_side = seed / LENGTHS % SIDES;
    bit in_bursts = seed / (LENGTHS * SIDES) % 2;
    super.adjust_config();
    if (requester_side != ONLY_THE_REMOTE) begin
      overrides_local_settings = 1;
      cfg.test_setup.draw_short(ui, in_bursts, IDLE_UI_MOST);
      draw_threshold();
      cfg.test_setup.clock_phase = 0;
      shorts.sample(ui, in_bursts, 0);
    end
    if (requester_side == ONLY_WE) return;
    of_the_remote = pattern_settings::type_id::create("of_the_remote");
    of_the_remote.draw_short(ui, in_bursts, IDLE_UI_MOST);
    sends_valid_in_bursts = in_bursts;
    if (!in_bursts) valid_ui = ui;
    shorts.sample(ui, in_bursts, 1);
  endfunction

  // MBINIT requires 16 consecutive good Lane IDs, which don't fit into this
  // pattern
  virtual task run_stimulus();
    fork
      begin
        // State may have any value before the first reset
        wait (env.remote.status.state == StateMbInitParam);
        wait (control_vif.link_state === MBTRAIN_CODE);
        cfg.overrides_tests = overrides_local_settings;
        control_vif.overrides_tests = overrides_local_settings;
        cfg.remote.debug_settings = of_the_remote;
        cfg.remote.sends_valid_in_bursts = sends_valid_in_bursts;
        cfg.remote.debug_valid_ui = valid_ui;
      end
    join_none
    super.run_stimulus();
  endtask
endclass

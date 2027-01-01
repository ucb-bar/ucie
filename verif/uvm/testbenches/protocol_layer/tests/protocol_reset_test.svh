// Repeats the reset during any activity, and also shortly after the previous
// one
class protocol_reset_test extends protocol_random_test;
  localparam int unsigned RESETS = 8;
  localparam int unsigned SPACING_MOST = 4000;
  localparam int unsigned SOON_PERCENT = 40;
  localparam int unsigned SOON_MOST = 30;
  localparam int unsigned RESET_CLOCKS_MOST = 12;
  localparam int unsigned WAKE_PERCENT = 30;

  `uvm_component_utils(protocol_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("CHIP_RESET");
    situation_log::expect_one("CONTROLLER_RESET");
    fork
      super.run_stimulus();
      repeat (RESETS) begin
        #($urandom_range(happens(SOON_PERCENT) ? SOON_MOST : SPACING_MOST)
          * 1ns);
        if (happens(WAKE_PERCENT)) reset_in_wake_request();
        else reset_design();
      end
    join

    // Last reset may have occurred after all the words
    super.run_stimulus();
    if (situation_log::times("CHIP_RESET") == 0 ||
        situation_log::times("CONTROLLER_RESET") == 0)
      `uvm_error("no_reset", "one of the two resets never occurred in this run")
  endtask

  // Every run has both kinds of reset, so the second reset is of the kind that
  // is still missing
  local task reset_design();
    bit had_chip = situation_log::times("CHIP_RESET") != 0;
    bit had_controller = situation_log::times("CONTROLLER_RESET") != 0;
    bit takes_chip = had_chip == had_controller ? $urandom_range(1) : !had_chip;
    if (takes_chip) begin
      situation_log::note("CHIP_RESET");
      clock_reset_vif.apply_reset();
    end else reset_controller($urandom_range(RESET_CLOCKS_MOST, 1));
  endtask

  // Detects a harness that doesn't connect this reset
  local task reset_controller(int unsigned clocks);
    bit is_over = 0;
    fork
      begin
        clock_reset_vif.apply_controller_reset(clocks);
        is_over = 1;
      end
      begin
        wait (is_over || clock_reset_vif.controller_reset === 1);
        if (clock_reset_vif.controller_reset === 1)
          situation_log::note("CONTROLLER_RESET");
        else
          `uvm_error("no_reset", "the controller's reset never occurred")
      end
    join
  endtask

  // The block requests the clock once after each reset, so the second reset
  // comes while that request is pending
  local task reset_in_wake_request();
    cfg.m_fdi_agent_cfg.withholds_wake = 1;
    reset_design();
    #($urandom_range(SOON_MOST) * 1ns);
    reset_design();
    cfg.m_fdi_agent_cfg.withholds_wake = 0;
  endtask
endclass

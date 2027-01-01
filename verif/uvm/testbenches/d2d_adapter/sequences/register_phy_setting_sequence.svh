// Software and the remote write the registers that the PHY acts on, as a whole
// and by single bytes, and software reads each one back. In between the PHY
// pauses and software lets it resume
class register_phy_setting_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned REMOTE_PERCENT = 30;
  localparam int unsigned RESET_PERCENT = 20;
  localparam int unsigned CLOCKS_APART = 12;

  localparam int unsigned PAUSE_PERCENT = 50;

  localparam int unsigned RESUME = 5;

  // Width in Link Control, x8 or x16
  localparam int unsigned WIDTH_LSB = 2;

  // Width in the capability, where x16 is 0 and x32 is 1
  localparam bit [2:0] MAX_WIDTHS[] = '{0, 1, MAX_X8};

  virtual phy_setting_if phy_setting_vif;

  `uvm_object_utils(register_phy_setting_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    expect_reset_with("settings_chosen");
    settle();
    look_at_all();
    repeat (ROUNDS) begin
      for (int unsigned i = 0; i < SETTING_WORD_COUNT; i++)
        change(setting_word_e'(i));
      if (happens(RESET_PERCENT)) act_as_software(AdapterRegisterOperationLinkReset);
      look_at_all();
      if (happens(RESET_PERCENT)) begin
        reset_controller("settings_chosen");
        look_at_all();
      end
      if (happens(PAUSE_PERCENT)) pause();
      show_lanes();
      phy_setting_vif.chosen_by_chip = $urandom();
      choose_termination();
      choose_max_width();
    end
    settle();
  endtask

  // Only the fields of the PHY change, as others start an action
  local task change(setting_word_e word);
    word_t data;
    bit [BYTES-1:0] enables = $urandom_range(1)
        ? '1 : $urandom_range((1 << BYTES) - 1, 1);
    if (word != SettingWordTargetWidth && happens(REMOTE_PERCENT)) begin
      write_address(p_sequencer.remote_sequencer, SETTING_WORDS[word], enables);
      return;
    end
    access(0, SETTING_WORDS[word], data);
    data = data & ~SETTING_BITS[word] | $urandom() & SETTING_BITS[word];
    if (word == SettingWordTargetWidth) begin
      data &= ~(1 << START_TRAINING | 1 << RETRAIN_LINK | SETTING_BITS[word]);
      data |= $urandom_range(2, 1) << WIDTH_LSB;
    end
    access(1, SETTING_WORDS[word], data, enables);
  endtask

  local task show_lanes();
    word_t data;
    phy_setting_vif.report_lanes($urandom());
    wait_clocks(CLOCKS_APART);
    access(0, LANE_MAP, data);
  endtask

  local task choose_termination();
    bit [ADDRESS_BITS-1:0] choices[] = '{PHY_CONTROL, LINK_INTEGRATION,
                                         TERMINATION_BY_RATE};
    word_t masks[] = '{1 << TERMINATION, 1 << REMOTE_MAY_TERMINATE, '1};
    word_t data;
    foreach (choices[i]) begin
      access(0, choices[i], data);
      data = data & ~masks[i] | $urandom() & masks[i];
      access(1, choices[i], data);
    end
    wait_clocks(CLOCKS_APART);
    foreach (choices[i]) access(0, choices[i], data);
    wait_clocks(CLOCKS_APART);
  endtask

  local task choose_max_width();
    word_t data;
    access(0, LINK_CAPABILITY, data);
    data[MAX_WIDTH_LSB +: $bits(MAX_X8)] =
        MAX_WIDTHS[$urandom_range(MAX_WIDTHS.size() - 1)];
    access(1, LINK_CAPABILITY, data);
  endtask

  local task pause();
    word_t data;
    access(0, SETTING_WORDS[SettingWordInitialization], data);
    phy_setting_vif.is_paused = 1;
    wait_clocks($urandom_range(CLOCKS_APART));
    data |= 1 << RESUME;
    access(1, SETTING_WORDS[SettingWordInitialization], data);
    wait_clocks($urandom_range(2 * CLOCKS_APART, CLOCKS_APART));
    phy_setting_vif.finish_pause();
    wait_clocks(CLOCKS_APART);
  endtask

  local task look_at_all();
    word_t data;
    wait_clocks(CLOCKS_APART);
    access(0, PHY_CAPABILITY, data);
    access(0, LINK_CAPABILITY, data);
    foreach (SETTING_WORDS[i]) access(0, SETTING_WORDS[i], data);
    wait_clocks(CLOCKS_APART);
  endtask
endclass

// Checker of the PHY settings with a planted fault. The fault changes a setting
// between the design and the PHY, or a register value that software reads. The
// checker itself is unchanged and only counts how often the fault could be
// detected
class faulty_setting_checker extends phy_setting_checker;
  localparam int unsigned THRESHOLD_LSB = 16;
  localparam int unsigned INVENTION_GAP = 400;

  local register_fault fault;

  // Writes of a 1 outside of a pause
  local int unsigned late_writes;

  `uvm_component_utils(faulty_setting_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual task run_phase(uvm_phase phase);
    plant();
    fork
      super.run_phase(phase);
      if (fault.kind == RegisterFaultKeepsResume) keep_resume();
      if (fault.kind == RegisterFaultInventsResume) invent_resume();
      if (fault.kind == RegisterFaultKeepsResumeForNextPause) keep_for_next_pause();
    join
  endtask

  local function void plant();
    case (fault.kind)
      RegisterFaultChangesPhySetting:
        for (int unsigned i = 0; i < SETTING_WORD_COUNT; i++)
          phy_setting_vif.given_flip[i] = 1 << pick_bit(setting_word_e'(i));
      RegisterFaultSwapsReportEnables: phy_setting_vif.swaps_reports = 1;
      RegisterFaultExceedsMaxWidth:
        phy_setting_vif.given_high[SettingWordTargetWidth] = LANES_0_TO_15;

      // PHY then compares all Lanes with the threshold of a single one
      RegisterFaultTakesTestAsAggregate: phy_setting_vif.compares_all_lanes_high = 1;
      RegisterFaultChangesChipChoice:
        phy_setting_vif.choice_flip = 1 << $urandom_range($bits(phy_setting_vif.choice_flip)
                                                   - 1);
      RegisterFaultChangesTermination:
        phy_setting_vif.terminated_flip = terminations_s'($urandom_range(3, 1));
      RegisterFaultLosesResume: phy_setting_vif.resume_low = 1;
      default: ;
    endcase
  endfunction

  // On the pins the threshold is in the upper half
  local function int unsigned pick_bit(setting_word_e word);
    int unsigned bits[$];
    if (word == SettingWordThreshold) return $urandom_range(31, THRESHOLD_LSB);
    for (int unsigned i = 0; i < $bits(word_t); i++)
      if (SETTING_BITS[word][i]) bits.push_back(i);
    return bits[$urandom_range(bits.size() - 1)];
  endfunction

  local task keep_resume();
    @(posedge phy_setting_vif.resume_driven);
    phy_setting_vif.resume_high = 1;
  endtask

  // Write outside of a pause ends the next one
  local task keep_for_next_pause();
    forever begin
      int unsigned writes_then = late_writes;
      @(posedge phy_setting_vif.is_paused);
      if (late_writes == writes_then) continue;
      fault.moments++;
      phy_setting_vif.resume_high = 1;
      @(negedge phy_setting_vif.is_paused);
      phy_setting_vif.resume_high = 0;
    end
  endtask

  local task invent_resume();
    forever begin
      repeat ($urandom_range(INVENTION_GAP, 1)) @(posedge phy_setting_vif.clock);
      if (was_resumed || !has_started || phy_setting_vif.resume_request) continue;
      fault.moments++;
      phy_setting_vif.resume_high = 1;
      @(posedge phy_setting_vif.clock);
      phy_setting_vif.resume_high = 0;
    end
  endtask

  // Changes the value that software reads
  virtual function void write_bus(register_bus_item item);
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    if (!item.is_write && fault.kind == RegisterFaultChangesThreshold &&
        item.address == SETTING_WORDS[SettingWordThreshold])
      changed.data ^= 1 << $urandom_range(31, THRESHOLD_LSB);
    if (!item.is_write && fault.kind == RegisterFaultChangesLaneMap &&
        item.address == LANE_MAP)
      changed.data ^= 1 << $urandom_range($bits(phy_setting_vif.lanes_found) - 1);
    if (item.address == SETTING_WORDS[SettingWordInitialization]) begin
      late_writes += 32'(item.is_write && item.data[RESUME] &&
                         item.byte_enable[RESUME_BYTE] &&
                         !phy_setting_vif.is_paused);
      if (!item.is_write && fault.kind == RegisterFaultShowsOldResume)
        changed.data[RESUME] = 1;
    end
    super.write_bus(changed);
  endfunction

  protected virtual function void judge(setting_word_e word, word_t data);
    fault.moments += fault.kind == RegisterFaultChangesPhySetting ||
                     fault.kind == RegisterFaultTakesTestAsAggregate &&
                     word == SettingWordThreshold ||
                     fault.kind == RegisterFaultSwapsReportEnables &&
                     word == SettingWordReport && data[16] != data[18];
    super.judge(word, data);
  endfunction

  protected virtual function void judge_width(word_t given);
    fault.moments += fault.kind == RegisterFaultExceedsMaxWidth;
    super.judge_width(given);
  endfunction

  protected virtual function void judge_thresholds(word_t data);
    fault.moments += fault.kind == RegisterFaultChangesThreshold;
    super.judge_thresholds(data);
  endfunction

  protected virtual function void judge_chip_choice(logic [11:0] actual);
    fault.moments += fault.kind == RegisterFaultChangesChipChoice;
    super.judge_chip_choice(actual);
  endfunction

  protected virtual function void judge_lanes(word_t data);
    fault.moments += fault.kind == RegisterFaultChangesLaneMap;
    super.judge_lanes(data);
  endfunction

  protected virtual function void judge_termination(terminations_s actual);
    fault.moments += fault.kind == RegisterFaultChangesTermination;
    super.judge_termination(actual);
  endfunction

  protected virtual function void judge_resume(logic request);
    fault.moments += fault.kind == RegisterFaultLosesResume;
    super.judge_resume(request);
  endfunction

  protected virtual function void judge_bit_is_0(logic shown);
    fault.moments += fault.kind == RegisterFaultShowsOldResume;
    super.judge_bit_is_0(shown);
  endfunction

  protected virtual function void judge_resume_end(logic request);
    fault.moments += fault.kind == RegisterFaultKeepsResume;
    super.judge_resume_end(request);
  endfunction
endclass

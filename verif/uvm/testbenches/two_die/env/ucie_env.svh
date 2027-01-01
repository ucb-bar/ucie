// Environment of the two dies. Index 0 is die A and 1 is die B. A link
// agent, scoreboard or checker with index i belongs to the direction that die i
// sends.
class ucie_env extends uvm_env;
  ucie_env_cfg           cfg;
  tl_agent               m_register_agent  [NUM_DIES];
  tl_agent               m_request_agent   [NUM_DIES];
  tl_agent               m_memory_agent    [NUM_DIES];
  link_agent             m_link_agent      [NUM_DIES];
  fdi_agent              m_fdi_agent       [NUM_DIES];
  word_agent             m_word_agent      [NUM_DIES];
  tl_scoreboard          m_tl_scoreboard   [NUM_DIES];
  traffic_flow_checker   m_flow_checker    [NUM_DIES];
  word_scoreboard        m_word_scoreboard [NUM_DIES];
  clk_mode_checker       m_clk_checker     [NUM_DIES];
  phase_write_log        phase_writes      [NUM_DIES];
  train_wire_checker     m_train_checker   [NUM_DIES];
  lane_drive_checker     m_drive_checker   [NUM_DIES];
  lane_table_checker     m_table_checker   [NUM_DIES];
  stay_checker           m_stay_checker    [NUM_DIES];
  down_order_checker     m_behind_checker  [NUM_DIES];
  link_status_checker    m_status_checker  [NUM_DIES];
  init_pattern_checker   m_init_checker    [NUM_DIES];
  lane_width_checker     m_width_checker   [NUM_DIES];
  recal_checker          m_recal_checker   [NUM_DIES];
  word_stage_checker     m_stage_checker   [NUM_DIES];
  rx_clk_cal_checker     m_cal_checker     [NUM_DIES];
  link_down_checker      m_down_checker    [NUM_DIES];
  pm_checker             m_pm_checker      [NUM_DIES];
  rdi_pm_checker         m_rdi_pm_checker  [NUM_DIES];
  one_request_checker    m_one_checker     [NUM_DIES];
  adapter_answer_checker m_answer_checker  [NUM_DIES];
  reg_access_checker     m_reg_checker     [NUM_DIES];
  unheard_checker        unheard           [NUM_DIES];
  raw_format_checker     m_raw_checker     [NUM_DIES];
  param_checker          m_param_checker   [NUM_DIES];
  active_order_checker   m_order_checker   [NUM_DIES];
  rdi_active_checker     m_entry_checker   [NUM_DIES];
  test_request_checker   m_test_checker    [NUM_DIES];
  phy_port_agent         m_phy_port_agent  [NUM_DIES];
  rate_change_checker    m_rate_checker    [NUM_DIES];
  reset_exit_checker     m_exit_checker    [NUM_DIES];
  sbinit_checker         m_start_checker   [NUM_DIES];
  out_of_reset_checker   m_leave_checker   [NUM_DIES];
  pattern_checker        m_pattern_checker [NUM_DIES];
  link_coverage          coverage          [NUM_DIES];
  link_life_coverage     life              [NUM_DIES];
  train_log              log               [NUM_DIES];
  ucie_reg_block         regs              [NUM_DIES];
  end_checker            m_end_checker;
  ucie_virtual_sequencer vsequencer;

  local tl_reg_adapter                   adapter   [NUM_DIES];
  local uvm_reg_predictor #(tl_seq_item) predictor [NUM_DIES];

  `uvm_component_utils(ucie_env)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(ucie_env_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("no_cfg", "no ucie_env_cfg for the environment")
    foreach (m_register_agent[i]) build_die(i, ucie_env_cfg::die_name(i));
    vsequencer = ucie_virtual_sequencer::type_id::create("vsequencer", this);
    vsequencer.cfg = cfg;
    m_end_checker = end_checker::type_id::create("m_end_checker", this);
    m_end_checker.cfg = cfg;
  endfunction

  local function void build_die(int i, string die);
    uvm_config_db#(tl_agent_cfg)::set(this, {die, "_reg"}, "cfg",
                                      cfg.register_cfg[i]);
    uvm_config_db#(tl_agent_cfg)::set(this, {die, "_req"}, "cfg",
                                      cfg.request_cfg[i]);
    uvm_config_db#(tl_agent_cfg)::set(this, {die, "_mem"}, "cfg",
                                      cfg.memory_cfg[i]);
    uvm_config_db#(link_agent_cfg)::set(this, {die, "_link"}, "cfg",
                                        cfg.link_cfg[i]);
    m_register_agent[i] = tl_agent::type_id::create({die, "_reg"}, this);
    m_request_agent[i] = tl_agent::type_id::create({die, "_req"}, this);
    m_memory_agent[i] = tl_agent::type_id::create({die, "_mem"}, this);
    m_link_agent[i] = link_agent::type_id::create({die, "_link"}, this);
    m_fdi_agent[i] = fdi_agent::type_id::create({die, "_fdi"}, this);
    m_word_agent[i] = word_agent::type_id::create({die, "_words"}, this);
    m_word_scoreboard[i] = word_scoreboard::type_id::create({die, "_word_score"}, this);
    m_tl_scoreboard[i] = tl_scoreboard::type_id::create({die, "_score"}, this);
    m_flow_checker[i] = traffic_flow_checker::type_id::create({die, "_flow_checker"}, this);
    m_flow_checker[i].die = i;
    m_flow_checker[i].request_tl_vif = cfg.request_cfg[i].tl_vif;
    m_flow_checker[i].memory_tl_vif = cfg.memory_cfg[i].tl_vif;
    m_clk_checker[i] = clk_mode_checker::type_id::create({die, "_clk_checker"}, this);
    m_clk_checker[i].cfg = cfg;
    phase_writes[i] = phase_write_log::type_id::create({die, "_phase_writes"}, this);
    phase_writes[i].cfg = cfg;
    phase_writes[i].die = i;
    m_clk_checker[i].phase_writes = phase_writes[i];
    m_train_checker[i] = train_wire_checker::type_id::create({die, "_train_checker"}, this);
    m_drive_checker[i] = lane_drive_checker::type_id::create({die, "_drive_checker"}, this);
    m_drive_checker[i].cfg = cfg;
    m_table_checker[i] = lane_table_checker::type_id::create({die, "_table_checker"}, this);
    m_table_checker[i].cfg = cfg;
    m_table_checker[i].link_vif = cfg.link_cfg[i].link_vif;
    m_table_checker[i].phy_log_vif = cfg.phy_log_vif[i];
    m_stay_checker[i] = stay_checker::type_id::create({die, "_stay_checker"}, this);
    m_stay_checker[i].cfg = cfg;
    m_stay_checker[i].die = i;
    m_stay_checker[i].phy_log_vif = cfg.phy_log_vif[i];
    m_behind_checker[i] = down_order_checker::type_id::create({die, "_behind_checker"}, this);
    m_behind_checker[i].cfg = cfg;
    m_behind_checker[i].die = i;
    m_behind_checker[i].phy_log_vif = cfg.phy_log_vif[i];
    m_behind_checker[i].remote_link_vif = cfg.link_cfg[NUM_DIES-1-i].link_vif;
    m_status_checker[i] = link_status_checker::type_id::create({die, "_status_checker"}, this);
    if (!uvm_config_db#(virtual reg_port_if)::get(
          this, "", {die, "_reg_port"}, m_status_checker[i].register_port_vif))
      `uvm_fatal("no_vif", {"no register port for ", die})
    m_init_checker[i] = init_pattern_checker::type_id::create({die, "_init_checker"}, this);
    m_init_checker[i].cfg = cfg;
    m_init_checker[i].link_vif = cfg.link_cfg[i].link_vif;
    m_width_checker[i] = lane_width_checker::type_id::create({die, "_width_checker"}, this);
    m_width_checker[i].cfg = cfg;
    m_width_checker[i].link_vif = cfg.link_cfg[i].link_vif;
    m_width_checker[i].remote_link_vif = cfg.link_cfg[NUM_DIES-1-i].link_vif;
    m_stage_checker[i] = word_stage_checker::type_id::create({die, "_stage_checker"}, this);
    m_stage_checker[i].cfg = cfg;
    m_stage_checker[i].die = i;
    m_recal_checker[i] = recal_checker::type_id::create({die, "_recal_checker"}, this);
    m_cal_checker[i] = rx_clk_cal_checker::type_id::create({die, "_cal_checker"}, this);
    m_cal_checker[i].cfg = cfg;
    m_cal_checker[i].die_index = i;
    m_cal_checker[i].link_vif = cfg.link_cfg[i].link_vif;
    m_cal_checker[i].phy_words_vif = cfg.phy_words_vif[i];
    m_cal_checker[i].phy_port_vif = cfg.phy_port[i].phy_port_vif;
    m_down_checker[i] = link_down_checker::type_id::create({die, "_down_checker"}, this);

    // Test that breaks the training causes LinkErrors intentionally
    m_down_checker[i].link_error_ok = cfg.cut_valid;
    m_pm_checker[i] = pm_checker::type_id::create({die, "_pm_checker"}, this);
    m_rdi_pm_checker[i] = rdi_pm_checker::type_id::create({die, "_rdi_pm_checker"}, this);
    m_one_checker[i] = one_request_checker::type_id::create({die, "_one_checker"}, this);
    m_answer_checker[i] = adapter_answer_checker::type_id::create({die, "_answer_checker"}, this);
    foreach (m_answer_checker[i].phy_log_vif[j])
        m_answer_checker[i].phy_log_vif[j] = cfg.phy_log_vif[j];
    unheard[i] = unheard_checker::type_id::create({die, "_unheard"}, this);
    unheard[i].phy_log_vif = cfg.phy_log_vif[i];
    m_raw_checker[i] = raw_format_checker::type_id::create({die, "_raw_checker"}, this);
    m_param_checker[i] = param_checker::type_id::create({die, "_param_checker"}, this);
    m_order_checker[i] = active_order_checker::type_id::create({die, "_order_checker"}, this);
    m_order_checker[i].phy_log_vif = cfg.phy_log_vif[i];
    m_down_checker[i].phy_log_vif = cfg.phy_log_vif[i];
    m_entry_checker[i] = rdi_active_checker::type_id::create({die, "_entry_checker"}, this);
    m_entry_checker[i].phy_log_vif = cfg.phy_log_vif[i];
    m_entry_checker[i].link_vif = cfg.link_cfg[i].link_vif;
    m_order_checker[i].queue_time = cfg.sb_queue_time;
    uvm_config_db#(phy_port_cfg)::set(this, {die, "_phy_port"}, "cfg",
                                      cfg.phy_port[i]);
    m_phy_port_agent[i] = phy_port_agent::type_id::create({die, "_phy_port"}, this);
    m_rate_checker[i] = rate_change_checker::type_id::create({die, "_rate_checker"}, this);
    m_rate_checker[i].die = i;
    m_exit_checker[i] = reset_exit_checker::type_id::create({die, "_exit_checker"}, this);
    m_exit_checker[i].phy_port_vif = cfg.phy_port[i].phy_port_vif;
    m_start_checker[i] = sbinit_checker::type_id::create({die, "_start_checker"}, this);
    m_start_checker[i].phy_port_vif = cfg.phy_port[i].phy_port_vif;
    m_leave_checker[i] = out_of_reset_checker::type_id::create({die, "_leave_checker"}, this);
    m_leave_checker[i].phy_port_vif = cfg.phy_port[i].phy_port_vif;
    m_leave_checker[i].link_vif = cfg.link_cfg[i].link_vif;
    m_pattern_checker[i] = pattern_checker::type_id::create({die, "_pattern_checker"}, this);
    m_pattern_checker[i].link_vif = cfg.link_cfg[i].link_vif;
    m_pattern_checker[i].cfg = cfg;
    m_pattern_checker[i].phy_log_vif = cfg.phy_log_vif[i];
    m_test_checker[i] = test_request_checker::type_id::create({die, "_test_checker"}, this);
    m_test_checker[i].cfg = cfg;
    m_reg_checker[i] = reg_access_checker::type_id::create({die, "_reg_checker"}, this);
    coverage[i] = link_coverage::type_id::create({die, "_coverage"}, this);
    life[i] = link_life_coverage::type_id::create({die, "_life"}, this);
    life[i].link_vif = cfg.link_cfg[i].link_vif;
    life[i].cfg = cfg;
    coverage[i].cfg = cfg;
    log[i] = train_log::type_id::create({die, "_log"}, this);
    log[i].die_index = i;
    cfg.log[i] = log[i];
    regs[i] = ucie_reg_block::type_id::create({die, "_regs"});
    regs[i].build();
    regs[i].lock_model();
    adapter[i]   = tl_reg_adapter::type_id::create({die, "_adapter"});
    predictor[i] = uvm_reg_predictor#(tl_seq_item)::type_id::create(
      {die, "_predictor"}, this);
  endfunction

  function void connect_phase(uvm_phase phase);
    foreach (m_register_agent[i]) begin
      int remote_die = NUM_DIES - 1 - i;
      regs[i].default_map.set_sequencer(m_register_agent[i].sequencer, adapter[i]);
      m_status_checker[i].word         = regs[i].word("raw_format_enable");
      m_status_checker[i].word_address = m_status_checker[i].word.get_address();
      predictor[i].map                 = regs[i].default_map;
      predictor[i].adapter             = adapter[i];
      m_register_agent[i].monitor.response_ap.connect(predictor[i].bus_in);

      m_request_agent[i].monitor.request_ap.connect(m_tl_scoreboard[i].sent_export);
      m_request_agent[i].monitor.response_ap.connect(m_tl_scoreboard[i].returned_export);
      m_memory_agent[remote_die].monitor.request_ap.connect(m_tl_scoreboard[i].arrived_export);
      m_memory_agent[remote_die].monitor.response_ap.connect(m_tl_scoreboard[i].answered_export);
      m_flow_checker[i].score = m_tl_scoreboard[i];
      foreach (m_fdi_agent[j]) m_flow_checker[i].fdi[j] = m_fdi_agent[j].monitor;

      m_stage_checker[i].word_vif = m_word_agent[i].word_vif;
      m_word_agent[i].monitor.sent_ap.connect(m_word_scoreboard[i].sent_export);
      m_word_agent[remote_die].monitor.arrived_ap.connect(m_word_scoreboard[i].arrived_export);

      m_link_agent[i].monitor.gap_ap.connect(m_clk_checker[i].analysis_export);
      m_link_agent[i].monitor.gap_ap.connect(coverage[i].gap_export);
      m_link_agent[i].monitor.window_ap.connect(coverage[i].window_export);
      m_link_agent[i].monitor.window_ap.connect(m_train_checker[i].analysis_export);
      m_link_agent[i].monitor.drive_ap.connect(m_drive_checker[i].analysis_export);
      m_link_agent[i].monitor.gap_ap.connect(m_recal_checker[i].analysis_export);
      m_recal_checker[i].link_vif = cfg.link_cfg[i].link_vif;
      m_drive_checker[i].log      = log[i];
      m_table_checker[i].log      = log[i];
      m_init_checker[i].log       = log[i];
      m_width_checker[i].log      = log[i];
      m_link_agent[i].sideband.ap.connect(m_init_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_init_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_width_checker[i].analysis_export);
      m_clk_checker[i].link_vif            = cfg.link_cfg[i].link_vif;
      m_clk_checker[i].remote_rx_queue_vif = cfg.rx_queue_vif[remote_die];
      m_clk_checker[i].log                 = log[i];
      m_link_agent[i].monitor.window_ap.connect(log[remote_die].window_export);
      m_link_agent[i].sideband.ap.connect(log[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(log[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(life[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_clk_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_clk_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_drive_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_drive_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_recal_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_recal_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_cal_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_cal_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_down_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_down_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_pm_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_pm_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_rdi_pm_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_rdi_pm_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_one_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_one_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_answer_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_answer_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_reg_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_reg_checker[remote_die].packet_in_export);
      unheard[i].log       = log[i];
      m_raw_checker[i].log = log[i];
      m_link_agent[i].sideband.ap.connect(m_raw_checker[i].analysis_export);
      m_link_agent[i].sideband.ap.connect(m_param_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_param_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.mended_ap.connect(m_param_checker[remote_die].packet_in_export);
      m_test_checker[i].log = log[i];
      m_pattern_checker[i].log = log[i];
      m_link_agent[i].sideband.ap.connect(m_test_checker[i].analysis_export);
      m_link_agent[i].sideband.ap.connect(m_order_checker[i].analysis_export);
      m_link_agent[i].sideband.ap.connect(m_entry_checker[remote_die].analysis_export);
      m_phy_port_agent[i].monitor.ap.connect(m_rate_checker[i].analysis_export);
      m_link_agent[i].sideband.ap.connect(m_rate_checker[i].packet_out_export);
      m_link_agent[i].sideband.pattern_ap.connect(m_exit_checker[i].analysis_export);
      m_start_checker[i].fdi_vif = m_fdi_agent[i].fdi_vif;
      m_start_checker[i].phy_log_vif = cfg.phy_log_vif[i];
      m_link_agent[i].sideband.pattern_ap.connect(m_start_checker[i].pattern_out_export);
      m_link_agent[i].sideband.pattern_ap.connect(m_start_checker[remote_die].pattern_in_export);
      m_link_agent[i].sideband.pattern_ap.connect(m_leave_checker[remote_die].pattern_export);
      m_link_agent[i].sideband.ap.connect(m_leave_checker[remote_die].analysis_export);
      m_link_agent[i].sideband.ap.connect(m_start_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_start_checker[remote_die].packet_in_export);
      m_link_agent[i].sideband.ap.connect(m_pattern_checker[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(coverage[i].packet_out_export);
      life[i].log = log[i];
      m_link_agent[i].sideband.ap.connect(life[i].packet_out_export);
      m_link_agent[i].sideband.ap.connect(m_pattern_checker[remote_die].packet_in_export);
      m_link_agent[remote_die].sideband.ap.connect(unheard[i].analysis_export);
      m_link_agent[remote_die].sideband.pattern_ap.connect(unheard[i].pattern_export);
      m_fdi_agent[i].monitor.ap.connect(m_pm_checker[i].analysis_export);
      m_fdi_agent[i].monitor.ap.connect(m_rdi_pm_checker[i].analysis_export);
      m_register_agent[i].monitor.request_ap.connect(m_reg_checker[i].analysis_export);
      phase_writes[i].regs = regs[i];
      m_register_agent[i].monitor.request_ap.connect(phase_writes[i].analysis_export);
      m_reg_checker[i].trigger_address =
        regs[i].word("mailbox_trigger").get_address();

      vsequencer.register_sequencer[i] = m_register_agent[i].sequencer;
      vsequencer.request_sequencer[i]  = m_request_agent[i].sequencer;
      vsequencer.memory_sequencer[i]   = m_memory_agent[i].sequencer;
      vsequencer.regs[i]               = regs[i];
      vsequencer.m_clk_checker[i]      = m_clk_checker[i];
      vsequencer.m_status_checker[i]   = m_status_checker[i];
      vsequencer.m_recal_checker[i]    = m_recal_checker[i];
      vsequencer.m_down_checker[i]     = m_down_checker[i];
      vsequencer.m_drive_checker[i]    = m_drive_checker[i];
      vsequencer.m_stay_checker[i]     = m_stay_checker[i];
      m_behind_checker[i].fdi_vif      = m_fdi_agent[i].fdi_vif;
      m_down_checker[i].fdi_vif        = m_fdi_agent[i].fdi_vif;
      vsequencer.m_flow_checker[i]     = m_flow_checker[i];
      vsequencer.m_start_checker[i]    = m_start_checker[i];
      vsequencer.m_exit_checker[i]     = m_exit_checker[i];
      vsequencer.m_pm_checker[i]       = m_pm_checker[i];
      vsequencer.m_rdi_pm_checker[i]   = m_rdi_pm_checker[i];
      vsequencer.m_one_checker[i]      = m_one_checker[i];
      vsequencer.life[i]               = life[i];
      vsequencer.m_answer_checker[i]   = m_answer_checker[i];
      vsequencer.unheard[i]            = unheard[i];
      vsequencer.m_reg_checker[i]      = m_reg_checker[i];
      vsequencer.m_pattern_checker[i]  = m_pattern_checker[i];
      vsequencer.fdi_sequencer[i]      = m_fdi_agent[i].sequencer;
      vsequencer.m_fdi_monitor[i]      = m_fdi_agent[i].monitor;
      vsequencer.m_word_agent[i]       = m_word_agent[i];
      vsequencer.m_word_scoreboard[i]  = m_word_scoreboard[i];

      m_end_checker.fdi_vif[i]         = m_fdi_agent[i].fdi_vif;
      m_end_checker.score[i]           = m_tl_scoreboard[i];
      m_end_checker.word_score[i]      = m_word_scoreboard[i];
      m_end_checker.m_reg_checker[i]   = m_reg_checker[i];
      m_end_checker.m_down_checker[i]  = m_down_checker[i];
      m_end_checker.m_recal_checker[i] = m_recal_checker[i];
      m_end_checker.m_pm_checker[i]    = m_pm_checker[i];
      m_end_checker.unheard[i]         = unheard[i];
    end
    vsequencer.m_end_checker = m_end_checker;
  endfunction
endclass

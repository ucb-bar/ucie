// Handles of both dies for the virtual sequences
class ucie_virtual_sequencer extends uvm_sequencer;
  ucie_env_cfg              cfg;
  tl_sequencer              register_sequencer [NUM_DIES];
  tl_sequencer              request_sequencer  [NUM_DIES];
  tl_sequencer              memory_sequencer   [NUM_DIES];
  uvm_sequencer #(fdi_item) fdi_sequencer      [NUM_DIES];
  fdi_monitor               m_fdi_monitor      [NUM_DIES];
  word_agent                m_word_agent       [NUM_DIES];
  word_scoreboard           m_word_scoreboard  [NUM_DIES];
  ucie_reg_block            regs               [NUM_DIES];
  clk_mode_checker          m_clk_checker      [NUM_DIES];
  link_status_checker       m_status_checker   [NUM_DIES];
  recal_checker             m_recal_checker    [NUM_DIES];
  link_down_checker         m_down_checker     [NUM_DIES];
  lane_drive_checker        m_drive_checker    [NUM_DIES];
  stay_checker              m_stay_checker     [NUM_DIES];
  traffic_flow_checker      m_flow_checker     [NUM_DIES];
  sbinit_checker            m_start_checker    [NUM_DIES];
  reset_exit_checker        m_exit_checker     [NUM_DIES];
  pm_checker                m_pm_checker       [NUM_DIES];
  rdi_pm_checker            m_rdi_pm_checker   [NUM_DIES];
  one_request_checker       m_one_checker      [NUM_DIES];
  adapter_answer_checker    m_answer_checker   [NUM_DIES];
  unheard_checker           unheard            [NUM_DIES];
  reg_access_checker        m_reg_checker      [NUM_DIES];
  pattern_checker           m_pattern_checker  [NUM_DIES];
  link_life_coverage        life               [NUM_DIES];
  end_checker      m_end_checker;

  // Test itself has ended, and the final link check of every run has begun
  bit              last_words;

  `uvm_component_utils(ucie_virtual_sequencer)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass

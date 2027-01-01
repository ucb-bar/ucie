// Software sequences for one die, and the virtual sequences that run both dies
package ucie_seq_pkg;
  import uvm_pkg::*;
  import tl_agent_pkg::*;
  import fdi_agent_pkg::*;
  import word_agent_pkg::*;
  import phy_port_pkg::*;
  import ucie_reg_pkg::*;
  import link_agent_pkg::*;
  import ucie_env_pkg::*;
  `include "uvm_macros.svh"

  // Lanes with a driver, which are data, Valid, Track and the two clocks
  parameter int TX_LANES = UCIE_LANES + 4;

  // Taps of the delay line that moves the forwarded clock
  parameter int GLOBAL_TAPS = 64;

  // Lanes a test result covers, which are data, Valid and three spare bits
  parameter int                    RESULT_LANES = 20;
  parameter int                    VALID_LANE   = UCIE_LANES;
  parameter bit [RESULT_LANES-1:0] VALID_ONLY   = 1 << VALID_LANE;

  // Address bits of the port that takes requests to the far die
  parameter int REQ_ADDR_W = 16;

  // Source of the main clock, as MAIN_CLK_SEL codes it
  typedef enum logic [1:0] {
    MainClkPll8 = 2'd0,
    MainClkPll12 = 2'd1,
    MainClkPll8X2 = 2'd2,
    MainClkBypass = 2'd3
  } main_clk_e;

  // One entry of the rate table, with PLL8 enabled by bit 1 and PLL12 by bit 0
  typedef struct {
    main_clk_e  main_clk;
    logic [1:0] log2_div;
    logic [1:0] pll_en;
  } rate_setup_t;

  // Complete entry of the rate table, with the clock phase that belongs to
  // the rate
  typedef struct packed {
    logic [5:0] term_code;
    logic [2:0] coarse_phase;
    logic [6:0] taps;
    logic       edge_sel;
    main_clk_e  main_clk;
    logic [1:0] log2_div;
    logic [1:0] pll_en;
  } rate_row_t;

  typedef class phase_line;

  `include "fdi_ask_seq.svh"
  `include "ucie_sw_seq.svh"
  `include "ucie_clock_seq.svh"
  `include "ucie_lane_seq.svh"
  `include "ucie_clk_mode_seq.svh"
  `include "lane_sweep.svh"
  `include "phase_line.svh"
  `include "ucie_trainer_seq.svh"
  `include "ucie_basic_trainer_seq.svh"
  `include "burst_settings.svh"
  `include "ucie_burst_trainer_seq.svh"
  `include "ucie_wrong_valid_trainer_seq.svh"
  `include "ucie_left_valid_trainer_seq.svh"
  `include "ucie_phy_words_trainer_seq.svh"
  `include "ucie_repeat_trainer_seq.svh"
  `include "ucie_first_phase_seq.svh"
  `include "ucie_full_trainer_seq.svh"
  `include "ucie_sweep_trainer_seq.svh"
  `include "ucie_abort_trainer_seq.svh"
  `include "ucie_give_up_seq.svh"
  `include "ucie_phy_flags_seq.svh"
  `include "ucie_table_trainer_seq.svh"
  `include "ucie_fixed_trainer_seq.svh"
  `include "ucie_hold_reset_seq.svh"
  `include "ucie_fresh_credits_seq.svh"
  `include "ucie_timing_seq.svh"
  `include "ucie_timeout_seq.svh"
  `include "ucie_status_seq.svh"
  `include "ucie_start_seq.svh"
  `include "ucie_retrain_bit_seq.svh"
  `include "ucie_second_retrain_seq.svh"
  `include "ucie_no_errors_seq.svh"
  `include "ucie_power_seq.svh"
  `include "ucie_reset_values_seq.svh"
  `include "ucie_link_control_seq.svh"
  `include "ucie_die_bringup_seq.svh"
  `include "ucie_retrain_seq.svh"
  `include "ucie_changed_retrain_seq.svh"
  `include "ucie_recal_seq.svh"
  `include "ucie_protocol_seq.svh"
  `include "ucie_link_down_seq.svh"
  `include "ucie_leave_reset_seq.svh"
  `include "ucie_mailbox_seq.svh"
  `include "ucie_refused_seq.svh"
  `include "ucie_own_regs_seq.svh"
  `include "ucie_lost_access_seq.svh"
  `include "fdi_pm_seq.svh"
  `include "fdi_pm_exit_seq.svh"
  `include "tl_traffic_seq.svh"
  `include "word_traffic_seq.svh"
  `include "tl_write_seq.svh"
  `include "tl_burst_seq.svh"
  `include "ucie_base_vseq.svh"
  `include "loose_valid.svh"
  `include "ucie_status_field_seq.svh"
  `include "ucie_link_vseq.svh"
  `include "ucie_gated_vseq.svh"
  `include "ucie_long_pause_vseq.svh"
  `include "ucie_long_active_vseq.svh"
  `include "ucie_retrain_vseq.svh"
  `include "ucie_changed_retrain_vseq.svh"
  `include "ucie_recal_vseq.svh"
  `include "ucie_link_down_vseq.svh"
  `include "new_request.svh"
  `include "ucie_early_down_vseq.svh"
  `include "ucie_down_race_vseq.svh"
  `include "ucie_width_seq.svh"
  `include "ucie_lanes_vseq.svh"
  `include "ucie_words_vseq.svh"
  `include "ucie_word_seq.svh"
  `include "ucie_broken_training_vseq.svh"
  `include "ucie_test_limits_seq.svh"
  `include "ucie_threshold_vseq.svh"
  `include "ucie_lane_repair_seq.svh"
  `include "ucie_link_busy_seq.svh"
  `include "ucie_lane_repair_vseq.svh"
  `include "ucie_status_bit_clear_seq.svh"
  `include "ucie_bw_changed_vseq.svh"
  `include "ucie_mailbox_vseq.svh"
  `include "ucie_held_reset_vseq.svh"
  `include "ucie_mailbox_reset_vseq.svh"
  `include "ucie_mailbox_timeout_vseq.svh"
  `include "ucie_stray_request_vseq.svh"
  `include "ucie_failed_down_vseq.svh"
  `include "ucie_asked_early_vseq.svh"
  `include "ucie_error_held_vseq.svh"
  `include "ucie_error_twice_vseq.svh"
  `include "ucie_late_request_vseq.svh"
  `include "ucie_next_link_vseq.svh"
  `include "ucie_old_trigger_vseq.svh"
  `include "ucie_tries_vseq.svh"
  `include "ucie_start_bit_vseq.svh"
  `include "ucie_retrain_race_vseq.svh"
  `include "ucie_down_in_traffic_vseq.svh"
  `include "ucie_error_status_seq.svh"
  `include "ucie_destination_vseq.svh"
  `include "ucie_error_mask_seq.svh"
  `include "ucie_frame_error_vseq.svh"
  `include "ucie_extra_cycle_vseq.svh"
  `include "ucie_parity_vseq.svh"
  `include "ucie_split_packet_vseq.svh"
  `include "ucie_no_answer_vseq.svh"
  `include "ucie_early_active_vseq.svh"
  `include "ucie_link_event_seq.svh"
  `include "ucie_link_event_vseq.svh"
  `include "ucie_event_retrain_vseq.svh"
  `include "ucie_target_width_vseq.svh"
  `include "ucie_pause_seq.svh"
  `include "ucie_pause_vseq.svh"
  `include "ucie_error_message_vseq.svh"
  `include "ucie_training_access_vseq.svh"
  `include "ucie_busy_active_vseq.svh"
  `include "ucie_overrun_vseq.svh"
  `include "ucie_exchange_stall_vseq.svh"
  `include "ucie_other_offer_vseq.svh"
  `include "ucie_reserved_bits_vseq.svh"
  `include "ucie_unlike_rates_vseq.svh"
  `include "ucie_late_error_vseq.svh"
  `include "ucie_error_in_access_vseq.svh"
  `include "ucie_credit_loss_vseq.svh"
  `include "ucie_credit_end_vseq.svh"
  `include "ucie_credit_rescue_vseq.svh"
  `include "ucie_give_up_vseq.svh"
  `include "ucie_alone_vseq.svh"
  `include "ucie_rdi_pm_vseq.svh"
  `include "ucie_eager_pm_vseq.svh"
  `include "ucie_active_timeout_vseq.svh"
  `include "ucie_old_request_vseq.svh"
  `include "ucie_disable_behind_vseq.svh"
  `include "ucie_disable_sweep_vseq.svh"
  `include "ucie_exchange_retrain_vseq.svh"
  `include "ucie_waiting_remote_vseq.svh"
  `include "ucie_dead_adapter_vseq.svh"
  `include "ucie_pm_vseq.svh"
  `include "ucie_two_pass_vseq.svh"
  `include "ucie_no_lanes_vseq.svh"
  `include "ucie_init_errors_vseq.svh"
  `include "ucie_step_down_vseq.svh"
  `include "ucie_slower_again_vseq.svh"
  `include "ucie_dead_sweep_vseq.svh"
  `include "ucie_state_log_trainer_seq.svh"
  `include "ucie_state_log_seq.svh"
  `include "ucie_error_log_seq.svh"
  `include "ucie_state_log_clear_seq.svh"
  `include "ucie_state_log_vseq.svh"
endpackage

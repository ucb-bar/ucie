`uvm_analysis_imp_decl(_gap)
`uvm_analysis_imp_decl(_window)

// Coverage of the wires of one direction. The monitors sample it, so it counts
// activity that occurred and not activity that was requested.
class link_coverage extends uvm_component;
  uvm_analysis_imp_gap #(clk_gap_item, link_coverage)     gap_export;
  uvm_analysis_imp_window #(link_window, link_coverage)   window_export;
  uvm_analysis_imp_packet_out #(sb_packet, link_coverage) packet_out_export;

  ucie_env_cfg cfg;

  // Burst with the gated clock and the park that follows
  covergroup burst_cg with function sample(int words, int idle_ui, bit level);
    option.per_instance = 1;
    option.comment      = "bursts and the idle UI after them";
    words_cp: coverpoint words {
      bins one   = {1};
      bins two   = {2};
      bins three = {3};
      bins four  = {4};
      bins some  = {[5:16]};
      bins many  = {[17:$]};
    }
    idle_cp: coverpoint idle_ui {
      bins least  = {[8:64]};
      bins short  = {[65:256]};
      bins middle = {[257:1024]};
      bins most   = {[1025:$]};
    }
    level_cp: coverpoint level {
      bins low  = {0};
      bins high = {1};
    }
    words_by_level: cross words_cp, level_cp;
    words_by_idle:  cross words_cp, idle_cp;
  endgroup

  // Training steps in which a test ran on the wires, at each rate
  covergroup training_cg with function sample(ltsm_state_e state, int gts);
    option.per_instance = 1;
    option.comment      = "MBTRAIN sub-states";
    state_cp: coverpoint state {
      bins tested [] = {LtsmStateValVref, LtsmStateDataVref, LtsmStateValTrainCenter,
                        LtsmStateValTrainVref, LtsmStateDataTrainCenter1,
                        LtsmStateDataTrainVref, LtsmStateRxDeskew, LtsmStateDataTrainCenter2,
                        LtsmStateLinkSpeed};
    }
    rate_cp: coverpoint gts {
      bins gts [] = {4, 8, 12, 16, 24, 32};
    }
    state_by_rate: cross state_cp, rate_cp {
      // These two steps always run at the lowest rate
      ignore_bins lowest_only =
        binsof(state_cp) intersect {LtsmStateValVref, LtsmStateDataVref} &&
        !binsof(rate_cp) intersect {4};
    }
  endgroup

  // Messages sent by this die. The remote is a die of the same design, so a
  // message without a hit was never received by either die.
  covergroup message_cg with function sample(logic [15:0] code);
    code_cp: coverpoint code {bins message [] = MESSAGES;}
  endgroup

  `uvm_component_utils(link_coverage)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    gap_export        = new("gap_export", this);
    window_export     = new("window_export", this);
    packet_out_export = new("packet_out_export", this);
    burst_cg          = new();
    training_cg       = new();
    message_cg        = new();
  endfunction

  function void write_packet_out(sb_packet packet);
    if (packet.is_message())
      message_cg.sample({packet.msgcode(), packet.msgsubcode()});
  endfunction

  // Training parks the clock as well, but each burst there is a whole test
  function void write_gap(clk_gap_item t);
    if (t.is_runt()) return;
    if (!cfg.log[0].link_up || t.gap.burst_groups < GROUPS_PER_WORD) return;
    burst_cg.sample(t.gap.burst_groups / GROUPS_PER_WORD,
                    t.length_ui(ucie_env_cfg::exact_ui_ps(t.gap.last_ui)),
                    t.gap.level_p);
  endfunction

  function void write_window(link_window t);
    ltsm_state_e state = LtsmStateValVref;
    int          gts   = cfg.nearest_rate(t.rate_gts());
    do begin
      if (t.step == {"MBTRAIN.", step_name(state)})
        training_cg.sample(state, gts);
      state = state.next();
    end while (state != LtsmStateRepair);
  endfunction
endclass

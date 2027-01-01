// Counts the word clocks between RDI of a die and the port of its PHY, in
// ACTIVE. The controller must not add any delay to the mainband. This is a
// requirement of this controller and not a rule of the spec. The scrambler, the
// Valid framing and the byte order work in the clock in which a word is
// accepted. A received word is passed on in the next clock, at whatever UI of
// the PHY's word it begins. This check fails for an added pipeline stage even
// if the limit for the whole path of a word would still allow it.
class word_stage_checker extends uvm_component;
  localparam int TX_STAGES = 0;
  localparam int RX_STAGES = 1;

  // Shortest pause, in words. A PHY without an additional delay transfers one
  // word per clock.
  localparam real PAUSE    = 1.5;

  virtual word_if word_vif;
  ucie_env_cfg    cfg;
  int             die;

  local int unsigned taken;
  local int unsigned arrived;
  local int          longest;

  `uvm_component_utils(word_stage_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    fork
      watch_tx();
      watch_rx();
    join
  endtask

  local function bit in_active();
    return cfg.log[die].state() == LtsmStateActive;
  endfunction

  local task watch_tx();
    forever begin
      @(word_vif.tx_cb);
      if (!in_active() || word_vif.tx_cb.tx_valid !== 1'b1 ||
          word_vif.tx_cb.tx_ready !== 1'b1) continue;
      taken++;
      if (word_vif.tx_cb.phy_tx_valid === '0)
        `uvm_error("word_stage_tx", $sformatf(
          "expected a word at the PHY of %s %0d clocks after RDI, actual none",
          ucie_env_cfg::die_name(die), TX_STAGES))
    end
  endtask

  // Only the first word after a pause shows the length of the path. On half the
  // Lanes a word takes two transfers.
  local task watch_rx();
    bit      idle, under_way;
    int      age;
    realtime last_word_at;
    forever begin
      int limit = RX_STAGES * UCIE_LANES / $countones(cfg.log[die].rx_lanes());
      @(word_vif.rx_cb);
      age++;

      // Gated clock can stop without a word clock that samples Valid low
      if ($realtime - last_word_at > PAUSE * UI_PER_WORD * cfg.log[die].ui_ps * 1ps)
        idle = 1;
      last_word_at = $realtime;
      if (under_way && word_vif.rx_cb.rx_valid === 1'b1) begin
        under_way = 0;
        arrived++;
        if (age > longest) longest = age;
        if (age > limit)
          `uvm_error("word_stage_rx", $sformatf(
            "expected %s to take %0d word clocks from its PHY to RDI, actual %0d",
            ucie_env_cfg::die_name(die), limit, age))
      end
      if (word_vif.rx_cb.phy_rx_valid === '0) begin
        idle      = 1;
        under_way = 0;
      end else begin
        if (idle && in_active()) begin
          under_way = 1;
          age       = 0;
        end
        idle = 0;
      end
    end
  endtask

  function void report_phase(uvm_phase phase);
    if (taken + arrived > 0)
      `uvm_info("word_stage", $sformatf(
        {"%0d words of %s went on to its PHY in the clock of RDI, %0d words ",
         "after a pause arrived within %0d word clocks"}, taken,
        ucie_env_cfg::die_name(die), arrived, longest), UVM_LOW)
  endfunction
endclass

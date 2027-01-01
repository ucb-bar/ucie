// Faults around a wrong frame of Valid on an active link. They wait for the
// first wrong frame that die B receives, and change how its Physical Layer
// reports it.

`define FAULT_A_PHY tb.dut_a.u_die.ucie.controller.ucieDigital_logicalPhy
`define FAULT_B_PHY tb.dut_b.u_die.ucie.controller.ucieDigital_logicalPhy
`define FAULT_B_ADAPTER tb.dut_b.u_die.ucie.controller.ucieDigital_d2dAdapter
`define FAULT_B_ENGINE tb.dut_b.u_die.ucie.protocols_engine

task automatic data_error(string name);
  case (name)
    "rdi_error_lost": begin
      force `FAULT_B_PHY.io_rdi_plError = 1'b0;
      planted_before_error();
    end
    "fdi_error_lost": begin
      force `FAULT_B_ADAPTER.io_fdi_plError = 1'b0;
      planted_before_error();
    end
    "word_behind_error": begin
      @(posedge `FAULT_B_PHY.io_clkRst_rxDivClk iff `FAULT_B_PHY.io_rdi_plError === 1'b1);
      @(negedge `FAULT_B_PHY.io_clkRst_rxDivClk);
      force `FAULT_B_PHY.io_rdi_plError = 1'b0;
      force `FAULT_B_PHY.io_rdi_plValid = 1'b1;
      note();
      @(posedge `FAULT_B_PHY.io_clkRst_rxDivClk);
      #(10ps);
      release `FAULT_B_PHY.io_rdi_plError;
      release `FAULT_B_PHY.io_rdi_plValid;
    end
    "error_on_both": begin
      @(posedge `FAULT_B_PHY.io_clkRst_rxDivClk iff `FAULT_B_PHY.io_rdi_plError === 1'b1);
      @(negedge `FAULT_A_PHY.io_clkRst_rxDivClk);
      force `FAULT_A_PHY.io_rdi_plError = 1'b1;
      note();
      @(posedge `FAULT_A_PHY.io_clkRst_rxDivClk);
      #(10ps);
      release `FAULT_A_PHY.io_rdi_plError;
    end

    // Error is repeated while the link is in the Retrain that it caused
    "error_in_retrain": begin
      while (vsequencer.cfg.phy_log_vif[1].rdi_state !== FdiStateRetrain) #(1ns);
      force `FAULT_B_PHY.io_rdi_plError = 1'b1;
      note();
      while (vsequencer.cfg.phy_log_vif[1].rdi_state === FdiStateRetrain) #(1ns);
      release `FAULT_B_PHY.io_rdi_plError;
    end

    // Injected after the request, so that no Adapter requests a Retrain because
    // of it
    "error_unanswered": begin
      realtime since = $realtime;
      while (!vsequencer.cfg.log[1].sent_since("LinkMgmt.RDI.Req.Retrain",
                                                since)) #(1ns);
      @(negedge `FAULT_B_PHY.io_clkRst_rxDivClk);
      force `FAULT_B_PHY.io_rdi_plError = 1'b1;
      note();
      @(posedge `FAULT_B_PHY.io_clkRst_rxDivClk);
      #(10ps);
      release `FAULT_B_PHY.io_rdi_plError;
    end
    "retrain_unstalled": begin
      wait_state(LtsmStateActive);
      force `FAULT_B_PHY.io_rdi_plStallReq = 1'b0;
      force `FAULT_B_PHY.io_rdi_lpStallAck = 1'b1;
      note();
      #(200us);
      release `FAULT_B_PHY.io_rdi_plStallReq;
      release `FAULT_B_PHY.io_rdi_lpStallAck;
    end

    // Good word after the Retrain is lost, so words are missing at two
    // positions
    "word_behind_lost": begin
      wait (tb.a_link.noise_valid);
      while (vsequencer.cfg.phy_log_vif[1].rdi_state !== FdiStateRetrain) #(1ns);
      while (vsequencer.cfg.phy_log_vif[1].rdi_state !== FdiStateActive) #(1ns);
      repeat (3) @(posedge `FAULT_B_PHY.io_clkRst_rxDivClk iff
                   `FAULT_B_PHY.io_rdi_plValid === 1'b1);
      @(negedge `FAULT_B_PHY.io_clkRst_rxDivClk iff `FAULT_B_PHY.io_rdi_plValid === 1'b1);
      force `FAULT_B_PHY.io_rdi_plValid = 1'b0;
      note();
      @(posedge `FAULT_B_PHY.io_clkRst_rxDivClk);
      #(10ps);
      release `FAULT_B_PHY.io_rdi_plValid;
    end

    // One error on RDI during ACTIVE, without a cause on the wires
    "error_in_active": begin
      wait_state(LtsmStateActive);
      #(20us);
      @(negedge `FAULT_B_PHY.io_clkRst_rxDivClk);
      force `FAULT_B_PHY.io_rdi_plError = 1'b1;
      note();
      @(negedge `FAULT_B_PHY.io_clkRst_rxDivClk);
      release `FAULT_B_PHY.io_rdi_plError;
    end

    // Gate opens when the main clock slows down for the second time. The
    // tile's model only warns the first time.
    "gate_opens_in_change": begin
      wait (main_clock_log::slow_downs[1] == 2);
      #(100ps);
      note();
      main_clock_log::opens_gate[1] = 1;
      #(1ns);
      main_clock_log::opens_gate[1] = 0;
    end
    "reset_comes_late": begin
      main_clock_log::keeps_reset_low[1] = 1;
      wait (main_clock_log::reset_kept_low[1]);
      note();
    end

    // Wire stays correct, so nothing that the test expects can happen
    "frame_stays_good": begin
      force tb.a_link.noise_valid = 1'b0;
      force tb.b_link.noise_valid = 1'b0;
      note();
    end
    default: ;
  endcase
endtask

task automatic planted_before_error();
  wait (tb.a_link.noise_valid || tb.a_link.extra_left > 0);
  note();
endtask

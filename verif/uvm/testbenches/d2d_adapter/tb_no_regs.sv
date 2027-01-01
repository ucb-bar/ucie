// Adapter without its register block, between a Protocol Layer, a PHY with
// the remote behind it, and a driver that models the registers
module tb_no_regs;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import verif_cfg_pkg::*;
  import layer_types_pkg::*;
  import sideband_packet_pkg::*;
  import adapter_register_types_pkg::*;
  import adapter_test_pkg::*;
  import adapter_pins_pkg::*;

  // Address at which the build places the first block of its register locator
  localparam bit [23:0] FIRST_BLOCK_BASE = 24'h1000;

  localparam adapter_design_s DESIGN = '{
    timeout: ADAPTER_TIMEOUT, linkerror: LINK_ERROR_MIN,
    pm_watch: PM_NAK_FLOOR, pm_answer: PM_DEADLINE,
    config_credits: CREDITS,
    has_data_clocks: SEPARATE, has_report_pins: 1, has_retimer_pins: 0,
    plays_registers: 1, first_block_base: FIRST_BLOCK_BASE
  };

  // Design stretches the reset, and all modules around it use the stretched
  // one
  wire reset;
  logic power_on_reset = 1;
  adapter_settings_s settings;
  adapter_reports_s reports;

  clock_reset_if clock_reset ();
  fdi_if fdi (
    .clock (clock_reset.clock),
    .reset (reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock)
  );
  rdi_if rdi (
    .clock (clock_reset.clock),
    .reset (reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock)
  );
  assign rdi.phy_data_clock = clock_reset.receive_clock_source;
  assign fdi.phy_data_clock = clock_reset.receive_clock_source;
  assign clock_reset.word_waits = rdi.pl_valid || rdi.pl_error;

  // "Clock gating is not permitted in LinkError state", nor in Active or in a
  // stall. In other states a PHY may pause it, as for a new rate or phase. The
  // fault that keeps FDI up in an exit needs a running clock, as the checker
  // doesn't count a pause. Its run without the fault has the same clocks
  bit has_exit_fault;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    has_exit_fault = name inside {"access_fault_keeps_fdi_up_in_exit",
                                  "access_fault_keeps_fdi_up_after_pass",
                                  "access_fault_takes_second_round_trip"};
  end
  assign clock_reset.transmit_is_needed =
      layer_types_pkg::is_active(rdi.pl_state_sts) ||
      rdi.pl_state_sts === layer_types_pkg::StatusLinkError ||
      rdi.pl_stallreq || rdi.lp_stallack || has_exit_fault;

  adapter_register_if registers (
    .clock (clock_reset.clock),
    .reset (reset)
  );
  register_target_if register_target (
    .clock (clock_reset.clock),
    .reset (reset)
  );

  mailbox_if mailbox (
    .clock (clock_reset.clock),
    .reset (reset),
    .link_reset (settings.link_reset)
  );

  initial begin
    @(negedge clock_reset.reset);
    power_on_reset = 0;
  end

  // Fault that hides an exit of FDI from the PHY, until the Protocol Layer
  // requests the next link
  bit hides_exits;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    hides_exits = name == "access_fault_hides_old_exit" && !$test$plusargs("no_fault");
  end
  always @(hides_exits, fdi.pl_state_sts, fdi.lp_state_req)
    if (hides_exits &&
        fdi.pl_state_sts inside {StatusLinkReset, StatusDisabled} &&
        fdi.lp_state_req != RequestActive)
      force rdi.lp_state_req = RequestNop;
    else if (hides_exits) release rdi.lp_state_req;

  // Gate that opens one control clock too late for an error without a word
  localparam int unsigned LATE_EDGES = 2;
  bit drops_errors;
  int unsigned edges_open;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    drops_errors = name == "access_fault_drops_error_after_opening" &&
                   !$test$plusargs("no_fault");
  end
  always @(posedge clock_reset.clock)
    if (!fdi.pl_rx_active_req || !fdi.lp_rx_active_sts) edges_open <= 0;
    else if (edges_open < LATE_EDGES) edges_open <= edges_open + 1;
  wire hides_error = drops_errors && !fdi.pl_valid && edges_open < LATE_EDGES;
  always @(hides_error)
    if (hides_error) force fdi.pl_error = 0;
    else release fdi.pl_error;

  // After a stall that leaves RDI in Active, the faulty design raises lp_irdy
  // until pl_trdy, or until the clock of its data has sampled the state change.
  // The other fault hides pl_trdy from the design until RDI has left, if FDI is
  // still stalled and no word waits
  localparam int unsigned SYNCHRONIZER_EDGES = 3;
  bit asks_after_stall, misses_ready, misses_early, takes_stalled;
  bit is_asking, is_deaf, was_stalled;
  logic [SYNCHRONIZER_EDGES-1:0] was_active;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));

    // Always assigned, as the simulator starts them with random values
    asks_after_stall = name == "access_fault_requests_after_stall" &&
                       !$test$plusargs("no_fault");
    misses_ready = name == "access_fault_misses_ready_after_stall" &&
                   !$test$plusargs("no_fault");
    misses_early = name == "access_fault_misses_early_ready" &&
                   !$test$plusargs("no_fault");
    takes_stalled = name == "access_fault_takes_ready_under_stall" &&
                    !$test$plusargs("no_fault");
  end
  wire is_rdi_active = rdi.pl_state_sts == StatusActive;
  wire stall_ends = was_stalled && !rdi.lp_stallack && is_rdi_active;
  always @(posedge clock_reset.transmit_clock) begin
    was_active <= {was_active, is_rdi_active};
    was_stalled <= rdi.lp_stallack === 1;
    if (reset || rdi.pl_trdy || rdi.pl_stallreq ||
        !was_active[SYNCHRONIZER_EDGES-1]) is_asking <= 0;
    else if (stall_ends && asks_after_stall) is_asking <= 1;

    // Design may release FDI in another way, and the fault ends then
    if (reset || !is_rdi_active || !fdi.pl_stallreq) is_deaf <= 0;
    else if (stall_ends && misses_ready && !rdi.lp_valid &&
             fdi.pl_stallreq && fdi.lp_stallack) is_deaf <= 1;
    if (is_asking && rdi.pl_state_sts == StatusReset)
      adapter_pins_pkg::asked_in_reset++;
  end
  always @(is_asking)
    if (is_asking) force rdi.lp_irdy = 1;
    else release rdi.lp_irdy;

  // Another fault hides pl_trdy until lp_stallack has fallen, like the one
  // before, and the last one treats the pl_trdy that it sampled during the
  // stall as the one that follows it
  wire is_deaf_early = (misses_early || misses_ready) &&
                       rdi.lp_stallack === 1 && rdi.pl_stallreq === 0 &&
                       is_rdi_active;
  bit was_ready_stalled, was_requested, recalls_ready;
  always @(posedge clock_reset.transmit_clock) begin
    was_requested <= rdi.pl_stallreq === 1;
    if (reset || !is_rdi_active) was_ready_stalled <= 0;
    else if (rdi.pl_stallreq === 1)
      was_ready_stalled <= was_ready_stalled || rdi.pl_trdy === 1;
    recalls_ready <= takes_stalled && was_requested &&
                     rdi.pl_stallreq === 0 && was_ready_stalled &&
                     is_rdi_active && !recalls_ready;
  end

  // Only the design gets this value, and the monitors sample the real one of
  // the PHY
  wire heard_ready = is_deaf || is_deaf_early ? 0 : recalls_ready ? 1
                                                                  : rdi.pl_trdy;

  // Faults in the design itself. The wait before a PMNAK ends at once, the
  // PMNAK never becomes due, no access of the mailbox ever ends, or an answer
  // to one of them is lost
  bit ignores_stall, loses_answer, takes_late_stall, clears_tags;

  // Mailbox accepts no new access after software has reset the link
  bit takes_no_access, is_mailbox_shut;
  wire mailbox_ready;
  always @(posedge clock_reset.clock)
    if (reset) is_mailbox_shut <= 0;
    else if (takes_no_access && settings.link_reset) is_mailbox_shut <= 1;
  assign mailbox.request_ready = mailbox_ready && !is_mailbox_shut;

  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    if (!$test$plusargs("no_fault")) begin
      if (name == "access_fault_refuses_sleep_early")
        force dut.dut.linkManager.responder.pmFloorLeft = 0;
      if (name inside {"access_fault_holds_access_for_ever",
                       "access_fault_holds_access_until_reset"})
        force mailbox.result_valid = 0;
      if (name == "access_fault_refuses_sleep_late")
        force dut.dut.linkManager.responder.pmNakDue = 0;
      if (name == "access_fault_ignores_stall")
        force dut.dut.d2dSideband.mailbox.stallCompletion = 0;

      // Each completion counts for the open request, whichever tag it has
      if (name == "access_fault_takes_answer_of_reset_access")
        force dut.dut.d2dSideband.mailbox.answerTag =
            dut.dut.d2dSideband.mailbox.requestTag;
      if (name == "access_fault_loses_answer")
        force dut.dut.d2dSideband.mailbox.terminalCompletion = 0;
    end
    ignores_stall = name == "access_fault_ignores_stall" && !$test$plusargs("no_fault");
    takes_no_access = name == "access_fault_takes_no_access_after_reset" &&
                      !$test$plusargs("no_fault");
    loses_answer = name == "access_fault_loses_answer" && !$test$plusargs("no_fault");
    takes_late_stall = name == "access_fault_takes_late_stall" &&
                       !$test$plusargs("no_fault");
    clears_tags = name == "access_fault_clears_tags_in_link_reset" &&
                  !$test$plusargs("no_fault");
  end

  // Mailbox clears the tags of its open requests as software resets the
  // link, and gives the next request a tag that the remote still has to answer
  always @(posedge clock_reset.clock)
    if (clears_tags && dut.dut.d2dSideband.mailbox.io_linkReset) begin
      #1ps force dut.dut.d2dSideband.mailbox.openTags = '0;
      #1ps release dut.dut.d2dSideband.mailbox.openTags;
    end

  // Two other faults hide the agreement of both dies on an exit from the
  // design, until RDI has left. One of them also lets FDI enter Active in a
  // stall of RDI
  bit misses_agreement, passes_in_stall;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    misses_agreement = name inside {"access_fault_holds_fdi_for_rdi",
                                    "access_fault_keeps_late_fdi_in_exit"} &&
                       !$test$plusargs("no_fault");
    passes_in_stall = name == "access_fault_keeps_late_fdi_in_exit" &&
                      !$test$plusargs("no_fault");
  end
  always @(misses_agreement, is_rdi_active)
    if (misses_agreement && is_rdi_active) begin
      force dut.dut.linkManager.agreeLinkReset = 0;
      force dut.dut.linkManager.agreeDisabled = 0;
    end else begin
      release dut.dut.linkManager.agreeLinkReset;
      release dut.dut.linkManager.agreeDisabled;
    end
  always @(passes_in_stall, is_rdi_active)
    if (passes_in_stall && is_rdi_active)
      force dut.dut.linkManager.rdiStalling = 0;
    else release dut.dut.linkManager.rdiStalling;

  // Three faults ignore a request of the remote with RDI down, as long as FDI
  // hasn't been in that state while RDI was down. That is the first request
  // since the last link, or a later one
  bit ignores_disable, ignores_linkreset, ignores_second;
  bit was_rdi_down, was_down_before, was_at_linkreset, was_at_disabled;

  // Two more ignore it on a link that has trained since before RDI was back in
  // Reset, if FDI entered the state only during that training
  bit ignores_next, was_linked, began_early;
  bit was_linkreset, was_disabled, early_linkreset, early_disabled;
  wire is_rdi_down = rdi.pl_state_sts inside {StatusLinkReset, StatusDisabled,
                                              StatusLinkError};
  wire is_at_disabled = fdi.pl_state_sts inside {StatusDisabled,
                                                 StatusLinkError};
  wire is_at_linkreset = is_at_disabled ||
                         fdi.pl_state_sts === StatusLinkReset;
  wire is_linked = rdi.pl_inband_pres === 1 || rdi.pl_phyinrecenter === 1;
  wire is_deaf_now = !ignores_next && is_rdi_down &&
                     was_down_before == ignores_second;
  wire is_deaf_on_next = ignores_next && !is_rdi_down && is_linked;
  wire is_deaf_to_disable =
      ignores_disable && (is_deaf_on_next && early_disabled ||
                          is_deaf_now && !was_at_disabled && !is_at_disabled);
  wire is_deaf_to_linkreset =
      ignores_linkreset && (is_deaf_on_next && early_linkreset ||
                            is_deaf_now && !was_at_linkreset &&
                            !is_at_linkreset);
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    if (!$test$plusargs("no_fault")) begin
      ignores_disable = name inside {"access_fault_ignores_late_disable",
                                     "access_fault_ignores_second_disable",
                                     "access_fault_ignores_next_disable"};
      ignores_linkreset = name inside {"access_fault_ignores_late_link_reset",
                                       "access_fault_ignores_next_link_reset"};
    end else begin
      ignores_disable = 0;
      ignores_linkreset = 0;
    end
    ignores_second = name == "access_fault_ignores_second_disable";
    ignores_next = name inside {"access_fault_ignores_next_disable",
                                "access_fault_ignores_next_link_reset"};
    was_linked = 0;
    began_early = 0;
    was_linkreset = 0;
    was_disabled = 0;
    early_linkreset = 0;
    early_disabled = 0;
    was_rdi_down = 0;
    was_down_before = 0;
    was_at_linkreset = 0;
    was_at_disabled = 0;
  end
  always @(posedge clock_reset.clock) begin
    was_rdi_down <= is_rdi_down;
    was_at_linkreset <= is_rdi_down && (was_at_linkreset || is_at_linkreset);
    was_at_disabled <= is_rdi_down && (was_at_disabled || is_at_disabled);
    if (rdi.pl_inband_pres || rdi.pl_phyinrecenter) was_down_before <= 0;
    else if (was_rdi_down && !is_rdi_down) was_down_before <= 1;
    was_linked <= is_linked;
    was_linkreset <= is_at_linkreset;
    was_disabled <= is_at_disabled;
    if (!is_linked) {began_early, early_linkreset, early_disabled} <= '0;
    else begin
      if (!was_linked) began_early <= is_rdi_down;
      if (began_early && is_rdi_down && is_at_linkreset && !was_linkreset)
        early_linkreset <= 1;
      if (began_early && is_rdi_down && is_at_disabled && !was_disabled)
        early_disabled <= 1;
    end
    if (dut.dut.linkManager.responder.io_rx_valid_0)
      adapter_pins_pkg::note_ignored(
          dut.dut.linkManager.responder.io_rx_bits_0[63:0], is_deaf_to_disable,
          is_deaf_to_linkreset);
  end
  always @(is_deaf_to_disable)
    if (is_deaf_to_disable)
      force dut.dut.linkManager.responder.rxReqDisable = 0;
    else release dut.dut.linkManager.responder.rxReqDisable;
  always @(is_deaf_to_linkreset)
    if (is_deaf_to_linkreset)
      force dut.dut.linkManager.responder.rxReqLinkReset = 0;
    else release dut.dut.linkManager.responder.rxReqLinkReset;

  // RDI alone would take FDI to LinkReset
  always @(ignores_linkreset, ignores_next, fdi.pl_state_sts)
    if (ignores_linkreset && !ignores_next &&
        fdi.pl_state_sts === StatusReset)
      force dut.dut.linkManager.takeLinkReset = 0;
    else release dut.dut.linkManager.takeLinkReset;

  // One fault keeps the receiver open permanently once the answer to the
  // remote's exit has left. Another one does so until RDI leaves, if the remote
  // sent its request while our own request for an exit was open. The third one
  // closes it in a stall after the answer
  bit holds_for_ever, lingers_after_both, stays_open;
  bit shuts_in_stall, is_shut;
  initial begin
    holds_for_ever = $test$plusargs("error=access_fault_holds_path_for_ever") &&
                     !$test$plusargs("no_fault");
    shuts_in_stall = $test$plusargs("error=access_fault_shuts_path_in_stall") &&
                     !$test$plusargs("no_fault");
    lingers_after_both = $test$plusargs("error=access_fault_lingers_after_both_answers") &&
                         !$test$plusargs("no_fault");
  end
  always @(posedge clock_reset.clock)
    if (reset) stays_open <= 0;
    else if (holds_for_ever) stays_open <= stays_open ||
                                           adapter_pins_pkg::exit_is_due;
    else if (!is_rdi_active) stays_open <= 0;
    else if (lingers_after_both && adapter_pins_pkg::owes_answer_to_exit &&
             adapter_pins_pkg::awaits_exit_answer) stays_open <= 1;
  always @(posedge clock_reset.clock)
    is_shut <= shuts_in_stall && is_rdi_active &&
               adapter_pins_pkg::exit_is_due && (is_shut || rdi.pl_stallreq);
  always @(stays_open, is_shut)
    if (stays_open) force dut.dut.linkManager.rxQuiesce = 0;
    else if (is_shut) force dut.dut.linkManager.rxQuiesce = 1;
    else release dut.dut.linkManager.rxQuiesce;

  // Two faults are late by a few clocks only, counted here and not by the
  // checker
  localparam int unsigned LATE_BY = 4;
  bit late_without_wait, late_after_wait, keeps_ready_low, was_late;
  int unsigned clocks_waited;
  initial begin
    late_without_wait = $test$plusargs("error=access_fault_answers_late_without_wait") &&
                        !$test$plusargs("no_fault");
    late_after_wait = $test$plusargs("error=access_fault_answers_late_after_wait") &&
                      !$test$plusargs("no_fault");
    keeps_ready_low = $test$plusargs("error=access_fault_keeps_ready_low") &&
                      !$test$plusargs("no_fault");
  end
  wire rdi_word_waits = rdi.pl_stallreq && !rdi.lp_stallack && rdi.lp_valid &&
                        rdi.lp_irdy && !rdi.pl_trdy;
  wire fdi_word_waits = fdi.pl_stallreq && !fdi.lp_stallack && fdi.lp_valid &&
                        fdi.lp_irdy && !fdi.pl_trdy;
  wire is_too_late = adapter_pins_pkg::linkreset_age >
                     adapter_pins_pkg::answer_limit_clocks + clocks_waited +
                     LATE_BY;
  wire keeps_late_answer = adapter_pins_pkg::linkreset_age != 0 &&
                           !is_too_late &&
                           (late_after_wait ||
                            late_without_wait && clocks_waited == 0);
  always @(posedge clock_reset.clock) begin
    was_late <= is_too_late;
    if (reset || adapter_pins_pkg::linkreset_age == 0) clocks_waited <= 0;
    else if (rdi_word_waits || fdi_word_waits)
      clocks_waited <= clocks_waited + 1;
    if (is_too_late && !was_late && late_after_wait == (clocks_waited != 0) &&
        (late_after_wait || late_without_wait))
      adapter_pins_pkg::kept_waiting++;
  end

  // PHY accepts no word any more after the first stall that finds one
  // waiting
  bit stays_not_ready;
  always @(posedge clock_reset.clock)
    if (reset || !keeps_ready_low) stays_not_ready <= 0;
    else if (rdi_word_waits && !stays_not_ready) begin
      stays_not_ready <= 1;
      adapter_pins_pkg::kept_waiting++;
    end
  always @(stays_not_ready)
    if (stays_not_ready) force rdi.pl_trdy = 0;
    else release rdi.pl_trdy;

  // Answer to the remote's LinkReset never leaves, or leaves too late. The
  // first name also stands for AccessFaultNeverAnswersLinkResetOfTraining
  bit never_answers, answers_late;
  initial begin
    never_answers = $test$plusargs("error=access_fault_never_answers_link_reset") &&
                    !$test$plusargs("no_fault");
    answers_late = $test$plusargs("error=access_fault_answers_link_reset_late") &&
                   !$test$plusargs("no_fault");
  end
  wire keeps_answer = never_answers || keeps_late_answer ||
                      answers_late &&
                      !adapter_pins_pkg::linkreset_answer_is_late;

  // One of them holds from time 0 on, without a change that could trigger the
  // block
  initial
    forever begin
      if (keeps_answer) force dut.dut.linkManager.responder.oweRspLinkReset = 0;
      else release dut.dut.linkManager.responder.oweRspLinkReset;
      @(keeps_answer);
    end
  initial
    if ($test$plusargs("error=access_fault_never_answers_disable") &&
        !$test$plusargs("no_fault"))
      force dut.dut.linkManager.responder.oweRspDisable = 0;

  // Two more faults delay a reaction of the design to one clock more than the
  // checker allows. The result of an access arrives as its time ends, and then
  // FDI leaves Active for LinkError
  bit keeps_result, keeps_fdi, keeps_fdi_in_exit, repeats_trip;
  bit keeps_pass, is_pass_over, keeps_late_exit;
  wire design_result_valid;

  // Signals that show a link to the Protocol Layer follow the state
  wire [3:0] design_pl_state_sts;
  wire design_pl_inband_pres, design_pl_phyinrecenter, design_pl_protocol_vld;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    keeps_result = name == "access_fault_waits_too_long" && !$test$plusargs("no_fault");
    keeps_fdi = name == "access_fault_keeps_fdi_up" && !$test$plusargs("no_fault");
    keeps_late_exit = name == "access_fault_keeps_late_fdi_in_exit" &&
                      !$test$plusargs("no_fault");
    keeps_fdi_in_exit = keeps_late_exit || name == "access_fault_keeps_fdi_up_in_exit" &&
                                           !$test$plusargs("no_fault");
    keeps_pass = name == "access_fault_keeps_fdi_up_after_pass" &&
                 !$test$plusargs("no_fault");
    repeats_trip = name == "access_fault_takes_second_round_trip" &&
                   !$test$plusargs("no_fault");
  end

  // Stall that finds the result of a timeout withdraws it, and the time
  // starts again
  int unsigned clocks_taken_back;
  wire is_stall = &dut.dut.d2dSideband.mailbox.answerStatus;
  wire is_answered = dut.dut.d2dSideband.mailbox.matchingCompletion &&
                     !dut.dut.d2dSideband.mailbox.timeoutExpired;
  wire takes_back = takes_late_stall && is_stall &&
                    dut.dut.d2dSideband.mailbox.completionArrived &&
                    mailbox.result_valid === 1 && mailbox.result_ready !== 1;
  always @(posedge clock_reset.clock) begin
    if (reset) clocks_taken_back <= 0;
    else if (takes_back) clocks_taken_back <= settings.timeout_cycles;
    else if (clocks_taken_back != 0) clocks_taken_back <= clocks_taken_back - 1;
    if (takes_back || is_answered && (is_stall ? ignores_stall : loses_answer))
      adapter_pins_pkg::spoiled_answers++;
  end

  // Answer that doesn't fit its request ends the access, as a refusal or as
  // a success
  `define ADAPTER_DESIGN_MAILBOX dut.dut.d2dSideband.mailbox
  bit ends_with_broken, takes_broken;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    takes_broken = name == "access_fault_takes_broken_answer" && !$test$plusargs("no_fault");
    ends_with_broken = takes_broken || name == "access_fault_ends_with_broken_answer" &&
                                       !$test$plusargs("no_fault");
  end
  wire is_right_answer = `ADAPTER_DESIGN_MAILBOX.expectedSc ||
      `ADAPTER_DESIGN_MAILBOX.urCompletion ||
                         `ADAPTER_DESIGN_MAILBOX.urTimeoutCompletion ||
                         `ADAPTER_DESIGN_MAILBOX.caCompletion;
  wire is_broken_answer = `ADAPTER_DESIGN_MAILBOX.completionArrived && !is_stall &&
                          `ADAPTER_DESIGN_MAILBOX.awaitsAnswer && !is_right_answer &&
                          `ADAPTER_DESIGN_MAILBOX.answerTag == `ADAPTER_DESIGN_MAILBOX.requestTag;
  always @(is_broken_answer, ends_with_broken)
    if (ends_with_broken && is_broken_answer) begin
      force `ADAPTER_DESIGN_MAILBOX.terminalCompletion = 1;
      if (takes_broken) force `ADAPTER_DESIGN_MAILBOX.scCompletion = 1;
    end else if (ends_with_broken) begin
      release `ADAPTER_DESIGN_MAILBOX.terminalCompletion;
      release `ADAPTER_DESIGN_MAILBOX.scCompletion;
    end
  always @(posedge clock_reset.clock)
    if (ends_with_broken && is_broken_answer)
      adapter_pins_pkg::spoiled_answers++;
  `undef ADAPTER_DESIGN_MAILBOX

  // Time itself has ended by then, and half of it is allowed in addition
  wire [31:0] result_hold =
      settings.timeout_cycles / 2 + 1 >
      adapter_env_config::TIMER_TO_REPORT_CLOCKS + 1
          ? settings.timeout_cycles / 2 + 1 -
            adapter_env_config::TIMER_TO_REPORT_CLOCKS
          : 1;
  int unsigned result_clocks, fdi_clocks, follow_clocks, trip_clocks;

  // Test chooses the rate of the clocks
  always @(posedge clock_reset.clock) begin
    follow_clocks <= adapter_env_config::follow_clocks(
        2 * clock_reset.transmit_half_period, 2 * clock_reset.HALF_PERIOD);
    trip_clocks <= !clock_reset.is_separate ? 0
        : adapter_env_config::trip_clocks(2 * clock_reset.receive_half_period,
                                          2 * clock_reset.HALF_PERIOD);
  end
  bit holds_result, holds_fdi;

  // Only an FDI that was up as RDI went down can stay up. For the fault of a
  // late one, only an FDI that wasn't up can
  bit was_fdi_active, was_low;

  // It lasts for its whole time, even if RDI continues to Reset in the meantime
  bit exit_goes_on, receive_clock_stopped;
  wire is_exiting = rdi.pl_state_sts inside {StatusLinkReset,
                                             StatusDisabled};

  // FDI that passed through Active on its way down stays there until RDI is
  // down as well and the time after that has ended
  wire is_kept_pass = keeps_pass && adapter_pins_pkg::passes_active &&
                      !is_pass_over;
  wire is_kept_exit = (keeps_fdi_in_exit || repeats_trip || is_kept_pass) &&
                      (is_exiting || exit_goes_on);
  wire waits_for_exit = is_kept_pass && !is_kept_exit;

  // Checker allows more time once the receive clock has stopped. It may
  // stop just as this fault ends, so where it can stop the longer time applies
  // at once
  bit clock_may_stop;
  initial begin
    string mode;
    void'($value$plusargs("forwarded_clock=%s", mode));
    clock_may_stop = mode != "free_running";
  end
  wire [31:0] exit_clocks =
      follow_clocks + (receive_clock_stopped || clock_may_stop
                           ? adapter_pins_pkg::stopped_clock_clocks
                           : trip_clocks);

  // Second trip begins as the design has finished the first. The answer
  // returns through three flops
  localparam int unsigned FLOPS_BACK = 3;
  int unsigned clocks_after_design;
  wire is_on_second_trip = clocks_after_design < trip_clocks + FLOPS_BACK;

  // FDI that wasn't up yet as RDI entered LinkError has its time from the
  // clock in which it comes up
  bit keeps_late, was_down, came_late;
  int unsigned late_clocks;
  initial keeps_late = $test$plusargs("error=access_fault_keeps_late_fdi_up") &&
                       !$test$plusargs("no_fault");
  wire holds_late = came_late && late_clocks <= follow_clocks;
  always @(posedge clock_reset.clock)
    if (rdi.pl_state_sts !== StatusLinkError) begin
      was_down <= fdi.pl_state_sts !== StatusActive;
      came_late <= 0;
      late_clocks <= 0;
    end else begin
      if (was_down && design_pl_state_sts === StatusActive)
        came_late <= keeps_late;
      if (came_late) late_clocks <= late_clocks + 1;
    end
  wire is_kept = keeps_fdi && rdi.pl_state_sts === StatusLinkError ||
                 is_kept_exit || is_kept_pass;

  // Checker doesn't count these clocks
  wire is_excused = !clock_reset.transmit_gate_is_open ||
                    fdi.pl_stallreq !== fdi.lp_stallack ||
                    fdi.pl_rx_active_req !== fdi.lp_rx_active_sts ||
                    fdi.pl_clk_req !== fdi.lp_clk_ack;
  always @(posedge clock_reset.clock) begin
    if (reset || design_result_valid !== 1) result_clocks <= 0;
    else result_clocks <= result_clocks + 1;
    exit_goes_on <= !reset && holds_fdi && is_kept_exit &&
                    (is_exiting || rdi.pl_state_sts == StatusReset);
    receive_clock_stopped <= is_kept_exit &&
                             (receive_clock_stopped ||
                              clock_reset.gate_is_open === 0);
    if (!is_kept_exit || design_pl_state_sts === StatusActive)
      clocks_after_design <= 0;
    else if (!is_excused) clocks_after_design <= clocks_after_design + 1;
    is_pass_over <= adapter_pins_pkg::passes_active &&
                    (is_pass_over || is_kept_pass && is_kept_exit &&
                                     fdi_clocks > exit_clocks);
    if (!is_kept || waits_for_exit || keeps_late_exit && !was_fdi_active)
      fdi_clocks <= 0;
    else fdi_clocks <= fdi_clocks + !(is_kept_exit && is_excused);
  end
  always_comb begin
    holds_result = keeps_result &&
                   design_result_valid === 1 &&
                   result_clocks < result_hold;
    holds_fdi = holds_late || is_kept && was_fdi_active &&
                (waits_for_exit ? 1 :
                 repeats_trip ? is_on_second_trip
                              : fdi_clocks <= (is_kept_exit ? exit_clocks
                                                            : follow_clocks));
  end
  always @(posedge clock_reset.clock)
    if (!is_kept || waits_for_exit) begin
      was_fdi_active <= !keeps_late_exit && fdi.pl_state_sts === StatusActive;
      was_low <= fdi.pl_state_sts !== StatusActive;
    end else if (keeps_late_exit && was_low &&
                 design_pl_state_sts === StatusActive) was_fdi_active <= 1;

  // Receiver closes so late after an agreed exit that FDI follows just
  // after the time limit of the checker
  wire design_pl_rx_active_req;
  bit shuts_late, was_open;
  int unsigned agreed_clocks, late_edge_clocks;
  wire holds_receiver = shuts_late && was_open &&
                        adapter_pins_pkg::exit_is_due &&
                        rdi.pl_state_sts === StatusActive &&
                        agreed_clocks < follow_clocks + trip_clocks +
                                        late_edge_clocks;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    shuts_late = name == "access_fault_shuts_receiver_late" && !$test$plusargs("no_fault");
  end
  always @(posedge clock_reset.clock) begin
    late_edge_clocks <= adapter_env_config::missed_edge_clocks(
        2 * clock_reset.receive_half_period, 2 * clock_reset.HALF_PERIOD);
    was_open <= !reset && fdi.pl_rx_active_req === 1;
    if (reset || !adapter_pins_pkg::exit_is_due) agreed_clocks <= 0;
    else if (!is_excused && rdi.pl_stallreq === 0 && rdi.lp_stallack === 0)
      agreed_clocks <= agreed_clocks + 1;
  end

  // Two more keep it open for longer than the proven end of an exit once RDI is
  // down, and one of them only starts once the transmit clock has stopped
  localparam int unsigned LINGER_CLOCKS =
      adapter_env_config::RECEIVER_SHUT_CLOCKS + 200;
  bit lingers = 0;
  bit lingers_in_stop = 0;
  bit has_begun;
  int unsigned lingering_clocks, transmit_edges_at_exit;
  wire rdi_went_first = rdi.pl_state_sts inside {StatusLinkReset,
                                                 StatusDisabled} &&
                        layer_types_pkg::is_active(fdi.pl_state_sts);
  wire lingers_open = (lingers || lingers_in_stop && has_begun) && was_open &&
                      rdi_went_first && lingering_clocks < LINGER_CLOCKS;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    lingers = name == "access_fault_lingers_behind_rdi" &&
              !$test$plusargs("no_fault");
    lingers_in_stop = name == "access_fault_lingers_in_transmit_stop" &&
                      !$test$plusargs("no_fault");
  end
  always @(posedge clock_reset.clock)
    if (reset || !rdi_went_first) begin
      has_begun <= 0;
      lingering_clocks <= 0;
      transmit_edges_at_exit <= clock_reset.transmit_edges;
    end else begin
      if (clock_reset.transmit_gate_is_open === 0 &&
          clock_reset.transmit_edges - transmit_edges_at_exit >=
          adapter_env_config::FOLLOW_TRANSMIT_CLOCKS) has_begun <= 1;
      if (lingers || has_begun) lingering_clocks <= lingering_clocks + 1;
    end

  // Two more wait for silences of the receive clock that single edges cut short
  localparam int unsigned FIFTH = 5;
  int unsigned silence = 0;
  bit waits_for_fifth = 0;
  bit waits_for_ever = 0;
  bit clock_was_shut;
  int unsigned seen_edges, lone_edges, silent_clocks;
  wire holds_in_silence = (waits_for_ever || waits_for_fifth &&
                           (lone_edges < FIFTH || silent_clocks < silence)) &&
                          was_open && clock_was_shut &&
                          adapter_pins_pkg::exit_is_due &&
                          rdi.pl_state_sts === StatusActive;
  assign fdi.pl_rx_active_req = design_pl_rx_active_req || holds_receiver ||
                                holds_in_silence || lingers_open;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    silence = adapter_env_config::SILENCE_CLOCKS;
    if ($test$plusargs("no_fault")) name = "";
    waits_for_fifth = name == "access_fault_waits_for_fifth_silence";
    waits_for_ever = name inside {"access_fault_waits_for_ever_in_silence",
                                  "access_fault_waits_for_ever_after_answer"};
  end
  always @(posedge clock_reset.clock) begin
    seen_edges <= clock_reset.receive_edges;
    if (reset || !adapter_pins_pkg::exit_is_due) begin
      clock_was_shut <= 0;
      lone_edges <= 0;
      silent_clocks <= 0;
    end else begin
      if (clock_reset.gate_is_open === 0) clock_was_shut <= 1;
      if (seen_edges == clock_reset.receive_edges)
        silent_clocks <= silent_clocks + 1;
      else begin
        silent_clocks <= 0;
        if (clock_was_shut) lone_edges <= lone_edges + 1;
      end
    end
  end

  // Adapter that keeps an old exit request for the next link receives it
  // again on that link, between two packets. With +only_delays it receives no
  // extra packet, and the packets of the PHY only arrive as late as possible
  // after such a request. With another fault the request of the Protocol Layer
  // for the link is hidden from it
  bit keeps_request, keeps_down, only_delays, was_repeated;
  bit needs_stall, link_was_stalled;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    keeps_request = name == "access_fault_keeps_old_request" && !$test$plusargs("no_fault");
    needs_stall = name == "access_fault_keeps_stalled_link_down";
    keeps_down = (needs_stall || name == "access_fault_keeps_next_link_down") &&
                 !$test$plusargs("no_fault");
    only_delays = $test$plusargs("only_delays") != 0;
  end

  // Three faults handle a longer timeout after a reported one wrongly, until
  // RDI leaves Active
  wire design_timeout_valid;
  wire [3:0] design_timeout_reason;
  wire [2:0] design_timeout_waited_for;
  bit ignores_longer_time, forgets_wait, is_time_ignored, is_wait_forgotten;
  bit reports_early;
  bit was_timeout_valid;

  // Count is 1 for as long as the report has returned
  localparam int unsigned EARLY_REPORT_CLOCKS = 4;
  int unsigned clocks_to_report;
  logic [3:0] last_timeout_reason;
  logic [2:0] last_timeout_waited_for;
  logic [TIMEOUT_BITS-1:0] last_timeout_cycles;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    ignores_longer_time = name == "access_fault_ignores_longer_time" &&
                          !$test$plusargs("no_fault");
    reports_early = name == "access_fault_reports_again_early" &&
                    !$test$plusargs("no_fault");
    forgets_wait = name == "access_fault_forgets_wait_at_write" &&
                   !$test$plusargs("no_fault");
  end
  wire is_time_extended = was_timeout_valid &&
                          settings.timeout_cycles > last_timeout_cycles;
  always @(posedge clock_reset.clock) begin
    last_timeout_cycles <= settings.timeout_cycles;
    was_timeout_valid <= !reset && rdi.pl_state_sts === StatusActive &&
                         design_timeout_valid === 1;
    if (!is_time_ignored && !is_time_extended && clocks_to_report == 0) begin
      last_timeout_reason <= design_timeout_reason;
      last_timeout_waited_for <= design_timeout_waited_for;
    end
    if (reset || rdi.pl_state_sts !== StatusActive) begin
      is_time_ignored <= 0;
      is_wait_forgotten <= 0;
      clocks_to_report <= 0;
    end else if (is_time_extended) begin
      is_time_ignored <= ignores_longer_time;
      is_wait_forgotten <= forgets_wait;
      if (reports_early) clocks_to_report <= EARLY_REPORT_CLOCKS;
      if (ignores_longer_time || reports_early || forgets_wait)
        adapter_pins_pkg::spoiled_extensions++;
    end else if (clocks_to_report > 1) clocks_to_report <= clocks_to_report - 1;
  end
  wire keeps_report = is_time_ignored || clocks_to_report == 1 ||
                      is_time_extended && ignores_longer_time;
  wire hides_timeout = is_wait_forgotten || is_time_extended && forgets_wait;

  // Reason stays wrong for as long as the report is high
  bit blames_linkreset, has_blamed;
  initial blames_linkreset =
      $test$plusargs("error=access_fault_blames_link_reset_for_exchange") &&
      !$test$plusargs("no_fault");
  wire is_blamed = design_timeout_valid === 1 &&
                   (has_blamed || blames_linkreset &&
                    design_timeout_reason === AdapterTimeoutExchange &&
                    fdi.pl_state_sts === StatusReset &&
                    fdi.lp_state_req !== RequestLinkReset);
  always @(posedge clock_reset.clock) begin
    has_blamed <= !reset && is_blamed;
    if (!reset && is_blamed && !has_blamed) adapter_pins_pkg::wrong_reasons++;
  end
  assign reports.timeout_valid = keeps_report ||
                                 design_timeout_valid && !hides_timeout;
  assign reports.timeout_reason =
      is_blamed ? AdapterTimeoutResponse :
      keeps_report ? last_timeout_reason : design_timeout_reason;
  assign reports.timeout_waited_for =
      is_blamed ? AdapterWaitedForLinkReset :
      keeps_report ? last_timeout_waited_for : design_timeout_waited_for;

  wire is_up = rdi.pl_state_sts === StatusActive &&
               fdi.pl_state_sts === StatusActive;
  wire is_repeated, heard_pl_cfg_vld;
  wire [verif_cfg_pkg::NC-1:0] passed_pl_cfg;
  packet_inserter #(.WIDTH(verif_cfg_pkg::NC)) old_request (
    .clock (clock_reset.clock),
    .reset (reset),
    .is_wanted (is_up &&
                (only_delays || keeps_request && !was_repeated &&
                                adapter_pins_pkg::has_old_request)),
    .only_delays (only_delays),
    .header (adapter_pins_pkg::old_request_header),
    .sent_valid (rdi.pl_cfg_vld),
    .sent_word (rdi.pl_cfg[verif_cfg_pkg::NC-1:0]),
    .is_taken (is_repeated),
    .heard_valid (heard_pl_cfg_vld),
    .heard_word (passed_pl_cfg),
    .words_left (adapter_pins_pkg::words_left),
    .words_late (adapter_pins_pkg::words_late)
  );

  // One fault hides the credit in a request of the remote. The parity over the
  // header changes with the bit, so the design has no other reason to report an
  // error
  localparam int unsigned HEADER_WORDS = 64 / verif_cfg_pkg::NC;
  localparam int unsigned CREDIT_BIT = verif_cfg_pkg::NC - 3;
  localparam bit [verif_cfg_pkg::NC-1:0] CREDIT_AND_PARITY =
      verif_cfg_pkg::NC'(3) << CREDIT_BIT;
  bit misses_credit;
  int unsigned words_passed;
  logic [4:0] opcode_passed;
  initial misses_credit = $test$plusargs("error=access_fault_misses_credit_in_request") &&
                          !$test$plusargs("no_fault");
  wire is_credit_hidden = misses_credit && words_passed == HEADER_WORDS - 1 &&
                          is_register_request(opcode_passed) &&
                          passed_pl_cfg[CREDIT_BIT] === 1;
  wire [verif_cfg_pkg::NC-1:0] heard_pl_cfg =
      passed_pl_cfg ^ (is_credit_hidden ? CREDIT_AND_PARITY : 0);
  always @(posedge clock_reset.clock)
    if (reset) words_passed <= 0;
    else if (heard_pl_cfg_vld === 1) begin
      if (words_passed == 0) opcode_passed <= passed_pl_cfg[4:0];
      if (words_passed + 1 ==
          (carries_data(opcode_passed) ? 2 : 1) * HEADER_WORDS)
        words_passed <= 0;
      else words_passed <= words_passed + 1;
      if (is_credit_hidden) adapter_pins_pkg::hidden_credits++;
    end
  always @(posedge clock_reset.clock)
    link_was_stalled <= !reset && adapter_pins_pkg::has_old_request &&
                        (link_was_stalled || rdi.pl_stallreq === 1 &&
                                             fdi.pl_state_sts === StatusReset);
  always @(posedge clock_reset.clock)
    was_repeated <= !reset && adapter_pins_pkg::has_old_request &&
                    (was_repeated || is_repeated);

  bit hides_linkerror, is_linkerror_hidden;
  initial hides_linkerror =
      $test$plusargs("error=access_fault_hides_link_error_of_timeout") &&
      !$test$plusargs("no_fault");
  logic [3:0] rdi_status_past;
  int unsigned clocks_hidden, changes_hidden;
  wire is_link_up = rdi.pl_state_sts inside {StatusActive, StatusRetrain};
  wire has_rdi_changed = rdi.pl_state_sts !== rdi_status_past;
  always @(posedge clock_reset.clock) begin
    rdi_status_past <= rdi.pl_state_sts;

    // PHY may enter LinkError on its own, and one change soon after the
    // timeout is ignored. Neither shows the fault
    if (is_linkerror_hidden && !reset && has_rdi_changed &&
        rdi.pl_state_sts !== StatusLinkError &&
        (clocks_hidden > adapter_env_config::REACTION_CLOCKS ||
         changes_hidden != 0)) adapter_pins_pkg::hidden_linkerrors++;
    if (reset || !hides_linkerror || !is_link_up) begin
      is_linkerror_hidden <= 0;
      clocks_hidden <= 0;
      changes_hidden <= 0;
    end else if (is_linkerror_hidden) begin
      clocks_hidden <= clocks_hidden + 1;
      changes_hidden <= changes_hidden + 32'(has_rdi_changed);
    end else if (reports.timeout_valid &&
                 reports.timeout_reason inside {AdapterTimeoutExchange,
                                                AdapterTimeoutResponse,
                                                AdapterTimeoutActiveEntry})
      is_linkerror_hidden <= 1;
  end
  always @(is_linkerror_hidden)
    if (is_linkerror_hidden) force rdi.lp_linkerror = 0;
    else release rdi.lp_linkerror;

  // Counted on the pins, independently of the checker of the rule
  bit follows_old_request;
  always @(posedge clock_reset.clock)
    if (reset || !keeps_request) follows_old_request <= 0;
    else if (is_repeated) follows_old_request <= 1;
    else if (fdi.pl_state_sts !== StatusActive ||
             fdi.lp_state_req !== RequestActive) begin
      if (follows_old_request && is_rdi_active &&
          fdi.lp_state_req === RequestActive &&
          fdi.pl_state_sts inside {StatusLinkReset, StatusDisabled})
        adapter_pins_pkg::alone_exits++;
      follows_old_request <= 0;
    end

  // One fault ignores Disabled if it replaced LinkReset in Active
  bit drops_disabled, was_dropped;
  logic [3:0] last_lp_state_req;
  initial drops_disabled = $test$plusargs("error=access_fault_drops_later_disabled") &&
                           !$test$plusargs("no_fault");
  wire hears_linkreset = drops_disabled &&
                         fdi.lp_state_req === RequestDisabled &&
                         (was_dropped ||
                          last_lp_state_req === RequestLinkReset &&
                          fdi.pl_state_sts === StatusActive);
  always @(posedge clock_reset.clock) begin
    last_lp_state_req <= fdi.lp_state_req;
    was_dropped <= hears_linkreset;
  end

  wire [3:0] heard_lp_state_req =
      hears_linkreset ? RequestLinkReset :
      keeps_down && adapter_pins_pkg::has_old_request &&
      (link_was_stalled || !needs_stall) &&
      fdi.pl_state_sts === StatusReset &&
      fdi.lp_state_req === RequestActive ? RequestNop : fdi.lp_state_req;

  // Another one stalls FDI once in each LinkError, and ends that stall
  // correctly
  wire design_pl_stallreq;
  bit stalls_in_error, is_stalling, has_stalled;
  initial stalls_in_error = $test$plusargs("error=access_fault_stalls_fdi_in_link_error") &&
                            !$test$plusargs("no_fault");
  assign fdi.pl_stallreq = design_pl_stallreq || is_stalling;
  always @(posedge clock_reset.clock) begin
    if (fdi.pl_state_sts !== StatusLinkError) begin
      is_stalling <= 0;
      has_stalled <= 0;
    end else if (is_stalling) is_stalling <= fdi.lp_stallack !== 1;
    else if (stalls_in_error && !has_stalled && !design_pl_stallreq &&
             fdi.lp_stallack === 0) begin
      is_stalling <= 1;
      has_stalled <= 1;
    end
  end

  assign mailbox.result_valid = design_result_valid && !holds_result &&
                                clocks_taken_back == 0;

  // Three more request Active on RDI in LinkError without a request of the
  // Protocol Layer. One does so in the third clock there. The others keep an
  // earlier request, permanently or for one clock longer than it may last
  bit asks_in_linkerror, holds_request, holds_request_a_clock;
  bit had_request, is_asked_in_error;
  int unsigned clocks_in_error;
  initial begin
    asks_in_linkerror = $test$plusargs("error=access_fault_requests_in_link_error") &&
                        !$test$plusargs("no_fault");
    holds_request = $test$plusargs("error=access_fault_keeps_request_for_good") &&
                    !$test$plusargs("no_fault");
    holds_request_a_clock = $test$plusargs("error=access_fault_keeps_request_a_clock") &&
                            !$test$plusargs("no_fault");
  end
  always @(posedge clock_reset.clock)
    if (reset || rdi.pl_state_sts !== StatusLinkError) begin
      clocks_in_error <= 0;
      is_asked_in_error <= 0;
      had_request <= rdi.lp_state_req === RequestActive;
    end else if (fdi.pl_state_sts === StatusLinkError) begin
      if (clocks_in_error < 3) clocks_in_error <= clocks_in_error + 1;
      is_asked_in_error <= fdi.lp_linkerror === 0 &&
                   (is_asked_in_error || fdi.lp_state_req === RequestActive);
    end
  wire asks_unasked =
      rdi.pl_state_sts === StatusLinkError && !is_asked_in_error &&
      !(fdi.pl_state_sts === StatusLinkError &&
        fdi.lp_state_req === RequestActive) &&
      (asks_in_linkerror && clocks_in_error == 2 ||
       had_request && (holds_request ||
                       holds_request_a_clock && clocks_in_error < 2));
  always @(asks_unasked)
    if (asks_unasked) force rdi.lp_state_req = RequestActive;
    else release rdi.lp_state_req;

  // Two keep RDI in Reset for longer than the Adapter may, one after a start of
  // the Protocol Layer and one with a link that the PHY shows. A third requests
  // Active with neither of them, while the PHY is awake
  localparam int unsigned HELD_CLOCKS = 2 * adapter_env_config::REACTION_CLOCKS;
  localparam int unsigned QUIET_CLOCKS = 32;
  localparam int unsigned UNASKED_CLOCKS = 4;
  bit loses_start, misses_link, starts_unasked;
  int unsigned held_clocks, quiet_clocks;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    if ($test$plusargs("no_fault")) name = "";
    loses_start = name == "access_fault_loses_start";
    misses_link = name == "access_fault_misses_present_link";
    starts_unasked = name == "access_fault_starts_unasked";
  end
  wire is_at_rest = rdi.pl_state_sts === StatusReset &&
                    fdi.pl_state_sts === StatusReset;
  wire holds_start = is_at_rest && held_clocks < HELD_CLOCKS &&
                     (loses_start && rdi.pl_inband_pres === 0 ||
                      misses_link && rdi.pl_inband_pres === 1 &&
                      fdi.lp_state_req === RequestNop);
  wire is_unasked = quiet_clocks >= QUIET_CLOCKS &&
                    quiet_clocks < QUIET_CLOCKS + UNASKED_CLOCKS;
  always @(posedge clock_reset.clock) begin
    if (reset || !is_at_rest) held_clocks <= 0;
    else if (holds_start) held_clocks <= held_clocks + 1;
    if (reset || !is_at_rest || !starts_unasked ||
        rdi.pl_inband_pres !== 0 || fdi.lp_state_req !== RequestNop ||
        rdi.lp_wake_req !== 1 || rdi.pl_wake_ack !== 1) quiet_clocks <= 0;
    else if (quiet_clocks < QUIET_CLOCKS + UNASKED_CLOCKS)
      quiet_clocks <= quiet_clocks + 1;
    if (is_unasked || holds_start && held_clocks == HELD_CLOCKS - 1 &&
                      (misses_link || fdi.lp_state_req === RequestActive))
      adapter_pins_pkg::wrong_starts++;
  end
  always @(holds_start, is_unasked)
    if (is_unasked) force rdi.lp_state_req = RequestActive;
    else if (holds_start) force rdi.lp_state_req = RequestNop;
    else if (loses_start || misses_link || starts_unasked)
      release rdi.lp_state_req;

  // Stall handshake of RDI that stops halfway, for longer than the checker
  // waits
  localparam int unsigned STUCK_CLOCKS = 600;
  bit ignores_rdi_stall, keeps_stall_answer;
  int unsigned stuck_clocks;
  initial begin
    string name;
    void'($value$plusargs("error=%s", name));
    if ($test$plusargs("no_fault")) name = "";
    ignores_rdi_stall = name == "access_fault_ignores_rdi_stall";
    keeps_stall_answer = name == "access_fault_keeps_rdi_stall_answer";
  end
  wire begins_to_stick =
      adapter_pins_pkg::open_stalls == 0 &&
      (ignores_rdi_stall && rdi.pl_stallreq === 1 && rdi.lp_stallack === 0 ||
       keeps_stall_answer && rdi.pl_stallreq === 0 && rdi.lp_stallack === 1 &&
       rdi.pl_state_sts !== StatusActive);
  wire is_stuck = stuck_clocks != 0;
  always @(posedge clock_reset.transmit_clock) begin
    if (reset || stuck_clocks == STUCK_CLOCKS) stuck_clocks <= 0;
    else if (is_stuck || begins_to_stick) stuck_clocks <= stuck_clocks + 1;
    if (stuck_clocks == 1) adapter_pins_pkg::open_stalls++;
  end
  always @(is_stuck)
    if (is_stuck) force rdi.lp_stallack = keeps_stall_answer;
    else release rdi.lp_stallack;

  // After LinkError, FDI enters LinkReset if RDI is in Disabled, and Disabled
  // if RDI is in LinkReset
  bit takes_other, was_linkerror, is_behind_linkerror;
  initial takes_other = $test$plusargs("error=access_fault_takes_other_exit") &&
                        !$test$plusargs("no_fault");
  always @(posedge clock_reset.clock) begin
    was_linkerror <= design_pl_state_sts === StatusLinkError;
    if (reset || design_pl_state_sts === StatusActive)
      is_behind_linkerror <= 0;
    else if (was_linkerror) is_behind_linkerror <= 1;
  end
  logic [3:0] shown_state;
  always_comb begin
    shown_state = design_pl_state_sts;
    if (takes_other && is_behind_linkerror)
      case (design_pl_state_sts)
        StatusLinkReset: shown_state = StatusDisabled;
        StatusDisabled:  shown_state = StatusLinkReset;
        default:         ;
      endcase
  end
  assign fdi.pl_state_sts = holds_fdi ? StatusActive : shown_state;
  assign fdi.pl_inband_pres = holds_fdi || design_pl_inband_pres;
  assign fdi.pl_protocol_vld = holds_fdi || design_pl_protocol_vld;
  assign fdi.pl_phyinrecenter = !holds_fdi && design_pl_phyinrecenter;

  // Raw Format on a die without Retimer or Retry doesn't use these
  assign fdi.pl_retimer_crd = 0;
  assign fdi.pl_dllp_valid = 0;
  assign fdi.pl_flit_cancel = 0;
  assign rdi.lp_retimer_crd = 0;

  assign settings = registers.settings;
  assign registers.reports = reports;

`define ADAPTER_DESIGN_READY heard_ready
`define ADAPTER_FDI_STATE_PIN(PIN) design_``PIN
`define ADAPTER_SEEN_PIN(LAYER, PIN) heard_``PIN
  D2DAdapterView dut (
    .clk (clock_reset.clock),
    .rst (power_on_reset),
    .chip_rst (clock_reset.reset),
`ifndef ONE_DATA_CLOCK
    .tx_clk (clock_reset.transmit_clock),
    .rx_clk (clock_reset.receive_clock),
`endif
    .dom_rst (reset),
    .tx_rst (),
    .rx_rst (),
    .regs_linkState (reports.link_state),
    .regs_rdiState (reports.rdi_state),
    .regs_paramExchSuccess (reports.exchange_passed),
    .regs_invalidParamExchange (reports.exchange_invalid),
    .regs_adapterTimeout_valid (design_timeout_valid),
    .regs_adapterTimeout_bits_enc (design_timeout_reason),
    .regs_adapterTimeout_bits_lsmResponse (design_timeout_waited_for),
    .regs_sideband_parityErrEvent (reports.parity_error),
    .regs_sideband_fdiRxQueuesFull (reports.fdi_packet_lost),
    .regs_sideband_rdiRxQueuesFull (reports.rdi_packet_lost),
    .regs_sideband_invalidRoute (reports.invalid_route),
    .regs_sideband_errMsgFatal (reports.fatal_message),
    .regs_sideband_errMsgNonFatal (reports.nonfatal_message),
    .regs_sideband_errMsgCorrectable (reports.correctable_message),
    .regs_sideband_advCapAdapter_valid (reports.capabilities_valid),
    .regs_sideband_advCapAdapter_bits (reports.capabilities),
    .regs_remoteRegAccessTimeout (reports.remote_access_timeout),
    .regs_phyFatalError (reports.phy_fatal_error),
    .regs_phyCorrError (reports.phy_correctable_error),
    .regs_phyNonFatalError (reports.phy_nonfatal_error),
    .regs_remoteRegAccessThreshold (settings.access_threshold),
    .regs_timeoutCycles (settings.timeout_cycles),
    .regs_linkReset (settings.link_reset),
    .regs_swRetrain (settings.retrain),
    .regs_rawFormatEnable (settings.raw_format_enable),
    .regs_internalCorrError (settings.correctable_error),
    .regs_internalNonFatalError (settings.nonfatal_error),
    .regs_internalFatalError (settings.fatal_error),
    .regs_linkDownError (settings.link_down_error),
    .regs_mailboxSideband_req_ready (mailbox_ready),
    .regs_mailboxSideband_req_valid (mailbox.request_valid && !is_mailbox_shut),
    .regs_mailboxSideband_req_bits_opcode (mailbox.request.opcode),
    .regs_mailboxSideband_req_bits_be (mailbox.request.byte_enable),
    .regs_mailboxSideband_req_bits_addr (mailbox.request.address),
    .regs_mailboxSideband_req_bits_wdata (mailbox.request.data),
    .regs_mailboxSideband_resp_ready (mailbox.result_ready &&
                                      !holds_result &&
                                      clocks_taken_back == 0),
    .regs_mailboxSideband_resp_valid (design_result_valid),
    .regs_mailboxSideband_resp_bits_status (mailbox.result.status),
    .regs_mailboxSideband_resp_bits_rdata (mailbox.result.data),
    .regs_mailboxSideband_resp_bits_header (mailbox.result.header),
    .regs_mailboxSideband_resp_bits_headerValid (mailbox.result.has_header),
    .regs_sidebandRegTarget_req_ready (register_target.request_ready),
    .regs_sidebandRegTarget_req_valid (register_target.request_valid),
    .regs_sidebandRegTarget_req_bits_remote (register_target.request.is_remote),
    .regs_sidebandRegTarget_req_bits_write (register_target.request.is_write),
    .regs_sidebandRegTarget_req_bits_is64 (register_target.request.is_64_bit),
    .regs_sidebandRegTarget_req_bits_logicalOffset (
        register_target.request.offset),
    .regs_sidebandRegTarget_req_bits_be (register_target.request.byte_enable),
    .regs_sidebandRegTarget_req_bits_wdata (register_target.request.data),
    .regs_sidebandRegTarget_resp_ready (register_target.response_ready),
    .regs_sidebandRegTarget_resp_valid (register_target.response_valid),
    .regs_sidebandRegTarget_resp_bits_rdata (register_target.response.data),
    .regs_sidebandRegTarget_resp_bits_unsupported (
        register_target.response.is_unsupported),
    .regs_sidebandRegTarget_resp_bits_internalError (
        register_target.response.has_failed),
`include "adapter_interface_connections.svh"
  );

  // Bus of the agents is as wide as the widest one of the spec
  if (verif_cfg_pkg::NC < layer_types_pkg::CONFIG_WIDTH_MAX)
  begin : gen_unused_config_pins
    assign fdi.pl_cfg[layer_types_pkg::CONFIG_WIDTH_MAX-1:
                      verif_cfg_pkg::NC] = '0;
    assign rdi.lp_cfg[layer_types_pkg::CONFIG_WIDTH_MAX-1:
                      verif_cfg_pkg::NC] = '0;
  end

  initial begin
    test_common_pkg::set_time_format();
    uvm_config_db #(virtual fdi_if)::set(null, "uvm_test_top.*", "vif", fdi);
    uvm_config_db #(virtual rdi_if)::set(null, "uvm_test_top.*", "vif", rdi);
    uvm_config_db #(virtual adapter_register_if)::set(
        null, "uvm_test_top.*", "vif", registers);
    uvm_config_db #(virtual mailbox_if)::set(
        null, "uvm_test_top.*", "vif", mailbox);
    uvm_config_db #(virtual register_target_if)::set(
        null, "uvm_test_top.*", "vif", register_target);
    uvm_config_db #(virtual clock_reset_if)::set(
        null, "uvm_test_top", "clock_reset_vif", clock_reset);
    uvm_config_db #(adapter_design_s)::set(
        null, "uvm_test_top*", "design", DESIGN);
    run_test();
  end
endmodule

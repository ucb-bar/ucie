// Coverage of the pins that the PHY drives and the Adapter only receives
class phy_pin_coverage extends uvm_component implements layer_pin_watcher;
  typedef enum int {ErrorEndBeforeState, ErrorEndWithState, ErrorEndCutByLinkError} error_end_e;

  `uvm_component_utils(phy_pin_coverage)

  local int unsigned error_clocks;
  local bit had_word;
  local bit had_gap;
  local bit had_stall;

  // Error on a separate clock can't end at the edge of the state change, so
  // an error that ends this shortly before it counts as lasting to the end of
  // Active
  localparam int unsigned CLOSE_RECEIVE_CLOCKS = 2;
  localparam int unsigned CLOSE_CLOCKS = 8;
  local bit end_is_open;
  local int unsigned receive_clocks_since;
  local int unsigned clocks_since;

  // For a test that has to show that its case occurred
  int unsigned long_errors;
  int unsigned errors_to_the_end;
  local int unsigned errors_seen;
  int unsigned links_lost_in_reset;
  int unsigned links_lost_in_retrain;
  int unsigned late_links;

  covergroup presence with function sample(bit rises, logic [3:0] status,
                                           bit is_asked);
    option.per_instance = 1;
    option.comment = "where pl_inband_pres rises and falls";
    edges: coverpoint rises {
      bins falls = {0};
      bins rises = {1};
    }
    states: coverpoint status {
      bins states[] = {StatusReset, StatusActive, StatusRetrain,
                       StatusLinkReset, StatusDisabled, StatusLinkError};
    }
    asked: coverpoint is_asked;
    edges_in_state: cross edges, states {
      // Pin rises at the end of a training
      ignore_bins up_already = binsof(edges.rises) &&
          binsof(states) intersect {StatusActive, StatusRetrain};
    }
    lost_links: cross edges, states, asked {
      ignore_bins no_loss = binsof(edges.rises) ||
          !binsof(states) intersect {StatusReset, StatusRetrain};
    }
  endgroup

  covergroup framing_errors with function sample(error_end_e ending);
    option.per_instance = 1;
    option.comment = 
        "length of pl_error, words during it and how it ends";
    clocks: coverpoint error_clocks {
      bins one = {1};
      bins two = {2};
      bins some = {[3:8]};
      bins many = {[9:$]};
    }
    endings: coverpoint ending;
    words: coverpoint {had_word, had_gap} {
      bins words_only = {2'b10};
      bins error_only = {2'b01};
      bins both = {2'b11};
    }
    stall: coverpoint had_stall {
      bins none = {0};
      bins open_stall = {1};
    }
    clocks_and_words: cross clocks, words {
      ignore_bins too_short = binsof(clocks.one) && binsof(words.both);
    }
  endgroup

  local bit had_stalled_ready;
  int unsigned exits_after_stalled_ready;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    framing_errors = new();
    presence = new();
  endfunction

  virtual function void restart();
    error_clocks = 0;
    end_is_open = 0;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    bit is_asked = now.lp_state_req === RequestActive;
    bit is_low = is_link_down(now.pl_state_sts) &&
                 now.pl_state_sts !== StatusReset;
    follow_error_end(now.pl_state_sts);
    if (now.pl_inband_pres === past.pl_inband_pres) return;
    presence.sample(now.pl_inband_pres, now.pl_state_sts, is_asked);
    if (now.pl_inband_pres) late_links += is_low;
    else if (now.pl_state_sts == StatusReset) links_lost_in_reset++;
    else if (now.pl_state_sts == StatusRetrain) links_lost_in_retrain++;
  endfunction

  // pl_trdy that toggles while the stall is acknowledged doesn't show the
  // next state
  virtual function void check_transmit_clock(layer_pins_s past,
                                             layer_pins_s now);
    if (!is_active(now.pl_state_sts)) begin
      exits_after_stalled_ready += 32'(had_stalled_ready);
      had_stalled_ready = 0;
    end else if (past.pl_trdy && !now.pl_trdy && now.pl_stallreq &&
                 now.lp_stallack) had_stalled_ready = 1;
    else if (!now.pl_stallreq && !now.lp_stallack && now.pl_trdy)
      had_stalled_ready = 0;
  endfunction

  virtual function void check_receive_clock(layer_pins_s past,
                                            layer_pins_s now);
    if (now.pl_error === 1) begin
      close_error_end(ErrorEndBeforeState);
      if (error_clocks == 0) begin
        had_word = 0;
        had_gap = 0;
        had_stall = 0;
      end
      error_clocks++;
      had_word |= now.pl_valid === 1;
      had_gap |= now.pl_valid !== 1;
      had_stall |= now.pl_stallreq === 1;
    end else if (error_clocks != 0 && !end_is_open) begin
      end_is_open = 1;
      receive_clocks_since = 0;
      clocks_since = 0;
      follow_error_end(now.pl_state_sts);
    end else if (end_is_open) receive_clocks_since++;
  endfunction

  local function void follow_error_end(logic [3:0] status);
    if (!end_is_open) return;
    if (status === StatusLinkError) close_error_end(ErrorEndCutByLinkError);
    else if (!is_active(status)) close_error_end(ErrorEndWithState);
    else if (receive_clocks_since > CLOSE_RECEIVE_CLOCKS ||
             clocks_since > CLOSE_CLOCKS) close_error_end(ErrorEndBeforeState);
    clocks_since++;
  endfunction

  local function void close_error_end(error_end_e ending);
    if (!end_is_open) return;
    note_error_end(ending);
    end_is_open = 0;
    error_clocks = 0;
  endfunction

  local function void note_error_end(error_end_e ending);
    framing_errors.sample(ending);
    errors_seen++;
    long_errors += error_clocks > 1;
    errors_to_the_end += ending == ErrorEndWithState;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    close_error_end(ErrorEndBeforeState);
    if (links_lost_in_reset + links_lost_in_retrain + late_links != 0)
      `uvm_info("lost_links", $sformatf(
          "%0d in Reset, %0d in Retrain, %0d shown too late",
          links_lost_in_reset, links_lost_in_retrain, late_links), UVM_LOW)
    if (errors_seen != 0)
      `uvm_info("framing_errors", $sformatf(
          "%0d of the PHY, %0d longer than a clock, %0d to the end of Active",
          errors_seen, long_errors, errors_to_the_end), UVM_LOW)
  endfunction
endclass

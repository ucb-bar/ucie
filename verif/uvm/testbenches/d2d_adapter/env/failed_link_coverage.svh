// Coverage of the pins of one interface after its link has failed. The Upper
// Layer may hold a word or lp_irdy into LinkError and shortly into the Reset
// that follows, and the Lower Layer may stall in LinkError to drain that
class failed_link_coverage extends uvm_component implements layer_pin_watcher;
  `uvm_component_utils(failed_link_coverage)

  typedef enum int {HeldNothing, HeldReady, HeldWord} held_e;

  // For a test that has to show that its case occurred
  int unsigned words_held;
  int unsigned held_into_reset;
  int unsigned words_drained;
  int unsigned stalls_begun;

  local bit has_failed;
  local int unsigned clocks_in_error;
  local int unsigned clocks_held;
  local held_e held;

  covergroup holds with function sample(int unsigned clocks, held_e what);
    option.per_instance = 1;
    option.comment = "how long a word or lp_irdy outlasts Active in LinkError";
    lengths: coverpoint clocks {
      bins one = {1};
      bins crossing = {[2:4]};
      bins longer = {[5:20]};
      bins longest = {[21:$]};
    }
    kinds: coverpoint what {
      ignore_bins nothing = {HeldNothing};
    }
    both: cross lengths, kinds;
  endgroup

  covergroup resets with function sample(held_e what);
    option.per_instance = 1;
    option.comment = "what is still up in the Reset after LinkError";
    kinds: coverpoint what;
  endgroup

  covergroup stalls with function sample(int unsigned clocks, held_e what,
                                         bit is_ready);
    option.per_instance = 1;
    option.comment = "stalls that begin in LinkError, and what they find";
    starts: coverpoint clocks {
      bins at_once = {[0:2]};
      bins soon = {[3:8]};
      bins later = {[9:$]};
    }
    offers: coverpoint what;
    takes: coverpoint is_ready;
    start_and_offer: cross starts, offers;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    holds = new();
    resets = new();
    stalls = new();
  endfunction

  virtual function void restart();
    has_failed = 0;
    held = HeldNothing;
    clocks_held = 0;
  endfunction

  local function held_e held_on(layer_pins_s pins);
    if (pins.lp_irdy !== 1) return HeldNothing;
    return pins.lp_valid === 1 ? HeldWord : HeldReady;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    bit was_failed = past.pl_state_sts === StatusLinkError;
    has_failed = now.pl_state_sts === StatusLinkError;
    if (!has_failed) begin
      clocks_in_error = 0;
      if (was_failed && now.pl_state_sts === StatusReset) begin
        resets.sample(held_on(now));
        held_into_reset += 32'(held_on(now) != HeldNothing);
      end
      return;
    end
    if (was_failed && now.pl_stallreq && !past.pl_stallreq) begin
      stalls_begun++;
      stalls.sample(clocks_in_error, held_on(now), now.pl_trdy === 1);
    end
    clocks_in_error++;
  endfunction

  virtual function void check_transmit_clock(layer_pins_s past,
                                             layer_pins_s now);
    held_e what = now.pl_state_sts === StatusLinkError ? held_on(now)
                                                        : HeldNothing;
    if (what != held) begin
      if (held != HeldNothing) holds.sample(clocks_held, held);
      words_held += 32'(held == HeldWord);
      clocks_held = 0;
    end
    held = what;
    clocks_held += 32'(what != HeldNothing);
    if (what == HeldWord && now.pl_trdy === 1) words_drained++;
  endfunction

  virtual function void check_receive_clock(layer_pins_s past,
                                            layer_pins_s now);
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (words_held + held_into_reset + stalls_begun != 0)
      `uvm_info("failed_link", $sformatf(
          "%0d words held, %0d into Reset, %0d drained, %0d stalls begun",
          words_held, held_into_reset, words_drained, stalls_begun), UVM_LOW)
  endfunction
endclass

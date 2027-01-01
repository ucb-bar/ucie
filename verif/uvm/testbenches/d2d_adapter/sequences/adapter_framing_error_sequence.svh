// PHY loses words repeatedly, within a word or between two, and shows the
// bad word or only its error, for one clock or for many. The link retrains
// after each
class adapter_framing_error_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned SHORT_ERROR = 2;
  localparam int unsigned HALF = 50;
  localparam int unsigned ALL = 100;

  `uvm_object_utils(adapter_framing_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned words_percent = phy.framing_error_words_percent;
    int unsigned longest = phy.framing_error_most;
    repeat (ROUNDS) begin
      settle();
      phy.framing_error_words_percent = draw_words_percent();
      phy.framing_error_most = $urandom_range(1) ? longest : SHORT_ERROR;
      fork
        send_burst(p_sequencer.fdi_sequencer);
        spoil_burst();
      join
      command_phy(StatusRetrain);
    end
    phy.framing_error_words_percent = words_percent;
    phy.framing_error_most = longest;
    settle();
  endtask

  // During an error words arrive in every clock, in none or in some
  local function int unsigned draw_words_percent();
    randcase
      1: return 0;
      1: return HALF;
      1: return ALL;
    endcase
  endfunction

  local task spoil_burst();
    layer_spoiled_burst_sequence burst =
        layer_spoiled_burst_sequence::type_id::create("burst");
    if (!burst.randomize()) `uvm_fatal("randomize", "burst")
    burst.start(p_sequencer.rdi_sequencer, this);
  endtask
endclass

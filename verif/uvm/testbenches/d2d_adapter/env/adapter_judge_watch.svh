// Counts from the pins alone which words the scoreboard has to check after the
// last reset or lost link. This finds a scoreboard that ignores all of them
class adapter_judge_watch extends judge_watch implements adapter_watcher;
  `uvm_component_utils(adapter_judge_watch)

  adapter_env_config cfg;
  adapter_link_state link;
  adapter_data_scoreboard scoreboard;

  // Words that may still be in flight or at the edge of a stall
  localparam int unsigned ON_THE_WAY = 4;

  local receiver_opening opening;
  local int unsigned owed_down;
  local int unsigned owed_up;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    opening = receiver_opening::type_id::create("opening");
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", opening.fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    opening.run();
  endtask

  protected virtual function bit is_link_up();
    return link.rdi == StatusActive && link.fdi == StatusActive;
  endfunction

  local function void begin_anew();
    note_disturbance();
    owed_down = 0;
    owed_up = 0;
  endfunction

  virtual function void restart();
    begin_anew();
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (is_link_down(link.rdi) && !is_link_down(from)) begin_anew();
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (is_link_down(link.fdi) && !is_link_down(from)) begin_anew();
    if (link.fdi == StatusActive) note_link_up();
  endfunction

  virtual function void note_rdi_event(layer_event item);
  endfunction

  virtual function void note_fdi_event(layer_event item);
  endfunction

  virtual function void note_message(sideband_packet packet);
  endfunction

  virtual function void note_register_event(adapter_register_event item);
  endfunction

  virtual function void note_rdi_word(layer_flit word);
    if (word.direction == LayerDirectionUpward && !word.is_error_alone && is_link_up() &&
        opening.edges_open() != 0) owed_up++;
  endfunction

  virtual function void note_fdi_word(layer_flit word);
    if (word.direction == LayerDirectionDownward && !word.is_error_alone && is_link_up())
      owed_down++;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (cfg.was_cut_short || !is_link_up()) return;

    // Every test brings the link up again and sends words before it ends
    if (owed_down + owed_up == 0)
      `uvm_error("no_words_at_end", $sformatf(
          "expected words after the last disturbance at %0.3f ns, actual none",
          last_disturbance / 1ns))
    judge_words("down", owed_down,
                scoreboard.judged_since(AdapterDataWordDownCorrect));
    judge_words("up", owed_up, scoreboard.judged_since(AdapterDataWordUpCorrect));
  endfunction

  local function void judge_words(string way, int unsigned owed,
                                  int unsigned judged);
    if (judged + ON_THE_WAY < owed)
      `uvm_error("words_not_judged", $sformatf(
          "expected %0d words %s judged since %0.3f ns, actual %0d", owed, way,
          last_disturbance / 1ns, judged))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("words_since", $sformatf(
        "down %0d of %0d, up %0d of %0d judged since disturbance %0d, up 0b%0b",
        scoreboard.judged_since(AdapterDataWordDownCorrect), owed_down,
        scoreboard.judged_since(AdapterDataWordUpCorrect), owed_up, disturbances,
        is_link_up()), UVM_LOW)
  endfunction
endclass

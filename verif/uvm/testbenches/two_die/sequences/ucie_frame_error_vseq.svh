// One UI of Valid is wrong in one frame of the traffic, early or late in the
// frame. The die that receives it has to mark the data as bad, request a
// Retrain and return to ACTIVE with its remote. No data after the wrong frame
// may be passed on as good, and the other direction may lose no word.
class ucie_frame_error_vseq extends ucie_link_vseq;
  localparam string   REQUEST    = "LinkMgmt.RDI.Req.Retrain";

  // Offset from the edge of a UI, so that the wrong level covers one sample
  localparam real INTO_UI    = 0.1;
  localparam int  HALF_FRAME = GROUP_UI / 2;

  // Number of traffic frames ahead of the wrong one. A word has four.
  localparam int FIRST      = 40;
  localparam int LAST       = 400;
  localparam int NUM_WORDS  = 300;
  localparam int SOME_WORDS = 64;

  `uvm_object_utils(ucie_frame_error_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int cases [] = '{0, 1, 2, 3};
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    num_words = SOME_WORDS;
    cases.shuffle();
    foreach (cases[i]) if (links_up())
      spoil_one(cases[i] % NUM_DIES,
                $urandom_range(HALF_FRAME - 1) +
                (cases[i] / NUM_DIES) * HALF_FRAME);
    if (links_up()) send_traffic();
  endtask

  local task spoil_one(int from, int ui);
    int          remote_die  = NUM_DIES - 1 - from;
    int unsigned earlier [NUM_DIES];
    int unsigned on_fdi      = p_sequencer.m_fdi_monitor[remote_die].fdi_vif.errors;
    realtime     spoiled;
    string       description = $sformatf("UI %0d of a frame out of %s wrong", ui,
                                  ucie_env_cfg::die_name(from));
    `uvm_info("valid_frame_error", description, UVM_LOW)
    #(WORDS_REST);
    foreach (cfg.log[i]) begin
      earlier[i] = cfg.phy_log_vif[i].rdi_errors;
      cfg.log[i].retrain_asked.delete();
      cfg.log[i].retrain_agreed.delete();
      p_sequencer.m_word_agent[i].take_over(1);
    end
    p_sequencer.m_word_scoreboard[from].allow_loss(1);
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), 0);
      send_some(0);
      send_some(1);
      spoil_frame(from, ui, spoiled);
    join
    check_answer(description, remote_die, earlier, on_fdi, spoiled);
    foreach (cfg.log[i]) begin
      check_code({description, ", requested"}, i, RetrainCodeNothing, cfg.log[i].retrain_asked);
      check_code({description, ", agreed"}, i, RetrainCodeNothing, cfg.log[i].retrain_agreed);
    end
    void'(check_link_up({"again after ", description}));
    check_rate();
    #(WORDS_LIMIT);
    check_loss(description, from);
    foreach (p_sequencer.m_word_agent[i]) p_sequencer.m_word_agent[i].take_over(0);
  endtask

  local task send_some(int die);
    word_traffic_seq seq = word_traffic_seq::type_id::create("seq");
    seq.bits_alone   = 0;
    seq.random_words = NUM_WORDS;
    seq.start(p_sequencer.m_word_agent[die].sequencer);
  endtask

  local task spoil_frame(int from, int ui, output realtime spoiled);
    virtual link_if link_vif = cfg.link_cfg[from].link_vif;
    realtime        width    = 1000.0 / rate_gts(expected_rate()) * 1ps;
    repeat ($urandom_range(LAST, FIRST)) @(posedge link_vif.tx_valid);
    spoiled = $realtime;
    #((ui + INTO_UI) * width);
    link_vif.noise_valid = 1;
    #(width);
    link_vif.noise_valid = 0;
  endtask

  local function void check_answer(
    string description, int remote_die, int unsigned earlier [NUM_DIES], int unsigned on_fdi,
    realtime spoiled
  );
    int from = NUM_DIES - 1 - remote_die;
    if (cfg.phy_log_vif[remote_die].rdi_errors == earlier[remote_die])
      `uvm_error("frame_no_error", $sformatf(
        "expected pl_error on the RDI of %s with %s, actual none",
        ucie_env_cfg::die_name(remote_die), description))
    if (p_sequencer.m_fdi_monitor[remote_die].fdi_vif.errors == on_fdi)
      `uvm_error("frame_not_on_fdi", $sformatf(
        "expected pl_error on the FDI of %s with %s, actual none",
        ucie_env_cfg::die_name(remote_die), description))
    if (cfg.phy_log_vif[from].rdi_errors != earlier[from])
      `uvm_error("frame_wrong_die", $sformatf(
        "expected no pl_error on the RDI of %s with %s, actual one",
        ucie_env_cfg::die_name(from), description))
    if (!cfg.log[remote_die].sent_since(REQUEST, spoiled) ||
        !cfg.log[remote_die].sent_since(REQUEST, cfg.phy_log_vif[remote_die].rdi_error_at))
      `uvm_error("frame_no_request", $sformatf(
        "expected %s to request a Retrain after its pl_error with %s",
        ucie_env_cfg::die_name(remote_die), description))
  endfunction

  // Bad word and those directly after it are lost, as one consecutive
  // group. The other direction is still checked by its strict scoreboard.
  local function void check_loss(string description, int from);
    word_scoreboard score = p_sequencer.m_word_scoreboard[from];
    int unsigned    lost, places;
    score.end_loss(lost, places);
    `uvm_info("valid_frame_error", $sformatf("%0d words were lost with %s", lost, description),
      UVM_LOW)
    if (lost == 0)
      `uvm_error("frame_word_kept", $sformatf(
        "expected the word of the bad frame not to be given on with %s", description))
    if (places > 1)
      `uvm_error("frame_loss", $sformatf(
        "expected one stretch of lost words with %s, actual %0d", description, places))
  endfunction
endclass

// Software of one die requests a link of 8 Lanes with its target width,
// although all wires are good. The link has to come up with 8 on both dies. It
// has to come up with all 16 again once the target is back at 16 or exceeds the
// capability of the dies.
class ucie_target_width_vseq extends ucie_link_vseq;
  localparam int CODE_X8    = 1;
  localparam int CODE_X16   = 2;
  localparam int SOME_WORDS = 64;

  `uvm_object_utils(ucie_target_width_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int asks = $urandom_range(NUM_DIES - 1);
    fork
      start_memories();
    join_none
    num_words = SOME_WORDS;
    cfg.target_x8[asks] = 1;
    bring_up_and_check();
    check_width(CODE_X8, asks);
    asks = NUM_DIES - 1 - asks;
    if (links_up()) train_with('{default: 0}, CODE_X16, asks);
    if (links_up()) begin
      bit both [NUM_DIES];
      foreach (both[i]) both[i] = i == asks;
      train_with(both, CODE_X8, asks);
    end
    if (links_up()) train_with('{default: 1}, CODE_X8, asks);

    // Wider than the widest link in the die's capability
    cfg.target_too_wide = '{default: 1};
    if (links_up()) train_with('{default: 0}, CODE_X16, asks);
    cfg.target_too_wide = '{default: 0};
  endtask

  local task train_with(bit targets [NUM_DIES], int code, int asks);
    cfg.target_x8 = targets;
    hold_in_reset();
    train_links(1);
    check_rate();
    check_width(code, asks);
    if (check_link_up("with another target width")) send_traffic();
  endtask

  local function void check_width(int code, int asks);
    foreach (cfg.log[i])
      if (cfg.log[i].link_up && cfg.log[i].link_width_code != code)
        `uvm_error("target_width", $sformatf(
          "expected width code %0d of %s with target x8 on %b and %b, actual %0d",
          code, ucie_env_cfg::die_name(i), cfg.target_x8[0], cfg.target_x8[1],
          cfg.log[i].link_width_code))
  endfunction
endclass

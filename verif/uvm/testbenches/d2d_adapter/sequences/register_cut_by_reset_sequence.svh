// Software resets the controller in the middle of a Retrain. If the link has
// become narrower or slower by then, Link Status has to show it. If not, it
// only shows the end of the link
class register_cut_by_reset_sequence extends register_base_sequence;
  typedef enum int {LossWidth, LossSpeed, LossSpeedAndWidth, LossNone} loss_e;

  localparam int unsigned ROUNDS = 3;
  localparam int unsigned FASTEST = 5;
  localparam int unsigned LANES_MOST = 2;
  localparam int unsigned RETRAIN_CLOCKS_MOST = 100;

  // Longer than an event may take to reach the registers
  localparam int unsigned AFTER_CHANGE_LEAST = 12;
  localparam int unsigned AFTER_CHANGE_MOST = 60;
  localparam int unsigned RESET_CLOCKS_LEAST = 4;
  localparam int unsigned RESET_CLOCKS_MOST = 20;

  // Longer than the checkers wait before they judge a bit
  localparam int unsigned SHOW_CLOCKS = 150;

  `uvm_object_utils(register_cut_by_reset_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    loss_e losses[$];
    repeat (ROUNDS) begin
      losses = '{LossWidth, LossSpeed, LossSpeedAndWidth, LossNone};
      losses.shuffle();
      foreach (losses[i]) cut_retrain(losses[i]);
    end
    p_sequencer.rdi_sequencer.cfg.follows_speed = 0;
    settle();
  endtask

  static function void expect_each();
    loss_e loss = loss.first();
    repeat (loss.num()) begin
      situation_log::expect_one(name_of(loss));
      loss = loss.next();
    end
    situation_log::expect_one("interrupt_for_change_alone");
  endfunction

  local static function string name_of(loss_e loss);
    return {"reset_in_retrain_that_", loss.name()};
  endfunction

  local task cut_retrain(loss_e loss);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    bit [1:0] enables = $urandom();
    link_speed_s worse;
    settle();
    take_link_down();
    phy.speed.mode = $urandom_range(FASTEST, 1);
    phy.speed.width = $urandom_range(LANES_MOST, 1);
    phy.follows_speed = 1;
    settle();
    worse = phy.speed;
    if (loss inside {LossWidth, LossSpeedAndWidth}) worse.width--;
    if (loss inside {LossSpeed, LossSpeedAndWidth})
      worse.mode = $urandom_range(worse.mode - 1);
    prepare(enables);
    `uvm_info("cut_by_reset", $sformatf("%s, enables 0b%0b", loss.name(),
                                        enables), UVM_LOW)
    phy.holds_training = 1;
    fork
      command_phy(StatusRetrain);
    join_none
    wait (rdi.status == StatusRetrain);
    wait_clocks($urandom_range(RETRAIN_CLOCKS_MOST));
    phy.speed = worse;
    wait_clocks($urandom_range(AFTER_CHANGE_MOST, AFTER_CHANGE_LEAST));
    if (rdi.status == StatusRetrain) situation_log::note(name_of(loss));
    clock_reset_vif.apply_controller_reset(
        $urandom_range(RESET_CLOCKS_MOST, RESET_CLOCKS_LEAST));
    phy.holds_training = 0;
    wait_clocks(SHOW_CLOCKS);
    look(enables);
  endtask

  local task prepare(bit [1:0] enables);
    word_t data = $urandom();
    data[1:0] = enables;
    access(1, model.notification_control.get_address(), data);
    data = 1 << LINK_STATUS_CHANGED | 1 << BANDWIDTH_CHANGED;
    access(1, model.link_status.get_address(), data);
    wait_clocks(SHOW_CLOCKS);
  endtask

  // Checkers compare the bits with the link, and the interrupt with both
  local task look(bit [1:0] enables);
    word_t data;
    access(0, model.notification_control.get_address(), data);
    access(0, model.link_status.get_address(), data);
    if (data[BANDWIDTH_CHANGED] && enables == 2'b10)
      situation_log::note("interrupt_for_change_alone");
  endtask
endclass

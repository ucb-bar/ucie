// Link degrades in a Retrain and often ends before RDI is in Active again.
// In some rounds software of either side has requested the smaller width,
// requests it too late for this Retrain, or requests the speed to which the
// link degrades
class register_cut_retrain_sequence extends register_base_sequence;
  typedef enum int {EndToActive, EndPhyToLinkReset, EndPhyToDisabled, EndPhyToLinkError,
                EndRemoteToLinkReset, EndRemoteToDisabled,
                EndProtocolToLinkError} end_e;
  typedef enum int {LossWidth, LossSpeed, LossSpeedAndWidth, LossNone} loss_e;
  typedef enum int {RequestNone, RequestRepair, RequestRepairOfRemote, RequestRepairWithoutStart,
                RequestRepairTooLate} request_e;

  localparam int unsigned ROUNDS = 28;
  localparam int unsigned SETTLED_CLOCKS = 150;
  localparam int unsigned AFTER_ENTRY = 40;
  localparam int unsigned BEFORE_END = 40;
  localparam int unsigned AT_ONCE_PERCENT = 30;
  localparam int unsigned REPAIR_PERCENT = 60;
  localparam int unsigned TWICE_PERCENT = 40;
  localparam int unsigned TARGET_PERCENT = 40;
  localparam int unsigned FAULT_PERCENT = 25;
  localparam int unsigned FASTEST = 5;
  localparam int unsigned LANES_MOST = 2;
  localparam int unsigned LAST_CLOCKS = 200;
  localparam int unsigned WAY_DOWN_PERCENT = 20;
  localparam int unsigned USUAL_EXIT = 40;
  localparam int unsigned QUICK_EXIT_LEAST = 5;
  localparam int unsigned QUICK_EXIT_MOST = 15;

  // Set by a test, for a single kind of round
  bit only_ends;
  bit only_repairs;
  bit only_targets;
  bit only_keeps;

  local virtual training_state_if training_state_vif;
  local end_e ends[$];

  // Request that was too late for the last Retrain counts for the next one
  local bit is_pending;

  `uvm_object_utils(register_cut_retrain_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    if (!uvm_config_db #(virtual training_state_if)::get(
            null, "", "training_states", training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
    take_link_down();
    repeat (ROUNDS) begin
      choose_start();
      phy.follows_speed = 1;
      settle();
      if (!only_ends && !only_repairs && !only_targets &&
          happens(WAY_DOWN_PERCENT)) retrain_on_way_down();
      else retrain();
      settle();
      look();

      // Link that is still up starts the next round in its present state
      if ($urandom_range(1)) take_link_down();
    end
    phy.follows_speed = 0;
    settle();
  endtask

  // Pins have no meaning while the link is down
  local task choose_start();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    if (!is_link_down(p_sequencer.rdi_sequencer.link.status) &&
        phy.speed.mode != 0 && phy.speed.width != 0) return;
    take_link_down();
    phy.speed.mode = $urandom_range(FASTEST, 1);
    phy.speed.width = $urandom_range(LANES_MOST, 1);
  endtask

  local task retrain();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    link_speed_s worse = phy.speed;
    end_e how = pick_end();
    loss_e loss;
    request_e request = pick_request();
    bit wants_target;

    // PHY reads the request as its own retrain begins. If it finds one
    // later, only errors of the Lanes let the link continue without another
    // cycle
    if (!std::randomize(loss) with {
          request == RequestRepairTooLate -> loss != LossNone;
          loss dist {[LossWidth:LossSpeedAndWidth] := 3, LossNone := 1};
          only_targets -> loss == LossSpeed;
          only_repairs -> loss == LossWidth;
          only_keeps -> loss == LossNone;
        }) `uvm_fatal("randomize", "loss")
    if (loss inside {LossWidth, LossSpeedAndWidth}) worse.width--;
    if (loss inside {LossSpeed, LossSpeedAndWidth})
      worse.mode = $urandom_range(worse.mode - 1);
    wants_target = only_targets || happens(TARGET_PERCENT);
    `uvm_info("cut_retrain", $sformatf("%s, %s, %s, target 0b%0b", loss.name(),
                                       how.name(), request.name(),
                                       wants_target), UVM_LOW)
    clear_log();
    if (wants_target) aim_at(worse.mode);
    if (request inside {RequestRepair, RequestRepairWithoutStart})
      ask_for_repair(request == RequestRepair);
    phy.holds_training = 1;
    training_state_vif.linkspeed = request == RequestRepairTooLate ? LinkSpeedHasErrors
                                                    : LinkSpeedAny;
    fork
      command_phy(StatusRetrain);
      begin
        wait (p_sequencer.rdi_sequencer.link.status == StatusRetrain);
        if (request == RequestRepairTooLate) begin
          wait (training_state_vif.state == MainStateMbTrain);
          ask_for_repair(1);
        end
        is_pending = request == RequestRepairTooLate;
        wait_clocks($urandom_range(AFTER_ENTRY));
        `uvm_info("cut_retrain", "gets worse", UVM_LOW)
        get_worse(worse, request inside {RequestRepair, RequestRepairOfRemote});
        if (!happens(AT_ONCE_PERCENT)) wait_clocks($urandom_range(BEFORE_END));
        finish(how);
        phy.holds_training = 0;
      end
    join
    training_state_vif.linkspeed = LinkSpeedAny;
  endtask

  // FDI has left Active when the PHY retrains the link once more, and the link
  // degrades in that Retrain before RDI follows FDI
  local task retrain_on_way_down();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    fdi_state_sequence change = fdi_state_sequence::type_id::create("change");
    int unsigned carries_on = phy.carry_on_percent;
    `uvm_info("cut_retrain", "on the way down", UVM_LOW)
    clear_log();

    // Otherwise the remote would take RDI down first
    p_sequencer.partner.exit_hold_clocks = LAST_CLOCKS;
    phy.transition_delay.set_range(QUICK_EXIT_LEAST, QUICK_EXIT_MOST);
    phy.carry_on_percent = 0;
    change.goal = $urandom_range(1) ? RequestLinkReset : RequestDisabled;
    fork
      change.start(p_sequencer.fdi_sequencer, this);
    join_none
    wait (is_link_down(fdi.status));
    command_phy(StatusRetrain);
    fork begin
      fork
        wait (rdi.status === StatusRetrain);
        wait_clocks(LAST_CLOCKS);
      join_any
      disable fork;
    end join
    if (rdi.status === StatusRetrain) phy.speed.width--;
    wait_clocks(LAST_CLOCKS);
    p_sequencer.partner.exit_hold_clocks = 0;
    phy.transition_delay.set_range(0, USUAL_EXIT);
    phy.carry_on_percent = carries_on;
  endtask

  // If the requested repair isn't possible the PHY only lowers the speed. After
  // a completed repair it may still find errors and give up more Lanes without
  // a request
  local task get_worse(link_speed_s worse, bit is_asked);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    bit is_narrower = worse.width != phy.speed.width;
    training_state_vif.next_width_is_asked = is_asked && is_narrower;
    phy.speed = worse;
    if (!is_asked || !is_narrower || only_repairs || worse.width == 0 ||
        !happens(TWICE_PERCENT)) return;
    wait (training_state_vif.speed.width == worse.width);
    wait_clocks($urandom_range(BEFORE_END, 1));
    `uvm_info("cut_retrain", "gives up more Lanes without a request", UVM_LOW)
    phy.speed.width--;
  endtask

  local function request_e pick_request();
    request_e request;
    if (only_repairs || is_pending) return RequestRepair;
    if (only_keeps || !happens(REPAIR_PERCENT)) return RequestNone;
    if (!std::randomize(request) with { request != RequestNone; })
      `uvm_fatal("randomize", "request")
    return request;
  endfunction

  local function end_e pick_end();
    if (ends.size() == 0) begin
      end_e next = next.first();
      repeat (next.num()) begin
        if (!only_ends || next != EndToActive) ends.push_back(next);
        next = next.next();
      end
      ends.shuffle();
    end
    return ends.pop_front();
  endfunction

  // Request of the remote takes FDI down first, and RDI follows
  local task finish(end_e how);
    case (how)
      EndPhyToLinkReset:      command_phy(StatusLinkReset);
      EndPhyToDisabled:       command_phy(StatusDisabled);
      EndPhyToLinkError:      command_phy(StatusLinkError);
      EndProtocolToLinkError: raise_link_error();
      EndRemoteToLinkReset:   leave_with(SidebandMsgLinkMgmtAdapter0ReqLinkReset);
      EndRemoteToDisabled:    leave_with(SidebandMsgLinkMgmtAdapter0ReqDisable);
      default:                ;
    endcase
  endtask

  // Training continues until FDI has left
  local task leave_with(sideband_msg_e message);
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    ask_remote(message, 0);
    fork begin
      fork
        wait (is_link_down(fdi.status));
        wait_clocks(LAST_CLOCKS);
      join_any
      disable fork;
    end join
  endtask

  local task aim_at(bit [2:0] mode);
    word_t data;
    access(0, model.link_control.get_address(), data);
    data[WANTED_LSB +: WANTED_BITS] = mode;
    access(1, model.link_control.get_address(), data);
  endtask

  local task ask_for_repair(bit starts);
    word_t data = $urandom() & LINK_TEST_FIELDS;
    data[LINK_TEST_REPAIR] = 1;
    data[LINK_TEST_START] = starts;
    data[LINK_TEST_PLANTS_FAULT] = !only_repairs && happens(FAULT_PERCENT);
    `uvm_info("cut_retrain", $sformatf("software requests 0x%0h", data),
              UVM_LOW)
    access(1, model.link_test_control.get_address(), data);
    wait_clocks(SETTLED_CLOCKS);
  endtask

  local task clear_log();
    word_t data = 1 << LINK_STATUS_CHANGED | 1 << BANDWIDTH_CHANGED;
    access(1, model.link_status.get_address(), data);
    wait_clocks(SETTLED_CLOCKS);
  endtask

  local task look();
    word_t data;
    wait_clocks(SETTLED_CLOCKS);
    access(0, model.link_status.get_address(), data);
  endtask
endclass

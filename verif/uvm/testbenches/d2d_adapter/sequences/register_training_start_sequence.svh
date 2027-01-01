// Software starts the training itself, with the link in any of its states. The
// PHY follows the bit, as its state machine would
class register_training_start_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned LOOKS_MOST = 3;
  localparam int unsigned WAIT_MOST = 60;
  localparam int unsigned RETRAIN_LOOKS = 6;
  localparam int unsigned RETRAIN_WAIT = 10;

  // Longer than the checker waits for a bit, and than software needs for its
  // settings after a reset
  localparam int unsigned SETTLED_CLOCKS = 40;
  localparam int unsigned CLOCKS_AFTER_RESET = 300;

  typedef enum int {
    MomentLinkRests,
    MomentTrainingFails,
    MomentLinkTrains,
    MomentLinkIsActive,
    MomentLinkRetrains,
    MomentSoftwareRetrains
  } moment_e;

  // Set by the test
  virtual training_state_if training_state_vif;

  `uvm_object_utils(register_training_start_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    moment_e moments[$];
    expect_reset_with("start_waiting");
    expect_reset_with("start_in_training");
    expect_reset_with("start_on_active_link");
    repeat (ROUNDS) begin
      if (moments.size() == 0) begin
        moment_e moment = moment.first();
        repeat (moment.num()) begin
          moments.push_back(moment);
          moment = moment.next();
        end
        moments.shuffle();
      end
      begin_round(moments.pop_front(), $urandom_range(1));
    end
    finish_scene("controller_reset_with_start_waiting");
    finish_scene("controller_reset_with_start_in_training");
    finish_scene("controller_reset_with_start_on_active_link");
  endtask

  protected virtual task play_round(string scene);
    case (scene)
      "controller_reset_with_start_waiting":     begin_round(MomentLinkRests, 1);
      "controller_reset_with_start_in_training": begin_round(MomentLinkTrains, 1);
      default:                                   begin_round(MomentLinkIsActive, 1);
    endcase
  endtask

  local task begin_round(moment_e moment, bit is_reset);
    start_in(moment, is_reset);
    settle();
    look();
  endtask

  // Where a reset of the controller is possible, it may occur or not
  local task start_in(moment_e moment, bit is_reset);
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    `uvm_info("start", moment.name(), UVM_LOW)
    case (moment)
      MomentLinkRests, MomentTrainingFails: begin
        phy.holds_start = 1;
        phy.holds_training = moment == MomentTrainingFails;
        restart_link();
        write_start();
        look();
        if (is_reset) reset_and_look("start_waiting");
        phy.holds_start = 0;
        if (moment == MomentTrainingFails) fail_training();
        phy.holds_training = 0;
      end
      MomentLinkTrains: begin
        phy.holds_training = 1;
        restart_link();
        write_start();
        look();
        if (is_reset) reset_and_look("start_in_training");
        phy.holds_training = 0;
      end
      MomentSoftwareRetrains: begin
        settle();
        act_as_software(AdapterRegisterOperationRetrain);
        repeat (RETRAIN_LOOKS) look_once(RETRAIN_WAIT);
      end
      default: begin
        settle();

        // PHY stays in the Retrain until software has written Start
        phy.holds_training = moment == MomentLinkRetrains;
        if (moment == MomentLinkRetrains) begin
          command_phy(StatusRetrain);
          p_sequencer.rdi_sequencer.link.wait_for_status(StatusRetrain);
        end
        wait_clocks($urandom_range(SETTLED_CLOCKS));
        write_start();
        look();
        if (moment == MomentLinkIsActive && is_reset) begin
          reset_and_look("start_on_active_link");
          return;
        end

        // Training that software requests follows the end of this link
        if ($urandom_range(1)) begin
          phy.holds_training = 1;
          command_phy(StatusLinkError);

          // Not the training of the Retrain, which this LinkError ends
          wait (training_state_vif.state == MainStateSbInit);
          fail_training();
        end else command_phy(StatusLinkError);
        phy.holds_training = 0;
        look();
      end
    endcase
  endtask

  local task reset_and_look(string moment);
    reset_controller(moment);
    look();
  endtask

  local task restart_link();
    clock_reset_vif.apply_reset();
    wait_clocks(CLOCKS_AFTER_RESET);
  endtask

  // Training fails permanently, and RDI stays in LinkError for as long as
  // the fatal error shows
  local task fail_training();
    p_sequencer.rdi_sequencer.link.wait_for_training();
    look();
    training_state_vif.fail_without_timeout();
    command_phy(StatusLinkError);
    look();
    training_state_vif.end_fatal_error();
    look();
  endtask

  // The other fields of the register stay unchanged
  local task write_start();
    word_t data;
    access(0, model.link_control.get_address(), data);
    data[START_TRAINING] = 1;
    access(1, model.link_control.get_address(), data);
    wait_clocks(SETTLED_CLOCKS);
  endtask

  // Checker compares each read
  local task look();
    repeat ($urandom_range(LOOKS_MOST, 1)) look_once($urandom_range(WAIT_MOST));
  endtask

  local task look_once(int unsigned clocks);
    word_t data;
    wait_clocks(clocks);
    access(0, model.link_control.get_address(), data);
  endtask
endclass

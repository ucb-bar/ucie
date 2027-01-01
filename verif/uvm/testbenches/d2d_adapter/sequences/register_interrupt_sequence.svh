// Raises each reason for an interrupt with random enables, and clears some.
// After each step software reads the enables and then the reasons
class register_interrupt_sequence extends register_base_sequence;
  typedef enum int {EventRetrain, EventLinkLoss, EventErrorMessage, EventWordError,
                EventResult, EventLogCleared, EventNothing} event_e;

  localparam int unsigned ROUNDS = 30;
  localparam int unsigned SHOW_CLOCKS = 20;
  localparam int unsigned CLEARS_PERCENT = 50;
  localparam bit [31:0] REASONS = 'h3E_0000;

  local virtual phy_report_if phy_report_vif;

  `uvm_object_utils(register_interrupt_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (!uvm_config_db #(virtual phy_report_if)::get(null, "", "phy_reports",
                                                    phy_report_vif))
      `uvm_fatal("no_interface", "no phy_report_if named phy_reports")
    settle();
    repeat (ROUNDS) begin
      if ($urandom_range(1)) choose_enables();
      cause_event();
      wait_clocks(SHOW_CLOCKS);
      look();
      if (happens(CLEARS_PERCENT)) clear_reasons();
      look();
    end
    settle();
  endtask

  // Word of both controls, and the two words of the vendor
  local task choose_enables();
    word_t data = $urandom();
    access(1, model.notification_control.get_address(), data);
    data = $urandom();
    access(1, TRAIN_MODE, data);
    data = $urandom();
    access(1, ERROR_MASK, data);
  endtask

  local task cause_event();
    event_e kind;
    word_t data = 1;
    if (!std::randomize(kind)) `uvm_fatal("randomize", "event")
    case (kind)
      EventRetrain: begin
        command_phy(StatusRetrain);
        settle();
      end
      EventLinkLoss: begin
        take_link_down();
        settle();
      end
      EventErrorMessage: report_error();
      EventWordError: begin
        raise_word_error();
        settle();
      end
      EventResult: change_results();
      EventLogCleared: access(1, ERROR_LOG, data);
      default: ;
    endcase
  endtask

  // Results only arrive while software trains
  local task change_results();
    int unsigned results = $urandom_range(1) ? $urandom_range(RESULTS_MOST) : 0;
    phy_report_vif.shown[ShownWordResultHigh][RESULT_WAITS] = results != 0;
    phy_report_vif.shown[ShownWordTrainStatus][RESULT_COUNT +: RESULT_COUNT_BITS] = results;
    phy_report_vif.shown[ShownWordTrainStatus][SOFTWARE_TRAINS] =
        results != 0 || $urandom_range(1);
  endtask

  local task report_error();
    sideband_message_sequence report =
        sideband_message_sequence::type_id::create("report");
    settle();
    randcase
      1: report.message = SidebandMsgErrMsgCorrectable;
      1: report.message = SidebandMsgErrMsgNonFatal;
      1: report.message = SidebandMsgErrMsgFatal;
    endcase
    report.start(p_sequencer.remote_sequencer, this);
  endtask

  local task raise_word_error();
    layer_spoiled_burst_sequence burst =
        layer_spoiled_burst_sequence::type_id::create("burst");
    if (!burst.randomize()) `uvm_fatal("randomize", "words with an error")
    burst.start(p_sequencer.rdi_sequencer, this);
  endtask

  local task clear_reasons();
    word_t data = $urandom() & REASONS;
    access(1, model.link_status.get_address(), data);
    wait_clocks(SHOW_CLOCKS);
  endtask

  // Checker compares the pins with each of the reasons
  local task look();
    bit [ADDRESS_BITS-1:0] addresses[] = '{
        model.notification_control.get_address(), TRAIN_MODE, ERROR_MASK,
        model.link_status.get_address(), SHOWN_WORDS[ShownWordResultHigh], ERROR_LOG};
    foreach (addresses[i]) begin
      word_t data;
      access(0, addresses[i], data);
    end
  endtask
endclass

// Random traffic with messages of an old link, followed by an old exit request
// on purpose. FDI is already down for another reason, so the request has no
// effect. The next link still has to come up, and stay up until the Protocol
// Layer requests an exit
class adapter_late_message_sequence extends adapter_open_request_sequence;
  typedef enum int {WayDownPhyFails, WayDownLocalLinkResetRequest,
                WayDownLocalDisabledRequest} way_down_e;

  localparam int unsigned STEP_MOST = 30;

  localparam int unsigned STALLS_MOST = 4;
  localparam int unsigned STALL_REST_MOST = 30;

  // Set by the test
  adapter_base_sequence traffic;

  // Percentage of rounds in which the PHY stalls the next link repeatedly as it
  // comes up
  int unsigned stalls_percent = 50;

  `uvm_object_utils(adapter_late_message_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned usual_training;
    way_down_e way = WayDownPhyFails;
    situation_log::expect_one("next_link_up_past_old_request");
    situation_log::expect_one("next_link_stays_past_old_request");
    if (!traffic.randomize()) `uvm_fatal("randomize", "traffic")
    traffic.start(p_sequencer, this);

    // Training that begins would drop the messages that are left of the old
    // link
    usual_training = phy.early_training_percent;
    phy.early_training_percent = 0;
    repeat (way.num()) begin
      bring_old_request(way);
      way = way.next();
    end
    finish_scene("next_link_up_past_old_request");
    finish_scene("next_link_stays_past_old_request");
    phy.early_training_percent = usual_training;
  endtask

  protected virtual task play_round(string scene);
    way_down_e way;
    if (!std::randomize(way)) `uvm_fatal("randomize", "way down")
    bring_old_request(way);
  endtask

  local task stall_next_link();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    rdi.wait_for_status(StatusActive);
    repeat ($urandom_range(STALLS_MOST, 1)) begin
      layer_stall_sequence stall =
          layer_stall_sequence::type_id::create("stall");
      if (rdi.status != StatusActive || fdi.status != StatusReset) return;
      stall.start(p_sequencer.rdi_sequencer, this);
      wait_clocks($urandom_range(STALL_REST_MOST));
    end
  endtask

  local task bring_old_request(way_down_e way);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    state_status_e reached;
    settle();
    case (way)
      WayDownPhyFails: begin
        command_phy(StatusLinkError);
        p_sequencer.fdi_sequencer.link.wait_for_status(StatusLinkError);
      end
      WayDownLocalLinkResetRequest: request_state(RequestLinkReset, reached);
      default:                      request_state(RequestDisabled, reached);
    endcase
    wait (is_link_down(rdi.status) && !rdi.is_present && !rdi.is_training);
    wait_clocks($urandom_range(STEP_MOST));

    // From LinkReset FDI would still have to follow a request for Disabled
    hand_over(way == WayDownLocalLinkResetRequest ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                                          : pick_exit(), 1);
    fork
      settle();
      if (happens(stalls_percent)) stall_next_link();
    join
    request_state($urandom_range(1) ? RequestLinkReset : RequestDisabled,
                  reached);
    settle();
  endtask
endclass

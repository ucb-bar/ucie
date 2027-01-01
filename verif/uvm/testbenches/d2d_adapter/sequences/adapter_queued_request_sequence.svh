// Adapter has decided to request Active, and the PHY has no credit for the
// message until RDI retrains. Then the Protocol Layer requests Disabled. Both
// requests share one message code, so the second one waits until the first is
// answered, even if the first left during the Retrain or only at its end
class adapter_queued_request_sequence extends adapter_open_request_sequence;
  localparam int unsigned ROUNDS = 10;
  localparam int unsigned STEP_MOST = 30;

  // Clocks from the end of the stall until RDI moves. The credit and the
  // request for Disabled arrive in every clock around that
  localparam int unsigned GAP_CLOCKS = 30;
  localparam int unsigned CREDIT_LEAST = 22;
  localparam int unsigned CREDIT_MOST = 36;
  localparam int unsigned DISABLED_MOST = 80;
  localparam int CLOSE_CLOCKS = 5;

  // Longer than the time after which a request would leave that doesn't wait
  // for the answer
  localparam int unsigned ANSWER_LEAST = 100;
  localparam int unsigned ANSWER_MOST = 200;

  // Clocks from the end of the exchange, after which the request is certain to
  // wait
  localparam int unsigned QUEUED_LEAST = 20;

  // Request was in flight as RDI entered Retrain. RDI is back in Active
  // soon after, on a narrow sideband before the request has left completely.
  // The request still belongs to the earlier entry, and once it is answered the
  // Adapter sends another one
  localparam string IN_SHORT_RETRAIN = "request_in_short_retrain";
  localparam int unsigned SHORTEST_RETRAIN = 4;
  localparam int unsigned MESSAGE_BITS = 64;

  // Credit that lets a request leave as RDI changes is needed earlier with
  // separate clocks. Measured in the earlier rounds
  local int credit_time;
  local int credit_at_retrain = (CREDIT_LEAST + CREDIT_MOST) / 2;
  local bit left_in_short_retrain;

  // Set by the test. An Adapter that waits a random time before each step
  // doesn't reach so short a Retrain in every run
  bit requests_at_once = 1;

  `uvm_object_utils(adapter_queued_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    situation_log::expect_one("request_left_with_retrain");
    if (requests_at_once) situation_log::expect_one(IN_SHORT_RETRAIN);
    repeat (ROUNDS) play_round("");
    finish_scene("request_left_with_retrain");
    if (requests_at_once) finish_scene(IN_SHORT_RETRAIN);
    settle();
  endtask

  protected virtual task play_round(string scene);
    settle();
    ask_behind_queued(scene);
  endtask

  local function int unsigned draw_credit_time(string scene);
    if (scene == IN_SHORT_RETRAIN)
      return $urandom_range(credit_at_retrain + 2, credit_at_retrain - 1);
    return $urandom_range(CREDIT_MOST, CREDIT_LEAST);
  endfunction

  // No longer than a message takes
  local function int unsigned short_retrain();
    int unsigned message = MESSAGE_BITS / p_sequencer.rdi_sequencer.cfg.config_width;
    return message > SHORTEST_RETRAIN ? message : SHORTEST_RETRAIN;
  endfunction

  local function void shorten_retrain(layer_config phy, string scene);
    if (scene != IN_SHORT_RETRAIN && $urandom_range(1)) return;
    phy.transition_delay.set_range(0, 0);
    phy.recenter_clocks_most = short_retrain() - SHORTEST_RETRAIN;
  endfunction

  local function bit was_in_short_retrain(realtime start,
                                          realtime retrained_at);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    return start > retrained_at && rdi.status == StatusActive &&
           start < rdi.status_since &&
           rdi.status_since - retrained_at <= short_retrain() * clock_period;
  endfunction

  local function void note_departure(realtime retrained_at);
    sideband_packet packet;
    left_in_short_retrain = 0;
    while (take_heard(packet)) begin
      realtime distance = packet.start_time - retrained_at;
      if (packet.direction != SidebandDirectionToRemote ||
          packet.message != SidebandMsgLinkMgmtAdapter0ReqActive) continue;
      `uvm_info("queued_request", $sformatf("first bit %0.0f clocks after RDI",
                                            distance / clock_period), UVM_LOW)
      if (distance > -CLOSE_CLOCKS * clock_period &&
          distance < CLOSE_CLOCKS * clock_period)
        situation_log::note("request_left_with_retrain");
      if (distance < 2 * clock_period)
        credit_at_retrain = credit_time - $rtoi(distance / clock_period);
      if (was_in_short_retrain(packet.start_time, retrained_at))
        left_in_short_retrain = 1;
    end
  endfunction

  local task see_second_request();
    sideband_packet packet;
    wait_clocks(ANSWER_LEAST);
    while (take_heard(packet))
      if (left_in_short_retrain &&
          packet.direction == SidebandDirectionToRemote &&
          packet.message == SidebandMsgLinkMgmtAdapter0ReqActive)
        situation_log::note(IN_SHORT_RETRAIN);
  endtask

  local task ask_behind_queued(string scene);
    realtime retrained_at;
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned percent = phy.early_release_percent;
    int unsigned least = phy.early_release_gap.minimum;
    int unsigned most = phy.early_release_gap.maximum;
    int unsigned carry_on = phy.carry_on_percent;
    int unsigned transition_least = phy.transition_delay.minimum;
    int unsigned transition_most = phy.transition_delay.maximum;
    int unsigned recenter_most = phy.recenter_clocks_most;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    sideband_adapter_partner partner = p_sequencer.partner;

    // Our advertisement uses the one credit that is left
    spend_credits(1);
    take_link_down();
    withhold(SidebandMsgLinkMgmtAdapter0ReqActive);
    withhold(SidebandMsgLinkMgmtAdapter0RspActive);
    listen_anew();
    ask_above(RequestActive);

    // Agreement on the old link is still visible for a moment
    rdi.wait_for_status(StatusActive);
    while (!partner.is_agreed() || fdi.request != RequestActive ||
           !fdi.is_present) wait_clocks(1);
    wait_clocks($urandom_range(STEP_MOST + QUEUED_LEAST, QUEUED_LEAST));

    // Next stall is then the one that leads to Retrain
    phy.carry_on_percent = 0;
    phy.early_release_percent = 100;
    phy.early_release_gap.set_range(GAP_CLOCKS, GAP_CLOCKS);
    shorten_retrain(phy, scene);
    fork
      command_phy(StatusRetrain);
      begin
        // Older stall may have ended before
        wait (rdi.asks_for_stall || !is_up(rdi.status));
        wait (!rdi.asks_for_stall || !is_up(rdi.status));
        fork
          begin
            credit_time = draw_credit_time(scene);
            wait_clocks(credit_time);
            let_go();
          end
          if (scene != IN_SHORT_RETRAIN) begin
            wait_clocks($urandom_range(DISABLED_MOST, CREDIT_LEAST));
            ask_above(RequestDisabled);
          end
        join
      end
    join_none
    rdi.wait_for_status(StatusRetrain);
    phy.carry_on_percent = carry_on;
    phy.early_release_percent = percent;
    phy.early_release_gap.set_range(least, most);
    retrained_at = $realtime;
    wait_clocks($urandom_range(ANSWER_MOST, ANSWER_LEAST));
    phy.transition_delay.set_range(transition_least, transition_most);
    phy.recenter_clocks_most = recenter_most;
    note_departure(retrained_at);
    partner.release_answer();
    partner.withholds.delete();
    if (scene == IN_SHORT_RETRAIN) begin
      see_second_request();
      ask_above(RequestDisabled);
    end
    p_sequencer.fdi_sequencer.link.wait_for_status(StatusDisabled);
    wait fork;
  endtask
endclass

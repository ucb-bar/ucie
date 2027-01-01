// Covers the length and the overlap of the handshakes
class layer_handshake_coverage extends uvm_subscriber #(layer_event);
  `uvm_component_utils(layer_handshake_coverage)

  local layer_event_e kind;
  local int unsigned clocks;
  local logic [3:0] status;
  local bit is_crossing;

  // Set from the acknowledge of a stall until its result is known
  local bit is_stalled;

  typedef enum int {StallEndStateChangedInside, StallEndStateChangedAfter,
                    StallEndStayedInActive} stall_end_e;

  // Upper Layer's clock during a training that began in a state that
  // permits clock gating. LevelFellFirst is a request that is acknowledged
  // after the training.
  typedef enum int {TrainingEndClockStayed, TrainingEndClockAcknowledged,
                    TrainingEndLevelFellFirst} training_end_e;
  local bit is_training;
  local bit had_clock;
  local bit lost_clock;

  localparam int unsigned QUICK = 2;
  localparam int unsigned SLOW = 5;

  covergroup acknowledges;
    option.per_instance = 1;
    option.comment = "clock ungating and stall handshakes";
    handshake: coverpoint kind {
      bins kinds[] = {LayerEventStallAcknowledged, LayerEventWakeAcknowledged,
                      LayerEventClockAcknowledged};
    }
    delay: coverpoint clocks {
      bins next_clock = {1};
      bins quick = {[QUICK:SLOW]};
      bins slow = {[SLOW+1:$]};
    }
    delay_by_handshake: cross handshake, delay;
  endgroup

  covergroup clock_handshakes;
    option.per_instance = 1;
    option.comment = "both clock handshakes in every state, crossing";
    handshake: coverpoint kind {
      bins kinds[] = {LayerEventWakeAcknowledged, LayerEventClockAcknowledged};
    }
    state: coverpoint status {
      bins gated[] = {StatusReset, StatusLinkReset, StatusDisabled};
      bins running[] = {StatusActive, StatusRetrain, StatusLinkError};
    }
    handshake_by_state: cross handshake, state;
    crossing: coverpoint is_crossing;
  endgroup

  covergroup stall_ends with function sample(stall_end_e way);
    option.per_instance = 1;
    option.comment = "the state moves in the stall or after";
    ways: coverpoint way;
  endgroup

  // Lower Layer may wait for lp_irdy or not
  covergroup resumptions with function sample(bit irdy_is_up);
    option.per_instance = 1;
    option.comment = "lp_irdy as a hint before pl_trdy after a stall";
    irdy_came_first: coverpoint irdy_is_up;
  endgroup

  covergroup trainings with function sample(training_end_e way, bit was_lost);
    option.per_instance = 1;
    option.comment = "the clock handshake with pl_phyinrecenter";
    ways: coverpoint way;
    acknowledge_fell: coverpoint was_lost;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    acknowledges = new();
    clock_handshakes = new();
    stall_ends = new();
    resumptions = new();
    trainings = new();
  endfunction

  virtual function void write(layer_event t);
    kind = t.kind;
    clocks = t.clocks;
    status = t.now.pl_state_sts;
    is_crossing = t.now.lp_wake_req && t.now.pl_clk_req;
    case (kind)
      LayerEventStallAcknowledged: begin
        is_stalled = 1;
        acknowledges.sample();
      end
      LayerEventWakeAcknowledged, LayerEventClockAcknowledged: begin
        acknowledges.sample();
        clock_handshakes.sample();
      end
      LayerEventStatusChanged: begin
        if (is_stalled)
          stall_ends.sample(t.now.lp_stallack ? StallEndStateChangedInside :
                                               StallEndStateChangedAfter);
        is_stalled = 0;
      end
      LayerEventLinkResumed: begin
        stall_ends.sample(StallEndStayedInActive);
        resumptions.sample(t.now.lp_irdy);
        is_stalled = 0;
      end
      LayerEventTrainingChanged: follow_training(t);
      LayerEventClockReleased:   lost_clock = 1;
      default:                   ;
    endcase
  endfunction

  local function void follow_training(layer_event t);
    bit is_gated = permits_clock_gating(t.past.pl_state_sts) &&
                   permits_clock_gating(t.now.pl_state_sts);
    if (is_training && is_gated && !t.now.pl_phyinrecenter) begin
      if (!t.past.lp_clk_ack) trainings.sample(TrainingEndLevelFellFirst, lost_clock);
      else if (had_clock && !lost_clock)
        trainings.sample(TrainingEndClockStayed, lost_clock);
      else trainings.sample(TrainingEndClockAcknowledged, lost_clock);
    end
    is_training = is_gated && t.now.pl_phyinrecenter;
    had_clock = t.now.lp_clk_ack;
    lost_clock = 0;
  endfunction
endclass

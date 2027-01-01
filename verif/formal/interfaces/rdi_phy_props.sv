// Guarantees of the PHY to the Adapter on RDI, apart from the stall, the clock
// handshakes and the order of its states. The target of the Adapter assumes
// them. On the PHY side rdi_controller asserts the rules on states and
// requests, and logical_phy the rules on the data and error pins. The liveness
// rules follow from the bounds that rdi_controller proves for each step.

module rdi_phy_props #(
  parameter bit RDI_IS_DUT = 1'b1,
  parameter bit HAS_STATE_RULES = 1'b1,
  parameter bit HAS_DATA_RULES = 1'b1,
  parameter bit HAS_WAIT_RULES = 1'b1,

  // Whether this PHY ever raises pl_cerror or pl_nferror
  parameter bit HAS_REPORTS = 1'b1,

  // Shortest stay in LinkError
  parameter int LINK_ERROR_MIN = 16,

  // Minimum number of cycles between two rises of pl_inband_pres. It represents
  // the RESET time, which software sets to at least 4 ms.
  parameter int MIN_INBAND_PRES_LOW_CYCLES = 1024,

  // Minimum number of clock cycles with both pins low before a new Link appears
  // on either
  parameter int MIN_LINK_LOW_CYCLES = 40,

  // Maximum clock cycles until the Adapter's request for a down state is up in
  // a new state of RDI, including NOP and the cycle in which RDI samples it.
  // The Adapter proves that it takes no longer.
  parameter int MAX_REQ_SEEN_CYCLES = 5,

  // Minimum clock cycles from one entry to Retrain to the next, or 0 to omit
  // the rule. The Adapter requires it, see p_min_retrain_spacing.
  parameter int MIN_RETRAIN_SPACING = 0,

  // Minimum clock cycles in Retrain before RDI is back in Active, or 0 to omit
  // the rule. The Adapter requires it, see p_min_retrain_cycles.
  parameter int MIN_RETRAIN_CYCLES = 0,

  // Also assumes what only our own PHY guarantees. A target that sets this
  // has those assumptions off except in the steps with "strict" in their
  // name.
  parameter bit WITH_STRICT = 1'b0
) (
  input logic clk,
  input logic rst,

  // Data in each direction has its own clock, which is the same clock where RDI
  // has a single one
  input logic tx_clk,
  input logic tx_rst,
  input logic rx_clk,
  input logic rx_rst,
  input logic [3:0] rdi_state,
  input logic inband_pres,
  input logic trdy,
  input logic valid,
  input logic error,
  input logic trainerror,
  input logic cerror,
  input logic nferror,
  input logic phyinrecenter,
  input logic max_speedmode,
  input logic [2:0] lnk_cfg,
  input logic stall_req,
  input logic stall_ack,
  input logic clk_req,
  input logic clk_ack,
  input logic [3:0] lp_state_req,
  input logic lp_linkerror,

  // lp_irdy and lp_valid together
  input logic lp_offer,

  // Minimum stay in LinkError as set by software
  input logic [23:0] link_error_min
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules below
  // skip the cycle after it, whose past is the reset. rdi_reset_props covers
  // that cycle.
  logic rst_q;
  logic [3:0] rdi_state_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end
  logic tx_rst_q, rx_rst_q;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) tx_rst_q <= 1'b1;
    else tx_rst_q <= 1'b0;
  end
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) rx_rst_q <= 1'b1;
    else rx_rst_q <= 1'b0;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rdi_state_q <= '0;
    else rdi_state_q <= rdi_state;
  end
  default disable iff (rst || rst_q);

  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
    STS_PMNAK = 4'b0011, STS_L1 = 4'b0100, STS_L2 = 4'b1000,
    STS_LINKRESET = 4'b1001, STS_LINKERROR = 4'b1010, STS_RETRAIN = 4'b1011,
    STS_DISABLED = 4'b1100;
  localparam logic [3:0] REQ_NOP = 4'b0000, REQ_ACTIVE = 4'b0001;
  localparam logic [3:0] REQ_LINKRESET = 4'b1001, REQ_RETRAIN = 4'b1011,
    REQ_DISABLED = 4'b1100, REQ_L1 = 4'b0100, REQ_L2 = 4'b1000;

  // States in which a request can cause a transition
  function automatic logic is_req_served_in(logic [3:0] req, logic [3:0] now);
    case (req)
      REQ_RETRAIN: return now == STS_ACTIVE;
      REQ_LINKRESET: return now inside {STS_ACTIVE, STS_RETRAIN};
      default: return now inside {STS_ACTIVE, STS_RETRAIN, STS_LINKRESET};
    endcase
  endfunction
  localparam logic [2:0] WIDTH_X16 = 3'b010, WIDTH_X256 = 3'b110;

  wire is_link_up = rdi_state inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN};

  // PHY rejects every power state, and there is nothing to reject unless
  // the Adapter has requested one since RDI turned Active
  logic power_state_req_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      power_state_req_seen <= 1'b0;
    end else begin
      power_state_req_seen <= rdi_state inside {STS_ACTIVE, STS_PMNAK} &&
        (power_state_req_seen || lp_state_req inside {REQ_L1, REQ_L2});
    end
  end
  property p_no_power_state;
    !(rdi_state inside {STS_L1, STS_L2}) && (rdi_state != STS_PMNAK ||
        power_state_req_seen);
  endproperty

  // Adapter's request has changed from NOP to Active since RDI entered its
  // current state. It may be withdrawn afterwards.
  logic nop_seen, active_req_after_nop_q;
  wire active_req_after_nop = active_req_after_nop_q ||
      nop_seen && lp_state_req == REQ_ACTIVE;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {nop_seen, active_req_after_nop_q} <= '0;
    else if (!(rdi_state inside {STS_RESET, STS_RETRAIN}) ||
        rdi_state != rdi_state_q) begin
      {nop_seen, active_req_after_nop_q} <= {lp_state_req == REQ_NOP, 1'b0};
    end else begin
      {nop_seen, active_req_after_nop_q} <= {nop_seen ||
          lp_state_req == REQ_NOP,
                                   active_req_after_nop};
    end
  end

  // Our PHY turns Active only on such a request
  property p_active_only_when_requested;
    rdi_state == STS_ACTIVE &&
        $past(rdi_state) inside {STS_RESET, STS_RETRAIN} |->
      $past(active_req_after_nop && rdi_state == rdi_state_q);
  endproperty

  // Active that was not requested is passed through during the transition to
  // LinkReset or Disabled. It "is permitted to transition through Active State,
  // and when it does, Active state exit conditions apply". From Reset the
  // remote's request also causes this, from Retrain only a local one.
  logic asked_q, passing, down_wanted;
  wire enters_active = rdi_state == STS_ACTIVE &&
    rdi_state_q inside {STS_RESET, STS_RETRAIN};
  wire passes = rdi_state == STS_ACTIVE && (enters_active ? !asked_q : passing);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {asked_q, passing, down_wanted} <= '0;
    end else begin
      asked_q <= active_req_after_nop && rdi_state == rdi_state_q;
      passing <= passes;
      down_wanted <= rdi_state == STS_RETRAIN &&
          (down_wanted && rdi_state == rdi_state_q ||
        lp_state_req inside {REQ_LINKRESET, REQ_DISABLED});
    end
  end
  property p_pass_from_retrain;
    enters_active && rdi_state_q == STS_RETRAIN && !asked_q |-> down_wanted;
  endproperty
  property p_pass_leaves;
    passing && rdi_state != STS_ACTIVE |->
      rdi_state inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR,
          STS_RETRAIN};
  endproperty
  property p_pass_ends;
    passes |-> s_eventually !passes;
  endproperty

  // Training completes before RDI turns Active, and pl_inband_pres shows it
  // until the Link is down
  property p_inband_pres_before_active;
    rdi_state == STS_ACTIVE && $past(rdi_state) == STS_RESET |->
        $past(inband_pres);
  endproperty

  // Each Link has its own pl_inband_pres. RDI turns Active out of Reset only on
  // a pl_inband_pres that rose since RDI was last up, so it was low in between.
  logic inband_pres_is_new, inband_pres_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {inband_pres_is_new, inband_pres_q} <= '0;
    end else begin
      inband_pres_q <= inband_pres;
      inband_pres_is_new <= !is_link_up && inband_pres && (inband_pres_is_new ||
          !inband_pres_q);
    end
  end
  property p_inband_pres_new_for_each_link;
    rdi_state == STS_ACTIVE && $past(rdi_state) == STS_RESET |->
        inband_pres_is_new;
  endproperty

  // "Once it transitions to 1b, this must stay 1b until Physical Layer
  // determines the Link is down (i.e., the Link Training State Machine
  // transitions to TrainError or Reset)", and "Physical Layer must remain in
  // RESET for a minimum of 4 ms upon every entry". So the pin is low for at
  // least that long once it falls. "It is required for Physical Layer to be in
  // TRAINERROR as long as RDI is in LinkError", and RDI is not up in RESET, so
  // the time counts from when both have been left.
  localparam int LOW_WIDTH = $clog2(MIN_INBAND_PRES_LOW_CYCLES + 1);
  wire in_linkerror = rdi_state == STS_LINKERROR;
  logic [LOW_WIDTH-1:0] inband_pres_low_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) inband_pres_low_cycles <= LOW_WIDTH'(MIN_INBAND_PRES_LOW_CYCLES);
    else if (inband_pres || is_link_up || in_linkerror) begin
      inband_pres_low_cycles <= '0;
    end else if (inband_pres_low_cycles !=
        LOW_WIDTH'(MIN_INBAND_PRES_LOW_CYCLES)) begin
      inband_pres_low_cycles <= inband_pres_low_cycles + 1'b1;
    end
  end
  property p_min_inband_pres_low_time;
    inband_pres && !inband_pres_q && !in_linkerror |->
      inband_pres_low_cycles == LOW_WIDTH'(MIN_INBAND_PRES_LOW_CYCLES);
  endproperty

  // Training may end just as RDI enters LinkError. The LTSM observes it one
  // clock later, and the level appears one clock after the training has ended.
  // So it may still rise there within two clocks, which is not a new Link.
  property p_inband_pres_rise_after_linkerror_bounded;
    inband_pres && !inband_pres_q && in_linkerror |->
      !$past(in_linkerror) || !$past(in_linkerror, 2) ||
          !$past(in_linkerror, 3);
  endproperty

  // The same applies to LinkReset and Disabled. No training starts there, as
  // after each "the Physical Layer must not begin training unless" it is
  // requested.
  wire in_down_state = rdi_state inside {STS_LINKRESET, STS_DISABLED,
      STS_LINKERROR};
  property p_inband_pres_rise_in_down_state_bounded;
    inband_pres && !inband_pres_q && in_down_state && !in_linkerror |->
      !$past(in_down_state) || !$past(in_down_state, 2) ||
          !$past(in_down_state, 3);
  endproperty

  // Spec lists "Link down state (i.e. Reset, LinkReset, Disabled,
  // LinkError)", so that Link has ended before RDI leaves the last three. It
  // does not go from one of them to another.
  property p_inband_pres_low_after_down_state;
    $past(in_down_state) && !in_down_state |-> !inband_pres;
  endproperty

  // An earlier training doesn't continue either. A down state ends when "all
  // necessary actions" for it "have been completed", and the next training has
  // to be requested.
  property p_phyinrecenter_low_after_down_state;
    $past(in_down_state) && !in_down_state |-> !phyinrecenter;
  endproperty

  // New Link appears first on pl_phyinrecenter and then on pl_inband_pres,
  // with no gap between them. So the two count as one here, and the previous
  // Link has that time to end.
  localparam int LINK_WIDTH = $clog2(MIN_LINK_LOW_CYCLES + 1);
  wire link_visible = inband_pres || phyinrecenter;
  logic link_visible_q;
  logic [LINK_WIDTH-1:0] link_low_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      link_visible_q <= 1'b0;
      link_low_cycles <= LINK_WIDTH'(MIN_LINK_LOW_CYCLES);
    end else begin
      link_visible_q <= link_visible;
      if (link_visible) link_low_cycles <= '0;
      else if (link_low_cycles != LINK_WIDTH'(MIN_LINK_LOW_CYCLES)) begin
        link_low_cycles <= link_low_cycles + 1'b1;
      end
    end
  end
  property p_min_link_low_time;
    link_visible && !link_visible_q |->
        link_low_cycles == LINK_WIDTH'(MIN_LINK_LOW_CYCLES);
  endproperty

  // It may fall a little before the state shows that the Link is down
  property p_link_down_after_inband_pres_falls;
    is_link_up && $past(inband_pres) && !inband_pres |->
      s_eventually rdi_state == STS_LINKERROR;
  endproperty

  // Another PHY may be going to any down state
  property p_pres_fall_any;
    is_link_up && $past(inband_pres) && !inband_pres |->
        s_eventually !is_link_up;
  endproperty

  // This happens at the end of a training. The Adapter infers from
  // pl_phyinrecenter that a Link is coming, so there is no gap between the two.
  // RDI is in Reset, or was sent to a down state as the training ended.
  property p_inband_pres_rises_after_training;
    inband_pres && !$past(inband_pres) |->
      !is_link_up && !$past(is_link_up) && $past(phyinrecenter);
  endproperty

  // Clocks are requested before Reset is left, except toward LinkError
  property p_clock_req_before_reset_exit;
    $past(rdi_state) == STS_RESET &&
        !(rdi_state inside {STS_RESET, STS_LINKERROR}) |->
      $past(clk_req);
  endproperty

  // Where the Adapter may gate its clocks, they run before an error shows
  wire may_gate = rdi_state inside {STS_RESET, STS_LINKRESET, STS_DISABLED};
  property p_error_reports_only_with_clocks_on;
    may_gate && (cerror || nferror) |-> clk_req && clk_ack;
  endproperty

  // Level that changes there has a handshake before or after the change. For
  // pl_phyinrecenter the handshake is required only as it rises, and while it
  // is high.
  property p_inband_pres_change_gets_handshake;
    may_gate && inband_pres != $past(inband_pres) |->
      s_eventually (clk_req && clk_ack);
  endproperty
  property p_phyinrecenter_rise_gets_handshake;
    may_gate && phyinrecenter && !$past(phyinrecenter) |->
      s_eventually (clk_req && clk_ack || !phyinrecenter);
  endproperty

  // Our PHY also performs the handshake if the level has fallen again by then.
  // The spec sets no time for it, and the three clocks are our PHY's.
  logic recenter_owed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) recenter_owed <= 1'b0;
    else if (clk_req && clk_ack) recenter_owed <= 1'b0;
    else if (may_gate && phyinrecenter && !$past(phyinrecenter)) begin
      recenter_owed <= 1'b1;
    end
  end
  property p_clock_handshake_follows_recenter;
    recenter_owed && !clk_req && !clk_ack |-> ##[1:3] clk_req || clk_ack;
  endproperty

  // LinkError is not left while lp_linkerror is high
  property p_linkerror_held_while_requested;
    $past(rdi_state) == STS_LINKERROR && $past(lp_linkerror) |->
      rdi_state == STS_LINKERROR;
  endproperty

  // Cycles in LinkError so far, up to the shortest stay
  localparam int AGE_WIDTH = $clog2(LINK_ERROR_MIN + 1);
  logic [AGE_WIDTH-1:0] linkerror_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) linkerror_cycles <= '0;
    else if (rdi_state != STS_LINKERROR) linkerror_cycles <= '0;
    else if (linkerror_cycles != AGE_WIDTH'(LINK_ERROR_MIN)) begin
      linkerror_cycles <= linkerror_cycles + 1'b1;
    end
  end
  property p_min_linkerror_cycles;
    $past(rdi_state) == STS_LINKERROR && rdi_state != STS_LINKERROR |->
      linkerror_cycles == AGE_WIDTH'(LINK_ERROR_MIN) ||
      24'(linkerror_cycles) >= $past(link_error_min);
  endproperty

  // Words are accepted only in Active, or in LinkError "when performing the
  // pl_stallreq/lp_stallack handshake", which is over once lp_stallack falls
  property p_trdy_room_any;
    trdy |-> rdi_state inside {STS_ACTIVE, STS_PMNAK} ||
      rdi_state == STS_LINKERROR && (stall_req || stall_ack);
  endproperty

  // Our PHY accepts no word in LinkError after pl_stallreq has fallen
  property p_trdy_room;
    trdy |-> rdi_state inside {STS_ACTIVE, STS_PMNAK} ||
      rdi_state == STS_LINKERROR && stall_req;
  endproperty

  // Words are delivered only in Active. An error may fall as the state leaves
  // Active.
  property p_valid_in_active;
    valid |-> rdi_state inside {STS_ACTIVE, STS_PMNAK};
  endproperty
  property p_error_in_active;
    error |-> rdi_state inside {STS_ACTIVE, STS_PMNAK} ||
      $past(error) && $past(rdi_state) inside {STS_ACTIVE, STS_PMNAK};
  endproperty

  // Fatal error leads to LinkError and is high until that state is left. An
  // error high in the first cycle after LinkError belongs to the state just
  // left.
  property p_trainerror_leads_to_linkerror;
    trainerror && $past(rdi_state) != STS_LINKERROR |->
      s_eventually rdi_state == STS_LINKERROR;
  endproperty
  property p_trainerror_held_through_linkerror;
    $past(trainerror) && !trainerror |-> $past(rdi_state) == STS_RESET;
  endproperty

  // Another PHY may drop it in the cycle in which pl_state_sts shows Reset
  property p_trainerror_held_any;
    $past(trainerror) && !trainerror |->
        STS_RESET inside {rdi_state, $past(rdi_state)};
  endproperty

  // Every speed code is defined, and the width codes up to x256 are defined.
  // This PHY has one module of up to 16 Lanes and runs up to 32 GT/s.
  property p_link_width_defined;
    lnk_cfg <= WIDTH_X16;
  endproperty
  property p_width_any;
    lnk_cfg <= WIDTH_X256;
  endproperty
  property p_max_speedmode_low;
    !max_speedmode;
  endproperty

  // No request of the Adapter stays unanswered. Where the remote takes part,
  // the PHY's own timeouts end the wait in LinkError. Only a stall with a
  // pending Adapter step can hold up the PHY, which is not the PHY's fault.
  wire stall_step_pending = stall_req != stall_ack;

  // In Reset this requires a trained Link
  property p_training_ends_eventually;
    (rdi_state == STS_RESET && inband_pres ||
        rdi_state == STS_RETRAIN) && active_req_after_nop |->
      s_eventually (!(rdi_state inside {STS_RESET, STS_RETRAIN}) ||
                    rdi_state == STS_RESET && !inband_pres);
  endproperty
  property p_state_req_served_eventually;
    lp_state_req inside {REQ_RETRAIN, REQ_LINKRESET, REQ_DISABLED} &&
      is_req_served_in(lp_state_req, rdi_state) |->
      s_eventually (stall_step_pending || !(lp_state_req inside {REQ_RETRAIN,
        REQ_LINKRESET, REQ_DISABLED} &&
            is_req_served_in(lp_state_req, rdi_state)));
  endproperty

  // Out of Reset the PHY follows such a request once it has seen "lp_state_req
  // == Reset (NOP) for at least one clock while pl_state_sts is indicating
  // Reset", with or without a Link
  wire down_state_requested = lp_state_req inside {REQ_LINKRESET, REQ_DISABLED};
  property p_down_req_served_from_reset;
    rdi_state == STS_RESET && rdi_state == rdi_state_q && nop_seen &&
        down_state_requested |->
      s_eventually (rdi_state != STS_RESET || !down_state_requested);
  endproperty

  // Request that is held without a break is served, whatever the remote
  // requests meanwhile. The NOP that Reset requires first is not a break, even
  // where it arrives one clock late and appears in the first cycle of the next
  // state. A request that is still held from the previous state does not count
  // as a request in Reset yet, so the NOP after it is the one that Reset
  // requires.
  wire down_req_is_served = down_state_requested &&
      !(rdi_state == STS_ACTIVE && stall_step_pending) &&
    (rdi_state == STS_RESET ? rdi_state == rdi_state_q &&
        nop_seen : is_req_served_in(lp_state_req, rdi_state));
  logic down_req_seen_q;
  wire down_req_seen = down_req_seen_q && rdi_state == rdi_state_q;
  wire nop_is_allowed = lp_state_req == REQ_NOP &&
    (rdi_state != rdi_state_q || rdi_state == STS_RESET && !down_req_seen);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      down_req_seen_q <= 1'b0;
    end else begin
      down_req_seen_q <= rdi_state == STS_RESET && (down_req_seen ||
          down_req_is_served);
    end
  end
  property p_disabled_req_served_eventually;
    (always s_eventually (down_req_is_served &&
        lp_state_req == REQ_DISABLED)) and
      (s_eventually always (lp_state_req == REQ_DISABLED ||
          nop_is_allowed)) implies
      s_eventually rdi_state inside {STS_DISABLED, STS_LINKERROR};
  endproperty
  property p_linkreset_req_served_eventually;
    (always s_eventually (down_req_is_served &&
        lp_state_req == REQ_LINKRESET)) and
      (s_eventually always (lp_state_req == REQ_LINKRESET ||
          nop_is_allowed)) implies
      s_eventually rdi_state inside {STS_LINKRESET, STS_DISABLED,
          STS_LINKERROR};
  endproperty

  // The same applies to a Retrain, as "Physical Layer triggers a Retrain
  // transition on RDI if" the "Adapter requests Retrain". Once the stall is
  // over it "must send" the remote its request, and with the response it "must
  // transition its RDI to Retrain". A new stall for the same request is not a
  // step of that. The remote cannot hold it up forever either, as a remote that
  // does not answer runs into the 8 ms timeout, and one that answers with a
  // Stall "must also ensure that it does not Stall indefinitely".
  property p_retrain_req_served_eventually;
    (always s_eventually (rdi_state == STS_ACTIVE &&
        lp_state_req == REQ_RETRAIN &&
      !stall_step_pending)) and (s_eventually always lp_state_req ==
          REQ_RETRAIN)
      implies s_eventually rdi_state != STS_ACTIVE;
  endproperty

  // RDI cannot change state on every clock forever. Each new Link needs a
  // training, and before it "Physical Layer must remain in RESET for a minimum
  // of 4 ms". So from time to time it stays in some state for at least as long
  // as the Adapter needs to have its request sampled in it.
  localparam int STAY_WIDTH = $clog2(MAX_REQ_SEEN_CYCLES + 1);
  logic [STAY_WIDTH-1:0] cycles_in_state;
  wire state_lasts = rdi_state == rdi_state_q &&
      cycles_in_state >= STAY_WIDTH'(MAX_REQ_SEEN_CYCLES - 1);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_in_state <= '0;
    else if (rdi_state != rdi_state_q) cycles_in_state <= STAY_WIDTH'(1);
    else if (cycles_in_state != '1) cycles_in_state <= cycles_in_state + 1'b1;
  end

  // Adapter can repeat this indefinitely, as it leads RDI out of each down
  // state
  wire adapter_requests_active = lp_state_req == REQ_ACTIVE &&
    rdi_state inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR};
  property p_state_lasts_long_enough; s_eventually (state_lasts ||
      adapter_requests_active); endproperty
  property p_down_state_left_eventually;
    rdi_state inside {STS_LINKRESET, STS_DISABLED} &&
        lp_state_req == REQ_ACTIVE |->
      s_eventually (!(rdi_state inside {STS_LINKRESET, STS_DISABLED}) ||
                    lp_state_req != REQ_ACTIVE || stall_step_pending);
  endproperty

  // Another PHY may have its own reason to stay in LinkError, so no checker
  // assumes this
  property p_linkerror_left_eventually;
    rdi_state == STS_LINKERROR && lp_state_req == REQ_ACTIVE &&
        !lp_linkerror |->
      s_eventually (rdi_state != STS_LINKERROR || lp_state_req != REQ_ACTIVE ||
                    lp_linkerror || stall_step_pending);
  endproperty
  property p_linkerror_eventually;
    lp_linkerror |-> s_eventually rdi_state == STS_LINKERROR;
  endproperty

  // Spec gives no time for a Retrain either. The way back to Active needs a
  // handshake of the PHYs within it, and any other exit may happen immediately.
  // One message of 64 UI at 800 MT/s takes 80 ns, which is 10 clocks at 125
  // MHz. Six clocks hold down to 75 MHz. On a request for LinkReset or Disabled
  // Active is only passed through, and that may happen immediately.
  if (MIN_RETRAIN_CYCLES > 0) begin : g_retrain_min
    logic [$clog2(MIN_RETRAIN_CYCLES + 1)-1:0] cycles_in_retrain;
    wire long_enough = int'(cycles_in_retrain) == MIN_RETRAIN_CYCLES;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        cycles_in_retrain <= '0;
      end else begin
        cycles_in_retrain <= rdi_state != STS_RETRAIN ? '0 :
          long_enough ? cycles_in_retrain : cycles_in_retrain + 1'b1;
      end
    end
    logic down_seen;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) down_seen <= 1'b0;
      else down_seen <= rdi_state == STS_RETRAIN && (down_seen ||
          down_state_requested);
    end
    property p_min_retrain_cycles;
      rdi_state == STS_ACTIVE && rdi_state_q == STS_RETRAIN && !down_seen |->
      long_enough;
    endproperty
    if (RDI_IS_DUT) begin : g_dut
      assert_rdi_phy_min_retrain_cycles: assert property (p_min_retrain_cycles);
    end else begin : g_env
      assume_rdi_phy_min_retrain_cycles: assume property (p_min_retrain_cycles);
    end
  end

  // Spec gives no time from one entry to the next, but at least three
  // messages are exchanged in between. Each is sent after the previous one has
  // arrived, or follows it on the same wire. The first two are the "Active
  // Entry handshake" that "must be performed for every entry to Active state",
  // and the third is the request or the response for the next Retrain. At 64 UI
  // each and at most 800 MT/s this takes 240 ns, or 30 clocks at 125 MHz, the
  // slowest clock that RDI may have here.
  if (MIN_RETRAIN_SPACING > 0) begin : g_retrain
    logic [$clog2(MIN_RETRAIN_SPACING + 1)-1:0] cycles_since_retrain;
    logic retrain_seen;
    wire retrain_entered = rdi_state == STS_RETRAIN &&
        rdi_state_q != STS_RETRAIN;
    wire spacing_reached = int'(cycles_since_retrain) == MIN_RETRAIN_SPACING;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        {retrain_seen, cycles_since_retrain} <= {1'b0,
        $bits(cycles_since_retrain)'(MIN_RETRAIN_SPACING)};
      end else begin
        retrain_seen <= retrain_seen || retrain_entered;
        cycles_since_retrain <= retrain_entered ?
            $bits(cycles_since_retrain)'(1) : spacing_reached ?
            cycles_since_retrain : cycles_since_retrain + 1'b1;
      end
    end
    property p_min_retrain_spacing; retrain_entered |->
        spacing_reached; endproperty
    if (RDI_IS_DUT) begin : g_dut
      assert_rdi_phy_min_retrain_spacing: assert property (
          p_min_retrain_spacing
      );
    end else begin : g_env
      assume_rdi_phy_min_retrain_spacing: assume property (
          p_min_retrain_spacing
      );
    end

    cover_rdi_phy_second_retrain: cover property (
        retrain_entered && retrain_seen
    );
  end

  // Stall completes, and words offered meanwhile are accepted
  property p_stall_ends;
    stall_ack |-> s_eventually !stall_req;
  endproperty
  property p_stall_drains;
    stall_req && !stall_ack && lp_offer |->
      s_eventually (trdy || stall_ack || !lp_offer);
  endproperty

  // Adapter has to handle a rise of pl_inband_pres one or two clocks into
  // LinkError, so no assumption may exclude either. This PHY stops a training
  // immediately, so it shows only the first.
  if (HAS_STATE_RULES) begin : g_late_pres
    for (genvar i = 1; i < (RDI_IS_DUT ? 2 : 3); i++) begin : g_clocks
      cover_rdi_phy_inband_pres_rises_in_linkerror: cover property (
          !in_linkerror ##1 in_linkerror [*i]
              ##1 in_linkerror && $rose(inband_pres)
      );
    end
  end

  if (RDI_IS_DUT) begin : g_dut
    if (HAS_STATE_RULES) begin : g_state
      assert_rdi_phy_no_power_state: assert property (p_no_power_state);

      assert_rdi_phy_active_only_when_requested: assert property (
          p_active_only_when_requested
      );

      assert_rdi_phy_inband_pres_before_active: assert property (
          p_inband_pres_before_active
      );

      assert_rdi_phy_inband_pres_new_for_each_link: assert property (
          p_inband_pres_new_for_each_link
      );

      assert_rdi_phy_min_inband_pres_low_time: assert property (
          p_min_inband_pres_low_time
      );

      assert_rdi_phy_inband_pres_rise_after_linkerror_bounded: assert property (
          p_inband_pres_rise_after_linkerror_bounded
      );

      assert_rdi_phy_inband_pres_rise_in_down_state_bounded: assert property (
          p_inband_pres_rise_in_down_state_bounded
      );

      assert_rdi_phy_inband_pres_low_after_down_state: assert property (
          p_inband_pres_low_after_down_state
      );

      assert_rdi_phy_phyinrecenter_low_after_down_state: assert property (
          p_phyinrecenter_low_after_down_state
      );

      assert_rdi_phy_min_link_low_time: assert property (p_min_link_low_time);

      assert_rdi_phy_link_down_after_inband_pres_falls: assert property (
          p_link_down_after_inband_pres_falls
      );

      assert_rdi_phy_inband_pres_rises_after_training: assert property (
          p_inband_pres_rises_after_training
      );

      assert_rdi_phy_clock_req_before_reset_exit: assert property (
          p_clock_req_before_reset_exit
      );

      assert_rdi_phy_inband_pres_change_gets_handshake: assert property (
          p_inband_pres_change_gets_handshake
      );

      assert_rdi_phy_phyinrecenter_rise_gets_handshake: assert property (
          p_phyinrecenter_rise_gets_handshake
      );

      assert_rdi_phy_clock_handshake_follows_recenter: assert property (
          p_clock_handshake_follows_recenter
      );

      cover_rdi_phy_recenter_ends_before_clock_req: cover property (
          recenter_owed && !phyinrecenter && !clk_req ##[1:4] clk_req
      );

      assert_rdi_phy_linkerror_held_while_requested: assert property (
          p_linkerror_held_while_requested
      );

      assert_rdi_phy_min_linkerror_cycles: assert property (
          p_min_linkerror_cycles
      );

      assert_rdi_phy_linkerror_eventually: assert property (
          p_linkerror_eventually
      );
    end
    if (HAS_DATA_RULES) begin : g_data
      if (HAS_REPORTS)
        assert_rdi_phy_error_reports_only_with_clocks_on: assert property (
            p_error_reports_only_with_clocks_on
        );

      assert_rdi_phy_trdy_only_in_active_or_drain: assert property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_trdy_room
      );

      assert_rdi_phy_valid_only_in_active: assert property (
          @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_valid_in_active
      );

      assert_rdi_phy_error_only_in_active: assert property (
          @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_error_in_active
      );

      assert_rdi_phy_trainerror_held_through_linkerror: assert property (
          p_trainerror_held_through_linkerror
      );

      assert_rdi_phy_link_width_defined: assert property (p_link_width_defined);

      assert_rdi_phy_max_speedmode_low: assert property (p_max_speedmode_low);
    end
    if (HAS_WAIT_RULES) begin : g_wait
      assert_rdi_phy_trainerror_leads_to_linkerror: assert property (
          p_trainerror_leads_to_linkerror
      );

      assert_rdi_phy_training_ends_eventually: assert property (
          p_training_ends_eventually
      );

      assert_rdi_phy_state_req_served_eventually: assert property (
          p_state_req_served_eventually
      );

      assert_rdi_phy_down_req_served_from_reset: assert property (
          p_down_req_served_from_reset
      );

      assert_rdi_phy_state_lasts_long_enough: assert property (
          p_state_lasts_long_enough
      );

      assert_rdi_phy_retrain_req_served_eventually: assert property (
          p_retrain_req_served_eventually
      );

      assert_rdi_phy_disabled_req_served_eventually: assert property (
          p_disabled_req_served_eventually
      );

      assert_rdi_phy_linkreset_req_served_eventually: assert property (
          p_linkreset_req_served_eventually
      );

      assert_rdi_phy_down_state_left_eventually: assert property (
          p_down_state_left_eventually
      );

      assert_rdi_phy_linkerror_left_eventually: assert property (
          p_linkerror_left_eventually
      );

      assert_rdi_phy_stall_released_eventually: assert property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_stall_ends
      );

      assert_rdi_phy_offer_drained_during_stall: assert property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_stall_drains
      );
    end
  end else begin : g_env
    if (HAS_STATE_RULES) begin : g_state
      assume_rdi_phy_no_power_state: assume property (p_no_power_state);

      assume_rdi_phy_pass_from_retrain: assume property (p_pass_from_retrain);

      assume_rdi_phy_pass_leaves: assume property (p_pass_leaves);
      if (WITH_STRICT) begin : g_strict
        assume_rdi_phy_active_only_when_requested: assume property (
          p_active_only_when_requested);
      end

      cover_rdi_phy_pass_from_reset: cover property (
          enters_active && rdi_state_q == STS_RESET && !asked_q ##[1:$]
            passing && rdi_state inside {STS_LINKRESET, STS_DISABLED}
      );

      cover_rdi_phy_pass_from_retrain: cover property (
          enters_active && rdi_state_q == STS_RETRAIN && !asked_q ##[1:$]
            passing && rdi_state inside {STS_LINKRESET, STS_DISABLED}
      );

      assume_rdi_phy_inband_pres_before_active: assume property (
        p_inband_pres_before_active);

      assume_rdi_phy_inband_pres_new_for_each_link: assume property (
        p_inband_pres_new_for_each_link);

      assume_rdi_phy_min_inband_pres_low_time: assume property (
        p_min_inband_pres_low_time);

      assume_rdi_phy_inband_pres_rise_after_linkerror_bounded: assume property (
        p_inband_pres_rise_after_linkerror_bounded);

      assume_rdi_phy_inband_pres_rise_in_down_state_bounded: assume property (
        p_inband_pres_rise_in_down_state_bounded);

      assume_rdi_phy_inband_pres_low_after_down_state: assume property (
        p_inband_pres_low_after_down_state);

      assume_rdi_phy_phyinrecenter_low_after_down_state: assume property (
        p_phyinrecenter_low_after_down_state);

      assume_rdi_phy_link_down_after_inband_pres_falls: assume property (
        p_pres_fall_any);

      assume_rdi_phy_inband_pres_rises_after_training: assume property (
        p_inband_pres_rises_after_training);

      assume_rdi_phy_clock_req_before_reset_exit: assume property (
        p_clock_req_before_reset_exit);

      assume_rdi_phy_inband_pres_change_gets_handshake: assume property (
        p_inband_pres_change_gets_handshake);

      assume_rdi_phy_phyinrecenter_rise_gets_handshake: assume property (
        p_phyinrecenter_rise_gets_handshake);

      assume_rdi_phy_linkerror_held_while_requested: assume property (
        p_linkerror_held_while_requested);

      assume_rdi_phy_min_linkerror_cycles: assume property (
        p_min_linkerror_cycles);

      assume_rdi_phy_linkerror_eventually: assume property (
        p_linkerror_eventually);
    end
    if (HAS_DATA_RULES) begin : g_data
      assume_rdi_phy_error_reports_only_with_clocks_on: assume property (
        p_error_reports_only_with_clocks_on);

      assume_rdi_phy_trdy_room_any: assume property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_trdy_room_any
      );
      if (WITH_STRICT) begin : g_strict
        assume_rdi_phy_trdy_only_in_active_or_drain: assume property (
            @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_trdy_room
        );
      end

      assume_rdi_phy_valid_only_in_active: assume property (
          @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_valid_in_active
      );

      assume_rdi_phy_error_only_in_active: assume property (
          @(posedge rx_clk) disable iff (rx_rst || rx_rst_q) p_error_in_active
      );

      assume_rdi_phy_trainerror_held_through_linkerror: assume property (
          p_trainerror_held_any
      );

      assume_rdi_phy_link_width_defined: assume property (p_width_any);
    end
    if (HAS_WAIT_RULES) begin : g_wait
      assume_rdi_phy_trainerror_leads_to_linkerror: assume property (
        p_trainerror_leads_to_linkerror);

      assume_rdi_phy_training_ends_eventually: assume property (
        p_training_ends_eventually);

      assume_rdi_phy_pass_ends: assume property (p_pass_ends);

      assume_rdi_phy_state_req_served_eventually: assume property (
        p_state_req_served_eventually);

      assume_rdi_phy_down_req_served_from_reset: assume property (
        p_down_req_served_from_reset);

      assume_rdi_phy_state_lasts_long_enough: assume property (
        p_state_lasts_long_enough);

      assume_rdi_phy_retrain_req_served_eventually: assume property (
        p_retrain_req_served_eventually);

      assume_rdi_phy_disabled_req_served_eventually: assume property (
        p_disabled_req_served_eventually);

      assume_rdi_phy_linkreset_req_served_eventually: assume property (
        p_linkreset_req_served_eventually);

      assume_rdi_phy_down_state_left_eventually: assume property (
        p_down_state_left_eventually);

      assume_rdi_phy_stall_released_eventually: assume property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_stall_ends
      );

      assume_rdi_phy_offer_drained_during_stall: assume property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_stall_drains
      );
    end
  end

endmodule

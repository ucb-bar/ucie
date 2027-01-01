// Interface that the TX domain guarantees to its controller. Both domain
// targets assert it, in Active and in training, and mainband_tx_controller
// assumes it. The properties have no antecedent, because each domain target
// sees only one side of clear.

module tx_domain_to_controller_props #(
  parameter bit DOMAIN_IS_DUT = 1'b1,
  parameter int LFSR_WIDTH = 1,
  parameter int LANE_MAP_WIDTH = 1
) (
  input logic clk,
  input logic rst,
  input logic valid,
  input logic ready,
  input logic [LFSR_WIDTH-1:0] lfsr,
  input logic clear,
  input logic active,
  input logic park,
  input logic offer,

  // Lane map, x8, reversal, rate and stuck-at lanes as the controller sees
  // them, and the LTSM in a state with the drivers off
  input logic [LANE_MAP_WIDTH-1:0] map,
  input logic drivers_off
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Set from the second cycle out of reset, so $past never reaches into the
  // reset
  logic out_of_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) out_of_reset <= 1'b0;
    else out_of_reset <= 1'b1;
  end

  // Scrambler steps only when a word is sent, so it holds during a stall
  property p_scrambler_held_in_stall;
    !(out_of_reset && $past(valid && !ready)) || $stable(lfsr);
  endproperty
  property p_clear_outside_active;
    clear == !active;
  endproperty

  // Park occurs only in Active, on a word that is not sent
  property p_park_only_in_active_idle;
    !park || active && !(valid && ready);
  endproperty

  // RDI is gated while clear is high, so no offer passes
  property p_no_offer_in_clear;
    !(clear && offer);
  endproperty

  // Map may change once Active has ended at its source, and that event
  // crosses separately. So the map may change here while Active is still set.
  // The last word has been sent by then, unless the drivers are off.
  logic [LANE_MAP_WIDTH-1:0] map_q;
  logic clear_q, lane_map_changed, lane_map_changed_q;
  assign lane_map_changed = !clear && !clear_q && (lane_map_changed_q ||
      map != map_q);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      map_q <= '0;
      clear_q <= 1'b1;
      lane_map_changed_q <= 1'b0;
    end else begin
      map_q <= map;
      clear_q <= clear;
      lane_map_changed_q <= lane_map_changed;
    end
  end
  property p_lane_map_stable_while_offered;
    !(lane_map_changed && offer) || drivers_off;
  endproperty

  // Drivers stay off until Active has also ended here
  logic drivers_off_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) drivers_off_q <= 1'b0;
    else drivers_off_q <= drivers_off && !clear;
  end
  property p_drivers_off_until_active_ends;
    !drivers_off_q || drivers_off || clear;
  endproperty

  if (DOMAIN_IS_DUT) begin : g_domain
    assert_tx_domain_to_controller_scrambler_held_in_stall: assert property (
        p_scrambler_held_in_stall
    );

    assert_tx_domain_to_controller_clear_outside_active: assert property (
        p_clear_outside_active
    );

    assert_tx_domain_to_controller_park_only_in_active_idle: assert property (
        p_park_only_in_active_idle
    );

    assert_tx_domain_to_controller_no_offer_in_clear: assert property (
        p_no_offer_in_clear
    );

    assert_tx_domain_to_controller_lane_map_stable_while_offered: assert
        property (
            p_lane_map_stable_while_offered
        );

    assert_tx_domain_to_controller_drivers_off_until_active_ends: assert
        property (
            p_drivers_off_until_active_ends
        );
  end else begin : g_controller
    assume_tx_domain_to_controller_scrambler_held_in_stall: assume property (
        p_scrambler_held_in_stall
    );

    assume_tx_domain_to_controller_clear_outside_active: assume property (
        p_clear_outside_active
    );

    assume_tx_domain_to_controller_park_only_in_active_idle: assume property (
        p_park_only_in_active_idle
    );

    assume_tx_domain_to_controller_no_offer_in_clear: assume property (
        p_no_offer_in_clear
    );

    assume_tx_domain_to_controller_lane_map_stable_while_offered: assume
        property (
            p_lane_map_stable_while_offered
        );

    assume_tx_domain_to_controller_drivers_off_until_active_ends: assume
        property (
            p_drivers_off_until_active_ends
        );
  end

endmodule

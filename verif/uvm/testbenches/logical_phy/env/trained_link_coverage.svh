// Settings of the link each time that it came up
class trained_link_coverage extends uvm_subscriber #(training_state_e);
  remote_link_status status;
  logical_phy_config cfg;
  channel_faults to_remote;
  channel_faults from_remote;

  `uvm_component_utils(trained_link_coverage)

  covergroup links;
    option.per_instance = 1;
    option.comment = "LTSM-13, LTSM-15 what the link trained to";
    rate: coverpoint status.rate {
      option.comment = "MBTRAIN-07, LTSM-24";
      bins rate[] = {[DataRate4Gt:DataRate32Gt]};
    }
    width_to_design: coverpoint status.transmit_map {
      option.comment = "MBI-RMB-05, MBTRAIN-30, MBI-WIDTH-01";
      ignore_bins no_link = {LaneMapNone};
    }
    width_from_design: coverpoint status.receive_map {
      option.comment = "MBI-RMB-04, MBTRAIN-29, MBI-WIDTH-01";
      ignore_bins no_link = {LaneMapNone};
    }
    reversal_to_design: coverpoint from_remote.is_reversed {
      option.comment = "MBI-REV-07 the remote reverses";
    }
    reversal_from_design: coverpoint to_remote.is_reversed {
      option.comment = "MBI-REV-07 the design reverses";
    }
    runs_to_design: coverpoint cfg.requests_running_clock {
      option.comment = "MBI-PARAM-04, LP-05";
    }
    runs_from_design: coverpoint cfg.remote.requests_running_clock {
      option.comment = "MBI-PARAM-04, LP-05";
    }
    quarter_to_design: coverpoint status.sends_quarter_rate() {
      option.comment = "MBI-PARAM-05";
    }
    quarter_from_design: coverpoint status.receives_quarter_rate() {
      option.comment = "MBI-PARAM-05";
    }
    comes_from_retrain: coverpoint status.is_in_retrain {
      option.comment = "PHYRETRAIN-08";
    }

    // "If the remote Link partner indicated all Lanes are functional [...], the
    // UCIe Module sets its Transmitter and Receiver to the width corresponding
    // to the functional Lane encoding determined on its Transmitter". So both
    // directions have the same width, on the same Lanes or not. The design also
    // reports full width with that code on a module of eight Lanes, and it
    // accepts the code for eight Lanes as well, so each remote reaches a common
    // width with it
    rate_and_widths: cross rate, width_to_design, width_from_design {
      ignore_bins all_with_part =
          binsof(width_to_design) intersect {LaneMapAll} &&
          !binsof(width_from_design) intersect {LaneMapAll} ||
          !binsof(width_to_design) intersect {LaneMapAll} &&
          binsof(width_from_design) intersect {LaneMapAll};
      ignore_bins half_with_quarter =
          binsof(width_to_design) intersect {LaneMapLowerHalf, LaneMapUpperHalf} &&
          !binsof(width_from_design) intersect {LaneMapLowerHalf, LaneMapUpperHalf} ||
          !binsof(width_to_design) intersect {LaneMapLowerHalf, LaneMapUpperHalf} &&
          binsof(width_from_design) intersect {LaneMapLowerHalf, LaneMapUpperHalf};
    }
    rate_and_clocks: cross rate, runs_to_design, runs_from_design;
    phases_and_clocks: cross quarter_to_design, quarter_from_design,
                             runs_to_design, runs_from_design;
    widths_and_reversal: cross width_to_design, width_from_design,
                               reversal_to_design, reversal_from_design {
      ignore_bins all_with_part =
          binsof(width_to_design) intersect {LaneMapAll} &&
          !binsof(width_from_design) intersect {LaneMapAll} ||
          !binsof(width_to_design) intersect {LaneMapAll} &&
          binsof(width_from_design) intersect {LaneMapAll};
      ignore_bins half_with_quarter =
          binsof(width_to_design) intersect {LaneMapLowerHalf, LaneMapUpperHalf} &&
          !binsof(width_from_design) intersect {LaneMapLowerHalf, LaneMapUpperHalf} ||
          !binsof(width_to_design) intersect {LaneMapLowerHalf, LaneMapUpperHalf} &&
          binsof(width_from_design) intersect {LaneMapLowerHalf, LaneMapUpperHalf};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    links = new();
  endfunction

  virtual function void write(training_state_e t);
    if (t == StateActive) links.sample();
  endfunction
endclass

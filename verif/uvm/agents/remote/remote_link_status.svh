// Link state that the remote's states share
class remote_link_status extends uvm_object;
  training_state_e state = StateReset;
  training_state_e last_state = StateReset;
  phy_parameters_s local_parameters;
  phy_parameters_s remote_parameters;

  data_rate_e  negotiated_rate;
  data_rate_e  rate = DataRate4Gt;
  lane_map_e   transmit_map;
  lane_map_e   receive_map;
  bit          is_reversed;

  // Width of the design's Receiver according to the codes. The Receiver is
  // narrower than the Transmitter while only the design has detected failing
  // Lanes
  lane_map_e   remote_receive_map;

  // Spec changes only the design's Receiver when the remote alone reports
  // failing Lanes. The design's Transmitter may keep the full width until the
  // next test
  lane_map_e   remote_transmit_map;

  // Lanes that passed the last test, as the remote reports them to the design
  lane_map_e   working_map;
  bit          is_in_retrain;

  // This training contained a response that doesn't match the design's request
  bit          has_parameter_mismatch;

  // Test delays the request that ends the training
  bit          holds_done_request;

  // Clock is free-running from the design's request in RXCLKCAL on
  bit          is_clock_running_free;

  // State at the end of the last training. After a reset of the remote alone
  // the design still has a link for a while, which it has to report
  remote_link_status trained;

  // State at the time when the last training failed
  remote_link_status broken;

  `uvm_object_utils(remote_link_status)

  function new(string name = "");
    super.new(name);
    forget();
    trained = this;
  endfunction

  function void keep_trained();
    trained = new this;
  endfunction

  function void retain_corrupted_messages();
    broken = new this;
  endfunction

  // Training starts without state of the previous one
  function void forget();
    rate = DataRate4Gt;
    negotiated_rate = DataRate4Gt;
    transmit_map = LaneMapAll;
    receive_map = LaneMapAll;
    remote_receive_map = LaneMapAll;
    remote_transmit_map = LaneMapAll;
    is_reversed = 0;
    working_map = LaneMapAll;
    is_in_retrain = 0;
    has_parameter_mismatch = 0;
    is_clock_running_free = 0;
  endfunction

  // Link is x8 if either side requires it
  function bit is_x8();
    return local_parameters.is_x8 || remote_parameters.is_x8;
  endfunction

  function int unsigned module_lanes();
    return is_x8() ? HALF_LANES : DATA_LANES;
  endfunction

  // The two directions may differ, and the narrower one sets the link's width
  function int unsigned narrower_lanes();
    int unsigned out = $countones(lanes_of(transmit_map));
    int unsigned in = $countones(lanes_of(receive_map));
    return out < in ? out : in;
  endfunction

  function lane_map_e full_width();
    return is_x8() ? LaneMapLowerHalf : LaneMapAll;
  endfunction

  // On x8 all Lanes are good for the code of eight Lanes and for the code of
  // all Lanes
  function lane_map_e read_map(bit [2:0] code);
    lane_map_e map = lane_map_e'(code);
    return is_x8() && map == LaneMapAll ? LaneMapLowerHalf : map;
  endfunction

  // Receiver selects the clock mode, so the design's request applies to the
  // remote's Transmitter
  function bit sends_quarter_rate();
    return remote_parameters.requests_quarter_rate && may_run_quarter_rate(rate);
  endfunction

  function bit receives_quarter_rate();
    return local_parameters.requests_quarter_rate && may_run_quarter_rate(rate);
  endfunction

  // TX adjustment in a Runtime Recalibration requires support on both sides
  function bit has_runtime_adjustment();
    return local_parameters.adjusts_at_runtime &&
           remote_parameters.adjusts_at_runtime;
  endfunction
endclass

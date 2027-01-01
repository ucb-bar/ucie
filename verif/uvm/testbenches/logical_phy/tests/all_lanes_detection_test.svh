// Errors occur on all Lanes simultaneously around the good iterations of the
// Lane IDs, as after a disturbance of the clock. The spec defines the detection
// per Lane, so each Lane has to be detected as with errors on a single Lane
class all_lanes_detection_test extends lane_id_detection_test;
  `uvm_component_utils(all_lanes_detection_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function lane_set_t lanes_with_enough();
    return '1;
  endfunction
endclass

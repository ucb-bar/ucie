// Change of the transmitters that drive their Lanes
class lane_drive_item extends uvm_sequence_item;
  lane_drive_t drive;

  `uvm_object_utils(lane_drive_item)

  function new(string name = "");
    super.new(name);
  endfunction

  // On a narrow link half of the data Lanes stay off, so the data counts as
  // undriven only when all data Lanes are off
  function bit all_data_off();
    return &drive.released[LINK_DATA_LANES-1:0];
  endfunction

  // Data, Valid, Track, clock P and clock N
  function bit [LINK_DRIVER_GROUPS-1:0] groups_off();
    return {drive.released[LINK_CLK_N], drive.released[LINK_CLK_P],
            drive.released[LINK_TRACK], drive.released[LINK_VALID],
            all_data_off()};
  endfunction

  function string convert2string();
    return $sformatf("transmitters off %b", drive.released);
  endfunction
endclass

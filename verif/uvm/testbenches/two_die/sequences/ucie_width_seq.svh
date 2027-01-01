// Reads the registers of one die that show the width of the link
class ucie_width_seq extends ucie_sw_seq;
  uvm_reg_data_t width_code;
  uvm_reg_data_t reversed;

  // Lanes of its receiver that work
  uvm_reg_data_t lane_map;

  `uvm_object_utils(ucie_width_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    read_field("raw_format_enable", "link_width_enabled", width_code);
    read_field("phy_status_rsvd_2_0", "lane_reversal", reversed);
    read_field("current_lane_map_lo_m0", "current_lane_map_lo_m0", lane_map);
  endtask
endclass

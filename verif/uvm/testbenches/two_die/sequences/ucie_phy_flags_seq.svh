// Reads the reason for which the PHY of one die left its link. Only the flag
// for that cause may be set. Software clears it while the link is still in
// LinkError, and it has to stay clear then, as only a new error may set it.
class ucie_phy_flags_seq extends ucie_sw_seq;
  localparam string   WORD  = "err_log1_state_nm3_m0";
  localparam string   FLAGS = "err_log1_flags_m0";
  localparam realtime REST  = 1us;

  typedef enum logic [3:0] {
    PhyFlagNone = 4'b0000,
    PhyFlagStateTimeout = 4'b0001,
    PhyFlagRemoteError = 4'b0100
  } phy_flag_e;

  phy_flag_e expected;

  // Discards the flags of earlier trainings, as a flag stays until it is
  // cleared
  bit     only_clears;

  `uvm_object_utils(ucie_phy_flags_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    if (!only_clears) check(expected, "after the error");
    write_field(WORD, FLAGS, '1);
    check(PhyFlagNone, "once software has cleared it");
    #(REST);
    check(PhyFlagNone, "a while after software has cleared it");
  endtask

  local task check(phy_flag_e wanted, string when_read);
    uvm_reg_data_t value;
    read_field(WORD, FLAGS, value);
    if (value != wanted)
      `uvm_error("phy_flags", $sformatf(
        "expected flags %b in the PHY's error log of %s %s, actual %b", wanted,
        log.get_name(), when_read, value[3:0]))
  endtask
endclass

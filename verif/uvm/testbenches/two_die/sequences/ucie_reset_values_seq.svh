// Register values after a reset, before software has written any. The
// controller is identified by its header, and the settings have to match the
// reported capabilities of the die. The register blocks of the die have to
// carry the ID of the chip's vendor, which software can write.
class ucie_reset_values_seq extends ucie_sw_seq;
  localparam string HEADER      = "pcie_ext_cap_id";
  localparam string CAPABILITY  = "dvsec_id";
  localparam string CONTROL     = "raw_format_enable";
  localparam int    UCIE_VENDOR = 16'hd2de;
  localparam int    DVSEC_ID    = 16'h0023;
  localparam string CHIP_VENDOR = "chip_vendor_id";

  // Blocks that a vendor adds, and one that the spec defines
  localparam string OWN_BLOCKS [] = '{"vendor_id", "vendor_id_8000"};
  localparam string SPEC_BLOCK    = "Vendor_Id";

  // The two fields number the widths differently
  localparam int CAPABLE_X8 = 7;
  localparam int TARGET_X8  = 1;
  localparam int TARGET_X16 = 2;

  `uvm_object_utils(ucie_reset_values_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t header, capable, control;
    uvm_reg_data_t width;
    read_word(HEADER, header);
    read_word(CAPABILITY, capable);
    read_word(CONTROL, control);
    judge(HEADER, "pcie_ext_cap_id", header, DVSEC_ID);
    judge(HEADER, "pcie_ext_cap_rev", header, 1);
    judge(HEADER, "dvsec_vendor_id", header, UCIE_VENDOR);
    judge(HEADER, "dvsec_revision", header, 0);
    judge(CAPABILITY, "dvsec_id", capable, 0);
    judge(CAPABILITY, "raw_format", capable, 1);
    width = field_of(capable, CAPABILITY, "max_link_width");
    judge(CONTROL, "target_link_width", control,
          width == CAPABLE_X8 ? TARGET_X8 : width + TARGET_X16);
    judge(CONTROL, "target_link_speed", control,
          field_of(capable, CAPABILITY, "max_link_speed"));
    judge(CONTROL, "multi_protocol_enable", control,
          field_of(capable, CAPABILITY, "multi_protocol_cap"));
    judge(CONTROL, "flit_format_enables", control,
          field_of(capable, CAPABILITY, "streaming_flit_caps"));
    judge(CONTROL, "raw_format_enable", control, 0);
    judge(CONTROL, "start_link_training", control, 0);
    judge(CONTROL, "retrain_link", control, 0);
    check_vendor();
  endtask

  local task check_vendor();
    uvm_reg_data_t start;
    uvm_reg_data_t mine = $urandom_range(32'hFFFF);
    read_field(CHIP_VENDOR, CHIP_VENDOR, start);
    write_field(CHIP_VENDOR, CHIP_VENDOR, mine);
    foreach (OWN_BLOCKS[i]) check_header(OWN_BLOCKS[i], "vendor_id", mine);
    check_header(SPEC_BLOCK, SPEC_BLOCK, UCIE_VENDOR);
    write_field(CHIP_VENDOR, CHIP_VENDOR, start);
  endtask

  local task check_header(string word, string field, uvm_reg_data_t expected);
    uvm_reg_data_t value;
    read_field(word, field, value);
    if (value != expected)
      `uvm_error("vendor_id_value", $sformatf(
        "expected vendor 0x%0h in the header %s of %s, actual 0x%0h", expected, word,
        log.get_name(), value))
  endtask

  local function void judge(
    string word, string field, uvm_reg_data_t whole, uvm_reg_data_t expected
  );
    uvm_reg_data_t value = field_of(whole, word, field);
    if (value != expected)
      `uvm_error("register_value_after_reset", $sformatf(
        "expected 0x%0h in %s of %s after the reset, actual 0x%0h", expected, field,
        log.get_name(), value))
  endfunction
endclass

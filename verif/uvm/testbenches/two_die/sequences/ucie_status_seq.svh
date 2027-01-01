// Reads the status of the Adapter of one die about timeouts and about the link
class ucie_status_seq extends ucie_sw_seq;
  localparam string STATUS    = "uncorr_err_status";
  localparam string LOG       = "header_log1_hi";
  localparam string LINK      = "raw_format_enable";
  localparam string THRESHOLD = "remote_reg_access_threshold";

  bit            timed_out;
  uvm_reg_data_t reason;
  uvm_reg_data_t threshold;
  bit            link_status;

  `uvm_object_utils(ucie_status_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  // First status bit is the Adapter's timeout
  task body();
    uvm_reg_data_t value;
    read_field(STATUS, STATUS, value);
    timed_out = value[0];
    read_field(LOG, "hl2_timeout_enc", reason);
    read_field(THRESHOLD, THRESHOLD, threshold);
    read_field(LINK, "link_status", value);
    link_status = value[0];
  endtask
endclass

// Checks a die whose controller is or was in reset. The reset has to end all
// requests of software, and a lost register access has to end as refused.
class ucie_lost_access_seq extends ucie_sw_seq;
  localparam string CONTROL = "mailbox_trigger";

  // Requests of software that a controller reset ends, and their fields
  localparam string REQUESTS [] = '{
    "runtime_link_test_start", "retrain_link", "resume_training"};
  localparam string WORDS [] = '{
    "rlt_ctrl_1_0", "raw_format_enable", "phy_status_rsvd_2_0"};

  // If clear, the sequence only reads the state, for a later comparison
  bit            after_reset = 1;

  // Also requests a link test. The start bit returns to 0 once the status shows
  // busy, even in a reset of the controller.
  bit            asks;

  // Final status of the access that was in progress, if any
  uvm_reg_data_t status;
  uvm_reg_data_t header_low;
  uvm_reg_data_t header_high;

  `uvm_object_utils(ucie_lost_access_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    if (after_reset) check_requests();
    read_field("corr_err_mask", "header_log1_lo", header_low);
    read_field("header_log1_hi", "header_log1_hi", header_high);
  endtask

  local task check_requests();
    uvm_reg_data_t value;
    if (asks) write_field(WORDS[0], REQUESTS[0], 1);
    foreach (REQUESTS[i]) begin
      read_field(WORDS[i], REQUESTS[i], value);
      if (value != 0)
        `uvm_error("stale_request_bit", $sformatf(
          "expected %s to read 0 after a controller reset, it reads 1",
          REQUESTS[i]))
    end
    read_field(CONTROL, CONTROL, value);
    if (value != 0)
      `uvm_error("mailbox_lost_busy",
        "expected the mailbox free after a controller reset, it is busy")
    read_field(CONTROL, "mailbox_status", status);
  endtask
endclass

// Types for the pins between the Adapter and the registers beside it
package adapter_register_types_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  // Reason of a timeout, in the encoding of Header Log 2
  typedef enum logic [3:0] {
    AdapterTimeoutNone         = 4'h0,
    AdapterTimeoutExchange     = 4'h1,
    AdapterTimeoutResponse     = 4'h2,
    AdapterTimeoutActiveEntry  = 4'h3,
    AdapterTimeoutLocalAccess  = 4'h5,
    AdapterTimeoutRemoteAccess = 4'h7
  } adapter_timeout_e;

  // Request without an answer
  typedef enum logic [2:0] {
    AdapterWaitedForActive    = 3'b001,
    AdapterWaitedForL1        = 3'b010,
    AdapterWaitedForL2        = 3'b011,
    AdapterWaitedForLinkReset = 3'b100,
    AdapterWaitedForDisabled  = 3'b101
  } adapter_waited_for_e;

  typedef struct {
    adapter_timeout_e    reason;
    adapter_waited_for_e waited_for;
  } adapter_timeout_s;

  localparam int unsigned TIMEOUT_BITS = 24;

  // Values fixed by the build of the design. Times are in its clocks
  typedef struct {
    // Timeout for the testbench, as software sets the real one
    int unsigned timeout;
    int unsigned linkerror;
    int unsigned pm_watch;
    int unsigned pm_answer;

    // Packets that either end of RDI and FDI accepts before it returns a credit
    int unsigned config_credits;
    bit          has_data_clocks;
    bit          has_report_pins;
    bit          has_retimer_pins;

    // Whether the testbench models the registers and the mailbox, and where the
    // first block of memory registers starts in them
    bit          plays_registers;
    bit [23:0]   first_block_base;
  } adapter_design_s;

  // Access at the register side
  typedef struct packed {
    logic        is_remote;
    logic        is_write;
    logic        is_64_bit;
    logic [23:0] offset;
    logic [7:0]  byte_enable;
    logic [63:0] data;
  } target_request_s;

  typedef struct packed {
    logic [63:0] data;
    logic        is_unsupported;
    logic        has_failed;
  } target_response_s;

  // Mailbox access to the remote's registers
  typedef struct packed {
    logic [4:0]  opcode;
    logic [7:0]  byte_enable;
    logic [23:0] address;
    logic [63:0] data;
  } mailbox_request_s;

  // Defect of a mailbox access. No request has a reserved opcode, and the
  // other defects only set bits that are zero in a request
  typedef enum int {
    MailboxFlawNone,
    MailboxFlawReservedOpcode,
    MailboxFlawUnalignedAddress,
    MailboxFlawUpperBytes,
    MailboxFlawReservedAddress
  } mailbox_flaw_e;

  // Encoding of the status register of the mailbox
  typedef enum logic [1:0] {
    MailboxStatusAborted     = 2'b00,
    MailboxStatusUnsupported = 2'b01,
    MailboxStatusReserved    = 2'b10,
    MailboxStatusSuccess     = 2'b11
  } mailbox_status_e;

  typedef struct packed {
    logic [1:0]  status;
    logic [63:0] data;
    logic        has_header;
    logic [63:0] header;
  } mailbox_result_s;

  // Write of the remote or the Protocol Layer to one half of the data
  typedef struct {
    bit          is_high;
    bit [3:0]    byte_enable;
    logic [31:0] data;
    realtime     started_at;
    realtime     ended_at;
  } mailbox_data_write_s;

  // Inputs of the Adapter from the registers and software
  typedef struct packed {
    logic       raw_format_enable;
    logic       link_reset;
    logic       retrain;
    logic [3:0] access_threshold;

    // For all waits on the remote, with 0 for no limit
    logic [TIMEOUT_BITS-1:0] timeout_cycles;
    logic       correctable_error;
    logic       nonfatal_error;
    logic       fatal_error;
    logic       link_down_error;
  } adapter_settings_s;

  // Reports of the Adapter to the registers
  typedef struct packed {
    logic [3:0]  link_state;
    logic [3:0]  rdi_state;
    logic        exchange_passed;
    logic        exchange_invalid;
    logic        timeout_valid;
    logic [3:0]  timeout_reason;
    logic [2:0]  timeout_waited_for;
    logic        parity_error;
    logic        fdi_packet_lost;
    logic        rdi_packet_lost;
    logic        invalid_route;
    logic        fatal_message;
    logic        nonfatal_message;
    logic        correctable_message;
    logic        capabilities_valid;
    logic [63:0] capabilities;
    logic        remote_access_timeout;
    logic        phy_fatal_error;
    logic        phy_correctable_error;
    logic        phy_nonfatal_error;
  } adapter_reports_s;
endpackage

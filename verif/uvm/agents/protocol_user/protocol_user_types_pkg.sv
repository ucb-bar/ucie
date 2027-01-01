// Pins above the Protocol Layer, which no interface of the spec defines.
// Software controls the request levels and the report enables, and a user
// provides the words.
package protocol_user_types_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import agent_common_pkg::BITS_PER_BYTE;

  parameter int unsigned WORD_BYTES = verif_cfg_pkg::N_BYTES;
  parameter int unsigned WORD_BITS = WORD_BYTES * BITS_PER_BYTE;

  typedef logic [WORD_BITS-1:0] word_t;

  // In rising order, because a higher request includes the lower ones
  typedef enum int unsigned {
    UserRequestActive, UserRequestRetrain, UserRequestLinkReset, UserRequestDisabled,
    UserRequestLinkError
  } user_request_e;

  parameter int unsigned REQUESTS = 5;

  // One level for each user_request_e, which is also its index
  typedef logic [REQUESTS-1:0] user_requests_t;

  typedef struct packed {
    logic correctable;
    logic nonfatal;
    logic fatal;
  } report_enables_s;

  typedef struct packed {
    logic [3:0] link_state;
    logic       protocol_valid;
    logic [3:0] protocol;
    logic [3:0] format;
    logic       stalled;
    logic       phyinrecenter;
    logic       phyinl1;
    logic       phyinl2;
    logic [2:0] speedmode;
    logic       max_speedmode;
    logic [2:0] lnk_cfg;
    logic       correctable_error;
    logic       uncorrectable_error;
    logic       nonfatal_error;
    logic       fatal_error;
  } user_status_s;

  // One sample of the pins. The words are left out because of their width.
  typedef struct packed {
    user_requests_t  requests;
    report_enables_s enables;
    user_status_s    status;
    logic            word_valid;
    logic            word_ready;
    logic            received_valid;
  } user_pins_s;
endpackage

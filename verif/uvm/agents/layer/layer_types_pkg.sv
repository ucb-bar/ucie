// Encodings and pins common to RDI and FDI
package layer_types_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import agent_common_pkg::BITS_PER_BYTE;

  // Width of the interfaces. An agent uses the part that its configuration
  // selects.
  parameter int unsigned DATA_BYTES_MAX = 256;
  parameter int unsigned DATA_BITS_MAX = DATA_BYTES_MAX * BITS_PER_BYTE;
  parameter int unsigned CONFIG_WIDTH_MAX = 32;
  parameter int unsigned CONFIG_CREDITS_MAX = 32;

  // From a low lp_clk_ack to the pl_clk_req for pl_phyinrecenter. The spec
  // gives no time, so this limit belongs to the testbench.
  parameter int unsigned RECENTER_REQUEST_CLOCKS = 8;

  // The only supported protocol, as encoded on FDI
  parameter logic [7:0] STREAM_STACK_0_STREAMING = 8'h04;
  parameter logic [3:0] PROTOCOL_STREAMING = 4'b0111;
  parameter logic [3:0] FORMAT_RAW = 4'b0001;

  // Upper Layer is the Adapter on RDI and the Protocol Layer on FDI. The
  // Lower Layer is the PHY on RDI and the Adapter on FDI.
  typedef enum bit {LayerRoleUpper, LayerRoleLower} layer_role_e;

  typedef enum logic [3:0] {
    RequestNop       = 4'b0000,
    RequestActive    = 4'b0001,
    RequestL1        = 4'b0100,
    RequestL2        = 4'b1000,
    RequestLinkReset = 4'b1001,
    RequestRetrain   = 4'b1011,
    RequestDisabled  = 4'b1100
  } state_request_e;

  typedef enum logic [3:0] {
    StatusReset       = 4'b0000,
    StatusActive      = 4'b0001,
    StatusActivePmnak = 4'b0011,
    StatusL1          = 4'b0100,
    StatusL2          = 4'b1000,
    StatusLinkReset   = 4'b1001,
    StatusLinkError   = 4'b1010,
    StatusRetrain     = 4'b1011,
    StatusDisabled    = 4'b1100
  } state_status_e;

  // Pins without the data, which is wide and not needed for any rule
  typedef struct packed {
    logic                        lp_irdy;
    logic                        lp_valid;
    logic                        lp_retimer_crd;
    logic [3:0]                  lp_state_req;
    logic                        lp_linkerror;
    logic                        lp_stallack;
    logic                        lp_clk_ack;
    logic                        lp_wake_req;
    logic                        lp_cfg_vld;
    logic                        lp_cfg_crd;
    logic [CONFIG_WIDTH_MAX-1:0] lp_cfg;
    logic                        pl_trdy;
    logic                        pl_valid;
    logic                        pl_retimer_crd;
    logic [3:0]                  pl_state_sts;
    logic                        pl_inband_pres;
    logic                        pl_error;
    logic                        pl_cerror;
    logic                        pl_nferror;
    logic                        pl_trainerror;
    logic                        pl_phyinrecenter;
    logic                        pl_stallreq;
    logic [2:0]                  pl_speedmode;
    logic                        pl_max_speedmode;
    logic [2:0]                  pl_lnk_cfg;
    logic                        pl_clk_req;
    logic                        pl_wake_ack;
    logic                        pl_cfg_vld;
    logic                        pl_cfg_crd;
    logic [CONFIG_WIDTH_MAX-1:0] pl_cfg;

    // Only for FDI. On RDI these stay 0.
    logic                        lp_rx_active_sts;
    logic [7:0]                  lp_stream;
    logic                        lp_corrupt_crc;
    logic                        lp_dllp_valid;
    logic                        pl_rx_active_req;
    logic [7:0]                  pl_stream;
    logic [3:0]                  pl_protocol;
    logic [3:0]                  pl_protocol_flitfmt;
    logic                        pl_protocol_vld;
    logic                        pl_phyinl1;
    logic                        pl_phyinl2;
    logic                        pl_dllp_valid;
    logic                        pl_flit_cancel;
  } layer_pins_s;

  // Speed and the width of the trained link as shown by the Lower Layer.
  // The maximum is 1 above 32 GT/s.
  typedef struct packed {
    logic [2:0] mode;
    logic       maximum;
    logic [2:0] width;
  } link_speed_s;

  function automatic link_speed_s speed_of(layer_pins_s pins);
    return '{mode: pins.pl_speedmode, maximum: pins.pl_max_speedmode,
             width: pins.pl_lnk_cfg};
  endfunction

  function automatic bit is_active(logic [3:0] status);
    return status inside {StatusActive, StatusActivePmnak};
  endfunction

  function automatic bit is_power_management(logic [3:0] status);
    return status inside {StatusL1, StatusL2};
  endfunction

  function automatic bit is_link_down(logic [3:0] status);
    return status inside {StatusReset, StatusLinkReset, StatusDisabled,
                          StatusLinkError};
  endfunction

  // How far down a state takes the link. A higher value includes the lower
  // ones. A request has the same encoding as the state it requests.
  typedef enum logic [1:0] {
    LinkDepthUp, LinkDepthDownByLinkReset, LinkDepthDownByDisabled, LinkDepthDownByLinkError
  } link_depth_e;

  function automatic link_depth_e link_depth(logic [3:0] status);
    case (status)
      StatusLinkReset: return LinkDepthDownByLinkReset;
      StatusDisabled:  return LinkDepthDownByDisabled;
      StatusLinkError: return LinkDepthDownByLinkError;
      default:         return LinkDepthUp;
    endcase
  endfunction

  function automatic bit permits_clock_gating(logic [3:0] status);
    return status inside {StatusReset, StatusLinkReset, StatusDisabled,
                          StatusL1, StatusL2};
  endfunction

  function automatic bit requests_power_management(logic [3:0] request);
    return request inside {RequestL1, RequestL2};
  endfunction

  function automatic bit is_defined_request(logic [3:0] request);
    return request inside {RequestNop, RequestActive, RequestL1,
                           RequestL2, RequestLinkReset, RequestRetrain,
                           RequestDisabled};
  endfunction

  function automatic bit is_defined_status(logic [3:0] status);
    return is_active(status) || is_power_management(status) ||
           is_link_down(status) || status == StatusRetrain;
  endfunction

  // Transitions of the interface state machine. Active.PMNAK has no
  // transition to a PM state, as the Upper Layer has to request Active first.
  function automatic bit is_legal_transition(logic [3:0] from,
                                             logic [3:0] to);
    case (to)
      StatusLinkError: return 1;
      StatusDisabled:  return from != StatusLinkError;
      StatusLinkReset: return !(from inside {StatusLinkError,
                                                 StatusDisabled});
      StatusReset:        return from inside {StatusL2, StatusLinkReset,
                                               StatusDisabled,
                                               StatusLinkError};
      StatusActive:       return from inside {StatusReset, StatusRetrain,
                                               StatusActivePmnak};
      StatusActivePmnak: return from == StatusActive;
      StatusL1:          return from == StatusActive;
      StatusL2:          return from == StatusActive;
      StatusRetrain:     return from inside {StatusActive,
                                               StatusActivePmnak, StatusL1};
      default:             return 0;
    endcase
  endfunction

  // These exits from Active need the stall handshake
  function automatic bit needs_stall(logic [3:0] from, logic [3:0] to);
    return is_active(from) &&
           to inside {StatusRetrain, StatusL1, StatusL2, StatusLinkReset,
                      StatusDisabled};
  endfunction

  function automatic string status_name(logic [3:0] status);
    state_status_e known;
    if (!is_defined_status(status)) return $sformatf("undefined 0b%b", status);
    known = state_status_e'(status);
    return known.name();
  endfunction

  function automatic string request_name(logic [3:0] request);
    state_request_e known;
    if (!is_defined_request(request)) return $sformatf("undefined 0b%b", request);
    known = state_request_e'(request);
    return known.name();
  endfunction
endpackage

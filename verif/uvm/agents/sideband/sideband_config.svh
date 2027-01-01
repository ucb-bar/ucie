// Settings of one sideband agent
class sideband_config extends uvm_object;
  uvm_active_passive_enum is_active = UVM_ACTIVE;
  sideband_transport_e    transport = SidebandTransportSerial;
  bit                     has_checks = 1;
  bit                     has_coverage = 1;

  // Cleared for a bus inside the design on which the parity has not been added
  // yet
  bit                     checks_parity = 1;

  // Remote sets reserved bits at random, which the receiver has to ignore.
  // The monitor then removes them from each packet.
  bit                     sends_reserved_bits = 0;

  // Spec doesn't explicitly say that reserved fields are sent as zero. If
  // cleared, the reserved fields of both sides are ignored.
  bit                     checks_reserved_fields = 1;

  // With this bit set, a packet that the design is not ready for is lost in the
  // same clock, as for a block that only accepts packets it supports
  bit                     receiver_drops_refused = 0;

  // In the spec, a LinkError or a new link initialization ends a pending RDI
  // handshake only for power management. With this bit set, it ends all of
  // them.
  bit                     link_loss_ends_requests = 1;

  // Length of one bit, and the low time between two transfers in bits
  realtime                unit_interval = SIDEBAND_BIT_TIME;
  int unsigned            minimum_gap = 32;

  // Maximum time between a header and its data, or 0 for no limit. A die
  // that was reset in between never sends the data, so the monitor then drops
  // the header.
  realtime                header_silence_limit = 0;

  // Number of register requests that the other die may send before it
  // receives credits back
  int unsigned            register_credits = 4;

  // Time for which a pending request keeps its sender from requesting
  // LinkError. After that the request counts as lost. With 0 the rule of one
  // open request ignores LinkError, for a testbench without a value for this
  // time.
  realtime                request_timeout = 0;

  // Cleared for register accesses over FDI, which never reach the other die
  bit                     has_link_credits = 1;

  // How often a request on FDI has its credit bit set. The bit "is not used for
  // local FDI or RDI credit loops", so the receiver has to ignore it.
  int unsigned            unused_credit_percent = 0;

  // How often the other die sets the poison bit of a successful completion. The
  // bit only has a meaning for a completion with data.
  int unsigned            poison_percent = 0;

  // Set by a test whose other die also sends requests. A credit may then return
  // in the next request instead of a completion or a message.
  bit                     request_returns_credit = 0;

  // Set by a test to make the other die respond without returning credits
  bit                     withholds_credits = 0;

  // Bus on which accesses are sent, which limits their possible
  // destinations
  sideband_location_e     access_location = SidebandLocationLink;

  // Response time of the remote. Before the remote refuses a PM request, it
  // has to observe its own side for one microsecond.
  random_delay            response_delay;
  random_delay            pm_response_delay;

  // Response time for a register access. Without a range, response_delay
  // applies.
  random_delay            access_delay;
  realtime                delay_unit = 1.25ns;

  // Time limits for the response to a PM request and to any other request,
  // or 0 for no check
  realtime                pm_response_limit = 0;
  realtime                response_limit = 0;

  // Set by a test that deliberately blocks one side. The responses of that side
  // may be late or missing, and the other side still has to meet the limits.
  bit                     remote_may_be_late = 0;
  bit                     local_may_be_late = 0;

  int unsigned            ready_percent = 70;

  // Probabilities of a response that is legal but doesn't report success
  int unsigned            stall_percent = 5;
  int unsigned            refusal_percent = 10;

  // Number of Stalls before the response to a register access, and the time
  // between them. Without a range there is at most one, as for messages.
  random_delay            access_stalls;
  random_delay            stall_gap;

  // How often no response follows the last Stall
  int unsigned            silent_after_stall_percent = 0;

  // How often a register access gets no response
  int unsigned            silent_percent = 0;

  bit                     error_injection_enabled = 0;

  // Set by a test that ends while traffic is active
  bit                     was_cut_short = 0;

  localparam int unsigned SLOWEST_PERCENT = 10;
  localparam int unsigned STALLS_MOST = 30;

  `uvm_object_utils_begin(sideband_config)
    `uvm_field_enum(uvm_active_passive_enum, is_active, UVM_DEFAULT)
    `uvm_field_enum(sideband_transport_e, transport, UVM_DEFAULT)
    `uvm_field_int(has_checks, UVM_DEFAULT)
    `uvm_field_int(has_coverage, UVM_DEFAULT)
    `uvm_field_int(checks_parity, UVM_DEFAULT)
    `uvm_field_int(checks_reserved_fields, UVM_DEFAULT)
    `uvm_field_int(sends_reserved_bits, UVM_DEFAULT)
    `uvm_field_int(receiver_drops_refused, UVM_DEFAULT)
    `uvm_field_int(link_loss_ends_requests, UVM_DEFAULT)
    `uvm_field_real(unit_interval, UVM_DEFAULT)
    `uvm_field_int(minimum_gap, UVM_DEFAULT | UVM_DEC)
    `uvm_field_real(header_silence_limit, UVM_DEFAULT)
    `uvm_field_int(register_credits, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(has_link_credits, UVM_DEFAULT)
    `uvm_field_int(unused_credit_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(poison_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(request_returns_credit, UVM_DEFAULT)
    `uvm_field_int(withholds_credits, UVM_DEFAULT)
    `uvm_field_enum(sideband_location_e, access_location, UVM_DEFAULT)
    `uvm_field_object(response_delay, UVM_DEFAULT)
    `uvm_field_object(pm_response_delay, UVM_DEFAULT)
    `uvm_field_object(access_delay, UVM_DEFAULT)
    `uvm_field_real(delay_unit, UVM_DEFAULT)
    `uvm_field_real(pm_response_limit, UVM_DEFAULT)
    `uvm_field_real(response_limit, UVM_DEFAULT)
    `uvm_field_int(remote_may_be_late, UVM_DEFAULT)
    `uvm_field_int(local_may_be_late, UVM_DEFAULT)
    `uvm_field_real(request_timeout, UVM_DEFAULT)
    `uvm_field_int(ready_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(stall_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(refusal_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(silent_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_object(access_stalls, UVM_DEFAULT)
    `uvm_field_object(stall_gap, UVM_DEFAULT)
    `uvm_field_int(silent_after_stall_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(error_injection_enabled, UVM_DEFAULT)
  `uvm_object_utils_end

  function new(string name = "");
    super.new(name);
    response_delay = random_delay::type_id::create("response_delay");
    pm_response_delay = random_delay::type_id::create("pm_response_delay");
    access_delay = random_delay::type_id::create("access_delay");
    access_stalls = random_delay::type_id::create("access_stalls");
    stall_gap = random_delay::type_id::create("stall_gap");
    response_delay.set_range(0, 200);
    pm_response_delay.set_range(800, 1400);
  endfunction

  // Delay of a PM refusal keeps its range, as the spec sets both limits
  function void vary_habits();
    response_delay.vary();
    ready_percent = $urandom_range(100, SLOWEST_PERCENT);
    stall_percent = $urandom_range(STALLS_MOST);
  endfunction

  function bit survives_link_loss(sideband_msg_e request);
    sideband_message_table messages = sideband_message_table::get();
    return !link_loss_ends_requests &&
           messages.is_link_management_request(request) &&
           !messages.asks_for_sleep(request);
  endfunction
endclass

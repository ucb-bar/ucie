// Covers the use of the Protocol Layer's receiver and the order of events in a
// link bring-up
class fdi_link_coverage extends uvm_component;
  uvm_analysis_imp_event #(layer_event, fdi_link_coverage) event_imp;
  uvm_analysis_imp_flit #(layer_flit, fdi_link_coverage) flit_imp;

  `uvm_component_utils(fdi_link_coverage)

  local layer_pins_s pins;
  local int unsigned clocks;
  local logic [3:0] flit_status;

  // Events of the current bring-up
  local bit active_asked;
  local bit asked_before_presence;
  local bit was_withdrawn;
  local bit protocol_before_presence;
  local bit opened_before_request;

  local logic [3:0] receiver_closed_in_state;

  localparam int unsigned QUICK = 2;
  localparam int unsigned SLOW = 5;

  covergroup openings;
    option.per_instance = 1;
    option.comment = "FDI-RXACT, opening the receiver";
    state: coverpoint pins.pl_state_sts {
      bins states[] = {StatusReset, StatusRetrain, StatusActive};
    }
    delay: coverpoint clocks {
      bins next_clock = {1};
      bins quick = {[QUICK:SLOW]};
      bins slow = {[SLOW+1:$]};
    }
    reopened_in_active: coverpoint pins.pl_state_sts == StatusActive &&
                                   receiver_closed_in_state == StatusActive {
      bins seen = {1};
    }
  endgroup

  covergroup closings;
    option.per_instance = 1;
    option.comment = "FDI-RXACT, shutting the receiver";
    state: coverpoint pins.pl_state_sts {
      bins states[] = {StatusActive, StatusActivePmnak, StatusLinkReset,
                       StatusDisabled, StatusLinkError};
    }
    opened_at_once: coverpoint pins.pl_rx_active_req {
      bins seen = {1};
    }
    stall_overlaps: coverpoint pins.lp_stallack iff (
        is_active(pins.pl_state_sts));
  endgroup

  covergroup received_flits;
    option.per_instance = 1;
    option.comment = "FDI-RXACT, Flits before Active";
    state: coverpoint flit_status {
      bins states[] = {StatusReset, StatusRetrain, StatusActive,
                       StatusActivePmnak};
    }
  endgroup

  covergroup received_errors;
    option.per_instance = 1;
    option.comment = "pl_error to an open receiver";
    state: coverpoint pins.pl_state_sts {
      bins states[] = {StatusReset, StatusRetrain, StatusActive};
    }
    has_data: coverpoint pins.pl_valid;
  endgroup

  covergroup bring_ups;
    option.per_instance = 1;
    option.comment = "bring-up, and a request before the training";
    asked_before_presence: coverpoint asked_before_presence;
    was_withdrawn: coverpoint was_withdrawn;
    protocol_before_presence: coverpoint protocol_before_presence;
    opened_before_request: coverpoint opened_before_request;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
    flit_imp = new("flit_imp", this);
    openings = new();
    closings = new();
    received_flits = new();
    received_errors = new();
    bring_ups = new();
  endfunction

  virtual function void write_flit(layer_flit flit);
    if (flit.direction != LayerDirectionUpward || flit.has_error) return;
    flit_status = flit.status;
    received_flits.sample();
  endfunction

  virtual function void write_event(layer_event item);
    pins = item.now;
    clocks = item.clocks;
    case (item.kind)
      LayerEventReceiverOpened: begin
        openings.sample();
        opened_before_request = !active_asked;
      end
      LayerEventReceiverClosed: begin
        closings.sample();
        receiver_closed_in_state = pins.pl_state_sts;
      end
      LayerEventErrorReported:   if (pins.pl_error) received_errors.sample();
      LayerEventRequestChanged:  note_request(item.past);
      LayerEventPresenceChanged: if (pins.pl_inband_pres)
        protocol_before_presence = pins.pl_protocol_vld;
      LayerEventStatusChanged: note_status(item.past.pl_state_sts);
      LayerEventResetEnded:    restart();
      default:                 ;
    endcase
  endfunction

  local function void restart();
    active_asked = 0;
    asked_before_presence = 0;
    was_withdrawn = 0;
    opened_before_request = 0;
  endfunction

  local function void note_request(layer_pins_s past);
    if (pins.pl_state_sts != StatusReset) return;
    if (pins.lp_state_req == RequestActive) begin
      active_asked = 1;
      if (!pins.pl_inband_pres) asked_before_presence = 1;
    end else if (past.lp_state_req == RequestActive) was_withdrawn = 1;
  endfunction

  local function void note_status(logic [3:0] from);
    if (from == StatusReset && pins.pl_state_sts == StatusActive)
      bring_ups.sample();
    if (pins.pl_state_sts == StatusReset) restart();
  endfunction
endclass

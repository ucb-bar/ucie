// PHY that reports a framing error at a chosen edge of the receive clock
// after FDI's receiver has opened. In most cases it is the first edge at which
// the error has to show
class opening_error_driver extends layer_lower_driver #(virtual rdi_if);
  typedef enum int {AimFirstPending, AimWhileOpening, AimAnyEdge} aim_e;

  localparam int unsigned EDGE_MOST = 8;

  // Delay of the Protocol Layer before it opens its receiver, so that the PHY
  // is ready by then
  localparam int unsigned ANSWER_CLOCKS = 40;

  local receiver_opening opening;
  local aim_e aim;
  local int unsigned error_edge;

  // Set for the rounds that repeat until the case has occurred
  bit aims_at_opening;

  // Present delay of the Protocol Layer
  int unsigned answer_clocks = ANSWER_CLOCKS;

  `uvm_component_utils(opening_error_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    opening = receiver_opening::type_id::create("opening");
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    draw_edge();
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", opening.fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      opening.run();
      super.run_phase(phase);
    join
  endtask

  local function void draw_edge();
    randcase
      2: aim = AimFirstPending;
      1: aim = AimWhileOpening;
      1: aim = AimAnyEdge;
    endcase
    error_edge = $urandom_range(EDGE_MOST, 1);
  endfunction

  // Value driven at one edge is sampled at the next
  protected virtual function bit may_show_error();
    if (is_too_early()) return 0;
    draw_edge();
    return 1;
  endfunction

  local function bit is_too_early();
    if (opening.edges_open() == 0 && !opening.is_about_to_open(answer_clocks))
      return 1;
    case (aims_at_opening ? AimWhileOpening : aim)
      // With one clock the first edge already counts
      AimFirstPending: return cfg.has_separate_clocks &&
                         !opening.is_next_edge_settled();
      AimAnyEdge: return opening.edges_open() + 1 < error_edge;
      default:    return 0;
    endcase
  endfunction
endclass

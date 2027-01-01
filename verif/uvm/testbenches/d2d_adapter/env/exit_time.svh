// Time that FDI takes to leave Active. Only clocks count in which the Adapter
// isn't waiting for another agent
class exit_time extends uvm_object;
  adapter_env_config cfg;
  bit is_running;

  // Receiver opens and closes during the exit, and each edge may come late
  bit counts_late_edges;
  int unsigned clocks;
  local bit receive_clock_stopped;

  // Single edge ends the silence that indicates a stopped clock, and the wait
  // for it restarts. Only a silence that such an edge cuts short is excused,
  // and only for as many edges as the level needs to cross. A silence that
  // reached its end has already indicated the stopped clock
  bit forgives_silences;
  local bit gate_was_shut;
  local int unsigned silence_length;
  local int unsigned silent_clocks;
  local int unsigned last_edges;
  local int unsigned edges_after_stop;
  int unsigned silences_forgiven;
  local int unsigned clocks_forgiven;

  // For an exit that may start while the receiver still opens, which takes more
  // edges. Then only `clocks_in_all` limits the number of excused silences
  bit forgives_every_silence;

  // No clock is excused from this limit, so every exit has an end
  int unsigned clocks_in_all;

  // PHY may stop the transmit clock for a new rate or phase. The Adapter
  // waits for that clock only until it has given the edges that a crossing
  // needs, counted from the moment at which the Adapter was last not waiting
  // for another agent
  local int unsigned transmit_edges_before;

  // Number of exits in the whole run that were in time only because of such an
  // excuse
  int unsigned uses;

  `uvm_object_utils(exit_time)

  function new(string name = "");
    super.new(name);
  endfunction

  function void start();
    is_running = 1;
    clocks = 0;
    receive_clock_stopped = 0;
    gate_was_shut = 0;
    silence_length = 0;
    silent_clocks = 0;
    edges_after_stop = 0;
    silences_forgiven = 0;
    clocks_forgiven = 0;
    clocks_in_all = 0;
    if (cfg.clock_reset_vif == null) return;
    last_edges = cfg.clock_reset_vif.receive_edges;
    transmit_edges_before = cfg.clock_reset_vif.transmit_edges;
  endfunction

  function void stop();
    is_running = 0;
  endfunction

  // Called once in every clock
  function void count(bit is_other_at_work);
    if (!is_running) return;
    if (cfg.clock_reset_vif != null) begin
      note_receive_edge();
      if (cfg.clock_reset_vif.gate_is_open === 0) begin
        receive_clock_stopped = 1;
        gate_was_shut = 1;
      end
      silence_length++;
      if (is_other_at_work)
        transmit_edges_before = cfg.clock_reset_vif.transmit_edges;
      else if (waits_for_transmit_clock()) return;
    end
    if (is_other_at_work) return;
    clocks++;
    clocks_in_all++;
    silent_clocks++;
  endfunction

  local function bit waits_for_transmit_clock();
    return cfg.clock_reset_vif.transmit_gate_is_open === 0 &&
           cfg.clock_reset_vif.transmit_edges - transmit_edges_before <
           adapter_env_config::FOLLOW_TRANSMIT_CLOCKS;
  endfunction

  local function void note_receive_edge();
    int unsigned edges = cfg.clock_reset_vif.receive_edges;
    if (edges == last_edges) return;
    last_edges = edges;
    if (receive_clock_stopped) edges_after_stop++;
    if (forgives_silences && gate_was_shut &&
        silence_length < cfg.stopped_clock_clocks() &&
        (forgives_every_silence ||
         edges_after_stop <= adapter_env_config::FOLLOW_RECEIVE_CLOCKS)) begin
      clocks -= silent_clocks;
      clocks_forgiven += silent_clocks;
      silences_forgiven++;
    end
    gate_was_shut = 0;
    silence_length = 0;
    silent_clocks = 0;
  endfunction

  function int unsigned limit();
    return cfg.linkerror_follow_clocks +
           (counts_late_edges ? cfg.late_edge_clocks : 0) +
           (receive_clock_stopped ? cfg.stopped_clock_clocks()
                                  : cfg.receive_trip_clocks);
  endfunction

  function int unsigned limit_in_all();
    return cfg.linkerror_follow_clocks +
           (counts_late_edges ? cfg.late_edge_clocks : 0) +
           adapter_env_config::RECEIVER_SHUT_CLOCKS;
  endfunction

  function bit is_in_time();
    return clocks <= limit() && clocks_in_all <= limit_in_all();
  endfunction

  // Called once at the end of each exit
  function void note_use();
    if (is_in_time() && clocks + clocks_forgiven > limit()) uses++;
  endfunction
endclass

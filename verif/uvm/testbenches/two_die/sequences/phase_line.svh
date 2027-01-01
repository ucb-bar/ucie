// Forwarded clock's delay as one line, counted in taps. Where the TX clock
// is divided from the main clock, the delay line covers less than its period.
// The coarse phase then continues the sweep, one main clock period at a time,
// and the line closes to a circle.
class phase_line extends uvm_object;
  // One tap of the forwarded clock's delay line, as designed
  localparam real TAP_PS = 1.6;

  // Points in each main clock period, close enough to find any eye
  localparam int  POINTS = 4;

  // Main clock periods in one TX clock period, and taps in each
  local int periods   = 1;
  local int main_taps = GLOBAL_TAPS;

  `uvm_object_utils(phase_line)

  function new(string name = "");
    super.new(name);
  endfunction

  static function phase_line at_rate(rate_e rate);
    rate_setup_t setup    = ucie_clock_seq::setup_of(rate);
    real         main_ghz = setup.main_clk == MainClkPll12 ? 12.0 : 8.0;
    at_rate = phase_line::type_id::create("at_rate");
    if (setup.log2_div == 0) return at_rate;
    at_rate.periods   = 1 << setup.log2_div;
    at_rate.main_taps = int'(1000.0 / main_ghz / TAP_PS);
  endfunction

  function bit is_circle();
    return periods > 1;
  endfunction

  // Only the lowest rate divides the main clock by four
  function bit is_lowest_rate();
    return periods == 4;
  endfunction

  // Returns one UI. On a circle, two UI are one TX clock period
  function int ui();
    return length() / 2;
  endfunction

  function int length();
    return is_circle() ? periods * main_taps : GLOBAL_TAPS;
  endfunction

  function bit holds(int position);
    return is_circle() || position inside {[0:GLOBAL_TAPS-1]};
  endfunction

  // Returns the positions of a sweep. The step only applies to a straight line.
  function void get_points(int step, output int points [$]);
    if (is_circle())
      for (int i = 0; i < periods * POINTS; i++)
        points.push_back(i * main_taps / POINTS);
    else
      for (int taps = 0; taps < GLOBAL_TAPS; taps += step)
        points.push_back(taps);
  endfunction

  function int widest_step(int step);
    return is_circle() ? (main_taps + POINTS - 1) / POINTS : step;
  endfunction

  // Returns the number of taps in one count of an edge that is reported to the
  // remote. The message has 8 bits for each edge and defines no unit.
  function int edge_unit();
    return is_circle() ? 4 : 1;
  endfunction

  // Returns the number of half main clock periods of lead. Only even codes are
  // used, since a change of the lowest bit can slip the divider.
  function int unsigned coarse(int position);
    int period = wrapped(position) / main_taps;
    return is_circle() ? 2 * ((periods - period) % periods) : 0;
  endfunction

  // Delay line ends slightly before the position at which the next coarse
  // code starts
  function int unsigned taps(int position);
    int fine = is_circle() ? wrapped(position) % main_taps : position;
    return fine < GLOBAL_TAPS ? fine : GLOBAL_TAPS - 1;
  endfunction

  // Returns the early end of the eye, taken as one UI below the late end.
  //
  // This assumes that the late end is where a gated clock loses the first UI of
  // a burst. A clock that starts up to a UI early still passes, as the receiver
  // drops the extra sample. The passing range can therefore be wider than the
  // eye, and its width alone doesn't determine the center. A sweep may step
  // over the data edge inside the range or show it as one failing point.
  function int early_edge(int low, int high, bit high_known);
    return is_circle() && high_known && high - low > ui() ? high - ui() : low;
  endfunction

  // Returns the clock position to choose in an eye. If the clock is divided by
  // four, the dividers can restart half a UI away after a rate change, so
  // software sweeps again afterwards.
  virtual function int pick(int low, int high);
    return (low + high) / 2;
  endfunction

  // Returns the narrowest eye that the spec allows for a channel, in taps. The
  // value applies to a transmitter and a receiver without noise.
  static function int least_eye(rate_e rate);
    real part = rate inside {Rate24, Rate32} ? 0.65 : 0.75;
    return int'(part * 1000.0 / rate_gts(rate) / TAP_PS);
  endfunction

  local function int wrapped(int position);
    int rest = position % length();
    return rest < 0 ? rest + length() : rest;
  endfunction
endclass

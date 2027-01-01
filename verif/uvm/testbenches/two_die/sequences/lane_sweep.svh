// Results of one sweep, with a pass or fail for every Lane at every setting.
// The class finds the widest range in which a Lane, or a group of Lanes,
// passes.
class lane_sweep extends uvm_object;
  typedef bit [RESULT_LANES-1:0] lanes_t;

  typedef struct {
    bit found;
    int low;
    int high;

    // Edge is known only if a setting beyond it was tried and failed
    bit low_known;
    bit high_known;
  } window_t;

  int     settings [$];
  lanes_t passes   [$];

  `uvm_object_utils(lane_sweep)

  function new(string name = "");
    super.new(name);
  endfunction

  // Settings have to be added in ascending order
  function void add(int setting, lanes_t lanes);
    settings.push_back(setting);
    passes.push_back(lanes);
  endfunction

  // Counts a single failing point between two passing ones as passed, on a line
  // that closes to a circle
  function void bridge();
    lanes_t seen [$]   = passes;
    int     last_index = seen.size() - 1;
    foreach (passes[i])
      passes[i] |= seen[i == 0 ? last_index : i - 1] & seen[i == last_index ? 0 : i + 1];
  endfunction

  // Appends the same results again at a later position, for a line that closes
  // to a circle
  function void repeat_after(int length);
    int points = settings.size();
    for (int i = 0; i < points; i++) add(settings[i] + length, passes[i]);
  endfunction

  function window_t widest(lanes_t group, bit both_edges = 0);
    window_t best  = '{default: 0};
    window_t eye;
    int      start = -1;
    foreach (settings[i]) begin
      if ((passes[i] & group) != group) begin
        start = -1;
        continue;
      end
      if (start < 0) start = i;
      eye = '{found: 1, low: settings[start], high: settings[i],
              low_known: start > 0,
              high_known: i < settings.size() - 1 &&
                          (passes[i+1] & group) != group};
      if (both_edges && !(eye.low_known && eye.high_known)) continue;
      if (!best.found || eye.high - eye.low > best.high - best.low) best = eye;
    end
    return best;
  endfunction

  // Each edge of a coarse sweep can be off by one step, so a range with both
  // edges found is preferred to an open one that is up to two steps wider
  function window_t whole_eye(lanes_t group, int step);
    window_t open   = widest(group);
    window_t closed = widest(group, 1);
    if (closed.found &&
        closed.high - closed.low >= open.high - open.low - 2 * step)
      return closed;
    return open;
  endfunction

  // Returns the range that contains the given setting, for a sweep with more
  // than one eye
  function window_t around(lanes_t group, int setting);
    lane_sweep part = new("part");
    int        low  = -1, high = -1;
    foreach (settings[i]) if ((passes[i] & group) != group) begin
      if (settings[i] <= setting) low = i;
      else if (high < 0) high = i;
    end
    if (high < 0) high = settings.size();
    for (int i = low + 1; i < high; i++) part.add(settings[i], passes[i]);
    around            = part.widest(group);
    around.low_known  = low >= 0;
    around.high_known = high < settings.size();
  endfunction

  function bit passes_everywhere(lanes_t group);
    foreach (passes[i]) if ((passes[i] & group) != group) return 0;
    return passes.size() > 0;
  endfunction

  function string map(lanes_t group);
    string text = "";
    foreach (passes[i]) text = {text, (passes[i] & group) == group ? "1" : "0"};
    return text;
  endfunction
endclass

// LFSR of every logical Lane, one bit for each UI
class lane_scrambler extends uvm_object;
  localparam int unsigned STATE_BITS = 23;
  localparam int unsigned SEEDS = 8;

  // Feedback bits, from the lower terms of the polynomial
  localparam bit [STATE_BITS-1:0] FEEDBACK =
      1 << 0 | 1 << 2 | 1 << 5 | 1 << 8 | 1 << 16 | 1 << 21;

  local static const bit [STATE_BITS-1:0] seeds[SEEDS] = '{
      23'h1DBFBC, 23'h0607BB, 23'h1EC760, 23'h18C0DB,
      23'h010F12, 23'h19CFC9, 23'h0277CE, 23'h1BB807};

  local bit [STATE_BITS-1:0] states[DATA_LANES];

  `uvm_object_utils(lane_scrambler)

  function new(string name = "");
    super.new(name);
    restart();
  endfunction

  function void restart();
    foreach (states[lane]) states[lane] = seeds[lane % SEEDS];
  endfunction

  function lane_set_t next_levels();
    lane_set_t levels;
    foreach (states[lane]) begin
      levels[lane] = states[lane][STATE_BITS-1];
      states[lane] = states[lane] << 1 ^ (levels[lane] ? FEEDBACK : '0);
    end
    return levels;
  endfunction
endclass

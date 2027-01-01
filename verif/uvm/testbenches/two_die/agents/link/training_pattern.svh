// Bits of a training pattern as the spec defines them, one UI after the
// other. The pattern of a Lane pauses between the bursts of a test.
class training_pattern;
  localparam int LFSR_BITS = 23;
  localparam int SEEDS     = 8;
  typedef logic [LFSR_BITS-1:0] lfsr_t;
  localparam lfsr_t SEED [SEEDS] = '{
    23'h1DBFBC, 23'h0607BB, 23'h1EC760, 23'h18C0DB,
    23'h010F12, 23'h19CFC9, 23'h0277CE, 23'h1BB807};

  // Feedback taps of the shift register
  localparam lfsr_t TAPS = 23'h210125;

  localparam int LANE_ID_UI = 16;

  // Lane ID pattern has these bits at both ends and the Lane number between
  // them
  localparam logic [3:0] LANE_ID_END = 4'b1010;

  local lfsr_t       lfsr [LINK_DATA_LANES];
  local bit          numbered;
  local int unsigned done;

  function new(logic [2:0] data_pattern);
    numbered = data_pattern == PATTERN_LANE_ID;
    foreach (lfsr[lane]) lfsr[lane] = SEED[lane % SEEDS];
  endfunction

  function logic [LINK_DATA_LANES-1:0] next();
    foreach (next[lane])
      next[lane] = numbered ? lane_id(lane) >> (done % LANE_ID_UI) :
                              lfsr[lane][LFSR_BITS-1];
    foreach (lfsr[lane])
      lfsr[lane] = (lfsr[lane] << 1) ^ (lfsr[lane][LFSR_BITS-1] ? TAPS : '0);
    done++;
  endfunction

  local static function logic [LANE_ID_UI-1:0] lane_id(int lane);
    return {LANE_ID_END, 8'(lane), LANE_ID_END};
  endfunction
endclass

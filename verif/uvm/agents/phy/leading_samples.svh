// Contents of the PHY's word before the first UI of a pattern, from a time when
// Valid and the data Lanes weren't driven. The clock was stopped after that, so
// these samples are delivered with the pattern
class leading_samples extends uvm_object;
  typedef enum int {LeadingNoiseRandom, LeadingNoiseHigh, LeadingNoiseLow,
      LeadingNoiseFalseStart} leading_noise_e;

  leading_noise_e noise;

  // Next rise of Valid is the first UI of the pattern
  bit is_armed;

  // Number of UI that were replaced, and whether Valid was high in one of them
  int unsigned ui;
  bit          has_high_valid;

  `uvm_object_utils(leading_samples)

  function new(string name = "");
    super.new(name);
    noise = leading_noise_e'($urandom_range(LeadingNoiseFalseStart));
  endfunction

  function void replace(ref lane_levels_s held[$]);
    int unsigned shift = $urandom_range(GROUP_UI - 1, 1);
    is_armed = 0;
    ui = held.size();
    foreach (held[i]) begin
      held[i].data = lane_set_t'($urandom());
      case (noise)
        LeadingNoiseHigh:       held[i].valid = 1;
        LeadingNoiseLow:        held[i].valid = 0;
        LeadingNoiseFalseStart: held[i].valid = VALID_FRAME[(i + shift) % GROUP_UI];
        default:                held[i].valid = $urandom_range(1);
      endcase
      has_high_valid |= held[i].valid;
    end
  endfunction
endclass

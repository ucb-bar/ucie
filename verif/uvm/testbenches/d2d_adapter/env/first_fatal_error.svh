// Predicts the bit that the First Fatal Error Indicator has to name. "Once set,
// the value of this field does not change until SW clears the corresponding"
// status bit
class first_fatal_error extends uvm_object;
  localparam int NOBODY = -1;
  localparam bit [link_register::WORD_BITS-1:0] ERRORS = 'h3F;

  // Time that an error may take to show in the registers
  realtime settling_time;

  // Only set once no other error can have been first
  local int first = NOBODY;

  // Software has read this bit as set since its last clear
  local bit is_sure;

  // Bits that may be set, and the time of the last error
  local bit [link_register::WORD_BITS-1:0] possible;
  local realtime last_error;

  // Software cleared all of them at once. "HW is rearmed to capture subsequent
  // first fatal errors", so a single error after it is the first. This no
  // longer holds once software has changed which of them are fatal
  local bit is_rearmed;
  local realtime rearmed_at;
  local bit [link_register::WORD_BITS-1:0] severity;

  // Known only because software cleared all bits
  local bit is_fresh;

  `uvm_object_utils(first_fatal_error)

  function new(string name = "");
    super.new(name);
  endfunction

  // Bits are unknown until software has read them
  function void forget();
    first = NOBODY;
    is_sure = 0;
    is_rearmed = 0;
    possible = '1;
    last_error = $realtime;
  endfunction

  // Reset of the controller keeps the values of the registers, except for an
  // error shortly before it
  function void outlast_reset(realtime began, realtime race_time);
    if (last_error + race_time > began) forget();
  endfunction

  function void note_error(int unsigned index, bit is_fatal);
    bit [link_register::WORD_BITS-1:0] others = possible & ~(1 << index);
    if (first != NOBODY && first != index && !is_sure) first = NOBODY;

    // Of two errors at about the same time either may be the first
    if (first != NOBODY && first != index &&
        $realtime - last_error <= settling_time) first = NOBODY;
    if (first == NOBODY && others == 0 && is_fatal && !possible[index]) begin
      first = index;
      is_sure = 0;
    end
    possible[index] = 1;
    last_error = $realtime;
  endfunction

  function void note_clear(bit [link_register::WORD_BITS-1:0] cleared,
                           bit [link_register::WORD_BITS-1:0] severity);
    if (first != NOBODY && cleared[first]) is_sure = 0;
    is_rearmed = (ERRORS & ~cleared) == 0;
    rearmed_at = $realtime;
    this.severity = severity;
  endfunction

  function void note_status(bit [link_register::WORD_BITS-1:0] status,
                            bit [link_register::WORD_BITS-1:0] severity,
                            realtime since);
    if (since > last_error + settling_time) possible = status;
    if (is_rearmed && since > rearmed_at + settling_time)
      name_lone_error(status & ERRORS, severity);
    if (first == NOBODY) return;

    // Second error that is set may have been there before the first
    if (status[first]) is_sure |= (status & ~(1 << first)) == 0;
    else if (!possible[first]) first = NOBODY;
  endfunction

  local function void name_lone_error(
      bit [link_register::WORD_BITS-1:0] status,
      bit [link_register::WORD_BITS-1:0] severity);
    if (status == 0) return;
    is_rearmed = 0;
    is_fresh = 0;
    if (!$onehot(status) || severity != this.severity ||
        (status & severity) == 0) return;
    is_fresh = !is_sure;
    first = $clog2(status);
    is_sure = 1;
  endfunction

  function bit came_after_clear();
    return is_fresh;
  endfunction

  function bit is_known(realtime since);
    return first != NOBODY && is_sure && since > last_error + settling_time;
  endfunction

  function int unsigned index();
    return first;
  endfunction
endclass

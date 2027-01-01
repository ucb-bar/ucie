// Number of main clock changes that `main_clock_watch` has judged, for each
// die. A check that never ran would look like one without an error, so
// `rate_change_checker` compares this count with the rates that the die
// requested.
class main_clock_log;
  // Changes from a clock that is too fast for the dividers
  static int unsigned slow_downs [NUM_DIES];

  // Only for an injected fault. Holds the clock gate of a die open
  static bit          opens_gate [NUM_DIES];

  // Only for an injected fault. Keeps the reset of a die's PHY low while its
  // clock tile enters reset. `reset_kept_low` shows that this happened.
  static bit          keeps_reset_low [NUM_DIES];
  static bit          reset_kept_low  [NUM_DIES];

  static local int unsigned judged [NUM_DIES];

  static function void note(int die, bit is_too_fast);
    judged[die]++;
    slow_downs[die] += is_too_fast;
  endfunction

  static function int unsigned changes(int die);
    return judged[die];
  endfunction
endclass

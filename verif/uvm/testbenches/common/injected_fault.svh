// Fault that +error=NAME selects, for the drivers that inject it
class injected_fault;
  localparam string NO_FAULT = "NONE";

  // Returns NO_FAULT in the second run without the fault, which shows how the
  // checks behave without it
  static function string name();
    string selected;
    if ($test$plusargs("no_fault") || !$value$plusargs("error=%s", selected))
      return NO_FAULT;
    return selected;
  endfunction
endclass

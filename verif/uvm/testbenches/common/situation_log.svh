// Counts the situations that a test is made for. A test lists them at its
// start. The regression fails if one of them occurred in no seed
class situation_log;
  local static int unsigned counts[string];

  // Part of the name may come from an enum value
  static function void expect_one(string name);
    name = snake_case(name);
    if (!counts.exists(name)) counts[name] = 0;
  endfunction

  static function void note(string name);
    name = snake_case(name);
    counts[name]++;
    `uvm_info_context("situation", name, UVM_MEDIUM, uvm_root::get())
  endfunction

  static function int unsigned times(string name);
    name = snake_case(name);
    return counts.exists(name) ? counts[name] : 0;
  endfunction

  static function void report(uvm_component reporter);
    foreach (counts[name])
      `uvm_info_context("situation", $sformatf("%s %0d times", name,
                                               counts[name]), UVM_LOW, reporter)
  endfunction
endclass

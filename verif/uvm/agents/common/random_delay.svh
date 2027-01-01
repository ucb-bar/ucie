// Configurable delay range with extra weight on its two ends
class random_delay extends uvm_object;
  int unsigned minimum;
  int unsigned maximum;
  rand int unsigned cycles;

  localparam int unsigned QUICK_SHARE = 8;
  localparam int unsigned SLOW_FACTOR = 10;

  constraint within_range_c {
    cycles inside {[minimum:maximum]};
  }

  // Back-to-back and slow behavior finds more errors than a uniform
  // distribution
  constraint favor_extremes_c {
    cycles dist {
      minimum             := 4,
      [minimum:maximum]   :/ 5,
      maximum             := 1
    };
  }

  `uvm_object_utils_begin(random_delay)
    `uvm_field_int(minimum, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(maximum, UVM_DEFAULT | UVM_DEC)
  `uvm_object_utils_end

  function new(string name = "");
    super.new(name);
  endfunction

  function void set_range(int unsigned minimum, int unsigned maximum);
    this.minimum = minimum;
    this.maximum = maximum;
  endfunction

  // Selects one behavior for the whole run, from back-to-back to much slower
  // than the default. Only for delays without an upper limit in the spec.
  function void vary(bit may_be_slow = 1);
    int unsigned default_maximum = maximum;
    randcase
      4: ;
      2: maximum = minimum;
      2: maximum = minimum + (default_maximum - minimum) / QUICK_SHARE;
      may_be_slow ? 4 : 0: maximum = default_maximum * SLOW_FACTOR;
    endcase
  endfunction

  function int unsigned draw();
    if (!randomize())
      `uvm_fatal("randomize", $sformatf("%s has no value in %0d to %0d",
                                        get_name(), minimum, maximum))
    return cycles;
  endfunction
endclass

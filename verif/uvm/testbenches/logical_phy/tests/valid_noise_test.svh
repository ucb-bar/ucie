// Valid carries noise after its pattern in REPAIRVAL and is held low again at a
// random time, up to the last edge of the clock before the next pattern
class valid_noise_test extends valid_release_test;
  `uvm_component_utils(valid_noise_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    int unsigned release_groups = cfg.remote.valid_release_groups;
    super.adjust_config();
    cfg.remote.valid_release_groups = release_groups;
    cfg.remote.extra_postamble_groups =
        $urandom_range(remote_choices::EXTRA_POSTAMBLE_MOST);
  endfunction
endclass

// Number of evaluations of each checker. It shows a check that was disabled and
// never enabled again
class judging_log;
  static int unsigned times[string];

  static function void note(string checker_name);
    times[checker_name]++;
  endfunction
endclass

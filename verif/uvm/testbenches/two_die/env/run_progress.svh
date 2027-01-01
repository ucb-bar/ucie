// Writes one line for each phase of a run to a separate file. The simulator
// buffers the last part of its log until the end, so in a run of several hours
// only this file shows the progress. Enabled by +PROGRESS=file.
class run_progress;
  local static int file;

  static function void tell(string description);
    string name;
    if (!$value$plusargs("PROGRESS=%s", name)) return;
    if (file == 0) file = $fopen(name, "w");
    $fdisplay(file, "%0.2f us  %s", $realtime / 1us, description);
    $fflush(file);
  endfunction
endclass

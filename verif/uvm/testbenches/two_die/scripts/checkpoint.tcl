# Runs to the end and saves the whole simulation after each training step. The
# saves alternate between two names, so the previous one remains if the
# simulator crashes during a save.
stop -create -name step_done -object tb.progress.steps_done
set seen [value %d tb.progress.steps_done]
while {1} {
  run
  if {[value %d tb.progress.steps_done] == $seen} break
  # Both dies can end a step at the same time. A second stop here would leave
  # the simulator between two states, where a save isn't possible.
  stop -disable step_done
  run -clean
  stop -enable step_done
  set seen [value %d tb.progress.steps_done]
  set name $env(CHECKPOINT)_[expr {$seen % 2}]
  if {[catch {save -simulation -overwrite $name} why]} {
    puts "Not saved after $seen steps, the run goes on. $why"
  } else {
    puts "Saved $name after $seen steps"
  }
}
exit

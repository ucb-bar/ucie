# Runs proofs in the background within the jobs of the run. On one machine
# Jasper applies only the local limit, to each proof separately, so ten proofs
# bring ten times as many engines. Here a proof starts only once the others
# leave enough jobs for it.
set all_jobs [expr {[info exists env(JG_JOBS)] ? $env(JG_JOBS) : 4}]
set_proofgrid_max_local_jobs $all_jobs
# Tag and the jobs of each proof that still runs
set in_back {}
set back_count 0

# Starts a proof with the given number of jobs, once there is room
proc prove_back {jobs args} {
  global all_jobs in_back back_count
  set jobs [expr {min($jobs, $all_jobs)}]
  while {[jobs_in_back] + $jobs > $all_jobs} { after 1000 }
  set tag back[incr back_count]
  set_proofgrid_max_local_jobs $jobs
  prove {*}$args -bg -tag $tag
  set_proofgrid_max_local_jobs $all_jobs
  lappend in_back $tag $jobs
}
# Only running or waiting proofs hold their jobs, so a proof that ends in some
# other way can't block the rest. NeverStarted means that a proof has just been
# submitted.
proc jobs_in_back {} {
  global in_back
  set still {}
  set sum 0
  foreach {tag jobs} $in_back {
    if {[regexp {Running|Pending|Simplify|Finishing|NeverStarted} \
        [prove -status -tag $tag -silent]]} {
      lappend still $tag $jobs
      incr sum $jobs
    }
  }
  set in_back $still
  return $sum
}
proc wait_back {} {
  global in_back
  prove -wait
  set in_back {}
}

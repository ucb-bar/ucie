# Register map's decode generates a valid, ready and mask wire for every
# field, and select words for the whole address range. The wires of fields that
# ignore them are unconnected. The flow rejects the waiver of any wire that is
# read.
set why "A decode wire of the register map that nothing reads"
set bit {toggle for signal bit "}
cov_waive_no_reader toggle PhyTimerRegsView \
  "${bit}out_(f_)?(wi|ri|wo|ro)(valid|ready|mask)(_\\d+)?\[\"\\\[\]" $why
cov_waive_no_reader toggle PhyTimerRegsView \
  "${bit}_out_(wi|ri|wo|ro)fireMux_T(_\\d+)?\[\"\\\[\]" $why
set word {(front|back)Sel(_T)?(_\d+)?|frontMask|findex|iindex|bits_read|T_\d+}
cov_waive_no_reader toggle PhyTimerRegsView \
  "${bit}_?out_($word)\[\"\\\[\]" $why

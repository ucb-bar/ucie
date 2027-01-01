# Build with SER_RATIO 32. It uses the checker and the proof helpers of the
# build with SER_RATIO 8, whose pace numbers follow SER_RATIO.

source [file join [file dirname [info script]] .. pattern_reader_cross prove.tcl]

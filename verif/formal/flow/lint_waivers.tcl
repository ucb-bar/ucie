# Superlint findings that the design never meets, each with the reason. A
# waiver matches the tag of a check, its module, and the RTL text on its line or
# the expression of the check, so a check whose code changes is reported again.
# Only a check that fails is waived. One that passes on a matched line remains
# active and is reported if it ever fails.
#
#   lint_waive <tag> <module regexp> <text regexp> <reason>

proc lint_waive {tag module_pattern text_pattern reason} {
  foreach check_id [check_superlint -list -silent] {
    if {[check_superlint $check_id -get tag -silent] ne $tag} continue
    if {[check_superlint $check_id -get status -silent] in {proven covered}} continue
    if {![regexp "^($module_pattern)\$" [check_superlint $check_id -get module -silent]]} {
      continue
    }
    if {![regexp {^(.*):(\d+)$} \
          [check_superlint $check_id -get source_location -silent] -> file_name line_number]} {
      continue
    }
    set file_handle [open $file_name]
    set line [lindex [split [read $file_handle] "\n"] [expr {$line_number - 1}]]
    close $file_handle
    set expression [check_superlint $check_id -get expression -silent]
    if {[regexp $text_pattern $line] || [regexp $text_pattern $expression]} {
      check_superlint -waiver -add -id $check_id -comment $reason -silent
      set ::lint_waived($check_id) 1
    }
  }
}

lint_waive BLK_NO_RCHB {ram_\w+} {'bx;} \
  "A memory read with its enable low gives X, which Chisel's model leaves \
   for the tools. No reader looks at it."

lint_waive ASG_AR_OVFL MainbandTxController {txBeatCtr \+ 3'h1} \
  "The beat count wraps only if the lane map changes between beats. The \
   counter clears whenever the mainband is not Active, and the LTSM holds \
   the lane map through LINKINIT and ACTIVE \
   (assert_link_training_training_results_held_on_up_link)."

lint_waive BLK_NO_RCHB PatternWriter \
  {\(&patternTypeReg\) \? io_txLfsrCtrl_pattern_\d+_0 : 32'h0;$} \
  "The pattern type is two bits and all four values have an arm, so the \
   default that Chisel's lookup leaves after the last one is never taken."

lint_waive BLK_NO_RCHB {RDIStateMachine(Responder)?} \
  {(_targetState|pendingTargetReg) == 4'b11\)\)} \
  "The move check is shared by requester and responder, and only the side \
   whose PM request was refused enters Active.PMNAK. The responder never \
   targets it, so its arm in the responder's check is never taken."

lint_waive BLK_NO_RCHB PatternReader {\? \(\|clkPhaseReg\)$} \
  "Clock repair checks only lanes 0 to 2, which carry the clock and track \
   results, so the clock count arm is never taken on lanes 3 and up."

lint_waive ASG_AR_OVFL {AsyncQueue(Sink|Source)\w*} \
  {(ridx_ridx|widx_widx)_bin \+} \
  "An async queue's Gray pointer counts modulo twice the depth, so its wrap \
   is how it works."

lint_waive EXP_AR_OVFL {(Rx|Tx)D2C(PointTest|EyeWidthSweep)Re\w+} \
  {\d'h0 - (patternUiReg_frames|patternMode_burstCount)\[\d:0\]} \
  "The UI from the end of a burst to the next word boundary, taken modulo the \
   word. A burst that ends on a boundary leaves 0 by the same wrap."

lint_waive ASG_AR_OVFL PatternWriter \
  {\d'h0 - io_interfaceIo_req_bits_mode_burstCount\w*\[\d:0\]} \
  "The UI from the end of a burst to the next word boundary, taken modulo the \
   word, as in the engines that ask for the pattern."

lint_waive ASG_AR_OVFL MainbandRxAligner {\? nextShift \+ firstUi$} \
  "A place within a word, so the sum wraps at the word's length."

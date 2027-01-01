// Adapter tests on a model of the Adapter, and the faults of this model
// that test each rule
package adapter_selftest_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import agent_common_pkg::*;
  import sideband_packet_pkg::*;
  import sideband_agent_pkg::*;
  import layer_types_pkg::*;
  import layer_agent_pkg::*;
  import rdi_agent_pkg::*;
  import fdi_agent_pkg::*;
  import adapter_register_types_pkg::*;
  import test_common_pkg::*;
  import adapter_test_pkg::*;
  `include "uvm_macros.svh"

  `uvm_analysis_imp_decl(_fdi)
  `uvm_analysis_imp_decl(_message)
  `uvm_analysis_imp_decl(_fdi_word)
  `uvm_analysis_imp_decl(_rdi_word)

  `include "adapter_forward_sequence.svh"
  `include "adapter_model_partner.svh"
  `include "model_rdi_driver.svh"
  `include "model_fdi_driver.svh"
  `include "adapter_model.svh"
  `include "faulty_adapter_model.svh"
  `include "adapter_selftest_env.svh"
  `include "adapter_error_test.svh"
endpackage

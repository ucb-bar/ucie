/*
 * Generated from the register map. Do not edit. Made with
 *   ./mill runMain edu.berkeley.cs.uciedigital.regs.GenUcieRegHeader <path> lanes=16 interrupts=true
 */

#ifndef UCIE_REGS_H
#define UCIE_REGS_H

/*
 * Offsets are in bytes from the base address of the link. Each register has 32
 * bits. A field has a shift, a width and a mask, and the value it resets to
 * where that is fixed. A letter S after the access means that a link reset
 * keeps the field.
 */

/* Bases of the register blocks */
#define UCIEREG_BASE_CONTROLS 0x3c00u
#define UCIEREG_BASE_DVSEC 0x4000u
#define UCIEREG_BASE_D2D_PHY 0x5000u
#define UCIEREG_BASE_PHY_VENDOR 0x7000u
#define UCIEREG_BASE_D2D_VENDOR 0x8000u

/* Link reset of the registers */
#define UCIEREG_LINK_RESET 0x3c00u

/*
 * ucieLinkReset, RW, resets to 0x0
 * Clears the registers that aren't sticky while 1. Don't set it during a
 * training
 */
#define UCIEREG_LINK_RESET_VALUE_SHIFT 0
#define UCIEREG_LINK_RESET_VALUE_WIDTH 1
#define UCIEREG_LINK_RESET_VALUE_MASK 0x1u
#define UCIEREG_LINK_RESET_VALUE_RESET 0x0u

/* Power good */
#define UCIEREG_PWR_GOOD 0x3c08u

/*
 * uciePwrGood, RW, resets to 0x1
 * Power is good. Training waits in RESET while 0
 */
#define UCIEREG_PWR_GOOD_VALUE_SHIFT 0
#define UCIEREG_PWR_GOOD_VALUE_WIDTH 1
#define UCIEREG_PWR_GOOD_VALUE_MASK 0x1u
#define UCIEREG_PWR_GOOD_VALUE_RESET 0x1u

/* Training retries */
#define UCIEREG_RETRY_TRAINING 0x3c10u

/*
 * ucieRetryTrainingAmt, RW, resets to 0x0
 * How often the hardware starts again after a failed training. A write has to
 * cover all 10 bits or it is dropped
 */
#define UCIEREG_RETRY_TRAINING_AMT_SHIFT 0
#define UCIEREG_RETRY_TRAINING_AMT_WIDTH 10
#define UCIEREG_RETRY_TRAINING_AMT_MASK 0x3ffu
#define UCIEREG_RETRY_TRAINING_AMT_RESET 0x0u

/* Controller reset */
#define UCIEREG_CONTROLLER_RST 0x3c18u

/*
 * ucieControllerRst, RW, resets to 0x1
 * Holds the controller in reset. The registers keep their values
 */
#define UCIEREG_CONTROLLER_RST_VALUE_SHIFT 0
#define UCIEREG_CONTROLLER_RST_VALUE_WIDTH 1
#define UCIEREG_CONTROLLER_RST_VALUE_MASK 0x1u
#define UCIEREG_CONTROLLER_RST_VALUE_RESET 0x1u

/* REPAIRCLK bypass */
#define UCIEREG_REPAIR_CLK_BYPASS 0x3c20u

/*
 * ucieRepairClkBypass, RW, resets to 0x0
 * Reports the clock and Track Lanes as good without a check. Write it with the
 * controller in reset
 */
#define UCIEREG_REPAIR_CLK_BYPASS_VALUE_SHIFT 0
#define UCIEREG_REPAIR_CLK_BYPASS_VALUE_WIDTH 1
#define UCIEREG_REPAIR_CLK_BYPASS_VALUE_MASK 0x1u
#define UCIEREG_REPAIR_CLK_BYPASS_VALUE_RESET 0x0u

/* Rx termination from the PHY tester */
#define UCIEREG_RX_TERM_FROM_PHY_TEST 0x3c28u

/*
 * ucieRxTermFromPhyTest, RW, resets to 0x0
 * PHY tester sets the Rx termination and not the controller
 */
#define UCIEREG_RX_TERM_FROM_PHY_TEST_VALUE_SHIFT 0
#define UCIEREG_RX_TERM_FROM_PHY_TEST_VALUE_WIDTH 1
#define UCIEREG_RX_TERM_FROM_PHY_TEST_VALUE_MASK 0x1u
#define UCIEREG_RX_TERM_FROM_PHY_TEST_VALUE_RESET 0x0u

/* Tx equalization from the PHY tester */
#define UCIEREG_TX_EQ_FROM_PHY_TEST 0x3c30u

/*
 * ucieTxEqFromPhyTest, RW, resets to 0x0
 * PHY tester sets the Tx equalization and not the controller
 */
#define UCIEREG_TX_EQ_FROM_PHY_TEST_VALUE_SHIFT 0
#define UCIEREG_TX_EQ_FROM_PHY_TEST_VALUE_WIDTH 1
#define UCIEREG_TX_EQ_FROM_PHY_TEST_VALUE_MASK 0x1u
#define UCIEREG_TX_EQ_FROM_PHY_TEST_VALUE_RESET 0x0u

/* PCIe Ext Cap Header */
#define UCIEREG_PCIE_EXT_CAP 0x4000u

/*
 * pcie_ext_cap_id, RO, resets to 0x23
 * Capability ID (DVSEC)
 */
#define UCIEREG_PCIE_EXT_CAP_ID_SHIFT 0
#define UCIEREG_PCIE_EXT_CAP_ID_WIDTH 16
#define UCIEREG_PCIE_EXT_CAP_ID_MASK 0xffffu
#define UCIEREG_PCIE_EXT_CAP_ID_RESET 0x23u

/*
 * pcie_ext_cap_rev, RO, resets to 0x1
 * Revision
 */
#define UCIEREG_PCIE_EXT_CAP_REV_SHIFT 16
#define UCIEREG_PCIE_EXT_CAP_REV_WIDTH 4
#define UCIEREG_PCIE_EXT_CAP_REV_MASK 0xf0000u
#define UCIEREG_PCIE_EXT_CAP_REV_RESET 0x1u

/*
 * pcie_ext_next_cap, RO, resets to 0x0
 * Next Capability Offset (no MSI/next cap)
 */
#define UCIEREG_PCIE_EXT_CAP_NEXT_CAP_SHIFT 20
#define UCIEREG_PCIE_EXT_CAP_NEXT_CAP_WIDTH 12
#define UCIEREG_PCIE_EXT_CAP_NEXT_CAP_MASK 0xfff00000u
#define UCIEREG_PCIE_EXT_CAP_NEXT_CAP_RESET 0x0u

/* DVSEC Header 1 */
#define UCIEREG_DVSEC_HEADER1 0x4004u

/*
 * dvsec_vendor_id, RO, resets to 0xd2de
 * DVSEC Vendor ID (UCIe, spec-fixed)
 */
#define UCIEREG_DVSEC_HEADER1_VENDOR_ID_SHIFT 0
#define UCIEREG_DVSEC_HEADER1_VENDOR_ID_WIDTH 16
#define UCIEREG_DVSEC_HEADER1_VENDOR_ID_MASK 0xffffu
#define UCIEREG_DVSEC_HEADER1_VENDOR_ID_RESET 0xd2deu

/*
 * dvsec_revision, RO, resets to 0x0
 * DVSEC Revision
 */
#define UCIEREG_DVSEC_HEADER1_REVISION_SHIFT 16
#define UCIEREG_DVSEC_HEADER1_REVISION_WIDTH 4
#define UCIEREG_DVSEC_HEADER1_REVISION_MASK 0xf0000u
#define UCIEREG_DVSEC_HEADER1_REVISION_RESET 0x0u

/*
 * dvsec_length, RO, resets to 0x54
 * DVSEC Length
 */
#define UCIEREG_DVSEC_HEADER1_LENGTH_SHIFT 20
#define UCIEREG_DVSEC_HEADER1_LENGTH_WIDTH 12
#define UCIEREG_DVSEC_HEADER1_LENGTH_MASK 0xfff00000u
#define UCIEREG_DVSEC_HEADER1_LENGTH_RESET 0x54u

/* DVSEC Header 2, Capability Descriptor */
#define UCIEREG_DVSEC_HEADER2 0x4008u

/*
 * dvsec_id, RO, resets to 0x0
 * DVSEC ID
 */
#define UCIEREG_DVSEC_HEADER2_ID_SHIFT 0
#define UCIEREG_DVSEC_HEADER2_ID_WIDTH 16
#define UCIEREG_DVSEC_HEADER2_ID_MASK 0xffffu
#define UCIEREG_DVSEC_HEADER2_ID_RESET 0x0u

/*
 * cap_desc_num_locators, RO, resets to 0x1
 * Capability Descriptor Number of Register Locators
 */
#define UCIEREG_DVSEC_HEADER2_CAP_DESC_NUM_LOCATORS_SHIFT 16
#define UCIEREG_DVSEC_HEADER2_CAP_DESC_NUM_LOCATORS_WIDTH 3
#define UCIEREG_DVSEC_HEADER2_CAP_DESC_NUM_LOCATORS_MASK 0x70000u
#define UCIEREG_DVSEC_HEADER2_CAP_DESC_NUM_LOCATORS_RESET 0x1u

/*
 * cap_desc_sb_mailbox, RO, resets to 0x1
 * Capability Descriptor Sideband mailbox present
 */
#define UCIEREG_DVSEC_HEADER2_CAP_DESC_SB_MAILBOX_SHIFT 19
#define UCIEREG_DVSEC_HEADER2_CAP_DESC_SB_MAILBOX_WIDTH 1
#define UCIEREG_DVSEC_HEADER2_CAP_DESC_SB_MAILBOX_MASK 0x80000u
#define UCIEREG_DVSEC_HEADER2_CAP_DESC_SB_MAILBOX_RESET 0x1u

/* Link Capability */
#define UCIEREG_LINK_CAP 0x400cu

/*
 * raw_format, RO, resets to 0x1
 * Raw Format
 */
#define UCIEREG_LINK_CAP_RAW_FORMAT_SHIFT 0
#define UCIEREG_LINK_CAP_RAW_FORMAT_WIDTH 1
#define UCIEREG_LINK_CAP_RAW_FORMAT_MASK 0x1u
#define UCIEREG_LINK_CAP_RAW_FORMAT_RESET 0x1u

/*
 * max_link_width, RWS, this die only, resets to 0x0
 * Max Link Width
 */
#define UCIEREG_LINK_CAP_MAX_LINK_WIDTH_SHIFT 1
#define UCIEREG_LINK_CAP_MAX_LINK_WIDTH_WIDTH 3
#define UCIEREG_LINK_CAP_MAX_LINK_WIDTH_MASK 0xeu
#define UCIEREG_LINK_CAP_MAX_LINK_WIDTH_RESET 0x0u

/*
 * max_link_speed, RWS, this die only, resets to 0x4
 * Max Link Speeds
 */
#define UCIEREG_LINK_CAP_MAX_LINK_SPEED_SHIFT 4
#define UCIEREG_LINK_CAP_MAX_LINK_SPEED_WIDTH 4
#define UCIEREG_LINK_CAP_MAX_LINK_SPEED_MASK 0xf0u
#define UCIEREG_LINK_CAP_MAX_LINK_SPEED_RESET 0x4u

/*
 * multi_protocol_cap, RO, resets to 0x0
 * Multi-protocol capable
 */
#define UCIEREG_LINK_CAP_MULTI_PROTOCOL_CAP_SHIFT 9
#define UCIEREG_LINK_CAP_MULTI_PROTOCOL_CAP_WIDTH 1
#define UCIEREG_LINK_CAP_MULTI_PROTOCOL_CAP_MASK 0x200u
#define UCIEREG_LINK_CAP_MULTI_PROTOCOL_CAP_RESET 0x0u

/*
 * advanced_packaging, RO, resets to 0x0
 * Advanced Packaging
 */
#define UCIEREG_LINK_CAP_ADVANCED_PACKAGING_SHIFT 10
#define UCIEREG_LINK_CAP_ADVANCED_PACKAGING_WIDTH 1
#define UCIEREG_LINK_CAP_ADVANCED_PACKAGING_MASK 0x400u
#define UCIEREG_LINK_CAP_ADVANCED_PACKAGING_RESET 0x0u

/*
 * streaming_flit_caps, RO, resets to 0x0
 * Streaming flit-format caps
 */
#define UCIEREG_LINK_CAP_STREAMING_FLIT_CAPS_SHIFT 11
#define UCIEREG_LINK_CAP_STREAMING_FLIT_CAPS_WIDTH 5
#define UCIEREG_LINK_CAP_STREAMING_FLIT_CAPS_MASK 0xf800u
#define UCIEREG_LINK_CAP_STREAMING_FLIT_CAPS_RESET 0x0u

/*
 * enhanced_multi_proto_cap, RO, resets to 0x0
 * Enhanced Multi-protocol
 */
#define UCIEREG_LINK_CAP_ENHANCED_MULTI_PROTO_CAP_SHIFT 16
#define UCIEREG_LINK_CAP_ENHANCED_MULTI_PROTO_CAP_WIDTH 1
#define UCIEREG_LINK_CAP_ENHANCED_MULTI_PROTO_CAP_MASK 0x10000u
#define UCIEREG_LINK_CAP_ENHANCED_MULTI_PROTO_CAP_RESET 0x0u

/*
 * pcie_flit_caps, RO, resets to 0x0
 * PCIe flit-format caps
 */
#define UCIEREG_LINK_CAP_PCIE_FLIT_CAPS_SHIFT 17
#define UCIEREG_LINK_CAP_PCIE_FLIT_CAPS_WIDTH 2
#define UCIEREG_LINK_CAP_PCIE_FLIT_CAPS_MASK 0x60000u
#define UCIEREG_LINK_CAP_PCIE_FLIT_CAPS_RESET 0x0u

/*
 * runtime_link_test_parity_cap, RO, resets to 0x0
 * Runtime Link Testing Parity
 */
#define UCIEREG_LINK_CAP_RUNTIME_LINK_TEST_PARITY_CAP_SHIFT 19
#define UCIEREG_LINK_CAP_RUNTIME_LINK_TEST_PARITY_CAP_WIDTH 1
#define UCIEREG_LINK_CAP_RUNTIME_LINK_TEST_PARITY_CAP_MASK 0x80000u
#define UCIEREG_LINK_CAP_RUNTIME_LINK_TEST_PARITY_CAP_RESET 0x0u

/*
 * apmw, RWS, this die only, resets to 0x0
 * APMW (Advanced Package Module Width)
 */
#define UCIEREG_LINK_CAP_APMW_SHIFT 20
#define UCIEREG_LINK_CAP_APMW_WIDTH 1
#define UCIEREG_LINK_CAP_APMW_MASK 0x100000u
#define UCIEREG_LINK_CAP_APMW_RESET 0x0u

/*
 * spmw, RWS, this die only, resets to 0x0
 * SPMW (Standard Package Module Width)
 */
#define UCIEREG_LINK_CAP_SPMW_SHIFT 22
#define UCIEREG_LINK_CAP_SPMW_WIDTH 1
#define UCIEREG_LINK_CAP_SPMW_MASK 0x400000u
#define UCIEREG_LINK_CAP_SPMW_RESET 0x0u

/*
 * sb_feature_caps, RO, resets to 0x0
 * PMO/PSPT/L2SPD
 */
#define UCIEREG_LINK_CAP_SB_FEATURE_CAPS_SHIFT 23
#define UCIEREG_LINK_CAP_SB_FEATURE_CAPS_WIDTH 3
#define UCIEREG_LINK_CAP_SB_FEATURE_CAPS_MASK 0x3800000u
#define UCIEREG_LINK_CAP_SB_FEATURE_CAPS_RESET 0x0u

/* Link Control */
#define UCIEREG_LINK_CTRL 0x4010u

/*
 * raw_format_enable, RW, resets to 0x0
 * Raw Format Enable
 */
#define UCIEREG_LINK_CTRL_RAW_FORMAT_ENABLE_SHIFT 0
#define UCIEREG_LINK_CTRL_RAW_FORMAT_ENABLE_WIDTH 1
#define UCIEREG_LINK_CTRL_RAW_FORMAT_ENABLE_MASK 0x1u
#define UCIEREG_LINK_CTRL_RAW_FORMAT_ENABLE_RESET 0x0u

/*
 * multi_protocol_enable, RW, resets to 0x0
 * Multi-protocol enable
 */
#define UCIEREG_LINK_CTRL_MULTI_PROTOCOL_ENABLE_SHIFT 1
#define UCIEREG_LINK_CTRL_MULTI_PROTOCOL_ENABLE_WIDTH 1
#define UCIEREG_LINK_CTRL_MULTI_PROTOCOL_ENABLE_MASK 0x2u
#define UCIEREG_LINK_CTRL_MULTI_PROTOCOL_ENABLE_RESET 0x0u

/*
 * target_link_width, RW, resets to 0x2
 * Target Link Width, 1h x8, 2h x16. Link Capability counts differently
 */
#define UCIEREG_LINK_CTRL_TARGET_LINK_WIDTH_SHIFT 2
#define UCIEREG_LINK_CTRL_TARGET_LINK_WIDTH_WIDTH 4
#define UCIEREG_LINK_CTRL_TARGET_LINK_WIDTH_MASK 0x3cu
#define UCIEREG_LINK_CTRL_TARGET_LINK_WIDTH_RESET 0x2u

/*
 * target_link_speed, RW, resets to 0x4
 * Target Link Speed
 */
#define UCIEREG_LINK_CTRL_TARGET_LINK_SPEED_SHIFT 6
#define UCIEREG_LINK_CTRL_TARGET_LINK_SPEED_WIDTH 4
#define UCIEREG_LINK_CTRL_TARGET_LINK_SPEED_MASK 0x3c0u
#define UCIEREG_LINK_CTRL_TARGET_LINK_SPEED_RESET 0x4u

/*
 * start_link_training, RW, resets to 0x0
 * Start UCIe Link training (auto-clear)
 */
#define UCIEREG_LINK_CTRL_START_LINK_TRAINING_SHIFT 10
#define UCIEREG_LINK_CTRL_START_LINK_TRAINING_WIDTH 1
#define UCIEREG_LINK_CTRL_START_LINK_TRAINING_MASK 0x400u
#define UCIEREG_LINK_CTRL_START_LINK_TRAINING_RESET 0x0u

/*
 * retrain_link, RW, resets to 0x0
 * Retrain UCIe Link (auto-clear)
 */
#define UCIEREG_LINK_CTRL_RETRAIN_LINK_SHIFT 11
#define UCIEREG_LINK_CTRL_RETRAIN_LINK_WIDTH 1
#define UCIEREG_LINK_CTRL_RETRAIN_LINK_MASK 0x800u
#define UCIEREG_LINK_CTRL_RETRAIN_LINK_RESET 0x0u

/*
 * link_ctrl_unused, RO, resets to 0x0
 * Unused (implemented RO 0)
 */
#define UCIEREG_LINK_CTRL_UNUSED_SHIFT 12
#define UCIEREG_LINK_CTRL_UNUSED_WIDTH 1
#define UCIEREG_LINK_CTRL_UNUSED_MASK 0x1000u
#define UCIEREG_LINK_CTRL_UNUSED_RESET 0x0u

/*
 * flit_format_enables, RW, resets to 0x0
 * Streaming flit-format enables
 */
#define UCIEREG_LINK_CTRL_FLIT_FORMAT_ENABLES_SHIFT 13
#define UCIEREG_LINK_CTRL_FLIT_FORMAT_ENABLES_WIDTH 5
#define UCIEREG_LINK_CTRL_FLIT_FORMAT_ENABLES_MASK 0x3e000u
#define UCIEREG_LINK_CTRL_FLIT_FORMAT_ENABLES_RESET 0x0u

/*
 * enhanced_multi_proto_enable, RW, resets to 0x0
 * Enhanced Multi-protocol enable
 */
#define UCIEREG_LINK_CTRL_ENHANCED_MULTI_PROTO_ENABLE_SHIFT 18
#define UCIEREG_LINK_CTRL_ENHANCED_MULTI_PROTO_ENABLE_WIDTH 1
#define UCIEREG_LINK_CTRL_ENHANCED_MULTI_PROTO_ENABLE_MASK 0x40000u
#define UCIEREG_LINK_CTRL_ENHANCED_MULTI_PROTO_ENABLE_RESET 0x0u

/*
 * pcie_flit_enables, RW, resets to 0x0
 * PCIe flit-format enables
 */
#define UCIEREG_LINK_CTRL_PCIE_FLIT_ENABLES_SHIFT 19
#define UCIEREG_LINK_CTRL_PCIE_FLIT_ENABLES_WIDTH 2
#define UCIEREG_LINK_CTRL_PCIE_FLIT_ENABLES_MASK 0x180000u
#define UCIEREG_LINK_CTRL_PCIE_FLIT_ENABLES_RESET 0x0u

/*
 * sb_feature_enables, RW, resets to 0x0
 * PMO/PSPT/L2SPD enables
 */
#define UCIEREG_LINK_CTRL_SB_FEATURE_ENABLES_SHIFT 21
#define UCIEREG_LINK_CTRL_SB_FEATURE_ENABLES_WIDTH 3
#define UCIEREG_LINK_CTRL_SB_FEATURE_ENABLES_MASK 0xe00000u
#define UCIEREG_LINK_CTRL_SB_FEATURE_ENABLES_RESET 0x0u

/* Link Status */
#define UCIEREG_LINK_STATUS 0x4014u

/*
 * raw_format_enabled, RO
 * Raw Format Enabled
 */
#define UCIEREG_LINK_STATUS_RAW_FORMAT_ENABLED_SHIFT 0
#define UCIEREG_LINK_STATUS_RAW_FORMAT_ENABLED_WIDTH 1
#define UCIEREG_LINK_STATUS_RAW_FORMAT_ENABLED_MASK 0x1u

/*
 * multi_protocol_enabled, RO
 * Multi-protocol enabled
 */
#define UCIEREG_LINK_STATUS_MULTI_PROTOCOL_ENABLED_SHIFT 1
#define UCIEREG_LINK_STATUS_MULTI_PROTOCOL_ENABLED_WIDTH 1
#define UCIEREG_LINK_STATUS_MULTI_PROTOCOL_ENABLED_MASK 0x2u

/*
 * enhanced_multi_proto_enabled, RO
 * Enhanced Multi-protocol enabled
 */
#define UCIEREG_LINK_STATUS_ENHANCED_MULTI_PROTO_ENABLED_SHIFT 2
#define UCIEREG_LINK_STATUS_ENHANCED_MULTI_PROTO_ENABLED_WIDTH 1
#define UCIEREG_LINK_STATUS_ENHANCED_MULTI_PROTO_ENABLED_MASK 0x4u

/*
 * x32_adv_pkg_enabled, RO
 * x32 Advanced Package Module enabled
 */
#define UCIEREG_LINK_STATUS_X32_ADV_PKG_ENABLED_SHIFT 3
#define UCIEREG_LINK_STATUS_X32_ADV_PKG_ENABLED_WIDTH 1
#define UCIEREG_LINK_STATUS_X32_ADV_PKG_ENABLED_MASK 0x8u

/*
 * link_width_enabled, RO
 * Link Width enabled
 */
#define UCIEREG_LINK_STATUS_WIDTH_ENABLED_SHIFT 7
#define UCIEREG_LINK_STATUS_WIDTH_ENABLED_WIDTH 4
#define UCIEREG_LINK_STATUS_WIDTH_ENABLED_MASK 0x780u

/*
 * link_speed_enabled, RO
 * Link Speed enabled
 */
#define UCIEREG_LINK_STATUS_SPEED_ENABLED_SHIFT 11
#define UCIEREG_LINK_STATUS_SPEED_ENABLED_WIDTH 4
#define UCIEREG_LINK_STATUS_SPEED_ENABLED_MASK 0x7800u

/*
 * link_status, RO
 * (1 = up)
 */
#define UCIEREG_LINK_STATUS_STATUS_SHIFT 15
#define UCIEREG_LINK_STATUS_STATUS_WIDTH 1
#define UCIEREG_LINK_STATUS_STATUS_MASK 0x8000u

/*
 * link_training, RO
 * Link Training/Retraining
 */
#define UCIEREG_LINK_STATUS_TRAINING_SHIFT 16
#define UCIEREG_LINK_STATUS_TRAINING_WIDTH 1
#define UCIEREG_LINK_STATUS_TRAINING_MASK 0x10000u

/*
 * link_status_changed, RW1C, resets to 0x0
 * changed
 */
#define UCIEREG_LINK_STATUS_CHANGED_SHIFT 17
#define UCIEREG_LINK_STATUS_CHANGED_WIDTH 1
#define UCIEREG_LINK_STATUS_CHANGED_MASK 0x20000u
#define UCIEREG_LINK_STATUS_CHANGED_RESET 0x0u

/*
 * hw_auton_bw_changed, RW1C, resets to 0x0
 * HW autonomous BW changed
 */
#define UCIEREG_LINK_STATUS_HW_AUTON_BW_CHANGED_SHIFT 18
#define UCIEREG_LINK_STATUS_HW_AUTON_BW_CHANGED_WIDTH 1
#define UCIEREG_LINK_STATUS_HW_AUTON_BW_CHANGED_MASK 0x40000u
#define UCIEREG_LINK_STATUS_HW_AUTON_BW_CHANGED_RESET 0x0u

/*
 * detected_corr_err, RW1C, resets to 0x0
 * Detected correctable error
 */
#define UCIEREG_LINK_STATUS_DETECTED_CORR_ERR_SHIFT 19
#define UCIEREG_LINK_STATUS_DETECTED_CORR_ERR_WIDTH 1
#define UCIEREG_LINK_STATUS_DETECTED_CORR_ERR_MASK 0x80000u
#define UCIEREG_LINK_STATUS_DETECTED_CORR_ERR_RESET 0x0u

/*
 * detected_uncorr_nonfatal, RW1C, resets to 0x0
 * Detected uncorrectable non-fatal error
 */
#define UCIEREG_LINK_STATUS_DETECTED_UNCORR_NONFATAL_SHIFT 20
#define UCIEREG_LINK_STATUS_DETECTED_UNCORR_NONFATAL_WIDTH 1
#define UCIEREG_LINK_STATUS_DETECTED_UNCORR_NONFATAL_MASK 0x100000u
#define UCIEREG_LINK_STATUS_DETECTED_UNCORR_NONFATAL_RESET 0x0u

/*
 * detected_uncorr_fatal, RW1C, resets to 0x0
 * Detected uncorrectable fatal error
 */
#define UCIEREG_LINK_STATUS_DETECTED_UNCORR_FATAL_SHIFT 21
#define UCIEREG_LINK_STATUS_DETECTED_UNCORR_FATAL_WIDTH 1
#define UCIEREG_LINK_STATUS_DETECTED_UNCORR_FATAL_MASK 0x200000u
#define UCIEREG_LINK_STATUS_DETECTED_UNCORR_FATAL_RESET 0x0u

/*
 * flit_format_status, RO
 * Flit Format Status
 */
#define UCIEREG_LINK_STATUS_FLIT_FORMAT_STATUS_SHIFT 22
#define UCIEREG_LINK_STATUS_FLIT_FORMAT_STATUS_WIDTH 4
#define UCIEREG_LINK_STATUS_FLIT_FORMAT_STATUS_MASK 0x3c00000u

/*
 * sb_feature_status, RO, resets to 0x0
 * PMO/PSPT/L2SPD status
 */
#define UCIEREG_LINK_STATUS_SB_FEATURE_STATUS_SHIFT 26
#define UCIEREG_LINK_STATUS_SB_FEATURE_STATUS_WIDTH 3
#define UCIEREG_LINK_STATUS_SB_FEATURE_STATUS_MASK 0x1c000000u
#define UCIEREG_LINK_STATUS_SB_FEATURE_STATUS_RESET 0x0u

/* Link Event and Error Notification Control */
#define UCIEREG_NOTIFICATION 0x4018u

/*
 * link_status_changed_int_en, RW, resets to 0x0
 * Link Event Notif Link Status changed interrupt enable
 */
#define UCIEREG_NOTIFICATION_LINK_STATUS_CHANGED_INT_EN_SHIFT 0
#define UCIEREG_NOTIFICATION_LINK_STATUS_CHANGED_INT_EN_WIDTH 1
#define UCIEREG_NOTIFICATION_LINK_STATUS_CHANGED_INT_EN_MASK 0x1u
#define UCIEREG_NOTIFICATION_LINK_STATUS_CHANGED_INT_EN_RESET 0x0u

/*
 * bw_changed_int_en, RW, resets to 0x0
 * Link Event Notif HW autonomous BW changed interrupt enable
 */
#define UCIEREG_NOTIFICATION_BW_CHANGED_INT_EN_SHIFT 1
#define UCIEREG_NOTIFICATION_BW_CHANGED_INT_EN_WIDTH 1
#define UCIEREG_NOTIFICATION_BW_CHANGED_INT_EN_MASK 0x2u
#define UCIEREG_NOTIFICATION_BW_CHANGED_INT_EN_RESET 0x0u

/*
 * link_event_int_number, RO, resets to 0x0
 * Link Event Notif Interrupt number (no MSI)
 */
#define UCIEREG_NOTIFICATION_LINK_EVENT_INT_NUMBER_SHIFT 11
#define UCIEREG_NOTIFICATION_LINK_EVENT_INT_NUMBER_WIDTH 5
#define UCIEREG_NOTIFICATION_LINK_EVENT_INT_NUMBER_MASK 0xf800u
#define UCIEREG_NOTIFICATION_LINK_EVENT_INT_NUMBER_RESET 0x0u

/*
 * corr_proto_report_en, RW, resets to 0x0
 * Error Notif Correctable protocol-layer reporting enable
 */
#define UCIEREG_NOTIFICATION_CORR_PROTO_REPORT_EN_SHIFT 16
#define UCIEREG_NOTIFICATION_CORR_PROTO_REPORT_EN_WIDTH 1
#define UCIEREG_NOTIFICATION_CORR_PROTO_REPORT_EN_MASK 0x10000u
#define UCIEREG_NOTIFICATION_CORR_PROTO_REPORT_EN_RESET 0x0u

/*
 * corr_int_en, RW, resets to 0x0
 * Error Notif Correctable interrupt enable
 */
#define UCIEREG_NOTIFICATION_CORR_INT_EN_SHIFT 17
#define UCIEREG_NOTIFICATION_CORR_INT_EN_WIDTH 1
#define UCIEREG_NOTIFICATION_CORR_INT_EN_MASK 0x20000u
#define UCIEREG_NOTIFICATION_CORR_INT_EN_RESET 0x0u

/*
 * nonfatal_proto_report_en, RW, resets to 0x0
 * Error Notif Uncorr non-fatal protocol-layer reporting enable
 */
#define UCIEREG_NOTIFICATION_NONFATAL_PROTO_REPORT_EN_SHIFT 18
#define UCIEREG_NOTIFICATION_NONFATAL_PROTO_REPORT_EN_WIDTH 1
#define UCIEREG_NOTIFICATION_NONFATAL_PROTO_REPORT_EN_MASK 0x40000u
#define UCIEREG_NOTIFICATION_NONFATAL_PROTO_REPORT_EN_RESET 0x0u

/*
 * nonfatal_int_en, RW, resets to 0x0
 * Error Notif Uncorr non-fatal interrupt enable
 */
#define UCIEREG_NOTIFICATION_NONFATAL_INT_EN_SHIFT 19
#define UCIEREG_NOTIFICATION_NONFATAL_INT_EN_WIDTH 1
#define UCIEREG_NOTIFICATION_NONFATAL_INT_EN_MASK 0x80000u
#define UCIEREG_NOTIFICATION_NONFATAL_INT_EN_RESET 0x0u

/*
 * fatal_proto_report_en, RW, resets to 0x0
 * Error Notif Uncorr fatal protocol-layer reporting enable
 */
#define UCIEREG_NOTIFICATION_FATAL_PROTO_REPORT_EN_SHIFT 20
#define UCIEREG_NOTIFICATION_FATAL_PROTO_REPORT_EN_WIDTH 1
#define UCIEREG_NOTIFICATION_FATAL_PROTO_REPORT_EN_MASK 0x100000u
#define UCIEREG_NOTIFICATION_FATAL_PROTO_REPORT_EN_RESET 0x0u

/*
 * fatal_int_en, RW, resets to 0x0
 * Error Notif Uncorr fatal interrupt enable
 */
#define UCIEREG_NOTIFICATION_FATAL_INT_EN_SHIFT 21
#define UCIEREG_NOTIFICATION_FATAL_INT_EN_WIDTH 1
#define UCIEREG_NOTIFICATION_FATAL_INT_EN_MASK 0x200000u
#define UCIEREG_NOTIFICATION_FATAL_INT_EN_RESET 0x0u

/*
 * error_int_number, RO, resets to 0x0
 * Error Notif Interrupt number (no MSI)
 */
#define UCIEREG_NOTIFICATION_ERROR_INT_NUMBER_SHIFT 27
#define UCIEREG_NOTIFICATION_ERROR_INT_NUMBER_WIDTH 5
#define UCIEREG_NOTIFICATION_ERROR_INT_NUMBER_MASK 0xf8000000u
#define UCIEREG_NOTIFICATION_ERROR_INT_NUMBER_RESET 0x0u

/* Register Locator 0 Low */
#define UCIEREG_LOCATOR0_LO 0x401cu

/*
 * locator0_block_id, RO, resets to 0x0
 * Register Locator 0 Block Identifier
 */
#define UCIEREG_LOCATOR0_LO_BLOCK_ID_SHIFT 3
#define UCIEREG_LOCATOR0_LO_BLOCK_ID_WIDTH 4
#define UCIEREG_LOCATOR0_LO_BLOCK_ID_MASK 0x78u
#define UCIEREG_LOCATOR0_LO_BLOCK_ID_RESET 0x0u

/*
 * locator0_block_offset, RO, resets to 0x1
 * Register Locator 0 Block Offset
 */
#define UCIEREG_LOCATOR0_LO_BLOCK_OFFSET_SHIFT 12
#define UCIEREG_LOCATOR0_LO_BLOCK_OFFSET_WIDTH 20
#define UCIEREG_LOCATOR0_LO_BLOCK_OFFSET_MASK 0xfffff000u
#define UCIEREG_LOCATOR0_LO_BLOCK_OFFSET_RESET 0x1u

/* Register Locator 0 High */
#define UCIEREG_LOCATOR0_HI 0x4020u

/*
 * locator0_block_offset_hi, RO, resets to 0x0
 * Register Locator 0 High
 */
#define UCIEREG_LOCATOR0_HI_BLOCK_OFFSET_HI_SHIFT 0
#define UCIEREG_LOCATOR0_HI_BLOCK_OFFSET_HI_WIDTH 32
#define UCIEREG_LOCATOR0_HI_BLOCK_OFFSET_HI_MASK 0xffffffffu
#define UCIEREG_LOCATOR0_HI_BLOCK_OFFSET_HI_RESET 0x0u

/* Register Locator 1 Low */
#define UCIEREG_LOCATOR1_LO 0x4024u

/*
 * locator1_block_id, RO, resets to 0x3
 * Register Locator 1 Block Identifier
 */
#define UCIEREG_LOCATOR1_LO_BLOCK_ID_SHIFT 3
#define UCIEREG_LOCATOR1_LO_BLOCK_ID_WIDTH 4
#define UCIEREG_LOCATOR1_LO_BLOCK_ID_MASK 0x78u
#define UCIEREG_LOCATOR1_LO_BLOCK_ID_RESET 0x3u

/*
 * locator1_block_offset, RO, resets to 0x3
 * Register Locator 1 Block Offset
 */
#define UCIEREG_LOCATOR1_LO_BLOCK_OFFSET_SHIFT 12
#define UCIEREG_LOCATOR1_LO_BLOCK_OFFSET_WIDTH 20
#define UCIEREG_LOCATOR1_LO_BLOCK_OFFSET_MASK 0xfffff000u
#define UCIEREG_LOCATOR1_LO_BLOCK_OFFSET_RESET 0x3u

/* Register Locator 1 High */
#define UCIEREG_LOCATOR1_HI 0x4028u

/*
 * locator1_block_offset_hi, RO, resets to 0x0
 * Register Locator 1 High
 */
#define UCIEREG_LOCATOR1_HI_BLOCK_OFFSET_HI_SHIFT 0
#define UCIEREG_LOCATOR1_HI_BLOCK_OFFSET_HI_WIDTH 32
#define UCIEREG_LOCATOR1_HI_BLOCK_OFFSET_HI_MASK 0xffffffffu
#define UCIEREG_LOCATOR1_HI_BLOCK_OFFSET_HI_RESET 0x0u

/* Register Locator 2 Low */
#define UCIEREG_LOCATOR2_LO 0x402cu

/*
 * locator2_block_id, RO, resets to 0x2
 * Register Locator 2 Block Identifier
 */
#define UCIEREG_LOCATOR2_LO_BLOCK_ID_SHIFT 3
#define UCIEREG_LOCATOR2_LO_BLOCK_ID_WIDTH 4
#define UCIEREG_LOCATOR2_LO_BLOCK_ID_MASK 0x78u
#define UCIEREG_LOCATOR2_LO_BLOCK_ID_RESET 0x2u

/*
 * locator2_block_offset, RO, resets to 0x4
 * Register Locator 2 Block Offset
 */
#define UCIEREG_LOCATOR2_LO_BLOCK_OFFSET_SHIFT 12
#define UCIEREG_LOCATOR2_LO_BLOCK_OFFSET_WIDTH 20
#define UCIEREG_LOCATOR2_LO_BLOCK_OFFSET_MASK 0xfffff000u
#define UCIEREG_LOCATOR2_LO_BLOCK_OFFSET_RESET 0x4u

/* Register Locator 2 High */
#define UCIEREG_LOCATOR2_HI 0x4030u

/*
 * locator2_block_offset_hi, RO, resets to 0x0
 * Register Locator 2 High
 */
#define UCIEREG_LOCATOR2_HI_BLOCK_OFFSET_HI_SHIFT 0
#define UCIEREG_LOCATOR2_HI_BLOCK_OFFSET_HI_WIDTH 32
#define UCIEREG_LOCATOR2_HI_BLOCK_OFFSET_HI_MASK 0xffffffffu
#define UCIEREG_LOCATOR2_HI_BLOCK_OFFSET_HI_RESET 0x0u

/* Sideband Mailbox Index Low */
#define UCIEREG_MAILBOX_INDEX_LO 0x4038u

/*
 * mailbox_opcode, RW, resets to 0x4
 * Opcode
 */
#define UCIEREG_MAILBOX_INDEX_LO_OPCODE_SHIFT 0
#define UCIEREG_MAILBOX_INDEX_LO_OPCODE_WIDTH 5
#define UCIEREG_MAILBOX_INDEX_LO_OPCODE_MASK 0x1fu
#define UCIEREG_MAILBOX_INDEX_LO_OPCODE_RESET 0x4u

/*
 * mailbox_be, RW, resets to 0xf
 * Byte Enables
 */
#define UCIEREG_MAILBOX_INDEX_LO_BE_SHIFT 5
#define UCIEREG_MAILBOX_INDEX_LO_BE_WIDTH 8
#define UCIEREG_MAILBOX_INDEX_LO_BE_MASK 0x1fe0u
#define UCIEREG_MAILBOX_INDEX_LO_BE_RESET 0xfu

/*
 * mailbox_addr_lo, RW, resets to 0x0
 * Addr of sideband accesses
 */
#define UCIEREG_MAILBOX_INDEX_LO_ADDR_LO_SHIFT 13
#define UCIEREG_MAILBOX_INDEX_LO_ADDR_LO_WIDTH 19
#define UCIEREG_MAILBOX_INDEX_LO_ADDR_LO_MASK 0xffffe000u
#define UCIEREG_MAILBOX_INDEX_LO_ADDR_LO_RESET 0x0u

/* Sideband Mailbox Index High */
#define UCIEREG_MAILBOX_INDEX_HI 0x403cu

/*
 * mailbox_addr_hi, RW, resets to 0x0
 * Addr of sideband accesses
 */
#define UCIEREG_MAILBOX_INDEX_HI_ADDR_HI_SHIFT 0
#define UCIEREG_MAILBOX_INDEX_HI_ADDR_HI_WIDTH 5
#define UCIEREG_MAILBOX_INDEX_HI_ADDR_HI_MASK 0x1fu
#define UCIEREG_MAILBOX_INDEX_HI_ADDR_HI_RESET 0x0u

/* Sideband Mailbox Data Low */
#define UCIEREG_MAILBOX_DATA_LO 0x4040u

/*
 * mailbox_data_lo, RW, resets to 0x0
 * write data (SW) / read data (HW on read completion)
 */
#define UCIEREG_MAILBOX_DATA_LO_VALUE_SHIFT 0
#define UCIEREG_MAILBOX_DATA_LO_VALUE_WIDTH 32
#define UCIEREG_MAILBOX_DATA_LO_VALUE_MASK 0xffffffffu
#define UCIEREG_MAILBOX_DATA_LO_VALUE_RESET 0x0u

/* Sideband Mailbox Data High */
#define UCIEREG_MAILBOX_DATA_HI 0x4044u

/*
 * mailbox_data_hi, RW, resets to 0x0
 * write data (SW) / read data (HW on read completion)
 */
#define UCIEREG_MAILBOX_DATA_HI_VALUE_SHIFT 0
#define UCIEREG_MAILBOX_DATA_HI_VALUE_WIDTH 32
#define UCIEREG_MAILBOX_DATA_HI_VALUE_MASK 0xffffffffu
#define UCIEREG_MAILBOX_DATA_HI_VALUE_RESET 0x0u

/* Sideband Mailbox Control and Status */
#define UCIEREG_MAILBOX_CTRL_STATUS 0x4048u

/*
 * mailbox_trigger, RW, resets to 0x0
 * Sideband Mailbox Control Write/Read Trigger (auto-clear on completion)
 */
#define UCIEREG_MAILBOX_CTRL_STATUS_TRIGGER_SHIFT 0
#define UCIEREG_MAILBOX_CTRL_STATUS_TRIGGER_WIDTH 1
#define UCIEREG_MAILBOX_CTRL_STATUS_TRIGGER_MASK 0x1u
#define UCIEREG_MAILBOX_CTRL_STATUS_TRIGGER_RESET 0x0u

/*
 * mailbox_status, RW1C, resets to 0x0
 * How the last mailbox access ended, 0 Completer Abort or the timeout that asks
 * for LinkError, 1 Unsupported Request or any other timeout, 3 success
 */
#define UCIEREG_MAILBOX_CTRL_STATUS_STATUS_SHIFT 8
#define UCIEREG_MAILBOX_CTRL_STATUS_STATUS_WIDTH 2
#define UCIEREG_MAILBOX_CTRL_STATUS_STATUS_MASK 0x300u
#define UCIEREG_MAILBOX_CTRL_STATUS_STATUS_RESET 0x0u

/* Requester ID */
#define UCIEREG_REQUESTER_ID 0x404cu

/*
 * requester_id, RW, resets to 0x0
 * (Segment/Bus/Dev/Fn)
 */
#define UCIEREG_REQUESTER_ID_VALUE_SHIFT 0
#define UCIEREG_REQUESTER_ID_VALUE_WIDTH 24
#define UCIEREG_REQUESTER_ID_VALUE_MASK 0xffffffu
#define UCIEREG_REQUESTER_ID_VALUE_RESET 0x0u

/* Header of the D2D/PHY block */
#define UCIEREG_D2D_PHY_HEADER 0x5000u

/*
 * Vendor_Id, RO, resets to 0xd2de
 * Vendor ID (UCIe Consortium)
 */
#define UCIEREG_D2D_PHY_HEADER_VENDOR_ID_SHIFT 0
#define UCIEREG_D2D_PHY_HEADER_VENDOR_ID_WIDTH 16
#define UCIEREG_D2D_PHY_HEADER_VENDOR_ID_MASK 0xffffu
#define UCIEREG_D2D_PHY_HEADER_VENDOR_ID_RESET 0xd2deu

/*
 * Vendor_Id_Reg_Block, RO, resets to 0x0
 * Vendor ID Register Block (D2D/PHY)
 */
#define UCIEREG_D2D_PHY_HEADER_VENDOR_ID_REG_BLOCK_SHIFT 16
#define UCIEREG_D2D_PHY_HEADER_VENDOR_ID_REG_BLOCK_WIDTH 16
#define UCIEREG_D2D_PHY_HEADER_VENDOR_ID_REG_BLOCK_MASK 0xffff0000u
#define UCIEREG_D2D_PHY_HEADER_VENDOR_ID_REG_BLOCK_RESET 0x0u

/* Version of the D2D/PHY block */
#define UCIEREG_D2D_PHY_VERSION 0x5004u

/*
 * Vendor_Reg_Block_Version, RO, resets to 0x0
 * Vendor Register Block Version
 */
#define UCIEREG_D2D_PHY_VERSION_VENDOR_REG_BLOCK_VERSION_SHIFT 0
#define UCIEREG_D2D_PHY_VERSION_VENDOR_REG_BLOCK_VERSION_WIDTH 4
#define UCIEREG_D2D_PHY_VERSION_VENDOR_REG_BLOCK_VERSION_MASK 0xfu
#define UCIEREG_D2D_PHY_VERSION_VENDOR_REG_BLOCK_VERSION_RESET 0x0u

/* Length of the D2D/PHY block */
#define UCIEREG_D2D_PHY_LENGTH 0x5008u

/*
 * Vendor_Reg_Block_Length, RO, resets to 0x2000
 * Vendor Register Block Length
 */
#define UCIEREG_D2D_PHY_LENGTH_VENDOR_REG_BLOCK_LENGTH_SHIFT 0
#define UCIEREG_D2D_PHY_LENGTH_VENDOR_REG_BLOCK_LENGTH_WIDTH 32
#define UCIEREG_D2D_PHY_LENGTH_VENDOR_REG_BLOCK_LENGTH_MASK 0xffffffffu
#define UCIEREG_D2D_PHY_LENGTH_VENDOR_REG_BLOCK_LENGTH_RESET 0x2000u

/* Uncorrectable Error Status */
#define UCIEREG_UNCORR_ERR_STATUS 0x5010u

/*
 * uncorr_err_status, RW1C, resets to 0x0
 * Bit 0 Adapter timeout, 1 receiver overflow, 2 internal error, 3 fatal error
 * message by sideband, 4 non-fatal error message by sideband, 5 invalid
 * parameter exchange
 */
#define UCIEREG_UNCORR_ERR_STATUS_VALUE_SHIFT 0
#define UCIEREG_UNCORR_ERR_STATUS_VALUE_WIDTH 6
#define UCIEREG_UNCORR_ERR_STATUS_VALUE_MASK 0x3fu
#define UCIEREG_UNCORR_ERR_STATUS_VALUE_RESET 0x0u

/* Uncorrectable Error Mask */
#define UCIEREG_UNCORR_ERR_MASK 0x5014u

/*
 * uncorr_err_mask, RWS, resets to 0x3f
 * Uncorrectable Error Mask
 */
#define UCIEREG_UNCORR_ERR_MASK_VALUE_SHIFT 0
#define UCIEREG_UNCORR_ERR_MASK_VALUE_WIDTH 6
#define UCIEREG_UNCORR_ERR_MASK_VALUE_MASK 0x3fu
#define UCIEREG_UNCORR_ERR_MASK_VALUE_RESET 0x3fu

/* Uncorrectable Error Severity */
#define UCIEREG_UNCORR_ERR_SEVERITY 0x5018u

/*
 * uncorr_err_severity, RWS, resets to 0x2f
 * Uncorrectable Error Severity
 */
#define UCIEREG_UNCORR_ERR_SEVERITY_VALUE_SHIFT 0
#define UCIEREG_UNCORR_ERR_SEVERITY_VALUE_WIDTH 6
#define UCIEREG_UNCORR_ERR_SEVERITY_VALUE_MASK 0x3fu
#define UCIEREG_UNCORR_ERR_SEVERITY_VALUE_RESET 0x2fu

/* Correctable Error Status */
#define UCIEREG_CORR_ERR_STATUS 0x501cu

/*
 * corr_err_status, RW1C, resets to 0x0
 * Bit 0 CRC error, 1 Adapter went to Retrain, 2 internal error, 3 correctable
 * error message by sideband, 4 parity error of the runtime link test. Bits 0
 * and 4 stay 0 in Raw Format
 */
#define UCIEREG_CORR_ERR_STATUS_VALUE_SHIFT 0
#define UCIEREG_CORR_ERR_STATUS_VALUE_WIDTH 5
#define UCIEREG_CORR_ERR_STATUS_VALUE_MASK 0x1fu
#define UCIEREG_CORR_ERR_STATUS_VALUE_RESET 0x0u

/* Correctable Error Mask */
#define UCIEREG_CORR_ERR_MASK 0x5020u

/*
 * corr_err_mask, RWS, resets to 0x1f
 * Correctable Error Mask
 */
#define UCIEREG_CORR_ERR_MASK_VALUE_SHIFT 0
#define UCIEREG_CORR_ERR_MASK_VALUE_WIDTH 5
#define UCIEREG_CORR_ERR_MASK_VALUE_MASK 0x1fu
#define UCIEREG_CORR_ERR_MASK_VALUE_RESET 0x1fu

/* Header Log 1 */
#define UCIEREG_HEADER_LOG1_LO 0x5024u

/*
 * header_log1_lo, RO, resets to 0x0
 * Header Log 1
 */
#define UCIEREG_HEADER_LOG1_LO_VALUE_SHIFT 0
#define UCIEREG_HEADER_LOG1_LO_VALUE_WIDTH 32
#define UCIEREG_HEADER_LOG1_LO_VALUE_MASK 0xffffffffu
#define UCIEREG_HEADER_LOG1_LO_VALUE_RESET 0x0u

/* Header Log 1 */
#define UCIEREG_HEADER_LOG1_HI 0x5028u

/*
 * header_log1_hi, RO, resets to 0x0
 * Header Log 1
 */
#define UCIEREG_HEADER_LOG1_HI_VALUE_SHIFT 0
#define UCIEREG_HEADER_LOG1_HI_VALUE_WIDTH 32
#define UCIEREG_HEADER_LOG1_HI_VALUE_MASK 0xffffffffu
#define UCIEREG_HEADER_LOG1_HI_VALUE_RESET 0x0u

/* Header Log 2 */
#define UCIEREG_HEADER_LOG2 0x502cu

/*
 * hl2_timeout_enc, RO, resets to 0x0
 * Adapter Timeout encoding
 */
#define UCIEREG_HEADER_LOG2_HL2_TIMEOUT_ENC_SHIFT 0
#define UCIEREG_HEADER_LOG2_HL2_TIMEOUT_ENC_WIDTH 4
#define UCIEREG_HEADER_LOG2_HL2_TIMEOUT_ENC_MASK 0xfu
#define UCIEREG_HEADER_LOG2_HL2_TIMEOUT_ENC_RESET 0x0u

/*
 * hl2_rx_overflow_enc, RO, resets to 0x0
 * Receiver overflow encoding
 */
#define UCIEREG_HEADER_LOG2_HL2_RX_OVERFLOW_ENC_SHIFT 4
#define UCIEREG_HEADER_LOG2_HL2_RX_OVERFLOW_ENC_WIDTH 3
#define UCIEREG_HEADER_LOG2_HL2_RX_OVERFLOW_ENC_MASK 0x70u
#define UCIEREG_HEADER_LOG2_HL2_RX_OVERFLOW_ENC_RESET 0x0u

/*
 * hl2_lsm_response, RO, resets to 0x0
 * Adapter LSM response type
 */
#define UCIEREG_HEADER_LOG2_HL2_LSM_RESPONSE_SHIFT 7
#define UCIEREG_HEADER_LOG2_HL2_LSM_RESPONSE_WIDTH 3
#define UCIEREG_HEADER_LOG2_HL2_LSM_RESPONSE_MASK 0x380u
#define UCIEREG_HEADER_LOG2_HL2_LSM_RESPONSE_RESET 0x0u

/*
 * hl2_lsm_id, RO, resets to 0x0
 * Adapter LSM id
 */
#define UCIEREG_HEADER_LOG2_HL2_LSM_ID_SHIFT 10
#define UCIEREG_HEADER_LOG2_HL2_LSM_ID_WIDTH 1
#define UCIEREG_HEADER_LOG2_HL2_LSM_ID_MASK 0x400u
#define UCIEREG_HEADER_LOG2_HL2_LSM_ID_RESET 0x0u

/*
 * hl2_param_exch_success, RO
 * Parameter Exchange Successful
 */
#define UCIEREG_HEADER_LOG2_HL2_PARAM_EXCH_SUCCESS_SHIFT 13
#define UCIEREG_HEADER_LOG2_HL2_PARAM_EXCH_SUCCESS_WIDTH 1
#define UCIEREG_HEADER_LOG2_HL2_PARAM_EXCH_SUCCESS_MASK 0x2000u

/*
 * hl2_flit_format, RO, resets to 0x0
 * negotiated Flit Format
 */
#define UCIEREG_HEADER_LOG2_HL2_FLIT_FORMAT_SHIFT 14
#define UCIEREG_HEADER_LOG2_HL2_FLIT_FORMAT_WIDTH 4
#define UCIEREG_HEADER_LOG2_HL2_FLIT_FORMAT_MASK 0x3c000u
#define UCIEREG_HEADER_LOG2_HL2_FLIT_FORMAT_RESET 0x0u

/*
 * hl2_first_fatal, RO, resets to 0x0
 * First Fatal Error Indicator
 */
#define UCIEREG_HEADER_LOG2_HL2_FIRST_FATAL_SHIFT 18
#define UCIEREG_HEADER_LOG2_HL2_FIRST_FATAL_WIDTH 5
#define UCIEREG_HEADER_LOG2_HL2_FIRST_FATAL_MASK 0x7c0000u
#define UCIEREG_HEADER_LOG2_HL2_FIRST_FATAL_RESET 0x0u

/* Error & Link Testing Control */
#define UCIEREG_LINK_TESTING_CTRL 0x5030u

/*
 * remote_reg_access_threshold, RW, resets to 0x4
 * Remote Register Access Threshold, timeouts in a row until LinkError
 */
#define UCIEREG_LINK_TESTING_CTRL_REMOTE_REG_ACCESS_THRESHOLD_SHIFT 0
#define UCIEREG_LINK_TESTING_CTRL_REMOTE_REG_ACCESS_THRESHOLD_WIDTH 4
#define UCIEREG_LINK_TESTING_CTRL_REMOTE_REG_ACCESS_THRESHOLD_MASK 0xfu
#define UCIEREG_LINK_TESTING_CTRL_REMOTE_REG_ACCESS_THRESHOLD_RESET 0x4u

/*
 * runtime_link_test_tx_en, RW, resets to 0x0
 * Runtime Link Testing Tx Enable. The next Retrain asks the remote to take
 * parity bytes and waits for its answer. Only stored in Raw Format
 */
#define UCIEREG_LINK_TESTING_CTRL_RUNTIME_LINK_TEST_TX_EN_SHIFT 4
#define UCIEREG_LINK_TESTING_CTRL_RUNTIME_LINK_TEST_TX_EN_WIDTH 1
#define UCIEREG_LINK_TESTING_CTRL_RUNTIME_LINK_TEST_TX_EN_MASK 0x10u
#define UCIEREG_LINK_TESTING_CTRL_RUNTIME_LINK_TEST_TX_EN_RESET 0x0u

/*
 * runtime_link_test_rx_en, RW, resets to 0x0
 * Runtime Link Testing Rx Enable. A request of the remote gets an Ack in the
 * next Retrain. Without it, and in Raw Format, it gets a Nak
 */
#define UCIEREG_LINK_TESTING_CTRL_RUNTIME_LINK_TEST_RX_EN_SHIFT 5
#define UCIEREG_LINK_TESTING_CTRL_RUNTIME_LINK_TEST_RX_EN_WIDTH 1
#define UCIEREG_LINK_TESTING_CTRL_RUNTIME_LINK_TEST_RX_EN_MASK 0x20u
#define UCIEREG_LINK_TESTING_CTRL_RUNTIME_LINK_TEST_RX_EN_RESET 0x0u

/*
 * num_64b_inserts, RW, resets to 0x0
 * Number of 64 Byte Inserts, 0 for one, 1 for two and 2 for four. All else is
 * reserved. Both ends of the Link need the same number, or the log shows errors
 * that aren't there. Taken with the next Retrain. If they are less than one RDI
 * word, no request goes out and the remote's gets a Nak
 */
#define UCIEREG_LINK_TESTING_CTRL_NUM_64B_INSERTS_SHIFT 6
#define UCIEREG_LINK_TESTING_CTRL_NUM_64B_INSERTS_WIDTH 3
#define UCIEREG_LINK_TESTING_CTRL_NUM_64B_INSERTS_MASK 0x1c0u
#define UCIEREG_LINK_TESTING_CTRL_NUM_64B_INSERTS_RESET 0x0u

/*
 * parity_feature_nak_received, RW1C, resets to 0x0
 * Remote refused parity bytes, so none are sent until a Retrain
 */
#define UCIEREG_LINK_TESTING_CTRL_PARITY_FEATURE_NAK_RECEIVED_SHIFT 9
#define UCIEREG_LINK_TESTING_CTRL_PARITY_FEATURE_NAK_RECEIVED_WIDTH 1
#define UCIEREG_LINK_TESTING_CTRL_PARITY_FEATURE_NAK_RECEIVED_MASK 0x200u
#define UCIEREG_LINK_TESTING_CTRL_PARITY_FEATURE_NAK_RECEIVED_RESET 0x0u

/*
 * crc_injection_enable, RW, resets to 0x0
 * CRC Injection Enable, 1 to 3 inverted bits, and 0 is off. A new value of this
 * or of the count starts anew, also after a single flit. The same value written
 * again changes nothing. In a flit with a CRC for each half they are in the
 * first one. Nothing is injected in Raw Format
 */
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_ENABLE_SHIFT 13
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_ENABLE_WIDTH 2
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_ENABLE_MASK 0x6000u
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_ENABLE_RESET 0x0u

/*
 * crc_injection_count, RW, resets to 0x0
 * CRC Injection Count, 0 for a single flit, 1 to 3 for one in every 8, 16 or
 * 64. Each flit with a CRC counts, replays and NOPs among them, so the replay
 * of a flit can be hit again, and after several times Retry goes to Retrain
 */
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_COUNT_SHIFT 15
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_COUNT_WIDTH 2
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_COUNT_MASK 0x18000u
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_COUNT_RESET 0x0u

/*
 * crc_injection_busy, RO
 * CRC Injection Busy, from the start until the single flit is out, or until CRC
 * Injection Enable is 0
 */
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_BUSY_SHIFT 17
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_BUSY_WIDTH 1
#define UCIEREG_LINK_TESTING_CTRL_CRC_INJECTION_BUSY_MASK 0x20000u

/* Parity Log 0 */
#define UCIEREG_PARITY_LOG0_LO 0x5034u

/*
 * parity_log0_lo, RW1C, resets to 0x0
 * Runtime Link Testing Parity Log, a bit for each Lane with an error
 */
#define UCIEREG_PARITY_LOG0_LO_VALUE_SHIFT 0
#define UCIEREG_PARITY_LOG0_LO_VALUE_WIDTH 32
#define UCIEREG_PARITY_LOG0_LO_VALUE_MASK 0xffffffffu
#define UCIEREG_PARITY_LOG0_LO_VALUE_RESET 0x0u

/* Parity Log 0 */
#define UCIEREG_PARITY_LOG0_HI 0x5038u

/*
 * parity_log0_hi, RW1C, resets to 0x0
 * Runtime Link Testing Parity Log, a bit for each Lane with an error
 */
#define UCIEREG_PARITY_LOG0_HI_VALUE_SHIFT 0
#define UCIEREG_PARITY_LOG0_HI_VALUE_WIDTH 32
#define UCIEREG_PARITY_LOG0_HI_VALUE_MASK 0xffffffffu
#define UCIEREG_PARITY_LOG0_HI_VALUE_RESET 0x0u

/* Parity Log 1 */
#define UCIEREG_PARITY_LOG1_LO 0x503cu

/*
 * parity_log1_lo, RW1C, resets to 0x0
 * Runtime Link Testing Parity Log, a bit for each Lane with an error
 */
#define UCIEREG_PARITY_LOG1_LO_VALUE_SHIFT 0
#define UCIEREG_PARITY_LOG1_LO_VALUE_WIDTH 32
#define UCIEREG_PARITY_LOG1_LO_VALUE_MASK 0xffffffffu
#define UCIEREG_PARITY_LOG1_LO_VALUE_RESET 0x0u

/* Parity Log 1 */
#define UCIEREG_PARITY_LOG1_HI 0x5040u

/*
 * parity_log1_hi, RW1C, resets to 0x0
 * Runtime Link Testing Parity Log, a bit for each Lane with an error
 */
#define UCIEREG_PARITY_LOG1_HI_VALUE_SHIFT 0
#define UCIEREG_PARITY_LOG1_HI_VALUE_WIDTH 32
#define UCIEREG_PARITY_LOG1_HI_VALUE_MASK 0xffffffffu
#define UCIEREG_PARITY_LOG1_HI_VALUE_RESET 0x0u

/* Parity Log 2 */
#define UCIEREG_PARITY_LOG2_LO 0x5044u

/*
 * parity_log2_lo, RW1C, resets to 0x0
 * Runtime Link Testing Parity Log, a bit for each Lane with an error
 */
#define UCIEREG_PARITY_LOG2_LO_VALUE_SHIFT 0
#define UCIEREG_PARITY_LOG2_LO_VALUE_WIDTH 32
#define UCIEREG_PARITY_LOG2_LO_VALUE_MASK 0xffffffffu
#define UCIEREG_PARITY_LOG2_LO_VALUE_RESET 0x0u

/* Parity Log 2 */
#define UCIEREG_PARITY_LOG2_HI 0x5048u

/*
 * parity_log2_hi, RW1C, resets to 0x0
 * Runtime Link Testing Parity Log, a bit for each Lane with an error
 */
#define UCIEREG_PARITY_LOG2_HI_VALUE_SHIFT 0
#define UCIEREG_PARITY_LOG2_HI_VALUE_WIDTH 32
#define UCIEREG_PARITY_LOG2_HI_VALUE_MASK 0xffffffffu
#define UCIEREG_PARITY_LOG2_HI_VALUE_RESET 0x0u

/* Parity Log 3 */
#define UCIEREG_PARITY_LOG3_LO 0x504cu

/*
 * parity_log3_lo, RW1C, resets to 0x0
 * Runtime Link Testing Parity Log, a bit for each Lane with an error
 */
#define UCIEREG_PARITY_LOG3_LO_VALUE_SHIFT 0
#define UCIEREG_PARITY_LOG3_LO_VALUE_WIDTH 32
#define UCIEREG_PARITY_LOG3_LO_VALUE_MASK 0xffffffffu
#define UCIEREG_PARITY_LOG3_LO_VALUE_RESET 0x0u

/* Parity Log 3 */
#define UCIEREG_PARITY_LOG3_HI 0x5050u

/*
 * parity_log3_hi, RW1C, resets to 0x0
 * Runtime Link Testing Parity Log, a bit for each Lane with an error
 */
#define UCIEREG_PARITY_LOG3_HI_VALUE_SHIFT 0
#define UCIEREG_PARITY_LOG3_HI_VALUE_WIDTH 32
#define UCIEREG_PARITY_LOG3_HI_VALUE_MASK 0xffffffffu
#define UCIEREG_PARITY_LOG3_HI_VALUE_RESET 0x0u

/* Advertised Adapter Capability Log */
#define UCIEREG_ADV_ADAPTER_CAP_LO 0x5054u

/*
 * adv_adapter_cap_lo, RW1C, resets to 0x0
 * Advertised Adapter Capability Log
 */
#define UCIEREG_ADV_ADAPTER_CAP_LO_VALUE_SHIFT 0
#define UCIEREG_ADV_ADAPTER_CAP_LO_VALUE_WIDTH 32
#define UCIEREG_ADV_ADAPTER_CAP_LO_VALUE_MASK 0xffffffffu
#define UCIEREG_ADV_ADAPTER_CAP_LO_VALUE_RESET 0x0u

/* Advertised Adapter Capability Log */
#define UCIEREG_ADV_ADAPTER_CAP_HI 0x5058u

/*
 * adv_adapter_cap_hi, RW1C, resets to 0x0
 * Advertised Adapter Capability Log
 */
#define UCIEREG_ADV_ADAPTER_CAP_HI_VALUE_SHIFT 0
#define UCIEREG_ADV_ADAPTER_CAP_HI_VALUE_WIDTH 32
#define UCIEREG_ADV_ADAPTER_CAP_HI_VALUE_MASK 0xffffffffu
#define UCIEREG_ADV_ADAPTER_CAP_HI_VALUE_RESET 0x0u

/* Finalized Adapter Capability Log */
#define UCIEREG_FIN_ADAPTER_CAP_LO 0x505cu

/*
 * fin_adapter_cap_lo, RW1C, resets to 0x0
 * Finalized Adapter Capability Log
 */
#define UCIEREG_FIN_ADAPTER_CAP_LO_VALUE_SHIFT 0
#define UCIEREG_FIN_ADAPTER_CAP_LO_VALUE_WIDTH 32
#define UCIEREG_FIN_ADAPTER_CAP_LO_VALUE_MASK 0xffffffffu
#define UCIEREG_FIN_ADAPTER_CAP_LO_VALUE_RESET 0x0u

/* Finalized Adapter Capability Log */
#define UCIEREG_FIN_ADAPTER_CAP_HI 0x5060u

/*
 * fin_adapter_cap_hi, RW1C, resets to 0x0
 * Finalized Adapter Capability Log
 */
#define UCIEREG_FIN_ADAPTER_CAP_HI_VALUE_SHIFT 0
#define UCIEREG_FIN_ADAPTER_CAP_HI_VALUE_WIDTH 32
#define UCIEREG_FIN_ADAPTER_CAP_HI_VALUE_MASK 0xffffffffu
#define UCIEREG_FIN_ADAPTER_CAP_HI_VALUE_RESET 0x0u

/* PHY Capability */
#define UCIEREG_PHY_CAP 0x6000u

/*
 * terminated_link, RO
 * Terminated Link
 */
#define UCIEREG_PHY_CAP_TERMINATED_LINK_SHIFT 3
#define UCIEREG_PHY_CAP_TERMINATED_LINK_WIDTH 1
#define UCIEREG_PHY_CAP_TERMINATED_LINK_MASK 0x8u

/*
 * txeq_support, RO
 * TXEQ supported
 */
#define UCIEREG_PHY_CAP_TXEQ_SUPPORT_SHIFT 4
#define UCIEREG_PHY_CAP_TXEQ_SUPPORT_WIDTH 1
#define UCIEREG_PHY_CAP_TXEQ_SUPPORT_MASK 0x10u

/*
 * tx_vswing, RO
 * Supported Tx Vswing encoding
 */
#define UCIEREG_PHY_CAP_TX_VSWING_SHIFT 5
#define UCIEREG_PHY_CAP_TX_VSWING_WIDTH 5
#define UCIEREG_PHY_CAP_TX_VSWING_MASK 0x3e0u

/*
 * rx_clock_mode, RO
 * Rx Clock Mode support <=32 GT/s
 */
#define UCIEREG_PHY_CAP_RX_CLOCK_MODE_SHIFT 11
#define UCIEREG_PHY_CAP_RX_CLOCK_MODE_WIDTH 2
#define UCIEREG_PHY_CAP_RX_CLOCK_MODE_MASK 0x1800u

/*
 * rx_clock_phase, RO
 * Rx Clock Phase support <=32 GT/s
 */
#define UCIEREG_PHY_CAP_RX_CLOCK_PHASE_SHIFT 13
#define UCIEREG_PHY_CAP_RX_CLOCK_PHASE_WIDTH 2
#define UCIEREG_PHY_CAP_RX_CLOCK_PHASE_MASK 0x6000u

/*
 * package_type, RO, resets to 0x1
 * Package type (1b Standard, 0b Advanced)
 */
#define UCIEREG_PHY_CAP_PACKAGE_TYPE_SHIFT 15
#define UCIEREG_PHY_CAP_PACKAGE_TYPE_WIDTH 1
#define UCIEREG_PHY_CAP_PACKAGE_TYPE_MASK 0x8000u
#define UCIEREG_PHY_CAP_PACKAGE_TYPE_RESET 0x1u

/*
 * tcm_support, RO, resets to 0x0
 * Tightly Coupled Mode support
 */
#define UCIEREG_PHY_CAP_TCM_SUPPORT_SHIFT 16
#define UCIEREG_PHY_CAP_TCM_SUPPORT_WIDTH 1
#define UCIEREG_PHY_CAP_TCM_SUPPORT_MASK 0x10000u
#define UCIEREG_PHY_CAP_TCM_SUPPORT_RESET 0x0u

/*
 * tarr_support, RO
 * TARR support
 */
#define UCIEREG_PHY_CAP_TARR_SUPPORT_SHIFT 17
#define UCIEREG_PHY_CAP_TARR_SUPPORT_WIDTH 1
#define UCIEREG_PHY_CAP_TARR_SUPPORT_MASK 0x20000u

/* PHY Control */
#define UCIEREG_PHY_CTRL 0x6004u

/*
 * rx_term_ctrl, RW, resets to 0x1
 * Rx Terminated Control
 */
#define UCIEREG_PHY_CTRL_RX_TERM_CTRL_SHIFT 3
#define UCIEREG_PHY_CTRL_RX_TERM_CTRL_WIDTH 1
#define UCIEREG_PHY_CTRL_RX_TERM_CTRL_MASK 0x8u
#define UCIEREG_PHY_CTRL_RX_TERM_CTRL_RESET 0x1u

/*
 * tx_eq_en, RW, resets to 0x0
 * Tx Eq Enable
 */
#define UCIEREG_PHY_CTRL_TX_EQ_EN_SHIFT 4
#define UCIEREG_PHY_CTRL_TX_EQ_EN_WIDTH 1
#define UCIEREG_PHY_CTRL_TX_EQ_EN_MASK 0x10u
#define UCIEREG_PHY_CTRL_TX_EQ_EN_RESET 0x0u

/*
 * rx_clk_mode_sel, RW, resets to 0x1
 * Rx Clock Mode Select
 */
#define UCIEREG_PHY_CTRL_RX_CLK_MODE_SEL_SHIFT 5
#define UCIEREG_PHY_CTRL_RX_CLK_MODE_SEL_WIDTH 1
#define UCIEREG_PHY_CTRL_RX_CLK_MODE_SEL_MASK 0x20u
#define UCIEREG_PHY_CTRL_RX_CLK_MODE_SEL_RESET 0x1u

/*
 * rx_clk_phase_sel, RW, resets to 0x0
 * Rx Clock Phase Select
 */
#define UCIEREG_PHY_CTRL_RX_CLK_PHASE_SEL_SHIFT 6
#define UCIEREG_PHY_CTRL_RX_CLK_PHASE_SEL_WIDTH 1
#define UCIEREG_PHY_CTRL_RX_CLK_PHASE_SEL_MASK 0x40u
#define UCIEREG_PHY_CTRL_RX_CLK_PHASE_SEL_RESET 0x0u

/*
 * force_x8, RW, resets to 0x0
 * Force x8 Width Mode in a UCIe-S x16 Module (debug)
 */
#define UCIEREG_PHY_CTRL_FORCE_X8_SHIFT 8
#define UCIEREG_PHY_CTRL_FORCE_X8_WIDTH 1
#define UCIEREG_PHY_CTRL_FORCE_X8_MASK 0x100u
#define UCIEREG_PHY_CTRL_FORCE_X8_RESET 0x0u

/*
 * force_iq_en, RW, resets to 0x0
 * Force I/Q Correction Enable (>32 GT/s only)
 */
#define UCIEREG_PHY_CTRL_FORCE_IQ_EN_SHIFT 9
#define UCIEREG_PHY_CTRL_FORCE_IQ_EN_WIDTH 1
#define UCIEREG_PHY_CTRL_FORCE_IQ_EN_MASK 0x200u
#define UCIEREG_PHY_CTRL_FORCE_IQ_EN_RESET 0x0u

/*
 * force_iq_param, RW, resets to 0x0
 * Force I/Q Correction Parameter
 */
#define UCIEREG_PHY_CTRL_FORCE_IQ_PARAM_SHIFT 10
#define UCIEREG_PHY_CTRL_FORCE_IQ_PARAM_WIDTH 6
#define UCIEREG_PHY_CTRL_FORCE_IQ_PARAM_MASK 0xfc00u
#define UCIEREG_PHY_CTRL_FORCE_IQ_PARAM_RESET 0x0u

/*
 * force_txeq_preset, RW, resets to 0x0
 * Force Tx EQ Preset (>32 GT/s only)
 */
#define UCIEREG_PHY_CTRL_FORCE_TXEQ_PRESET_SHIFT 16
#define UCIEREG_PHY_CTRL_FORCE_TXEQ_PRESET_WIDTH 1
#define UCIEREG_PHY_CTRL_FORCE_TXEQ_PRESET_MASK 0x10000u
#define UCIEREG_PHY_CTRL_FORCE_TXEQ_PRESET_RESET 0x0u

/*
 * force_txeq_preset_setting, RW, resets to 0x0
 * Force Tx EQ Preset Setting
 */
#define UCIEREG_PHY_CTRL_FORCE_TXEQ_PRESET_SETTING_SHIFT 17
#define UCIEREG_PHY_CTRL_FORCE_TXEQ_PRESET_SETTING_WIDTH 4
#define UCIEREG_PHY_CTRL_FORCE_TXEQ_PRESET_SETTING_MASK 0x1e0000u
#define UCIEREG_PHY_CTRL_FORCE_TXEQ_PRESET_SETTING_RESET 0x0u

/*
 * tarr_en, RW, resets to 0x0
 * TARR enabled for negotiation
 */
#define UCIEREG_PHY_CTRL_TARR_EN_SHIFT 21
#define UCIEREG_PHY_CTRL_TARR_EN_WIDTH 1
#define UCIEREG_PHY_CTRL_TARR_EN_MASK 0x200000u
#define UCIEREG_PHY_CTRL_TARR_EN_RESET 0x0u

/* PHY Status */
#define UCIEREG_PHY_STATUS 0x6008u

/*
 * rx_term_status, RO
 * Rx Termination Status
 */
#define UCIEREG_PHY_STATUS_RX_TERM_STATUS_SHIFT 3
#define UCIEREG_PHY_STATUS_RX_TERM_STATUS_WIDTH 1
#define UCIEREG_PHY_STATUS_RX_TERM_STATUS_MASK 0x8u

/*
 * tx_eq_status, RO
 * Tx Eq Status
 */
#define UCIEREG_PHY_STATUS_TX_EQ_STATUS_SHIFT 4
#define UCIEREG_PHY_STATUS_TX_EQ_STATUS_WIDTH 1
#define UCIEREG_PHY_STATUS_TX_EQ_STATUS_MASK 0x10u

/*
 * clock_mode_status, RO
 * Clock Mode Status
 */
#define UCIEREG_PHY_STATUS_CLOCK_MODE_STATUS_SHIFT 5
#define UCIEREG_PHY_STATUS_CLOCK_MODE_STATUS_WIDTH 1
#define UCIEREG_PHY_STATUS_CLOCK_MODE_STATUS_MASK 0x20u

/*
 * clock_phase_status, RO
 * Clock Phase Status
 */
#define UCIEREG_PHY_STATUS_CLOCK_PHASE_STATUS_SHIFT 6
#define UCIEREG_PHY_STATUS_CLOCK_PHASE_STATUS_WIDTH 1
#define UCIEREG_PHY_STATUS_CLOCK_PHASE_STATUS_MASK 0x40u

/*
 * lane_reversal, RO
 * Lane Reversal within Module
 */
#define UCIEREG_PHY_STATUS_LANE_REVERSAL_SHIFT 7
#define UCIEREG_PHY_STATUS_LANE_REVERSAL_WIDTH 1
#define UCIEREG_PHY_STATUS_LANE_REVERSAL_MASK 0x80u

/*
 * iq_correction_param, RO
 * I/Q Correction Parameter
 */
#define UCIEREG_PHY_STATUS_IQ_CORRECTION_PARAM_SHIFT 8
#define UCIEREG_PHY_STATUS_IQ_CORRECTION_PARAM_WIDTH 6
#define UCIEREG_PHY_STATUS_IQ_CORRECTION_PARAM_MASK 0x3f00u

/*
 * eq_preset_setting, RO
 * EQ Preset Setting
 */
#define UCIEREG_PHY_STATUS_EQ_PRESET_SETTING_SHIFT 14
#define UCIEREG_PHY_STATUS_EQ_PRESET_SETTING_WIDTH 4
#define UCIEREG_PHY_STATUS_EQ_PRESET_SETTING_MASK 0x3c000u

/*
 * tarr_status, RO
 * TARR operational
 */
#define UCIEREG_PHY_STATUS_TARR_STATUS_SHIFT 18
#define UCIEREG_PHY_STATUS_TARR_STATUS_WIDTH 1
#define UCIEREG_PHY_STATUS_TARR_STATUS_MASK 0x40000u

/* PHY Initialization and Debug */
#define UCIEREG_PHY_INIT 0x600cu

/*
 * init_control, RW, resets to 0x0
 * 0 trains to Active, 1 pauses in MBINIT, 2 pauses at the start of MBTRAIN.
 * Others act like 0
 */
#define UCIEREG_PHY_INIT_INIT_CONTROL_SHIFT 0
#define UCIEREG_PHY_INIT_INIT_CONTROL_WIDTH 3
#define UCIEREG_PHY_INIT_INIT_CONTROL_MASK 0x7u
#define UCIEREG_PHY_INIT_INIT_CONTROL_RESET 0x0u

/*
 * resume_training, RW, resets to 0x0
 * Change from 0 to 1 ends the pause. Ignored outside of one
 */
#define UCIEREG_PHY_INIT_RESUME_TRAINING_SHIFT 5
#define UCIEREG_PHY_INIT_RESUME_TRAINING_WIDTH 1
#define UCIEREG_PHY_INIT_RESUME_TRAINING_MASK 0x20u
#define UCIEREG_PHY_INIT_RESUME_TRAINING_RESET 0x0u

/* Training Setup 1 */
#define UCIEREG_TS1_M0 0x6010u

/*
 * ts1_data_pattern_m0, RW, resets to 0x0
 * Data pattern (0 LFSR, 1 Per-Lane ID, others not built)
 */
#define UCIEREG_TS1_M0_DATA_PATTERN_SHIFT 0
#define UCIEREG_TS1_M0_DATA_PATTERN_WIDTH 3
#define UCIEREG_TS1_M0_DATA_PATTERN_MASK 0x7u
#define UCIEREG_TS1_M0_DATA_PATTERN_RESET 0x0u

/*
 * ts1_valid_pattern_m0, RW, resets to 0x0
 * Valid pattern
 */
#define UCIEREG_TS1_M0_VALID_PATTERN_SHIFT 3
#define UCIEREG_TS1_M0_VALID_PATTERN_WIDTH 3
#define UCIEREG_TS1_M0_VALID_PATTERN_MASK 0x38u
#define UCIEREG_TS1_M0_VALID_PATTERN_RESET 0x0u

/*
 * ts1_clock_phase_m0, RW, resets to 0x0
 * Clock Phase control
 */
#define UCIEREG_TS1_M0_CLOCK_PHASE_SHIFT 6
#define UCIEREG_TS1_M0_CLOCK_PHASE_WIDTH 4
#define UCIEREG_TS1_M0_CLOCK_PHASE_MASK 0x3c0u
#define UCIEREG_TS1_M0_CLOCK_PHASE_RESET 0x0u

/*
 * ts1_training_mode_m0, RW, resets to 0x0
 * Training mode (0 continuous, 1 burst)
 */
#define UCIEREG_TS1_M0_TRAINING_MODE_SHIFT 10
#define UCIEREG_TS1_M0_TRAINING_MODE_WIDTH 1
#define UCIEREG_TS1_M0_TRAINING_MODE_MASK 0x400u
#define UCIEREG_TS1_M0_TRAINING_MODE_RESET 0x0u

/*
 * ts1_burst_count_m0, RW, resets to 0x4
 * Burst Count in UI, a multiple of 8, or of 16 for Lane IDs. The reset value 4
 * is neither, so set it before the override
 */
#define UCIEREG_TS1_M0_BURST_COUNT_SHIFT 11
#define UCIEREG_TS1_M0_BURST_COUNT_WIDTH 16
#define UCIEREG_TS1_M0_BURST_COUNT_MASK 0x7fff800u
#define UCIEREG_TS1_M0_BURST_COUNT_RESET 0x4u

/* Training Setup 2 */
#define UCIEREG_TS2_M0 0x6020u

/*
 * ts2_idle_count_m0, RW, resets to 0x4
 * Idle count in UI
 */
#define UCIEREG_TS2_M0_IDLE_COUNT_SHIFT 0
#define UCIEREG_TS2_M0_IDLE_COUNT_WIDTH 16
#define UCIEREG_TS2_M0_IDLE_COUNT_MASK 0xffffu
#define UCIEREG_TS2_M0_IDLE_COUNT_RESET 0x4u

/*
 * ts2_iterations_m0, RW, resets to 0x4
 * Iterations
 */
#define UCIEREG_TS2_M0_ITERATIONS_SHIFT 16
#define UCIEREG_TS2_M0_ITERATIONS_WIDTH 16
#define UCIEREG_TS2_M0_ITERATIONS_MASK 0xffff0000u
#define UCIEREG_TS2_M0_ITERATIONS_RESET 0x4u

/* Training Setup 3 */
#define UCIEREG_TS3_LO_M0 0x6030u

/*
 * ts3_lane_mask_lo_m0, RW, resets to 0x0
 * Lane mask
 */
#define UCIEREG_TS3_LO_M0_LANE_MASK_LO_SHIFT 0
#define UCIEREG_TS3_LO_M0_LANE_MASK_LO_WIDTH 32
#define UCIEREG_TS3_LO_M0_LANE_MASK_LO_MASK 0xffffffffu
#define UCIEREG_TS3_LO_M0_LANE_MASK_LO_RESET 0x0u

/* Training Setup 3 */
#define UCIEREG_TS3_HI_M0 0x6034u

/*
 * ts3_lane_mask_hi_m0, RW, resets to 0x0
 * Lane mask
 */
#define UCIEREG_TS3_HI_M0_LANE_MASK_HI_SHIFT 0
#define UCIEREG_TS3_HI_M0_LANE_MASK_HI_WIDTH 32
#define UCIEREG_TS3_HI_M0_LANE_MASK_HI_MASK 0xffffffffu
#define UCIEREG_TS3_HI_M0_LANE_MASK_HI_RESET 0x0u

/* Training Setup 4 */
#define UCIEREG_TS4_M0 0x6050u

/*
 * ts4_repair_lane_mask_m0, RW, resets to 0x0
 * Repair Lane mask
 */
#define UCIEREG_TS4_M0_REPAIR_LANE_MASK_SHIFT 0
#define UCIEREG_TS4_M0_REPAIR_LANE_MASK_WIDTH 4
#define UCIEREG_TS4_M0_REPAIR_LANE_MASK_MASK 0xfu
#define UCIEREG_TS4_M0_REPAIR_LANE_MASK_RESET 0x0u

/*
 * ts4_max_err_per_lane_m0, RW, resets to 0x0
 * Max error threshold per Lane
 */
#define UCIEREG_TS4_M0_MAX_ERR_PER_LANE_SHIFT 4
#define UCIEREG_TS4_M0_MAX_ERR_PER_LANE_WIDTH 12
#define UCIEREG_TS4_M0_MAX_ERR_PER_LANE_MASK 0xfff0u
#define UCIEREG_TS4_M0_MAX_ERR_PER_LANE_RESET 0x0u

/*
 * ts4_max_err_aggregate_m0, RW, resets to 0x0
 * Max error threshold aggregate, only stored, as the tests compare per Lane
 */
#define UCIEREG_TS4_M0_MAX_ERR_AGGREGATE_SHIFT 16
#define UCIEREG_TS4_M0_MAX_ERR_AGGREGATE_WIDTH 16
#define UCIEREG_TS4_M0_MAX_ERR_AGGREGATE_MASK 0xffff0000u
#define UCIEREG_TS4_M0_MAX_ERR_AGGREGATE_RESET 0x0u

/* Current Lane Map */
#define UCIEREG_LANE_MAP_LO_M0 0x6060u

/*
 * current_lane_map_lo_m0, RW, resets to 0x0
 * Current Lane Map
 */
#define UCIEREG_LANE_MAP_LO_M0_CURRENT_LANE_MAP_LO_SHIFT 0
#define UCIEREG_LANE_MAP_LO_M0_CURRENT_LANE_MAP_LO_WIDTH 32
#define UCIEREG_LANE_MAP_LO_M0_CURRENT_LANE_MAP_LO_MASK 0xffffffffu
#define UCIEREG_LANE_MAP_LO_M0_CURRENT_LANE_MAP_LO_RESET 0x0u

/* Current Lane Map */
#define UCIEREG_LANE_MAP_HI_M0 0x6064u

/*
 * current_lane_map_hi_m0, RW, resets to 0x0
 * Current Lane Map
 */
#define UCIEREG_LANE_MAP_HI_M0_CURRENT_LANE_MAP_HI_SHIFT 0
#define UCIEREG_LANE_MAP_HI_M0_CURRENT_LANE_MAP_HI_WIDTH 32
#define UCIEREG_LANE_MAP_HI_M0_CURRENT_LANE_MAP_HI_MASK 0xffffffffu
#define UCIEREG_LANE_MAP_HI_M0_CURRENT_LANE_MAP_HI_RESET 0x0u

/* Error Log 0 */
#define UCIEREG_ERR_LOG0_M0 0x6080u

/*
 * err_log0_state_n_m0, RO, resets to 0x0
 * State N
 */
#define UCIEREG_ERR_LOG0_M0_STATE_N_SHIFT 0
#define UCIEREG_ERR_LOG0_M0_STATE_N_WIDTH 8
#define UCIEREG_ERR_LOG0_M0_STATE_N_MASK 0xffu
#define UCIEREG_ERR_LOG0_M0_STATE_N_RESET 0x0u

/*
 * err_log0_lane_reversal_m0, RO, resets to 0x0
 * Lane Reversal
 */
#define UCIEREG_ERR_LOG0_M0_LANE_REVERSAL_SHIFT 8
#define UCIEREG_ERR_LOG0_M0_LANE_REVERSAL_WIDTH 1
#define UCIEREG_ERR_LOG0_M0_LANE_REVERSAL_MASK 0x100u
#define UCIEREG_ERR_LOG0_M0_LANE_REVERSAL_RESET 0x0u

/*
 * err_log0_width_degrade_m0, RO, resets to 0x0
 * Width Degrade (Standard package)
 */
#define UCIEREG_ERR_LOG0_M0_WIDTH_DEGRADE_SHIFT 9
#define UCIEREG_ERR_LOG0_M0_WIDTH_DEGRADE_WIDTH 1
#define UCIEREG_ERR_LOG0_M0_WIDTH_DEGRADE_MASK 0x200u
#define UCIEREG_ERR_LOG0_M0_WIDTH_DEGRADE_RESET 0x0u

/*
 * err_log0_state_nm1_m0, RO, resets to 0x0
 * State N-1
 */
#define UCIEREG_ERR_LOG0_M0_STATE_NM1_SHIFT 16
#define UCIEREG_ERR_LOG0_M0_STATE_NM1_WIDTH 8
#define UCIEREG_ERR_LOG0_M0_STATE_NM1_MASK 0xff0000u
#define UCIEREG_ERR_LOG0_M0_STATE_NM1_RESET 0x0u

/*
 * err_log0_state_nm2_m0, RO, resets to 0x0
 * State N-2
 */
#define UCIEREG_ERR_LOG0_M0_STATE_NM2_SHIFT 24
#define UCIEREG_ERR_LOG0_M0_STATE_NM2_WIDTH 8
#define UCIEREG_ERR_LOG0_M0_STATE_NM2_MASK 0xff000000u
#define UCIEREG_ERR_LOG0_M0_STATE_NM2_RESET 0x0u

/* Error Log 1 */
#define UCIEREG_ERR_LOG1_M0 0x6090u

/*
 * err_log1_state_nm3_m0, RO, resets to 0x0
 * State N-3
 */
#define UCIEREG_ERR_LOG1_M0_STATE_NM3_SHIFT 0
#define UCIEREG_ERR_LOG1_M0_STATE_NM3_WIDTH 8
#define UCIEREG_ERR_LOG1_M0_STATE_NM3_MASK 0xffu
#define UCIEREG_ERR_LOG1_M0_STATE_NM3_RESET 0x0u

/*
 * err_log1_flags_m0, RW1C, resets to 0x0
 * Lowest bit first, state timeout, sideband timeout, remote LinkError, internal
 * error
 */
#define UCIEREG_ERR_LOG1_M0_FLAGS_SHIFT 8
#define UCIEREG_ERR_LOG1_M0_FLAGS_WIDTH 4
#define UCIEREG_ERR_LOG1_M0_FLAGS_MASK 0xf00u
#define UCIEREG_ERR_LOG1_M0_FLAGS_RESET 0x0u

/* Runtime Link Test Control */
#define UCIEREG_RUNTIME_LINK_TEST_CTRL 0x6100u

/*
 * apply_module0_lane_repair, RW, resets to 0x0
 * Apply Module 0 Lane Repair
 */
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_APPLY_MODULE0_LANE_REPAIR_SHIFT 2
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_APPLY_MODULE0_LANE_REPAIR_WIDTH 1
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_APPLY_MODULE0_LANE_REPAIR_MASK 0x4u
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_APPLY_MODULE0_LANE_REPAIR_RESET 0x0u

/*
 * runtime_link_test_start, RW, resets to 0x0
 * Start (HW clears when Busy sets)
 */
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_START_SHIFT 6
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_START_WIDTH 1
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_START_MASK 0x40u
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_START_RESET 0x0u

/*
 * inject_stuck_at, RW, resets to 0x0
 * Inject Stuck-at fault
 */
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_INJECT_STUCK_AT_SHIFT 7
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_INJECT_STUCK_AT_WIDTH 1
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_INJECT_STUCK_AT_MASK 0x80u
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_INJECT_STUCK_AT_RESET 0x0u

/*
 * module0_lane_repair_id, RW, resets to 0x0
 * Module 0 Lane repair id
 */
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_MODULE0_LANE_REPAIR_ID_SHIFT 8
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_MODULE0_LANE_REPAIR_ID_WIDTH 7
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_MODULE0_LANE_REPAIR_ID_MASK 0x7f00u
#define UCIEREG_RUNTIME_LINK_TEST_CTRL_MODULE0_LANE_REPAIR_ID_RESET 0x0u

/* Runtime Link Test Status */
#define UCIEREG_RUNTIME_LINK_TEST_STATUS 0x6108u

/*
 * runtime_link_test_busy, RO
 * Busy
 */
#define UCIEREG_RUNTIME_LINK_TEST_STATUS_BUSY_SHIFT 0
#define UCIEREG_RUNTIME_LINK_TEST_STATUS_BUSY_WIDTH 1
#define UCIEREG_RUNTIME_LINK_TEST_STATUS_BUSY_MASK 0x1u

/* Clock, Track, Valid and Sideband Repair */
#define UCIEREG_SIDEBAND_REPAIR 0x6134u

/*
 * trdck_p_repair, RO
 * Repair address of TRDCK_P, Fh for no repair
 */
#define UCIEREG_SIDEBAND_REPAIR_TRDCK_P_REPAIR_SHIFT 0
#define UCIEREG_SIDEBAND_REPAIR_TRDCK_P_REPAIR_WIDTH 4
#define UCIEREG_SIDEBAND_REPAIR_TRDCK_P_REPAIR_MASK 0xfu

/*
 * rrdck_p_repair, RO
 * Repair address of RRDCK_P, Fh for no repair
 */
#define UCIEREG_SIDEBAND_REPAIR_RRDCK_P_REPAIR_SHIFT 4
#define UCIEREG_SIDEBAND_REPAIR_RRDCK_P_REPAIR_WIDTH 4
#define UCIEREG_SIDEBAND_REPAIR_RRDCK_P_REPAIR_MASK 0xf0u

/*
 * trdvld_p_repair, RO
 * Repair address of TRDVLD_P, 3 for no repair
 */
#define UCIEREG_SIDEBAND_REPAIR_TRDVLD_P_REPAIR_SHIFT 8
#define UCIEREG_SIDEBAND_REPAIR_TRDVLD_P_REPAIR_WIDTH 2
#define UCIEREG_SIDEBAND_REPAIR_TRDVLD_P_REPAIR_MASK 0x300u

/*
 * rrdvld_p_repair, RO
 * Repair address of RRDVLD_P, 3 for no repair
 */
#define UCIEREG_SIDEBAND_REPAIR_RRDVLD_P_REPAIR_SHIFT 10
#define UCIEREG_SIDEBAND_REPAIR_RRDVLD_P_REPAIR_WIDTH 2
#define UCIEREG_SIDEBAND_REPAIR_RRDVLD_P_REPAIR_MASK 0xc00u

/*
 * sb_tx_repair, RO
 * Sideband Transmitter repair. A Standard Package has none
 */
#define UCIEREG_SIDEBAND_REPAIR_SB_TX_REPAIR_SHIFT 16
#define UCIEREG_SIDEBAND_REPAIR_SB_TX_REPAIR_WIDTH 4
#define UCIEREG_SIDEBAND_REPAIR_SB_TX_REPAIR_MASK 0xf0000u

/*
 * sb_rx_repair, RO
 * Sideband Receiver repair. A Standard Package has none
 */
#define UCIEREG_SIDEBAND_REPAIR_SB_RX_REPAIR_SHIFT 20
#define UCIEREG_SIDEBAND_REPAIR_SB_RX_REPAIR_WIDTH 4
#define UCIEREG_SIDEBAND_REPAIR_SB_RX_REPAIR_MASK 0xf00000u

/* NULL Extended Capability */
#define UCIEREG_NULL_EXT_CAP 0x6200u

/*
 * null_ext_cap, RO, resets to 0x0
 * DWORD
 */
#define UCIEREG_NULL_EXT_CAP_VALUE_SHIFT 0
#define UCIEREG_NULL_EXT_CAP_VALUE_WIDTH 32
#define UCIEREG_NULL_EXT_CAP_VALUE_MASK 0xffffffffu
#define UCIEREG_NULL_EXT_CAP_VALUE_RESET 0x0u

/* Header of the PHY vendor block */
#define UCIEREG_PHY_VENDOR_HEADER 0x7000u

/*
 * vendor_id, RO, resets to 0xd2de
 * Vendor ID (implementation-specific block)
 */
#define UCIEREG_PHY_VENDOR_HEADER_VENDOR_ID_SHIFT 0
#define UCIEREG_PHY_VENDOR_HEADER_VENDOR_ID_WIDTH 16
#define UCIEREG_PHY_VENDOR_HEADER_VENDOR_ID_MASK 0xffffu
#define UCIEREG_PHY_VENDOR_HEADER_VENDOR_ID_RESET 0xd2deu

/*
 * vendor_id_reg_block, RO, resets to 0x3
 * Vendor ID Register Block PHY
 */
#define UCIEREG_PHY_VENDOR_HEADER_VENDOR_ID_REG_BLOCK_SHIFT 16
#define UCIEREG_PHY_VENDOR_HEADER_VENDOR_ID_REG_BLOCK_WIDTH 16
#define UCIEREG_PHY_VENDOR_HEADER_VENDOR_ID_REG_BLOCK_MASK 0xffff0000u
#define UCIEREG_PHY_VENDOR_HEADER_VENDOR_ID_REG_BLOCK_RESET 0x3u

/* Version of the PHY vendor block */
#define UCIEREG_PHY_VENDOR_VERSION 0x7004u

/*
 * vendor_reg_block_version, RO, resets to 0x0
 * Vendor Register Block Version
 */
#define UCIEREG_PHY_VENDOR_VERSION_VENDOR_REG_BLOCK_VERSION_SHIFT 0
#define UCIEREG_PHY_VENDOR_VERSION_VENDOR_REG_BLOCK_VERSION_WIDTH 4
#define UCIEREG_PHY_VENDOR_VERSION_VENDOR_REG_BLOCK_VERSION_MASK 0xfu
#define UCIEREG_PHY_VENDOR_VERSION_VENDOR_REG_BLOCK_VERSION_RESET 0x0u

/* Length of the PHY vendor block */
#define UCIEREG_PHY_VENDOR_LENGTH 0x7008u

/*
 * vendor_reg_block_length, RO, resets to 0x1000
 * Vendor Register Block Length
 */
#define UCIEREG_PHY_VENDOR_LENGTH_VENDOR_REG_BLOCK_LENGTH_SHIFT 0
#define UCIEREG_PHY_VENDOR_LENGTH_VENDOR_REG_BLOCK_LENGTH_WIDTH 32
#define UCIEREG_PHY_VENDOR_LENGTH_VENDOR_REG_BLOCK_LENGTH_MASK 0xffffffffu
#define UCIEREG_PHY_VENDOR_LENGTH_VENDOR_REG_BLOCK_LENGTH_RESET 0x1000u

/* What the remote needs */
#define UCIEREG_LINK_INTEGRATION 0x7038u

/*
 * remote_rx_terminated, RWS, resets to 0x1
 * 0 if the remote's Receiver is never terminated, 1 if the table of rates
 * counts
 */
#define UCIEREG_LINK_INTEGRATION_REMOTE_RX_TERMINATED_SHIFT 0
#define UCIEREG_LINK_INTEGRATION_REMOTE_RX_TERMINATED_WIDTH 1
#define UCIEREG_LINK_INTEGRATION_REMOTE_RX_TERMINATED_MASK 0x1u
#define UCIEREG_LINK_INTEGRATION_REMOTE_RX_TERMINATED_RESET 0x1u

/*
 * remote_rx_postamble_words, RWS, resets to 0x0
 * Words of clock after each burst, for the remote's Receiver. 0 is the 16 UI of
 * the spec, or 32 UI at quarter rate. Don't change it while a burst is on its
 * way
 */
#define UCIEREG_LINK_INTEGRATION_REMOTE_RX_POSTAMBLE_WORDS_SHIFT 1
#define UCIEREG_LINK_INTEGRATION_REMOTE_RX_POSTAMBLE_WORDS_WIDTH 5
#define UCIEREG_LINK_INTEGRATION_REMOTE_RX_POSTAMBLE_WORDS_MASK 0x3eu
#define UCIEREG_LINK_INTEGRATION_REMOTE_RX_POSTAMBLE_WORDS_RESET 0x0u

/*
 * tx_clk_park_low, RWS, resets to 0x0
 * Parks a stopped clock low each time. Not per the spec
 */
#define UCIEREG_LINK_INTEGRATION_TX_CLK_PARK_LOW_SHIFT 6
#define UCIEREG_LINK_INTEGRATION_TX_CLK_PARK_LOW_WIDTH 1
#define UCIEREG_LINK_INTEGRATION_TX_CLK_PARK_LOW_MASK 0x40u
#define UCIEREG_LINK_INTEGRATION_TX_CLK_PARK_LOW_RESET 0x0u

/* Rx termination by rate */
#define UCIEREG_LINK_TERMINATION 0x703cu

/*
 * rx_term_at_rate, RWS, resets to 0xff
 * Rx termination per data rate, bit i for rate code i (1 terminated)
 */
#define UCIEREG_LINK_TERMINATION_RX_TERM_AT_RATE_SHIFT 0
#define UCIEREG_LINK_TERMINATION_RX_TERM_AT_RATE_WIDTH 8
#define UCIEREG_LINK_TERMINATION_RX_TERM_AT_RATE_MASK 0xffu
#define UCIEREG_LINK_TERMINATION_RX_TERM_AT_RATE_RESET 0xffu

/*
 * remote_rx_term_at_rate, RWS, resets to 0xff
 * Remote partner's Rx termination per data rate, bit i for rate code i (1
 * terminated)
 */
#define UCIEREG_LINK_TERMINATION_REMOTE_RX_TERM_AT_RATE_SHIFT 8
#define UCIEREG_LINK_TERMINATION_REMOTE_RX_TERM_AT_RATE_WIDTH 8
#define UCIEREG_LINK_TERMINATION_REMOTE_RX_TERM_AT_RATE_MASK 0xff00u
#define UCIEREG_LINK_TERMINATION_REMOTE_RX_TERM_AT_RATE_RESET 0xffu

/* Who tunes the Link */
#define UCIEREG_TRAIN_MODE 0x7040u

/*
 * train_sw_jobs_en, RWS, resets to 0x0
 * Software tunes in training. Taken over in RESET
 */
#define UCIEREG_TRAIN_MODE_SW_JOBS_EN_SHIFT 0
#define UCIEREG_TRAIN_MODE_SW_JOBS_EN_WIDTH 1
#define UCIEREG_TRAIN_MODE_SW_JOBS_EN_MASK 0x1u
#define UCIEREG_TRAIN_MODE_SW_JOBS_EN_RESET 0x0u

/*
 * train_auto_finish_en, RWS, resets to 0x0
 * Hardware finishes a state once its time left is below the watermark
 */
#define UCIEREG_TRAIN_MODE_AUTO_FINISH_EN_SHIFT 1
#define UCIEREG_TRAIN_MODE_AUTO_FINISH_EN_WIDTH 1
#define UCIEREG_TRAIN_MODE_AUTO_FINISH_EN_MASK 0x2u
#define UCIEREG_TRAIN_MODE_AUTO_FINISH_EN_RESET 0x0u

/*
 * train_irq_en, RWS, resets to 0x0
 * Raise the training interrupt while a result is waiting to be read
 */
#define UCIEREG_TRAIN_MODE_IRQ_EN_SHIFT 2
#define UCIEREG_TRAIN_MODE_IRQ_EN_WIDTH 1
#define UCIEREG_TRAIN_MODE_IRQ_EN_MASK 0x4u
#define UCIEREG_TRAIN_MODE_IRQ_EN_RESET 0x0u

/*
 * train_hw_full_rate, RWS, resets to 0x0
 * Trains to the target speed with nobody tuning, so set the PHY up for every
 * rate up to it first. 0 stays at 4 GT/s. Taken over in RESET
 */
#define UCIEREG_TRAIN_MODE_HW_FULL_RATE_SHIFT 3
#define UCIEREG_TRAIN_MODE_HW_FULL_RATE_WIDTH 1
#define UCIEREG_TRAIN_MODE_HW_FULL_RATE_MASK 0x8u
#define UCIEREG_TRAIN_MODE_HW_FULL_RATE_RESET 0x0u

/*
 * train_ts_override_en, RWS, resets to 0x0
 * Tests take pattern and counts from Training Setup 1 and 2
 */
#define UCIEREG_TRAIN_MODE_TS_OVERRIDE_EN_SHIFT 4
#define UCIEREG_TRAIN_MODE_TS_OVERRIDE_EN_WIDTH 1
#define UCIEREG_TRAIN_MODE_TS_OVERRIDE_EN_MASK 0x10u
#define UCIEREG_TRAIN_MODE_TS_OVERRIDE_EN_RESET 0x0u

/*
 * train_finish_watermark, RWS, resets to 0x0
 * Clocks to keep in hand before the state's timeout
 */
#define UCIEREG_TRAIN_MODE_FINISH_WATERMARK_SHIFT 8
#define UCIEREG_TRAIN_MODE_FINISH_WATERMARK_WIDTH 24
#define UCIEREG_TRAIN_MODE_FINISH_WATERMARK_MASK 0xffffff00u
#define UCIEREG_TRAIN_MODE_FINISH_WATERMARK_RESET 0x0u

/* Runtime recalibration, control */
#define UCIEREG_RECAL_CTRL 0x7044u

/*
 * recal_rx_enable, RW, resets to 0x0
 * Allow software to start our Receiver's runtime recalibration
 */
#define UCIEREG_RECAL_CTRL_RX_ENABLE_SHIFT 0
#define UCIEREG_RECAL_CTRL_RX_ENABLE_WIDTH 1
#define UCIEREG_RECAL_CTRL_RX_ENABLE_MASK 0x1u
#define UCIEREG_RECAL_CTRL_RX_ENABLE_RESET 0x0u

/*
 * recal_rx_start, RW, resets to 0x0
 * Send {Recal Track Pattern init req}, taken only in Active with
 * recal_rx_enable set and recal_rx_busy clear (W1S)
 */
#define UCIEREG_RECAL_CTRL_RX_START_SHIFT 1
#define UCIEREG_RECAL_CTRL_RX_START_WIDTH 1
#define UCIEREG_RECAL_CTRL_RX_START_MASK 0x2u
#define UCIEREG_RECAL_CTRL_RX_START_RESET 0x0u

/*
 * recal_rx_adjust, RW, resets to 0x0
 * Send {Recal Track Tx Adjust req} with recal_rx_adjust_value, taken only while
 * recal_rx_tracking with nothing pending and the remote's TARR (W1S)
 */
#define UCIEREG_RECAL_CTRL_RX_ADJUST_SHIFT 2
#define UCIEREG_RECAL_CTRL_RX_ADJUST_WIDTH 1
#define UCIEREG_RECAL_CTRL_RX_ADJUST_MASK 0x4u
#define UCIEREG_RECAL_CTRL_RX_ADJUST_RESET 0x0u

/*
 * recal_rx_finish, RW, resets to 0x0
 * Send {Recal Track Pattern done req} and end the recalibration (W1S)
 */
#define UCIEREG_RECAL_CTRL_RX_FINISH_SHIFT 3
#define UCIEREG_RECAL_CTRL_RX_FINISH_WIDTH 1
#define UCIEREG_RECAL_CTRL_RX_FINISH_MASK 0x8u
#define UCIEREG_RECAL_CTRL_RX_FINISH_RESET 0x0u

/*
 * recal_rx_adjust_value, RW, resets to 0x0
 * Bits 7 to 0 are a delay in 1/64 UI. Bit 8 is 0 for more clock delay or less
 * data delay, and 1 for the opposite
 */
#define UCIEREG_RECAL_CTRL_RX_ADJUST_VALUE_SHIFT 16
#define UCIEREG_RECAL_CTRL_RX_ADJUST_VALUE_WIDTH 9
#define UCIEREG_RECAL_CTRL_RX_ADJUST_VALUE_MASK 0x1ff0000u
#define UCIEREG_RECAL_CTRL_RX_ADJUST_VALUE_RESET 0x0u

/* Runtime recalibration, status */
#define UCIEREG_RECAL_STATUS 0x7048u

/*
 * recal_rx_busy, RO
 * Recalibration started by software has not ended
 */
#define UCIEREG_RECAL_STATUS_RX_BUSY_SHIFT 0
#define UCIEREG_RECAL_STATUS_RX_BUSY_WIDTH 1
#define UCIEREG_RECAL_STATUS_RX_BUSY_MASK 0x1u

/*
 * recal_rx_tracking, RO
 * Remote answered the init req and sends Track, so our Receiver may calibrate
 */
#define UCIEREG_RECAL_STATUS_RX_TRACKING_SHIFT 1
#define UCIEREG_RECAL_STATUS_RX_TRACKING_WIDTH 1
#define UCIEREG_RECAL_STATUS_RX_TRACKING_MASK 0x2u

/*
 * recal_rx_adjust_pending, RO
 * Adjust req waits for its resp
 */
#define UCIEREG_RECAL_STATUS_RX_ADJUST_PENDING_SHIFT 2
#define UCIEREG_RECAL_STATUS_RX_ADJUST_PENDING_WIDTH 1
#define UCIEREG_RECAL_STATUS_RX_ADJUST_PENDING_MASK 0x4u

/*
 * recal_rx_adjust_status, RO
 * Remote's answer, 1 compensated, 2 not, 3 Stall
 */
#define UCIEREG_RECAL_STATUS_RX_ADJUST_STATUS_SHIFT 3
#define UCIEREG_RECAL_STATUS_RX_ADJUST_STATUS_WIDTH 2
#define UCIEREG_RECAL_STATUS_RX_ADJUST_STATUS_MASK 0x18u

/*
 * recal_rx_timed_out, RO
 * Last adjust req got no resp in time, so the recalibration was finished
 */
#define UCIEREG_RECAL_STATUS_RX_TIMED_OUT_SHIFT 5
#define UCIEREG_RECAL_STATUS_RX_TIMED_OUT_WIDTH 1
#define UCIEREG_RECAL_STATUS_RX_TIMED_OUT_MASK 0x20u

/* Training job */
#define UCIEREG_TRAIN_JOB 0x704cu

/*
 * train_job_test_kind, RW, resets to 0x0
 * 0 is a point test, 1 an eye width sweep
 */
#define UCIEREG_TRAIN_JOB_TEST_KIND_SHIFT 0
#define UCIEREG_TRAIN_JOB_TEST_KIND_WIDTH 1
#define UCIEREG_TRAIN_JOB_TEST_KIND_MASK 0x1u
#define UCIEREG_TRAIN_JOB_TEST_KIND_RESET 0x0u

/*
 * train_job_clock_phase, RW, resets to 0x0
 * 0 center, 1 left, 2 right
 */
#define UCIEREG_TRAIN_JOB_CLOCK_PHASE_SHIFT 1
#define UCIEREG_TRAIN_JOB_CLOCK_PHASE_WIDTH 2
#define UCIEREG_TRAIN_JOB_CLOCK_PHASE_MASK 0x6u
#define UCIEREG_TRAIN_JOB_CLOCK_PHASE_RESET 0x0u

/*
 * train_job_substate, RW, resets to 0x0
 * State this job is for. A job for another one is refused
 */
#define UCIEREG_TRAIN_JOB_SUBSTATE_SHIFT 3
#define UCIEREG_TRAIN_JOB_SUBSTATE_WIDTH 5
#define UCIEREG_TRAIN_JOB_SUBSTATE_MASK 0xf8u
#define UCIEREG_TRAIN_JOB_SUBSTATE_RESET 0x0u

/*
 * train_job_go, RW, resets to 0x0
 * Submit the job above (W1S, clears when hardware takes it)
 */
#define UCIEREG_TRAIN_JOB_GO_SHIFT 31
#define UCIEREG_TRAIN_JOB_GO_WIDTH 1
#define UCIEREG_TRAIN_JOB_GO_MASK 0x80000000u
#define UCIEREG_TRAIN_JOB_GO_RESET 0x0u

/* Training commands */
#define UCIEREG_TRAIN_CTRL 0x7050u

/*
 * train_ctrl_finish, RW, resets to 0x0
 * Leave this sub-state now, or end the remote's sweep if it waits for that, and
 * then the sub-state goes on (W1S)
 */
#define UCIEREG_TRAIN_CTRL_FINISH_SHIFT 0
#define UCIEREG_TRAIN_CTRL_FINISH_WIDTH 1
#define UCIEREG_TRAIN_CTRL_FINISH_MASK 0x1u
#define UCIEREG_TRAIN_CTRL_FINISH_RESET 0x0u

/*
 * train_ctrl_abort, RW, resets to 0x0
 * Drop the job in flight as well, then leave (W1S)
 */
#define UCIEREG_TRAIN_CTRL_ABORT_SHIFT 1
#define UCIEREG_TRAIN_CTRL_ABORT_WIDTH 1
#define UCIEREG_TRAIN_CTRL_ABORT_MASK 0x2u
#define UCIEREG_TRAIN_CTRL_ABORT_RESET 0x0u

/*
 * train_ctrl_fifo_pop, RW, resets to 0x0
 * Discard the result just read (W1S)
 */
#define UCIEREG_TRAIN_CTRL_FIFO_POP_SHIFT 2
#define UCIEREG_TRAIN_CTRL_FIFO_POP_WIDTH 1
#define UCIEREG_TRAIN_CTRL_FIFO_POP_MASK 0x4u
#define UCIEREG_TRAIN_CTRL_FIFO_POP_RESET 0x0u

/*
 * train_ctrl_clear_flags, RW, resets to 0x0
 * Clear the sticky refused and overflow flags (W1S)
 */
#define UCIEREG_TRAIN_CTRL_CLEAR_FLAGS_SHIFT 3
#define UCIEREG_TRAIN_CTRL_CLEAR_FLAGS_WIDTH 1
#define UCIEREG_TRAIN_CTRL_CLEAR_FLAGS_MASK 0x8u
#define UCIEREG_TRAIN_CTRL_CLEAR_FLAGS_RESET 0x0u

/*
 * train_ctrl_repeat, RW, resets to 0x0
 * Run the remote's Rx eye sweep one more step at the phase now set (W1S)
 */
#define UCIEREG_TRAIN_CTRL_REPEAT_SHIFT 4
#define UCIEREG_TRAIN_CTRL_REPEAT_WIDTH 1
#define UCIEREG_TRAIN_CTRL_REPEAT_MASK 0x10u
#define UCIEREG_TRAIN_CTRL_REPEAT_RESET 0x0u

/*
 * train_ctrl_fail, RW, resets to 0x0
 * Give up, so MBINIT or MBTRAIN ends in TRAINERROR (W1S)
 */
#define UCIEREG_TRAIN_CTRL_FAIL_SHIFT 5
#define UCIEREG_TRAIN_CTRL_FAIL_WIDTH 1
#define UCIEREG_TRAIN_CTRL_FAIL_MASK 0x20u
#define UCIEREG_TRAIN_CTRL_FAIL_RESET 0x0u

/*
 * train_ctrl_phase_done, RW, resets to 0x0
 * Clock phase train_sts_phase asks for is set (W1S)
 */
#define UCIEREG_TRAIN_CTRL_PHASE_DONE_SHIFT 6
#define UCIEREG_TRAIN_CTRL_PHASE_DONE_WIDTH 1
#define UCIEREG_TRAIN_CTRL_PHASE_DONE_MASK 0x40u
#define UCIEREG_TRAIN_CTRL_PHASE_DONE_RESET 0x0u

/* Training status */
#define UCIEREG_TRAIN_STS 0x7054u

/*
 * train_sts_job_busy, RO
 * Operation is in flight
 */
#define UCIEREG_TRAIN_STS_JOB_BUSY_SHIFT 0
#define UCIEREG_TRAIN_STS_JOB_BUSY_WIDTH 1
#define UCIEREG_TRAIN_STS_JOB_BUSY_MASK 0x1u

/*
 * train_sts_waiting_for_job, RO
 * Hardware is idle in a sub-state with an operation and it is software's turn
 */
#define UCIEREG_TRAIN_STS_WAITING_FOR_JOB_SHIFT 1
#define UCIEREG_TRAIN_STS_WAITING_FOR_JOB_WIDTH 1
#define UCIEREG_TRAIN_STS_WAITING_FOR_JOB_MASK 0x2u

/*
 * train_sts_refused, RO
 * Job or command was refused since this was last cleared
 */
#define UCIEREG_TRAIN_STS_REFUSED_SHIFT 3
#define UCIEREG_TRAIN_STS_REFUSED_WIDTH 1
#define UCIEREG_TRAIN_STS_REFUSED_MASK 0x8u

/*
 * train_sts_overflow, RO
 * Result from the remote was lost, as the queue was full
 */
#define UCIEREG_TRAIN_STS_OVERFLOW_SHIFT 4
#define UCIEREG_TRAIN_STS_OVERFLOW_WIDTH 1
#define UCIEREG_TRAIN_STS_OVERFLOW_MASK 0x10u

/*
 * train_sts_fifo_level, RO
 * Results waiting to be read
 */
#define UCIEREG_TRAIN_STS_FIFO_LEVEL_SHIFT 6
#define UCIEREG_TRAIN_STS_FIFO_LEVEL_WIDTH 4
#define UCIEREG_TRAIN_STS_FIFO_LEVEL_MASK 0x3c0u

/*
 * train_sts_substate, RO
 * Training state now
 */
#define UCIEREG_TRAIN_STS_SUBSTATE_SHIFT 10
#define UCIEREG_TRAIN_STS_SUBSTATE_WIDTH 5
#define UCIEREG_TRAIN_STS_SUBSTATE_MASK 0x7c00u

/*
 * train_sts_sw_active, RO
 * Software tunes this link, as train_sw_jobs_en read in RESET
 */
#define UCIEREG_TRAIN_STS_SW_ACTIVE_SHIFT 15
#define UCIEREG_TRAIN_STS_SW_ACTIVE_WIDTH 1
#define UCIEREG_TRAIN_STS_SW_ACTIVE_MASK 0x8000u

/*
 * train_sts_tx_hold, RO
 * Test on our Transmitter runs, so no Tx timing parameter may move
 */
#define UCIEREG_TRAIN_STS_TX_HOLD_SHIFT 16
#define UCIEREG_TRAIN_STS_TX_HOLD_WIDTH 1
#define UCIEREG_TRAIN_STS_TX_HOLD_MASK 0x10000u

/*
 * train_sts_rx_hold, RO
 * Test on our Receiver runs, so no Rx timing parameter may move
 */
#define UCIEREG_TRAIN_STS_RX_HOLD_SHIFT 17
#define UCIEREG_TRAIN_STS_RX_HOLD_WIDTH 1
#define UCIEREG_TRAIN_STS_RX_HOLD_MASK 0x20000u

/*
 * train_sts_phase_req, RO
 * Remote's Rx point test waits for the clock phase in train_sts_phase
 */
#define UCIEREG_TRAIN_STS_PHASE_REQ_SHIFT 18
#define UCIEREG_TRAIN_STS_PHASE_REQ_WIDTH 1
#define UCIEREG_TRAIN_STS_PHASE_REQ_MASK 0x40000u

/*
 * train_sts_phase, RO
 * Clock phase asked for, 0 Center, 1 Left edge, 2 Right edge
 */
#define UCIEREG_TRAIN_STS_PHASE_SHIFT 19
#define UCIEREG_TRAIN_STS_PHASE_WIDTH 2
#define UCIEREG_TRAIN_STS_PHASE_MASK 0x180000u

/*
 * train_sts_sweep_waiting, RO
 * Remote's Rx eye sweep waits for train_ctrl_finish or train_ctrl_repeat
 */
#define UCIEREG_TRAIN_STS_SWEEP_WAITING_SHIFT 21
#define UCIEREG_TRAIN_STS_SWEEP_WAITING_WIDTH 1
#define UCIEREG_TRAIN_STS_SWEEP_WAITING_MASK 0x200000u

/* Time left in the training state */
#define UCIEREG_TRAIN_RESIDENCY 0x7058u

/*
 * train_residency_left, RO
 * Clocks left until the state's timeout
 */
#define UCIEREG_TRAIN_RESIDENCY_LEFT_SHIFT 0
#define UCIEREG_TRAIN_RESIDENCY_LEFT_WIDTH 24
#define UCIEREG_TRAIN_RESIDENCY_LEFT_MASK 0xffffffu

/* Training result */
#define UCIEREG_TRAIN_RESULT_LO 0x7060u

/*
 * train_result_pass_vec, RO
 * One bit for each Lane, then Valid, Track and the two clocks. Track and the
 * clocks are 1 in every entry
 */
#define UCIEREG_TRAIN_RESULT_LO_PASS_VEC_SHIFT 0
#define UCIEREG_TRAIN_RESULT_LO_PASS_VEC_WIDTH 20
#define UCIEREG_TRAIN_RESULT_LO_PASS_VEC_MASK 0xfffffu

/*
 * train_result_seq_lo, RO
 * Sequence number, repeated in the high half as the seqlock
 */
#define UCIEREG_TRAIN_RESULT_LO_SEQ_LO_SHIFT 28
#define UCIEREG_TRAIN_RESULT_LO_SEQ_LO_WIDTH 4
#define UCIEREG_TRAIN_RESULT_LO_SEQ_LO_MASK 0xf0000000u

/* Training result */
#define UCIEREG_TRAIN_RESULT_HI 0x7064u

/*
 * train_result_aggregate_pass, RO
 * Valid and the data Lanes in use passed, each or all together as the test
 * compared them
 */
#define UCIEREG_TRAIN_RESULT_HI_AGGREGATE_PASS_SHIFT 13
#define UCIEREG_TRAIN_RESULT_HI_AGGREGATE_PASS_WIDTH 1
#define UCIEREG_TRAIN_RESULT_HI_AGGREGATE_PASS_MASK 0x2000u

/*
 * train_result_is_remote, RO
 * Partner measured this about our transmitter
 */
#define UCIEREG_TRAIN_RESULT_HI_IS_REMOTE_SHIFT 14
#define UCIEREG_TRAIN_RESULT_HI_IS_REMOTE_WIDTH 1
#define UCIEREG_TRAIN_RESULT_HI_IS_REMOTE_MASK 0x4000u

/*
 * train_result_valid, RO
 * There is an entry to read at all
 */
#define UCIEREG_TRAIN_RESULT_HI_VALID_SHIFT 16
#define UCIEREG_TRAIN_RESULT_HI_VALID_WIDTH 1
#define UCIEREG_TRAIN_RESULT_HI_VALID_MASK 0x10000u

/*
 * train_result_seq_hi, RO
 * Sequence number, repeated from the low half as the seqlock
 */
#define UCIEREG_TRAIN_RESULT_HI_SEQ_HI_SHIFT 28
#define UCIEREG_TRAIN_RESULT_HI_SEQ_HI_WIDTH 4
#define UCIEREG_TRAIN_RESULT_HI_SEQ_HI_MASK 0xf0000000u

/* Edges of our Transmitter */
#define UCIEREG_TRAIN_EDGES 0x7068u

/*
 * train_edges_left, RWS, resets to 0x0
 * Left edge of our Transmitter's eye, sent after the remote's Rx eye sweep
 */
#define UCIEREG_TRAIN_EDGES_LEFT_SHIFT 0
#define UCIEREG_TRAIN_EDGES_LEFT_WIDTH 8
#define UCIEREG_TRAIN_EDGES_LEFT_MASK 0xffu
#define UCIEREG_TRAIN_EDGES_LEFT_RESET 0x0u

/*
 * train_edges_right, RWS, resets to 0x0
 * Right edge of our Transmitter's eye
 */
#define UCIEREG_TRAIN_EDGES_RIGHT_SHIFT 8
#define UCIEREG_TRAIN_EDGES_RIGHT_WIDTH 8
#define UCIEREG_TRAIN_EDGES_RIGHT_MASK 0xff00u
#define UCIEREG_TRAIN_EDGES_RIGHT_RESET 0x0u

/* Training state timeout */
#define UCIEREG_TRAIN_TIMING 0x706cu

/*
 * train_timeout_cycles, RWS, resets to 0x61a800
 * Residency timeout of each training state in control clock cycles, 0 for none
 */
#define UCIEREG_TRAIN_TIMING_TIMEOUT_CYCLES_SHIFT 8
#define UCIEREG_TRAIN_TIMING_TIMEOUT_CYCLES_WIDTH 24
#define UCIEREG_TRAIN_TIMING_TIMEOUT_CYCLES_MASK 0xffffff00u
#define UCIEREG_TRAIN_TIMING_TIMEOUT_CYCLES_RESET 0x61a800u

/* Calibration, control */
#define UCIEREG_CAL_CTRL 0x7070u

/*
 * cal_sw_done, RW, resets to 0x0
 * Complete the pending calibration (W1S)
 */
#define UCIEREG_CAL_CTRL_SW_DONE_SHIFT 0
#define UCIEREG_CAL_CTRL_SW_DONE_WIDTH 1
#define UCIEREG_CAL_CTRL_SW_DONE_MASK 0x1u
#define UCIEREG_CAL_CTRL_SW_DONE_RESET 0x0u

/* Calibration, status */
#define UCIEREG_CAL_STATUS 0x7074u

/*
 * cal_pending, RO
 * Calibration has been asked for and is waiting to be answered
 */
#define UCIEREG_CAL_STATUS_PENDING_SHIFT 0
#define UCIEREG_CAL_STATUS_PENDING_WIDTH 1
#define UCIEREG_CAL_STATUS_PENDING_MASK 0x1u

/* What the remote advertised */
#define UCIEREG_PARAM_STATUS 0x7078u

/*
 * param_partner_tx_vswing, RO
 * Tx voltage swing that the remote advertised
 */
#define UCIEREG_PARAM_STATUS_PARTNER_TX_VSWING_SHIFT 0
#define UCIEREG_PARAM_STATUS_PARTNER_TX_VSWING_WIDTH 5
#define UCIEREG_PARAM_STATUS_PARTNER_TX_VSWING_MASK 0x1fu

/*
 * param_valid, RO
 * MBINIT.PARAM has completed, so the field above describes something
 */
#define UCIEREG_PARAM_STATUS_VALID_SHIFT 7
#define UCIEREG_PARAM_STATUS_VALID_WIDTH 1
#define UCIEREG_PARAM_STATUS_VALID_MASK 0x80u

/* Edges that the remote measured */
#define UCIEREG_PARTNER_EYE 0x707cu

/*
 * partner_eye_left, RO
 * Left edge the remote measured, in its own phase steps
 */
#define UCIEREG_PARTNER_EYE_LEFT_SHIFT 0
#define UCIEREG_PARTNER_EYE_LEFT_WIDTH 8
#define UCIEREG_PARTNER_EYE_LEFT_MASK 0xffu

/*
 * partner_eye_right, RO
 * Right edge the remote measured, in its own phase steps
 */
#define UCIEREG_PARTNER_EYE_RIGHT_SHIFT 8
#define UCIEREG_PARTNER_EYE_RIGHT_WIDTH 8
#define UCIEREG_PARTNER_EYE_RIGHT_MASK 0xff00u

/*
 * partner_eye_valid, RO
 * Sweep has reported since the last teardown, so the edges above describe
 * something
 */
#define UCIEREG_PARTNER_EYE_VALID_SHIFT 16
#define UCIEREG_PARTNER_EYE_VALID_WIDTH 1
#define UCIEREG_PARTNER_EYE_VALID_MASK 0x10000u

/* Handshake timeout */
#define UCIEREG_HANDSHAKE_TIMING 0x7080u

/*
 * handshake_timeout_cycles, RWS, resets to 0x61a800
 * Timeout of each sideband and RDI handshake in control clock cycles, 0 for
 * none
 */
#define UCIEREG_HANDSHAKE_TIMING_TIMEOUT_CYCLES_SHIFT 0
#define UCIEREG_HANDSHAKE_TIMING_TIMEOUT_CYCLES_WIDTH 24
#define UCIEREG_HANDSHAKE_TIMING_TIMEOUT_CYCLES_MASK 0xffffffu
#define UCIEREG_HANDSHAKE_TIMING_TIMEOUT_CYCLES_RESET 0x61a800u

/* Stay in RESET */
#define UCIEREG_RESET_TIMING 0x7084u

/*
 * reset_min_cycles, RWS, resets to 0x30d400
 * Shortest stay in RESET in control clock cycles
 */
#define UCIEREG_RESET_TIMING_MIN_CYCLES_SHIFT 0
#define UCIEREG_RESET_TIMING_MIN_CYCLES_WIDTH 24
#define UCIEREG_RESET_TIMING_MIN_CYCLES_MASK 0xffffffu
#define UCIEREG_RESET_TIMING_MIN_CYCLES_RESET 0x30d400u

/* Stay in LinkError */
#define UCIEREG_LINK_ERROR_TIMING 0x7088u

/*
 * link_error_min_cycles, RWS, resets to 0xc35000
 * LINKERROR_TIMING Shortest stay of RDI in LinkError in control clock cycles.
 * Keep it above the 8 ms that both dies may need to go down.
 */
#define UCIEREG_LINK_ERROR_TIMING_MIN_CYCLES_SHIFT 0
#define UCIEREG_LINK_ERROR_TIMING_MIN_CYCLES_WIDTH 24
#define UCIEREG_LINK_ERROR_TIMING_MIN_CYCLES_MASK 0xffffffu
#define UCIEREG_LINK_ERROR_TIMING_MIN_CYCLES_RESET 0xc35000u

/* Adapter timeout */
#define UCIEREG_ADAPTER_TIMING 0x708cu

/*
 * adapter_timeout_cycles, RWS, resets to 0x61a800
 * Timeout of the parameter exchange, each Adapter handshake and each remote
 * register access in control clock cycles, 0 for none
 */
#define UCIEREG_ADAPTER_TIMING_TIMEOUT_CYCLES_SHIFT 0
#define UCIEREG_ADAPTER_TIMING_TIMEOUT_CYCLES_WIDTH 24
#define UCIEREG_ADAPTER_TIMING_TIMEOUT_CYCLES_MASK 0xffffffu
#define UCIEREG_ADAPTER_TIMING_TIMEOUT_CYCLES_RESET 0x61a800u

/* Sideband faults */
#define UCIEREG_SIDEBAND_FAULTS 0x7090u

/*
 * sb_fault_route_adapter, RO
 * Adapter sent a packet with a sender or destination that the spec doesn't
 * define
 */
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_ADAPTER_SHIFT 0
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_ADAPTER_WIDTH 1
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_ADAPTER_MASK 0x1u

/*
 * sb_fault_route_phy, RO
 * PHY sent a packet with a sender or destination that the spec doesn't define
 */
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_PHY_SHIFT 1
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_PHY_WIDTH 1
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_PHY_MASK 0x2u

/*
 * sb_fault_route_remote, RO
 * Remote sent a packet with a sender or destination that the spec doesn't
 * define
 */
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_REMOTE_SHIFT 2
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_REMOTE_WIDTH 1
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_ROUTE_REMOTE_MASK 0x4u

/*
 * sb_fault_unhandled, RO
 * Remote sent the PHY a message that it had no use for
 */
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_UNHANDLED_SHIFT 3
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_UNHANDLED_WIDTH 1
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_UNHANDLED_MASK 0x8u

/*
 * sb_fault_rx_queue_full, RO
 * Received packet found its queue full, and it or a later one may be lost
 */
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_RX_QUEUE_FULL_SHIFT 4
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_RX_QUEUE_FULL_WIDTH 1
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_RX_QUEUE_FULL_MASK 0x10u

/*
 * sb_fault_parity, RO
 * Received packet had a parity error
 */
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_PARITY_SHIFT 5
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_PARITY_WIDTH 1
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_PARITY_MASK 0x20u

/*
 * sb_fault_rx_packet_lost, RO
 * Received packet stopped before its end
 */
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_RX_PACKET_LOST_SHIFT 6
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_RX_PACKET_LOST_WIDTH 1
#define UCIEREG_SIDEBAND_FAULTS_SB_FAULT_RX_PACKET_LOST_MASK 0x40u

/* What this part can do */
#define UCIEREG_PART_CAPABILITY 0x7098u

/*
 * part_terminated_link, RWS, this die only, resets to 0x1
 * Terminated Link, as PHY Capability shows it
 */
#define UCIEREG_PART_CAPABILITY_TERMINATED_LINK_SHIFT 3
#define UCIEREG_PART_CAPABILITY_TERMINATED_LINK_WIDTH 1
#define UCIEREG_PART_CAPABILITY_TERMINATED_LINK_MASK 0x8u
#define UCIEREG_PART_CAPABILITY_TERMINATED_LINK_RESET 0x1u

/*
 * part_txeq_support, RWS, this die only, resets to 0x1
 * TXEQ supported
 */
#define UCIEREG_PART_CAPABILITY_TXEQ_SUPPORT_SHIFT 4
#define UCIEREG_PART_CAPABILITY_TXEQ_SUPPORT_WIDTH 1
#define UCIEREG_PART_CAPABILITY_TXEQ_SUPPORT_MASK 0x10u
#define UCIEREG_PART_CAPABILITY_TXEQ_SUPPORT_RESET 0x1u

/*
 * part_tx_vswing, RWS, this die only, resets to 0x1
 * Supported Tx Vswing encoding
 */
#define UCIEREG_PART_CAPABILITY_TX_VSWING_SHIFT 5
#define UCIEREG_PART_CAPABILITY_TX_VSWING_WIDTH 5
#define UCIEREG_PART_CAPABILITY_TX_VSWING_MASK 0x3e0u
#define UCIEREG_PART_CAPABILITY_TX_VSWING_RESET 0x1u

/*
 * part_rx_clock_mode, RWS, this die only, resets to 0x2
 * Rx Clock Mode support <=32 GT/s
 */
#define UCIEREG_PART_CAPABILITY_RX_CLOCK_MODE_SHIFT 11
#define UCIEREG_PART_CAPABILITY_RX_CLOCK_MODE_WIDTH 2
#define UCIEREG_PART_CAPABILITY_RX_CLOCK_MODE_MASK 0x1800u
#define UCIEREG_PART_CAPABILITY_RX_CLOCK_MODE_RESET 0x2u

/*
 * part_rx_clock_phase, RWS, this die only, resets to 0x0
 * Rx Clock Phase support <=32 GT/s
 */
#define UCIEREG_PART_CAPABILITY_RX_CLOCK_PHASE_SHIFT 13
#define UCIEREG_PART_CAPABILITY_RX_CLOCK_PHASE_WIDTH 2
#define UCIEREG_PART_CAPABILITY_RX_CLOCK_PHASE_MASK 0x6000u
#define UCIEREG_PART_CAPABILITY_RX_CLOCK_PHASE_RESET 0x0u

/*
 * part_tarr_support, RWS, this die only, resets to 0x0
 * TARR support
 */
#define UCIEREG_PART_CAPABILITY_TARR_SUPPORT_SHIFT 17
#define UCIEREG_PART_CAPABILITY_TARR_SUPPORT_WIDTH 1
#define UCIEREG_PART_CAPABILITY_TARR_SUPPORT_MASK 0x20000u
#define UCIEREG_PART_CAPABILITY_TARR_SUPPORT_RESET 0x0u

/* What our PHY can hold */
#define UCIEREG_PHY_WORDS 0x70a0u

/*
 * tx_words_in_phy, RWS, this die only, resets to 0x5
 * Edges our PHY needs at most to send a word it took. Our Lanes stay on for as
 * long after a pattern
 */
#define UCIEREG_PHY_WORDS_TX_WORDS_IN_PHY_SHIFT 0
#define UCIEREG_PHY_WORDS_TX_WORDS_IN_PHY_WIDTH 4
#define UCIEREG_PHY_WORDS_TX_WORDS_IN_PHY_MASK 0xfu
#define UCIEREG_PHY_WORDS_TX_WORDS_IN_PHY_RESET 0x5u

/*
 * rx_words_in_phy, RWS, this die only, resets to 0x6
 * Words our PHY can still hold once the remote's clock has stopped. A test may
 * miss as many at its end and still pass
 */
#define UCIEREG_PHY_WORDS_RX_WORDS_IN_PHY_SHIFT 8
#define UCIEREG_PHY_WORDS_RX_WORDS_IN_PHY_WIDTH 4
#define UCIEREG_PHY_WORDS_RX_WORDS_IN_PHY_MASK 0xf00u
#define UCIEREG_PHY_WORDS_RX_WORDS_IN_PHY_RESET 0x6u

/* Whose the vendor register blocks are */
#define UCIEREG_VENDOR_ID 0x70b0u

/*
 * chip_vendor_id, RWS, this die only, resets to 0xd2de
 * ID in the headers of the vendor register blocks
 */
#define UCIEREG_VENDOR_ID_CHIP_VENDOR_ID_SHIFT 0
#define UCIEREG_VENDOR_ID_CHIP_VENDOR_ID_WIDTH 16
#define UCIEREG_VENDOR_ID_CHIP_VENDOR_ID_MASK 0xffffu
#define UCIEREG_VENDOR_ID_CHIP_VENDOR_ID_RESET 0xd2deu

/* Header of the Adapter vendor block */
#define UCIEREG_D2D_VENDOR_HEADER 0x8000u

/*
 * vendor_id, RO, resets to 0xd2de
 * Vendor ID (implementation-specific block)
 */
#define UCIEREG_D2D_VENDOR_HEADER_VENDOR_ID_SHIFT 0
#define UCIEREG_D2D_VENDOR_HEADER_VENDOR_ID_WIDTH 16
#define UCIEREG_D2D_VENDOR_HEADER_VENDOR_ID_MASK 0xffffu
#define UCIEREG_D2D_VENDOR_HEADER_VENDOR_ID_RESET 0xd2deu

/*
 * vendor_id_reg_block, RO, resets to 0x2
 * Vendor ID Register Block D2D
 */
#define UCIEREG_D2D_VENDOR_HEADER_VENDOR_ID_REG_BLOCK_SHIFT 16
#define UCIEREG_D2D_VENDOR_HEADER_VENDOR_ID_REG_BLOCK_WIDTH 16
#define UCIEREG_D2D_VENDOR_HEADER_VENDOR_ID_REG_BLOCK_MASK 0xffff0000u
#define UCIEREG_D2D_VENDOR_HEADER_VENDOR_ID_REG_BLOCK_RESET 0x2u

/* Version of the Adapter vendor block */
#define UCIEREG_D2D_VENDOR_VERSION 0x8004u

/*
 * vendor_reg_block_version, RO, resets to 0x0
 * Vendor Register Block Version
 */
#define UCIEREG_D2D_VENDOR_VERSION_VENDOR_REG_BLOCK_VERSION_SHIFT 0
#define UCIEREG_D2D_VENDOR_VERSION_VENDOR_REG_BLOCK_VERSION_WIDTH 4
#define UCIEREG_D2D_VENDOR_VERSION_VENDOR_REG_BLOCK_VERSION_MASK 0xfu
#define UCIEREG_D2D_VENDOR_VERSION_VENDOR_REG_BLOCK_VERSION_RESET 0x0u

/* Length of the Adapter vendor block */
#define UCIEREG_D2D_VENDOR_LENGTH 0x8008u

/*
 * vendor_reg_block_length, RO, resets to 0x1000
 * Vendor Register Block Length
 */
#define UCIEREG_D2D_VENDOR_LENGTH_VENDOR_REG_BLOCK_LENGTH_SHIFT 0
#define UCIEREG_D2D_VENDOR_LENGTH_VENDOR_REG_BLOCK_LENGTH_WIDTH 32
#define UCIEREG_D2D_VENDOR_LENGTH_VENDOR_REG_BLOCK_LENGTH_MASK 0xffffffffu
#define UCIEREG_D2D_VENDOR_LENGTH_VENDOR_REG_BLOCK_LENGTH_RESET 0x1000u

/* Requests of the Protocol Layer */
#define UCIEREG_PROTO_CTRL 0x8010u

/*
 * proto_link_reset, RW, resets to 0x0
 * Protocol Layer LinkReset request, held while set
 */
#define UCIEREG_PROTO_CTRL_LINK_RESET_SHIFT 0
#define UCIEREG_PROTO_CTRL_LINK_RESET_WIDTH 1
#define UCIEREG_PROTO_CTRL_LINK_RESET_MASK 0x1u
#define UCIEREG_PROTO_CTRL_LINK_RESET_RESET 0x0u

/*
 * proto_disable, RW, resets to 0x0
 * Protocol Layer Disable request, held while set
 */
#define UCIEREG_PROTO_CTRL_DISABLE_SHIFT 1
#define UCIEREG_PROTO_CTRL_DISABLE_WIDTH 1
#define UCIEREG_PROTO_CTRL_DISABLE_MASK 0x2u
#define UCIEREG_PROTO_CTRL_DISABLE_RESET 0x0u

/*
 * proto_link_error, RW, resets to 0x0
 * Protocol Layer lp_linkerror, held while set
 */
#define UCIEREG_PROTO_CTRL_LINK_ERROR_SHIFT 2
#define UCIEREG_PROTO_CTRL_LINK_ERROR_WIDTH 1
#define UCIEREG_PROTO_CTRL_LINK_ERROR_MASK 0x4u
#define UCIEREG_PROTO_CTRL_LINK_ERROR_RESET 0x0u

/* Words lost to pl_error */
#define UCIEREG_PL_ERROR_STATUS 0x8014u

/*
 * pl_error_received, RW1C, resets to 0x0
 * Protocol Layer pl_error received
 */
#define UCIEREG_PL_ERROR_STATUS_RECEIVED_SHIFT 0
#define UCIEREG_PL_ERROR_STATUS_RECEIVED_WIDTH 1
#define UCIEREG_PL_ERROR_STATUS_RECEIVED_MASK 0x1u
#define UCIEREG_PL_ERROR_STATUS_RECEIVED_RESET 0x0u

/* Mask of its interrupt */
#define UCIEREG_PL_ERROR_MASK 0x8018u

/*
 * pl_error_received_mask, RWS, resets to 0x1
 * Protocol Layer pl_error received Mask
 */
#define UCIEREG_PL_ERROR_MASK_RECEIVED_MASK_SHIFT 0
#define UCIEREG_PL_ERROR_MASK_RECEIVED_MASK_WIDTH 1
#define UCIEREG_PL_ERROR_MASK_RECEIVED_MASK_MASK 0x1u
#define UCIEREG_PL_ERROR_MASK_RECEIVED_MASK_RESET 0x1u

/* build. Links are a number of Lanes, words a number of UI */
#define UCIEREG_BUILD_LANES 0x10u
#define UCIEREG_BUILD_WORD_UI 0x20u
#define UCIEREG_BUILD_INTERRUPTS 0x1u
#define UCIEREG_BUILD_CLOCKS_PER_US 0x320u

/* Interrupt lines, in the order of the device tree */
#define UCIEREG_IRQ_LINK_EVENT 0x0u
#define UCIEREG_IRQ_LINK_ERROR 0x1u
#define UCIEREG_IRQ_TRAINING 0x2u
#define UCIEREG_IRQ_PL_ERROR 0x3u

/* Link Speeds, in GT/s */
#define UCIEREG_SPEED_4 0x0u
#define UCIEREG_SPEED_8 0x1u
#define UCIEREG_SPEED_12 0x2u
#define UCIEREG_SPEED_16 0x3u
#define UCIEREG_SPEED_24 0x4u
#define UCIEREG_SPEED_32 0x5u
#define UCIEREG_SPEED_48 0x6u
#define UCIEREG_SPEED_64 0x7u

/* Link Widths, in Link Control and Link Status */
#define UCIEREG_WIDTH_X4 0x0u
#define UCIEREG_WIDTH_X8 0x1u
#define UCIEREG_WIDTH_X16 0x2u
#define UCIEREG_WIDTH_X32 0x3u
#define UCIEREG_WIDTH_X64 0x4u
#define UCIEREG_WIDTH_X128 0x5u
#define UCIEREG_WIDTH_X256 0x6u

/* Max Link Width in Link Capability, which has other codes */
#define UCIEREG_MAX_WIDTH_X8 0x7u
#define UCIEREG_MAX_WIDTH_X16 0x0u
#define UCIEREG_MAX_WIDTH_X32 0x1u
#define UCIEREG_MAX_WIDTH_X64 0x2u
#define UCIEREG_MAX_WIDTH_X128 0x3u
#define UCIEREG_MAX_WIDTH_X256 0x4u

/* Uncorrectable errors, in status, mask and severity */
#define UCIEREG_UNCORR_ADAPTER_TIMEOUT 0x1u
#define UCIEREG_UNCORR_RX_OVERFLOW 0x2u
#define UCIEREG_UNCORR_INTERNAL 0x4u
#define UCIEREG_UNCORR_REMOTE_FATAL 0x8u
#define UCIEREG_UNCORR_REMOTE_NONFATAL 0x10u
#define UCIEREG_UNCORR_PARAM_EXCHANGE 0x20u

/* Correctable errors, in status and mask */
#define UCIEREG_CORR_CRC 0x1u
#define UCIEREG_CORR_RETRAIN 0x2u
#define UCIEREG_CORR_INTERNAL 0x4u
#define UCIEREG_CORR_REMOTE 0x8u
#define UCIEREG_CORR_PARITY 0x10u

/* Flags of Error Log 1 */
#define UCIEREG_ERR_LOG1_STATE_TIMEOUT 0x1u
#define UCIEREG_ERR_LOG1_SIDEBAND_TIMEOUT 0x2u
#define UCIEREG_ERR_LOG1_REMOTE_LINKERROR 0x4u
#define UCIEREG_ERR_LOG1_INTERNAL 0x8u

/* Training states, in Error Log 0 and 1 and in the training job */
#define UCIEREG_STATE_RESET 0x0u
#define UCIEREG_STATE_SBINIT 0x1u
#define UCIEREG_STATE_MBINIT_PARAM 0x2u
#define UCIEREG_STATE_MBINIT_CAL 0x3u
#define UCIEREG_STATE_MBINIT_REPAIRCLK 0x4u
#define UCIEREG_STATE_MBINIT_REPAIRVAL 0x5u
#define UCIEREG_STATE_MBINIT_REVERSALMB 0x6u
#define UCIEREG_STATE_MBINIT_REPAIRMB 0x7u
#define UCIEREG_STATE_MBTRAIN_VALVREF 0x8u
#define UCIEREG_STATE_MBTRAIN_DATAVREF 0x9u
#define UCIEREG_STATE_MBTRAIN_SPEEDIDLE 0xau
#define UCIEREG_STATE_MBTRAIN_TXSELFCAL 0xbu
#define UCIEREG_STATE_MBTRAIN_RXCLKCAL 0xcu
#define UCIEREG_STATE_MBTRAIN_VALTRAINCENTER 0xdu
#define UCIEREG_STATE_MBTRAIN_VALTRAINVREF 0xeu
#define UCIEREG_STATE_MBTRAIN_DATATRAINCENTER1 0xfu
#define UCIEREG_STATE_MBTRAIN_DATATRAINVREF 0x10u
#define UCIEREG_STATE_MBTRAIN_RXDESKEW 0x11u
#define UCIEREG_STATE_MBTRAIN_DATATRAINCENTER2 0x12u
#define UCIEREG_STATE_MBTRAIN_LINKSPEED 0x13u
#define UCIEREG_STATE_MBTRAIN_REPAIR 0x14u
#define UCIEREG_STATE_PHYRETRAIN 0x15u
#define UCIEREG_STATE_LINKINIT 0x16u
#define UCIEREG_STATE_ACTIVE 0x17u
#define UCIEREG_STATE_TRAINERROR 0x18u
#define UCIEREG_STATE_L1_L2 0x19u

/* Times of the spec, in clocks */
#define UCIEREG_TIME_TIMEOUT 0x61a800u
#define UCIEREG_TIME_RESET 0x30d400u
#define UCIEREG_TIME_LINKERROR 0xc35000u

/* What a part can do with the forwarded clock */
#define UCIEREG_CLOCK_STROBE 0x0u
#define UCIEREG_CLOCK_FREE_ONLY 0x2u
#define UCIEREG_CLOCK_DIFFERENTIAL 0x0u
#define UCIEREG_CLOCK_QUADRATURE 0x1u

/* Where training pauses */
#define UCIEREG_PAUSE_NONE 0x0u
#define UCIEREG_PAUSE_MBINIT 0x1u
#define UCIEREG_PAUSE_MBTRAIN 0x2u

/* Opcodes of the mailbox */
#define UCIEREG_MAILBOX_MEM_READ32 0x0u
#define UCIEREG_MAILBOX_MEM_WRITE32 0x1u
#define UCIEREG_MAILBOX_CFG_READ32 0x4u
#define UCIEREG_MAILBOX_CFG_WRITE32 0x5u
#define UCIEREG_MAILBOX_MEM_READ64 0x8u
#define UCIEREG_MAILBOX_MEM_WRITE64 0x9u
#define UCIEREG_MAILBOX_CFG_READ64 0xcu
#define UCIEREG_MAILBOX_CFG_WRITE64 0xdu

/* Address of the mailbox is the locator over the offset */
#define UCIEREG_MAILBOX_LOCATOR_SHIFT 0x14u
#define UCIEREG_MAILBOX_LOCATOR_LAST 0x3u
#define UCIEREG_MAILBOX_LOCATOR_PROTOCOL 0xfu
#define UCIEREG_MAILBOX_CFG_SIZE 0x1000u
#define UCIEREG_MAILBOX_MEM_SIZE 0x100000u
#define UCIEREG_MAILBOX_BE_32 0xfu
#define UCIEREG_MAILBOX_BE_64 0xffu

/* Number of Register Locators in the Capability Descriptor */
#define UCIEREG_LOCATORS_1 0x7u
#define UCIEREG_LOCATORS_2 0x0u
#define UCIEREG_LOCATORS_3 0x1u
#define UCIEREG_LOCATORS_4 0x2u

/* How a mailbox access ended */
#define UCIEREG_MAILBOX_STATUS_ABORT 0x0u
#define UCIEREG_MAILBOX_STATUS_UNSUPPORTED 0x1u
#define UCIEREG_MAILBOX_STATUS_SUCCESS 0x3u

/* Data Patterns of Training Setup 1 */
#define UCIEREG_PATTERN_LFSR 0x0u
#define UCIEREG_PATTERN_LANE_ID 0x1u

/* Tests and clock phases of a training job */
#define UCIEREG_TEST_POINT 0x0u
#define UCIEREG_TEST_SWEEP 0x1u
#define UCIEREG_PHASE_CENTER 0x0u
#define UCIEREG_PHASE_LEFT 0x1u
#define UCIEREG_PHASE_RIGHT 0x2u

/* Lanes in the pass bits of a training result */
#define UCIEREG_PASS_DATA 0xffffu
#define UCIEREG_PASS_VALID 0x10000u
#define UCIEREG_PASS_TRACK 0x20000u
#define UCIEREG_PASS_CLK_P 0x40000u
#define UCIEREG_PASS_CLK_N 0x80000u

/* Answers to a Transmitter adjustment */
#define UCIEREG_ADJUST_COMPENSATED 0x1u
#define UCIEREG_ADJUST_NOT_COMPENSATED 0x2u
#define UCIEREG_ADJUST_STALL 0x3u

#endif

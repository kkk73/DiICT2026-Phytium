`default_nettype none

// The default (non-generated-IP) branch is intentionally a compile-only
// boundary.  Its undriven DDR pins and unused AXI inputs are expected until
// DIICT_DDR_MIG is enabled by a board-specific Vivado build.
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNDRIVEN */

// FPGA-only DDR3/MIG boundary for crossbar slave 6.
//
// The project AXI subset has no ID, WSTRB, LOCK, CACHE, PROT or QOS.  This
// wrapper expands it to the MIG AXI4 interface after calibration is complete:
// ID is fixed to zero, attributes are conservative constants, and WSTRB is
// derived from AWSIZE/AWADDR.  Requests are blocked while MIG is calibrating.
// The generated 7-series MIG instance is opt-in.  The generated port list is
// checked by `make ddr-ip`: this configuration has no ddr3_cs_n and uses
// `aresetn`, bid/rid and the app_* maintenance ports.  Its AXI side is in the
// generated ui_clk domain; the generated AXI clock converter below provides
// the ACLK/ui_clk CDC.
module DdrController #(
    parameter logic [31:0] BaseAddr = 32'h6000_0000,
    parameter int unsigned AxiAddrWidth = 29,
    parameter int unsigned MigIdWidth = 1
) (
    input logic         ACLK,
    input logic         ARESETn,

    input logic         SAwValid,
    output logic        SAwReady,
    input logic  [31:0] SAwAddr,
    input logic  [2:0]  SAwSize,
    input logic  [1:0]  SAwBurst,
    input logic  [7:0]  SAwLen,
    input logic         SWValid,
    output logic        SWReady,
    input logic  [31:0] SWData,
    input logic         SWLast,
    output logic        SBValid,
    input logic         SBReady,
    output logic [1:0]  SBResp,
    input logic         SArValid,
    output logic        SArReady,
    input logic  [31:0] SArAddr,
    input logic  [2:0]  SArSize,
    input logic  [1:0]  SArBurst,
    input logic  [7:0]  SArLen,
    output logic        SRValid,
    input logic         SRReady,
    output logic [31:0] SRData,
    output logic [1:0]  SRResp,
    output logic        SRLast,

    output logic        init_calib_complete,
    output logic        ui_clk,
    output logic        ui_clk_sync_rst,

    inout wire   [15:0] ddr3_dq,
    inout wire   [1:0]  ddr3_dqs_p,
    inout wire   [1:0]  ddr3_dqs_n,
    output wire  [14:0] ddr3_addr,
    output wire  [2:0]  ddr3_ba,
    output wire         ddr3_ras_n,
    output wire         ddr3_cas_n,
    output wire         ddr3_we_n,
    output wire         ddr3_reset_n,
    output wire  [0:0]  ddr3_ck_p,
    output wire  [0:0]  ddr3_ck_n,
    output wire  [0:0]  ddr3_cke,
    output wire  [0:0]  ddr3_odt,
    output wire  [1:0]  ddr3_dm,
    input wire          MigSysClkI,
    // Board reset input for the MIG system clock path.  The generated PRJ
    // declares sys_rst ACTIVE LOW; clk_locked is included before release.
    input wire          MigSysReset
);

`ifndef DIICT_DDR_MIG
    // Safe unconfigured build: no DDR requests are accepted and the wrapper
    // exposes no functional bus until generated MIG is explicitly selected.
    always_comb begin
        SAwReady = 1'b0;
        SWReady = 1'b0;
        SBValid = 1'b0;
        SBResp = 2'b10;
        SArReady = 1'b0;
        SRValid = 1'b0;
        SRData = 32'd0;
        SRResp = 2'b10;
        SRLast = 1'b1;
        init_calib_complete = 1'b0;
        ui_clk = ACLK;
        ui_clk_sync_rst = 1'b1;
    end
`else
    // First-stage sampling is intentionally asynchronous to the MIG UI
    // clock. Keep the two flops adjacent and constrain only that CDC entry.
    (* ASYNC_REG = "TRUE" *) logic CalibMeta, CalibSync;
    (* ASYNC_REG = "TRUE" *) logic LockedMeta, LockedSync;
    logic               ClkLocked;
    logic               MigClk200;
    logic               MigAresetn;
    logic        [0:0]  AAwid, AArid, ABid, ARid;
    logic        [28:0] AAwAddr, AArAddr;
    logic        [7:0]  AAwLen, AArLen;
    logic        [2:0]  AAwSize, AArSize;
    logic        [1:0]  AAwBurst, AArBurst;
    logic               AAwlock, AArlock, AAwValid, AAwReady;
    logic        [3:0]  AAwcache, AAwqos, AArcache, AArqos;
    logic        [2:0]  AAwprot, AArprot;
    logic        [31:0] AWData, ARData;
    logic        [3:0]  AWstrb;
    logic               AWLast, AWValid, AWReady;
    logic        [1:0]  ABResp, ARResp;
    logic               ABValid, ABReady, AArValid, AArReady;
    logic               ARValid, ARReady, ARLast;
    logic        [3:0]  CSAwregion, CSArregion, CMAwregion, CMArregion;
    logic        [0:0]  CMAwid, CMArid, CSBid, CSRid;
    logic        [28:0] CMAwAddr, CMArAddr;
    logic        [7:0]  CMAwLen, CMArLen;
    logic        [2:0]  CMAwSize, CMArSize;
    logic        [1:0]  CMAwBurst, CMArBurst;
    logic        [0:0]  CMAwlock, CMArlock;
    logic        [3:0]  CMAwcache, CMAwqos, CMArcache, CMArqos;
    logic        [2:0]  CMAwprot, CMArprot;
    logic               CMAwValid, CMAwReady, CMWValid, CMWReady, CMWLast;
    logic        [31:0] CMWData, CMRData;
    logic        [3:0]  CMWstrb;
    logic               CMBValid, CMBReady, CMArValid, CMArReady;
    logic               CMRValid, CMRReady, CMRLast;
    logic        [1:0]  CMBResp, CMRResp;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            CalibMeta <= 1'b0;
            CalibSync <= 1'b0;
            LockedMeta <= 1'b0;
            LockedSync <= 1'b0;
        end else begin
            CalibMeta <= init_calib_complete;
            CalibSync <= CalibMeta;
            LockedMeta <= ClkLocked;
            LockedSync <= LockedMeta;
        end
    end

    DdrAdapter #(.FastAddressCheck(1'b1)) USubset (
        .ACLK(ACLK), .ARESETn(ARESETn), .Calibrated(CalibSync && LockedSync),
        .SAwValid(SAwValid), .SAwReady(SAwReady), .SAwAddr(SAwAddr),
        .SAwSize(SAwSize), .SAwBurst(SAwBurst), .SAwLen(SAwLen),
        .SWValid(SWValid), .SWReady(SWReady), .SWData(SWData),
        .SWLast(SWLast), .SBValid(SBValid), .SBReady(SBReady), .SBResp(SBResp),
        .SArValid(SArValid), .SArReady(SArReady), .SArAddr(SArAddr),
        .SArSize(SArSize), .SArBurst(SArBurst), .SArLen(SArLen),
        .SRValid(SRValid), .SRReady(SRReady), .SRData(SRData),
        .SRResp(SRResp), .SRLast(SRLast),
        .MAwid(AAwid), .MAwAddr(AAwAddr), .MAwLen(AAwLen), .MAwSize(AAwSize),
        .MAwBurst(AAwBurst), .MAwlock(AAwlock), .MAwcache(AAwcache),
        .MAwprot(AAwprot), .MAwqos(AAwqos), .MAwValid(AAwValid), .MAwReady(AAwReady),
        .MWData(AWData), .MWstrb(AWstrb), .MWLast(AWLast), .MWValid(AWValid),
        .MWReady(AWReady), .MBid(ABid), .MBResp(ABResp), .MBValid(ABValid),
        .MBReady(ABReady), .MArid(AArid), .MArAddr(AArAddr), .MArLen(AArLen),
        .MArSize(AArSize), .MArBurst(AArBurst), .MArlock(AArlock),
        .MArcache(AArcache), .MArprot(AArprot), .MArqos(AArqos),
        .MArValid(AArValid), .MArReady(AArReady), .MRid(ARid), .MRData(ARData),
        .MRResp(ARResp), .MRLast(ARLast), .MRValid(ARValid), .MRReady(ARReady)
    );

    ddr3_clk_wiz UClkWiz (
        .clk_in1(MigSysClkI), .resetn(ARESETn), .clk_out1(MigClk200),
        .locked(ClkLocked)
    );
    // Match the generated MIG example_top: release aresetn only after a
    // registered ui_clk-domain sync-reset sample.  The same signal resets
    // the converter M side, so no raw 50 MHz reset crosses into ui_clk logic.
    always_ff @(posedge ui_clk) begin
        MigAresetn <= !ui_clk_sync_rst;
    end

    ddr3_axi_cdc UAxiCdc (
        .s_axi_aclk(ACLK), .s_axi_aresetn(ARESETn),
        .s_axi_awid(AAwid), .s_axi_awaddr(AAwAddr), .s_axi_awlen(AAwLen),
        .s_axi_awsize(AAwSize), .s_axi_awburst(AAwBurst), .s_axi_awlock(AAwlock),
        .s_axi_awcache(AAwcache), .s_axi_awprot(AAwprot), .s_axi_awregion(4'd0),
        .s_axi_awqos(AAwqos), .s_axi_awvalid(AAwValid), .s_axi_awready(AAwReady),
        .s_axi_wdata(AWData), .s_axi_wstrb(AWstrb), .s_axi_wlast(AWLast),
        .s_axi_wvalid(AWValid), .s_axi_wready(AWReady), .s_axi_bid(ABid),
        .s_axi_bresp(ABResp), .s_axi_bvalid(ABValid), .s_axi_bready(ABReady),
        .s_axi_arid(AArid), .s_axi_araddr(AArAddr), .s_axi_arlen(AArLen),
        .s_axi_arsize(AArSize), .s_axi_arburst(AArBurst), .s_axi_arlock(AArlock),
        .s_axi_arcache(AArcache), .s_axi_arprot(AArprot), .s_axi_arregion(4'd0),
        .s_axi_arqos(AArqos), .s_axi_arvalid(AArValid), .s_axi_arready(AArReady),
        .s_axi_rid(ARid), .s_axi_rdata(ARData), .s_axi_rresp(ARResp),
        .s_axi_rlast(ARLast), .s_axi_rvalid(ARValid), .s_axi_rready(ARReady),
        .m_axi_aclk(ui_clk), .m_axi_aresetn(MigAresetn),
        .m_axi_awid(CMAwid), .m_axi_awaddr(CMAwAddr), .m_axi_awlen(CMAwLen),
        .m_axi_awsize(CMAwSize), .m_axi_awburst(CMAwBurst), .m_axi_awlock(CMAwlock),
        .m_axi_awcache(CMAwcache), .m_axi_awprot(CMAwprot), .m_axi_awregion(CMAwregion),
        .m_axi_awqos(CMAwqos), .m_axi_awvalid(CMAwValid), .m_axi_awready(CMAwReady),
        .m_axi_wdata(CMWData), .m_axi_wstrb(CMWstrb), .m_axi_wlast(CMWLast),
        .m_axi_wvalid(CMWValid), .m_axi_wready(CMWReady), .m_axi_bid(CSBid),
        .m_axi_bresp(CMBResp), .m_axi_bvalid(CMBValid), .m_axi_bready(CMBReady),
        .m_axi_arid(CMArid), .m_axi_araddr(CMArAddr), .m_axi_arlen(CMArLen),
        .m_axi_arsize(CMArSize), .m_axi_arburst(CMArBurst), .m_axi_arlock(CMArlock),
        .m_axi_arcache(CMArcache), .m_axi_arprot(CMArprot), .m_axi_arregion(CMArregion),
        .m_axi_arqos(CMArqos), .m_axi_arvalid(CMArValid), .m_axi_arready(CMArReady),
        .m_axi_rid(CSRid), .m_axi_rdata(CMRData), .m_axi_rresp(CMRResp),
        .m_axi_rlast(CMRLast), .m_axi_rvalid(CMRValid), .m_axi_rready(CMRReady)
    );

    mig_ddr3 UMig (
        .ddr3_dq(ddr3_dq), .ddr3_dqs_p(ddr3_dqs_p), .ddr3_dqs_n(ddr3_dqs_n),
        .ddr3_addr(ddr3_addr), .ddr3_ba(ddr3_ba), .ddr3_ras_n(ddr3_ras_n),
        .ddr3_cas_n(ddr3_cas_n), .ddr3_we_n(ddr3_we_n), .ddr3_reset_n(ddr3_reset_n),
        .ddr3_ck_p(ddr3_ck_p), .ddr3_ck_n(ddr3_ck_n), .ddr3_cke(ddr3_cke),
        .ddr3_odt(ddr3_odt), .ddr3_dm(ddr3_dm), .init_calib_complete(init_calib_complete),
        .ui_clk(ui_clk), .ui_clk_sync_rst(ui_clk_sync_rst), .sys_clk_i(MigClk200),
        .sys_rst(MigSysReset && ClkLocked), .aresetn(MigAresetn), .app_sr_req(1'b0),
        .app_ref_req(1'b0), .app_zq_req(1'b0), .app_sr_active(), .app_ref_ack(),
        .app_zq_ack(), .mmcm_locked(), .device_temp(),
        .s_axi_awid(CMAwid), .s_axi_awaddr(CMAwAddr), .s_axi_awlen(CMAwLen),
        .s_axi_awsize(CMAwSize), .s_axi_awburst(CMAwBurst), .s_axi_awlock(CMAwlock),
        .s_axi_awcache(CMAwcache), .s_axi_awprot(CMAwprot), .s_axi_awqos(CMAwqos),
        .s_axi_awvalid(CMAwValid), .s_axi_awready(CMAwReady), .s_axi_wdata(CMWData),
        .s_axi_wstrb(CMWstrb), .s_axi_wlast(CMWLast), .s_axi_wvalid(CMWValid),
        .s_axi_wready(CMWReady), .s_axi_bid(CSBid), .s_axi_bresp(CMBResp),
        .s_axi_bvalid(CMBValid), .s_axi_bready(CMBReady), .s_axi_arid(CMArid),
        .s_axi_araddr(CMArAddr), .s_axi_arlen(CMArLen), .s_axi_arsize(CMArSize),
        .s_axi_arburst(CMArBurst), .s_axi_arlock(CMArlock), .s_axi_arcache(CMArcache),
        .s_axi_arprot(CMArprot), .s_axi_arqos(CMArqos), .s_axi_arvalid(CMArValid),
        .s_axi_arready(CMArReady), .s_axi_rid(CSRid), .s_axi_rdata(CMRData),
        .s_axi_rresp(CMRResp), .s_axi_rlast(CMRLast), .s_axi_rvalid(CMRValid),
        .s_axi_rready(CMRReady)
    );
`endif
endmodule

/* verilator lint_on UNDRIVEN */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on UNUSEDPARAM */

`default_nettype wire

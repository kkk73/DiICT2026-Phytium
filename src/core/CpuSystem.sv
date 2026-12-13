`default_nettype none
/* verilator lint_off UNUSEDSIGNAL */

// CPU SoC integration wrapper.  The ARM DesignStart CPU logic is
// instantiated as supplied; the AHB-to-AXI adapter at its bus boundary is
// project-owned and isolated in cm0_ahb_axi.
module CpuSystem #(
    parameter string ProgramHex = "workspace/performance/firmware/firmware-smoke.hex",
    parameter bit MemoryEnable = 1'b0,
    parameter bit EnablePerfCounters = 1'b1,
    parameter bit EnableDebugMonitor = 1'b1,
    parameter int WideDataBits = 32,
    parameter int DataBytes = 16384,
    parameter bit SplitClock = 1'b0
) (
    output WideTypes::RequestT WideRequest,
    input WideTypes::ResponseT WideResponse,
    input logic         ACLK,
    input logic         ARESETn,
    input logic         DataClk,
    input logic         DataResetN,
    input logic         CpuResetN,
    input logic         UartRxPin,
    output logic [31:0] DebugMailbox,
    output logic        DebugLockup,
    output logic        DebugBusError,
    output logic        UartTxPin,
    output logic        MemoryAwValid,
    input logic         MemoryAwReady,
    output logic [31:0] MemoryAwAddr,
    output logic [2:0]  MemoryAwSize,
    output logic [1:0]  MemoryAwBurst,
    output logic [7:0]  MemoryAwLen,
    output logic        MemoryWValid,
    input logic         MemoryWReady,
    output logic [31:0] MemoryWData,
    output logic        MemoryWLast,
    input logic         MemoryBValid,
    output logic        MemoryBReady,
    input logic  [1:0]  MemoryBResp,
    output logic        MemoryArValid,
    input logic         MemoryArReady,
    output logic [31:0] MemoryArAddr,
    output logic [2:0]  MemoryArSize,
    output logic [1:0]  MemoryArBurst,
    output logic [7:0]  MemoryArLen,
    input logic         MemoryRValid,
    output logic        MemoryRReady,
    input logic  [31:0] MemoryRData,
    input logic  [1:0]  MemoryRResp,
    input logic         MemoryRLast
);
    wire                AwValid, AwReady;
    wire         [2:0]  AwSize;
    wire         [1:0]  AwBurst;
    wire         [7:0]  AwLen;
    wire         [31:0] AwAddr;
    wire                WValid, WReady, WLast;
    wire         [31:0] WDataLocal;
    wire                BValid, BReady;
    wire         [1:0]  BResp;
    wire                ArValid, ArReady;
    wire         [2:0]  ArSize;
    wire         [1:0]  ArBurst;
    wire         [7:0]  ArLen;
    wire         [31:0] ArAddr;
    wire                RValid, RReady, RLast;
    wire         [31:0] RDataLocal;
    wire         [1:0]  RResp;
    /* verilator lint_off UNUSEDSIGNAL */
    wire                Txev, Sleeping, Sysresetreq;
    wire                UartIrq, UartTxReq, UartRxReq;
    /* verilator lint_on UNUSEDSIGNAL */
    wire                DmaIrq, FirIrq, UartTxIrq, UartRxIrq, UartErrIrq;
    logic        [31:0] IrqLines, PeripheralIrq, IrqSource;
    (* ASYNC_REG = "TRUE" *) logic [31:0] IrqMeta, IrqSync;
    wire         [1:0]  Htrans;
    wire         [2:0]  Hburst, Hsize;
    wire         [3:0]  Hprot;
    wire                Hmastlock, Hwrite;
    wire         [31:0] Haddr, Hwdata, Hrdata;
    wire                Hready, Hresp;
    wire         [31:0] VisR0, VisR1, VisR2, VisR3, VisR4, VisR5, VisR6, VisR7;
    wire         [31:0] VisR8, VisR9, VisR10, VisR11, VisR12, VisR14;
    wire         [29:0] VisMsp, VisPsp;
    wire         [30:0] VisPc;
    wire         [3:0]  VisApsr;
    wire         [5:0]  VisIpsr;
    wire                VisTbit, VisControl, VisPrimask;

    always_comb begin
        PeripheralIrq = 32'd0;
        PeripheralIrq[0] = UartRxIrq;
        PeripheralIrq[1] = UartTxIrq;
        PeripheralIrq[11] = FirIrq;
        PeripheralIrq[12] = UartErrIrq;
        PeripheralIrq[15] = DmaIrq;
    end

    if (SplitClock) begin : GIrqSync
        // 先消除状态/使能组合逻辑可能产生的瞬态，再把稳定电平送到 CPU。
        always_ff @(posedge DataClk or negedge DataResetN) begin
            if (!DataResetN)
                IrqSource <= '0;
            else
                IrqSource <= PeripheralIrq;
        end
        always_ff @(posedge ACLK or negedge ARESETn) begin
            if (!ARESETn) begin
                IrqMeta <= '0;
                IrqSync <= '0;
            end else begin
                IrqMeta <= IrqSource;
                IrqSync <= IrqMeta;
            end
        end
        assign IrqLines = IrqSync;
    end else begin : GIrqDirect
        assign IrqLines = PeripheralIrq;
        assign IrqMeta = '0;
        assign IrqSync = '0;
        assign IrqSource = '0;
    end

    logic CoreResetN;
    wire CpuRequestResetN = ARESETn && CpuResetN;
    // KEY1 不清除总线事务；释放 CPU 前先等桥完成旧响应，防止旧数据被当作取指结果。
    always_ff @(posedge ACLK or negedge CpuRequestResetN) begin
        if (!CpuRequestResetN)
            CoreResetN <= 1'b0;
        else if (Hready)
            CoreResetN <= 1'b1;
    end

    CpuLogicWrapper UCpu (
        .hclk(ACLK), .hreset_n(CoreResetN), .haddr_o(Haddr), .hburst_o(Hburst),
        .hmastlock_o(Hmastlock), .hprot_o(Hprot), .hsize_o(Hsize),
        .htrans_o(Htrans), .hwdata_o(Hwdata), .hwrite_o(Hwrite),
        .hrdata_i(Hrdata), .hready_i(Hready), .hresp_i(Hresp),
        .irq_i(IrqLines), .txev_o(Txev), .lockup_o(DebugLockup),
        .SysReqO(Sysresetreq), .sleeping_o(Sleeping),
        .vis_r0_o(VisR0), .vis_r1_o(VisR1), .vis_r2_o(VisR2),
        .vis_r3_o(VisR3), .vis_r4_o(VisR4), .vis_r5_o(VisR5),
        .vis_r6_o(VisR6), .vis_r7_o(VisR7), .vis_r8_o(VisR8),
        .vis_r9_o(VisR9), .vis_r10_o(VisR10), .vis_r11_o(VisR11),
        .vis_r12_o(VisR12), .vis_r14_o(VisR14), .vis_msp_o(VisMsp),
        .vis_psp_o(VisPsp), .vis_pc_o(VisPc), .vis_apsr_o(VisApsr),
        .vis_tbit_o(VisTbit), .vis_ipsr_o(VisIpsr),
        .vis_control_o(VisControl), .vis_primask_o(VisPrimask)
    );

    AhbAxiBridge UAhbAxi (
        .ACLK(ACLK), .ARESETn(ARESETn), .HtransI(Htrans), .HsizeI(Hsize),
        .HwriteI(Hwrite), .HaddrI(Haddr), .HwdataI(Hwdata),
        .HreadyO(Hready), .HrdataO(Hrdata), .HrespO(Hresp),
        .AwValid(AwValid), .AwReady(AwReady), .AwSize(AwSize),
        .AwBurst(AwBurst), .AwLen(AwLen), .AwAddr(AwAddr),
        .WValid(WValid), .WReady(WReady), .WLast(WLast), .WDataLocal(WDataLocal),
        .BValid(BValid), .BReady(BReady), .BResp(BResp),
        .ArValid(ArValid), .ArReady(ArReady), .ArSize(ArSize),
        .ArBurst(ArBurst), .ArLen(ArLen), .ArAddr(ArAddr),
        .RValid(RValid), .RReady(RReady), .RLast(RLast), .RDataLocal(RDataLocal),
        .RResp(RResp)
    );

    SocSystem #(
        .ProgramRomEnable(1'b1), .ProgramHex(ProgramHex),
        .MemoryEnable(MemoryEnable),
        .EnablePerfCounters(EnablePerfCounters), .SplitClock(SplitClock), .WideDataBits(WideDataBits), .DataBytes(DataBytes)
    ) USoc (
        .WideRequest(WideRequest), .WideResponse(WideResponse),
        .ACLK(SplitClock ? DataClk : ACLK),
        .ARESETn(SplitClock ? DataResetN : ARESETn),
        .CpuClk(ACLK), .CpuAresetn(ARESETn),
        .CpuAwValid(AwValid), .CpuAwReady(AwReady), .CpuAwAddr(AwAddr),
        .CpuAwSize(AwSize), .CpuAwBurst(AwBurst), .CpuAwLen(AwLen),
        .CpuWValid(WValid), .CpuWReady(WReady), .CpuWData(WDataLocal),
        .CpuWLast(WLast), .CpuBValid(BValid), .CpuBReady(BReady),
        .CpuBResp(BResp), .CpuArValid(ArValid), .CpuArReady(ArReady),
        .CpuArAddr(ArAddr), .CpuArSize(ArSize), .CpuArBurst(ArBurst),
        .CpuArLen(ArLen), .CpuRValid(RValid), .CpuRReady(RReady),
        .CpuRData(RDataLocal), .CpuRResp(RResp), .CpuRLast(RLast),
        .UartRxPin(UartRxPin), .UartTxPin(UartTxPin), .DmaIrq(DmaIrq), .FirIrq(FirIrq),
        .UartTxIrq(UartTxIrq), .UartRxIrq(UartRxIrq),
        .UartErrIrq(UartErrIrq), .UartIrq(UartIrq),
        .UartTxReq(UartTxReq), .UartRxReq(UartRxReq),
        .MemoryAwValid(MemoryAwValid), .MemoryAwReady(MemoryAwReady),
        .MemoryAwAddr(MemoryAwAddr), .MemoryAwSize(MemoryAwSize),
        .MemoryAwBurst(MemoryAwBurst), .MemoryAwLen(MemoryAwLen),
        .MemoryWValid(MemoryWValid), .MemoryWReady(MemoryWReady),
        .MemoryWData(MemoryWData), .MemoryWLast(MemoryWLast),
        .MemoryBValid(MemoryBValid), .MemoryBReady(MemoryBReady), .MemoryBResp(MemoryBResp),
        .MemoryArValid(MemoryArValid), .MemoryArReady(MemoryArReady),
        .MemoryArAddr(MemoryArAddr), .MemoryArSize(MemoryArSize),
        .MemoryArBurst(MemoryArBurst), .MemoryArLen(MemoryArLen),
        .MemoryRValid(MemoryRValid), .MemoryRReady(MemoryRReady),
        .MemoryRData(MemoryRData), .MemoryRResp(MemoryRResp), .MemoryRLast(MemoryRLast)
    );

    generate if (EnableDebugMonitor) begin : GDebugMonitor
    CpuMonitor UBusMonitor (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .AwValid(AwValid), .AwReady(AwReady), .AwAddr(AwAddr),
        .AwSize(AwSize), .AwLen(AwLen),
        .WValid(WValid), .WReady(WReady), .WLast(WLast), .WDataLocal(WDataLocal),
        .BValid(BValid), .BReady(BReady), .BResp(BResp),
        .RValid(RValid), .RReady(RReady), .RResp(RResp),
        .DebugMailbox(DebugMailbox), .DebugBusError(DebugBusError)
    );
    end else begin : GDebugOff
        assign DebugMailbox = 32'd0;
        assign DebugBusError = 1'b0;
    end endgenerate
endmodule

/* verilator lint_on UNUSEDSIGNAL */
`default_nettype wire

// Thin project wrapper around the supplied CPU logic.  The named visibility
// aliases keep the smoke trace useful without making them functional inputs.
module CpuLogicWrapper (
    input wire          hclk, hreset_n,
    output wire  [31:0] haddr_o, output wire [2:0] hburst_o,
    output wire         hmastlock_o, output wire [3:0] hprot_o,
    output wire  [2:0]  hsize_o, output wire [1:0] htrans_o,
    output wire  [31:0] hwdata_o, output wire hwrite_o,
    input wire   [31:0] hrdata_i, input wire hready_i, input wire hresp_i,
    input wire   [31:0] irq_i, output wire txev_o, output wire lockup_o,
    output wire         SysReqO, output wire sleeping_o,
    output wire  [31:0] vis_r0_o, output wire [31:0] vis_r1_o,
    output wire  [31:0] vis_r2_o, output wire [31:0] vis_r3_o,
    output wire  [31:0] vis_r4_o, output wire [31:0] vis_r5_o,
    output wire  [31:0] vis_r6_o, output wire [31:0] vis_r7_o,
    output wire  [31:0] vis_r8_o, output wire [31:0] vis_r9_o,
    output wire  [31:0] vis_r10_o, output wire [31:0] vis_r11_o,
    output wire  [31:0] vis_r12_o, output wire [31:0] vis_r14_o,
    output wire  [29:0] vis_msp_o, output wire [29:0] vis_psp_o,
    output wire  [30:0] vis_pc_o, output wire [3:0] vis_apsr_o,
    output wire         vis_tbit_o, output wire [5:0] vis_ipsr_o,
    output wire         vis_control_o, output wire vis_primask_o
);
    cortexm0ds_logic ULogic (
        .hclk(hclk), .hreset_n(hreset_n), .haddr_o(haddr_o),
        .hburst_o(hburst_o), .hmastlock_o(hmastlock_o), .hprot_o(hprot_o),
        .hsize_o(hsize_o), .htrans_o(htrans_o), .hwdata_o(hwdata_o),
        .hwrite_o(hwrite_o), .hrdata_i(hrdata_i), .hready_i(hready_i),
        .hresp_i(hresp_i), .nmi_i(1'b0), .irq_i(irq_i), .txev_o(txev_o),
        .rxev_i(1'b0), .lockup_o(lockup_o), .sys_reset_req_o(SysReqO),
        .st_clk_en_i(1'b1), .st_calib_i(26'd0), .sleeping_o(sleeping_o),
        .vis_r0_o(vis_r0_o), .vis_r1_o(vis_r1_o), .vis_r2_o(vis_r2_o),
        .vis_r3_o(vis_r3_o), .vis_r4_o(vis_r4_o), .vis_r5_o(vis_r5_o),
        .vis_r6_o(vis_r6_o), .vis_r7_o(vis_r7_o), .vis_r8_o(vis_r8_o),
        .vis_r9_o(vis_r9_o), .vis_r10_o(vis_r10_o), .vis_r11_o(vis_r11_o),
        .vis_r12_o(vis_r12_o), .vis_r14_o(vis_r14_o), .vis_msp_o(vis_msp_o),
        .vis_psp_o(vis_psp_o), .vis_pc_o(vis_pc_o), .vis_apsr_o(vis_apsr_o),
        .vis_tbit_o(vis_tbit_o), .vis_ipsr_o(vis_ipsr_o),
        .vis_control_o(vis_control_o), .vis_primask_o(vis_primask_o)
    );
endmodule

`default_nettype none

// AD7606采集、FIR、UDP和SD启动的完整App板顶。
module FpgaApplicationTop #(
    parameter bit SdBootEnable = 1'b1,
    parameter string ProgramHex = "workspace/application/firmware/SdBoot-word.mem"
) (
    output logic        SdClk,
    output logic        SdCsN,
    output logic        SdMosi,
    input  logic        SdMiso,
    input  logic               CLK_50M,
    input  logic               RESET,
    input  logic               KEY1,
    input  logic               UART_RX,
    output logic               UART_TX,
    output logic               LED0,
    output logic               LED1,
    output logic               LED2,
    output logic               LED3,
    input  logic        [15:0] AdcData,
    input  logic               AdcBusy,
    input  logic               AdcFirst,
    output logic               AdcCsN,
    output logic               AdcReadN,
    output logic               AdcConvstA,
    output logic               AdcConvstB,
    output logic               AdcReset,
    input  logic               RgmiiRxClk,
    input  logic               RgmiiRxControl,
    input  logic        [3:0]  RgmiiRxData,
    output logic               RgmiiTxClk,
    output logic               RgmiiTxControl,
    output logic        [3:0]  RgmiiTxData,
    output logic               PhyResetN
);
    logic RefClk, RefResetN, DelayReady;
    (* ASYNC_REG = "TRUE" *) logic [1:0] RefRelease;
    logic RxClk, RxResetN, RxValid, RxError;
    logic [7:0] RxData;
    (* ASYNC_REG = "TRUE" *) logic [1:0] RxRelease;
    logic SocClk, NetClk, NetClockShift, SocLocked, NetLocked;
    logic SocResetN, NetResetN, CpuResetN;
    (* ASYNC_REG = "TRUE" *) logic [1:0] SocRelease, NetRelease, CpuRelease;
    logic [31:0] Mailbox;
    logic Lockup, BusError, TxValid;
    logic [7:0] TxData;
    logic [19:0] PhyTimer;
    wire ResetAll = !RESET || !SocLocked || !NetLocked;
    soc_clk_wiz USocClock (
        .clk_in1(CLK_50M),
        .resetn(RESET),
        .clk_out1(SocClk),
        .locked(SocLocked)
    );

    NetworkClock UNetworkClock (
        .clk_in1(CLK_50M),
        .resetn(RESET),
        .clk_out1(NetClk),
        .clk_out2(NetClockShift),
        .clk_out3(RefClk),
        .locked(NetLocked)
    );

    always_ff @(posedge SocClk or posedge ResetAll) begin
        if (ResetAll) SocRelease <= 0;
        else SocRelease <= {SocRelease[0], 1'b1};
    end
    wire CpuReset = ResetAll || !KEY1;

    always_ff @(posedge SocClk or posedge CpuReset) begin
        if (CpuReset) CpuRelease <= 0;
        else CpuRelease <= {CpuRelease[0], 1'b1};
    end

    always_ff @(posedge NetClk or posedge ResetAll) begin
        if (ResetAll) NetRelease <= 0;
        else NetRelease <= {NetRelease[0], 1'b1};
    end

`ifdef DIICT_FPGA_XILINX
    BUFG URxClock (.I(RgmiiRxClk), .O(RxClk));
`else
    assign RxClk = RgmiiRxClk;
`endif
    always_ff @(posedge RefClk or posedge ResetAll) begin
        if (ResetAll) RefRelease <= 0;
        else RefRelease <= {RefRelease[0], 1'b1};
    end
    assign RefResetN = RefRelease[1];
    wire RxReset = ResetAll || !DelayReady;
    always_ff @(posedge RxClk or posedge RxReset) begin
        if (RxReset) RxRelease <= 0;
        else RxRelease <= {RxRelease[0], 1'b1};
    end
    assign RxResetN = RxRelease[1];
    RgmiiReceiver UReceiver (
        .RefClk, .RefResetN, .DelayReady,
        .Clk(RxClk), .ResetN(RxResetN), .RxControl(RgmiiRxControl), .RxData(RgmiiRxData),
        .MValid(RxValid), .MError(RxError), .MData(RxData)
    );

    assign SocResetN = SocRelease[1];
    assign NetResetN = NetRelease[1];
    assign CpuResetN = CpuRelease[1];

    // PHY 上电复位保持至少 10 ms（72 MHz）；释放后不依赖 CPU 的单独复位。

    always_ff @(posedge SocClk or negedge SocResetN) begin
        if (!SocResetN) PhyTimer <= 0;
        else if (PhyTimer != 20'd720000) PhyTimer <= PhyTimer + 1'b1;
    end

    assign PhyResetN = PhyTimer == 20'd720000;
    assign AdcConvstB = AdcConvstA;

    CpuSystem #(.ProgramHex(ProgramHex), .SdBootEnable(SdBootEnable)) UCpu (
        .SdClk, .SdCsN, .SdMosi, .SdMiso,
        .ACLK(SocClk),
        .ARESETn(SocResetN),
        .CpuResetN,
        .UartRxPin(UART_RX),
        .UartTxPin(UART_TX),
        .DebugMailbox(Mailbox),
        .DebugLockup(Lockup),
        .DebugBusError(BusError),
        .RxClk, .RxResetN, .RxValid, .RxError, .RxData,
        .NetClk,
        .NetResetN,
        .AdcData,
        .AdcBusy,
        .AdcFirst,
        .AdcCsN,
        .AdcReadN,
        .AdcConvst(AdcConvstA),
        .AdcReset,
        .NetTxValid(TxValid),
        .NetTxData(TxData)
    );

    RgmiiTransmitter URgmii (
        .Clk(NetClk),
        .ClockShift(NetClockShift),
        .ResetN(NetResetN),
        .SValid(TxValid),
        .SData(TxData),
        .TxClk(RgmiiTxClk),
        .TxControl(RgmiiTxControl),
        .TxData(RgmiiTxData)
    );

    assign LED0 = !PhyResetN;
    assign LED1 = !(SocResetN && NetResetN);
    assign LED2 = !(Lockup || BusError);
    assign LED3 = Mailbox != 32'h41505052;


endmodule

`default_nettype wire

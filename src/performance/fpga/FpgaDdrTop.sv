/* verilator lint_off PINCONNECTEMPTY */
`default_nettype none

// CPU/ROM/SRAM 使用 72 MHz，DMA/FIR/数据总线使用 100 MHz。
// RESET 同时复位两个域，KEY1 仅重启 CPU；各域分别同步释放复位。
module FpgaDdrTop #(
    parameter string ProgramHex = "workspace/performance/firmware/firmware-smoke.hex",
    parameter bit EnablePerfCounters = 1'b1
) (
    input logic         CLK_50M,
    input logic         RESET,
    input logic         KEY1,
    input logic         UART_RX,
    output logic        UART_TX,
    output logic        LED0,
    output logic        LED1,
    output logic        LED2,
    output logic        LED3,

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
    output wire  [1:0]  ddr3_dm
);
    logic               SocClk, DataClk, SocClkLocked;
    logic               SocAresetn, DataAresetn, CpuResetSyncN;
    logic        [31:0] DebugMailbox;
    logic               DebugLockup, DebugBusError;
    wire                GlobalResetN = RESET && SocClkLocked;

    soc_clk_wiz USocclk (
        .clk_in1(CLK_50M), .resetn(RESET),
        .clk_out1(SocClk), .clk_out2(DataClk), .locked(SocClkLocked)
    );
    ResetRelease UCpuReset (.Clk(SocClk), .AsyncResetN(GlobalResetN), .ResetN(SocAresetn));
    ResetRelease UDataReset (.Clk(DataClk), .AsyncResetN(GlobalResetN), .ResetN(DataAresetn));
    ResetRelease UKeyReset (.Clk(SocClk), .AsyncResetN(GlobalResetN && KEY1), .ResetN(CpuResetSyncN));

    wire                DdrInitCalibComplete, DdrSyncReset, DdrUiClk;
    wire                MemoryAwValid, MemoryAwReady;
    wire         [31:0] MemoryAwAddr;
    wire         [2:0]  MemoryAwSize;
    wire         [1:0]  MemoryAwBurst;
    wire         [7:0]  MemoryAwLen;
    wire                MemoryWValid, MemoryWReady;
    wire         [31:0] MemoryWData;
    wire                MemoryWLast;
    wire                MemoryBValid, MemoryBReady;
    wire         [1:0]  MemoryBResp;
    wire                MemoryArValid, MemoryArReady;
    wire         [31:0] MemoryArAddr;
    wire         [2:0]  MemoryArSize;
    wire         [1:0]  MemoryArBurst;
    wire         [7:0]  MemoryArLen;
    wire                MemoryRValid, MemoryRReady;
    wire         [31:0] MemoryRData;
    wire         [1:0]  MemoryRResp;
    wire                MemoryRLast;

    CpuSystem #(
        .ProgramHex(ProgramHex), .MemoryEnable(1'b1),
        .EnablePerfCounters(EnablePerfCounters), .SplitClock(1'b1)
    ) UCpuSoc (
        .WideRequest(), .WideResponse('0),
        .ACLK(SocClk), .ARESETn(SocAresetn),
        .DataClk(DataClk), .DataResetN(DataAresetn),
        .CpuResetN(CpuResetSyncN),
        .UartRxPin(UART_RX), .DebugMailbox(DebugMailbox),
        .DebugLockup(DebugLockup), .DebugBusError(DebugBusError),
        .UartTxPin(UART_TX),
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

    DdrController UDdr (
        .ACLK(DataClk), .ARESETn(DataAresetn),
        .SAwValid(MemoryAwValid), .SAwReady(MemoryAwReady),
        .SAwAddr(MemoryAwAddr), .SAwSize(MemoryAwSize),
        .SAwBurst(MemoryAwBurst), .SAwLen(MemoryAwLen),
        .SWValid(MemoryWValid), .SWReady(MemoryWReady), .SWData(MemoryWData),
        .SWLast(MemoryWLast), .SBValid(MemoryBValid), .SBReady(MemoryBReady),
        .SBResp(MemoryBResp), .SArValid(MemoryArValid), .SArReady(MemoryArReady),
        .SArAddr(MemoryArAddr), .SArSize(MemoryArSize),
        .SArBurst(MemoryArBurst), .SArLen(MemoryArLen),
        .SRValid(MemoryRValid), .SRReady(MemoryRReady), .SRData(MemoryRData),
        .SRResp(MemoryRResp), .SRLast(MemoryRLast),
        .init_calib_complete(DdrInitCalibComplete),
        .ui_clk(DdrUiClk), .ui_clk_sync_rst(DdrSyncReset),
        .ddr3_dq(ddr3_dq), .ddr3_dqs_p(ddr3_dqs_p), .ddr3_dqs_n(ddr3_dqs_n),
        .ddr3_addr(ddr3_addr), .ddr3_ba(ddr3_ba), .ddr3_ras_n(ddr3_ras_n),
        .ddr3_cas_n(ddr3_cas_n), .ddr3_we_n(ddr3_we_n),
        .ddr3_reset_n(ddr3_reset_n), .ddr3_ck_p(ddr3_ck_p),
        .ddr3_ck_n(ddr3_ck_n), .ddr3_cke(ddr3_cke), .ddr3_odt(ddr3_odt),
        .ddr3_dm(ddr3_dm), .MigSysClkI(CLK_50M), .MigSysReset(GlobalResetN)
    );

    // LED0..LED3 are active-low: a logical status of one drives the
    // corresponding physical indicator low.  KEY1 is exposed by forcing
    // LED3 off while the CPU-only reset key is held.
    assign LED0 = ~DdrInitCalibComplete;
    assign LED1 = SocAresetn;
    assign LED2 = ~(DebugLockup | DebugBusError);
    assign LED3 = (~KEY1) ? 1'b1 : ~(DebugMailbox == 32'h534d4f4b);
endmodule

`default_nettype wire

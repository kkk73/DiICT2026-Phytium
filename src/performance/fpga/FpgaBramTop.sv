`default_nettype none

// CPU与数据域频率由MemoryConfig.json统一配置；CPU/ROM/SRAM留在本地域。
// RESET 同时复位两个域，KEY1 仅重启 CPU；各域分别同步释放复位。
module FpgaBramTop #(
    parameter string ProgramHex = "workspace/performance/firmware/firmware-smoke.hex",
    parameter bit EnablePerfCounters = 1'b1,
    parameter int unsigned DataBytes = 16384,
    parameter int WideDataBits = 128
) (
    input logic         CLK_50M,
    input logic         RESET,
    input logic         KEY1,
    input logic         UART_RX,
    output logic        UART_TX,
    output logic        LED0,
    output logic        LED1,
    output logic        LED2,
    output logic        LED3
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

    AxiTypes::RequestT MemoryRequest;
    AxiTypes::ResponseT MemoryResponse;

    WideTypes::RequestT WideRequest, StorageRequest;
    WideTypes::ResponseT WideResponse, StorageResponse;

    CpuSystem #(
        .ProgramHex(ProgramHex), .MemoryEnable(1'b1),
        .EnablePerfCounters(EnablePerfCounters), .SplitClock(1'b1),
        .WideDataBits(WideDataBits), .DataBytes(DataBytes)
    ) UCpuSoc (
        .WideRequest(WideRequest), .WideResponse(WideResponse),
        .ACLK(SocClk), .ARESETn(SocAresetn),
        .DataClk(DataClk), .DataResetN(DataAresetn),
        .CpuResetN(CpuResetSyncN),
        .UartRxPin(UART_RX), .DebugMailbox(DebugMailbox),
        .DebugLockup(DebugLockup), .DebugBusError(DebugBusError),
        .UartTxPin(UART_TX),
        .MemoryAwValid(MemoryRequest.AwValid),
        .MemoryAwReady(MemoryResponse.AwReady),
        .MemoryAwAddr(MemoryRequest.AwAddr),
        .MemoryAwSize(MemoryRequest.AwSize),
        .MemoryAwBurst(MemoryRequest.AwBurst),
        .MemoryAwLen(MemoryRequest.AwLen),
        .MemoryWValid(MemoryRequest.WValid),
        .MemoryWReady(MemoryResponse.WReady),
        .MemoryWData(MemoryRequest.WData),
        .MemoryWLast(MemoryRequest.WLast),
        .MemoryBValid(MemoryResponse.BValid),
        .MemoryBReady(MemoryRequest.BReady),
        .MemoryBResp(MemoryResponse.BResp),
        .MemoryArValid(MemoryRequest.ArValid),
        .MemoryArReady(MemoryResponse.ArReady),
        .MemoryArAddr(MemoryRequest.ArAddr),
        .MemoryArSize(MemoryRequest.ArSize),
        .MemoryArBurst(MemoryRequest.ArBurst),
        .MemoryArLen(MemoryRequest.ArLen),
        .MemoryRValid(MemoryResponse.RValid),
        .MemoryRReady(MemoryRequest.RReady),
        .MemoryRData(MemoryResponse.RData),
        .MemoryRResp(MemoryResponse.RResp),
        .MemoryRLast(MemoryResponse.RLast)
    );

    WideMemoryBus #(.DataBits(WideDataBits)) UDataBus (
        .Clk(DataClk), .ResetN(DataAresetn),
        .NarrowRequest(MemoryRequest), .NarrowResponse(MemoryResponse),
        .WideRequest(WideRequest), .WideResponse(WideResponse),
        .MemoryRequest(StorageRequest), .MemoryResponse(StorageResponse)
    );
    WideDataMemory #(.MemBytes(DataBytes), .DataBits(WideDataBits)) UMemory (
        .Clk(DataClk), .ResetN(DataAresetn),
        .Request(StorageRequest), .Response(StorageResponse)
    );

    // LED0 表示数据域已释放复位。LED1..LED3
    // are active-low board indicators.  KEY1 is observable by forcing LED3
    // off while the CPU-only reset key is held.
    assign LED0 = ~DataAresetn;
    assign LED1 = SocAresetn;
    assign LED2 = ~(DebugLockup | DebugBusError);
    assign LED3 = (~KEY1) ? 1'b1 : ~(DebugMailbox == 32'h534d4f4b);
endmodule

`default_nettype wire

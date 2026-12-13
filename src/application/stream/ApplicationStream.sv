`default_nettype none

// M0 配置与 ADC→FIR→UDP 实时通路；不经过内存 DMA。
module ApplicationStream (
    output logic               SdClk,
    output logic               SdCsN,
    output logic               SdMosi,
    input  logic        RxClk,
    input  logic        RxResetN,
    input  logic        RxValid,
    input  logic        RxError,
    input  logic [7:0]  RxData,
    input  logic               SdMiso,
    input  logic               ACLK,
    input  logic               ARESETn,
    input  logic               SAwValid,
    output logic               SAwReady,
    input  logic        [31:0] SAwAddr,
    input  logic        [2:0]  SAwSize,
    input  logic        [1:0]  SAwBurst,
    input  logic        [7:0]  SAwLen,
    input  logic               SWValid,
    output logic               SWReady,
    input  logic        [31:0] SWData,
    input  logic               SWLast,
    output logic               SBValid,
    input  logic               SBReady,
    output logic        [1:0]  SBResp,
    input  logic               SArValid,
    output logic               SArReady,
    input  logic        [31:0] SArAddr,
    input  logic        [2:0]  SArSize,
    input  logic        [1:0]  SArBurst,
    input  logic        [7:0]  SArLen,
    output logic               SRValid,
    input  logic               SRReady,
    output logic        [31:0] SRData,
    output logic        [1:0]  SRResp,
    output logic               SRLast,
    input  logic               NetClk,
    input  logic               NetResetN,
    input  logic        [15:0] AdcData,
    input  logic               AdcBusy,
    input  logic               AdcFirst,
    output logic               AdcCsN,
    output logic               AdcReadN,
    output logic               AdcConvst,
    output logic               AdcReset,
    output logic               TxValid,
    output logic        [7:0]  TxData,
    output logic               Irq
);
    logic WriteValid, WriteError, ReadError;
    logic [15:0] WriteAddr, ReadAddr;
    logic [31:0] WriteData, ReadData;
    logic RegisterWriteError, RegisterReadError;
    logic [31:0] RegisterReadData, ConsoleReadData;
    logic ConsoleWriteError, ConsoleReadError, ConsoleValid, ConsoleReady;
    logic ConsoleSelected, LastConsole, SelectionHeld, HeldConsole;
    logic CommandWriteError, CommandReadError;
    logic [31:0] CommandReadData;
    wire CommandWrite = WriteAddr >= 16'h0140 && WriteAddr <= 16'h014c;
    wire CommandRead = ReadAddr >= 16'h0140 && ReadAddr <= 16'h014c;
    logic SdWriteError, SdReadError;
    logic [31:0] SdReadData;
    wire SdWrite = WriteAddr >= 16'h0120 && WriteAddr <= 16'h0128;
    wire SdRead = ReadAddr >= 16'h0120 && ReadAddr <= 16'h0128;
    logic [175:0] ConsoleData, QueueData;
    wire ConsoleWrite = WriteAddr >= 16'h0100 && WriteAddr < 16'h0110;
    wire ConsoleRead = ReadAddr >= 16'h0100 && ReadAddr < 16'h0110;
    assign WriteError = CommandWrite ? CommandWriteError : SdWrite ? SdWriteError : ConsoleWrite ? ConsoleWriteError : RegisterWriteError;
    assign ReadError = CommandRead ? CommandReadError : SdRead ? SdReadError : ConsoleRead ? ConsoleReadError : RegisterReadError;
    assign ReadData = CommandRead ? CommandReadData : SdRead ? SdReadData : ConsoleRead ? ConsoleReadData : RegisterReadData;
    // FIFO等待时固定所选来源；两种数据同时就绪时轮流接收。
    assign ConsoleSelected = SelectionHeld ? HeldConsole :
                             ConsoleValid && (!ResultValid || !LastConsole);
    assign QueueData = ConsoleSelected ? ConsoleData : FrameData;
    assign ResultReady = FifoSourceReady && !ConsoleSelected;
    assign ConsoleReady = FifoSourceReady && ConsoleSelected;
    logic FifoSourceReady;
    wire QueueValid = ConsoleValid || ResultValid;

    NetCommand UCommand (
        .Clk(ACLK), .ResetN(ARESETn), .RxClk, .RxResetN, .RxValid, .RxError, .RxData,
        .WriteValid(WriteValid && CommandWrite), .WriteAddr, .WriteData,
        .WriteError(CommandWriteError), .ReadAddr,
        .ReadData(CommandReadData), .ReadError(CommandReadError)
    );

    SdSpi USdSpi (
        .Clk(ACLK), .ResetN(ARESETn),
        .WriteValid(WriteValid && SdWrite), .WriteAddr, .WriteData,
        .WriteError(SdWriteError), .ReadAddr, .ReadData(SdReadData), .ReadError(SdReadError),
        .SdClk, .SdCsN, .SdMosi, .SdMiso
    );

    NetConsole UConsole (
        .Clk(ACLK), .ResetN(ARESETn),
        .WriteValid(WriteValid && ConsoleWrite), .WriteAddr, .WriteData,
        .WriteError(ConsoleWriteError), .ReadAddr,
        .ReadData(ConsoleReadData), .ReadError(ConsoleReadError),
        .MValid(ConsoleValid), .MReady(ConsoleReady), .MData(ConsoleData)
    );
    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            LastConsole <= 0;
            SelectionHeld <= 0;
            HeldConsole <= 0;
        end else if (QueueValid) begin
            if (FifoSourceReady) begin
                LastConsole <= ConsoleSelected;
                SelectionHeld <= 0;
            end else begin
                SelectionHeld <= 1;
                HeldConsole <= ConsoleSelected;
            end
        end
    end

    logic Run, TestMode, ClearStatus, Configured, ConfigError, Busy;
    logic ChannelValid, ChannelReady, ChannelEnable;
    logic [2:0] ChannelIndex, CoeffSegment;
    logic [4:0] ChannelSegments;
    logic CoeffValid, CoeffReady, StateClearValid, StateClearReady;
    logic [5:0] CoeffIndex;
    logic signed [15:0] CoeffData;
    logic AdcValid, AdcReady, AdcActive, InjectValid, InjectReady, InputValid, InputReady;
    logic [2:0] AdcError;
    logic signed [15:0] AdcSamples [0:7], InjectData [0:7], InputData [0:7], Results [0:7];
    logic [31:0] AdcFrame, InjectFrame, InputFrame, ResultFrame;
    logic ResultValid, ResultReady, FirBusy;
    logic [7:0] ResultChannels, ResultSaturated;
    logic NetworkCommit, NetworkReady;
    logic [175:0] NetworkData, NetConfig, FrameData, NetFrame;
    logic FifoValid, FifoReady, NetDone;
    logic [31:0] Issued, Completed, CompletedGray, Sent;
    (* ASYNC_REG = "TRUE" *) logic [31:0] CompletedMeta, CompletedSync;

    assign Busy = AdcActive || FirBusy || InjectValid || Issued != Sent || !NetworkReady || ConsoleValid;
    assign InputValid = TestMode ? InjectValid : AdcValid;
    assign InputFrame = TestMode ? InjectFrame : AdcFrame;
    assign InjectReady = TestMode && InputReady;
    assign AdcReady = !TestMode && InputReady;
    for (genvar Channel = 0; Channel < 8; Channel++) begin : GSamples
        assign InputData[Channel] = TestMode ? InjectData[Channel] : AdcSamples[Channel];
        assign FrameData[127-16*Channel -: 16] = Results[Channel];
    end

    assign FrameData[175:128] = {ResultFrame, ResultChannels, ResultSaturated};
    assign Sent[31] = CompletedSync[31];
    for (genvar Bit = 0; Bit < 31; Bit++) begin : GDecode
        assign Sent[Bit] = ^CompletedSync[31:Bit];
    end

    // 排空判断使用功能性的发送序号；统计模块关闭不影响停机行为。

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            Issued <= 0;
            CompletedMeta <= 0;
            CompletedSync <= 0;
        end else begin
            if (QueueValid && FifoSourceReady) Issued <= Issued + 1;
            CompletedMeta <= CompletedGray;
            CompletedSync <= CompletedMeta;
        end
    end

    always_ff @(posedge NetClk or negedge NetResetN) begin
        if (!NetResetN) begin
            Completed <= 0;
            CompletedGray <= 0;
        end else if (NetDone) begin
            Completed <= Completed + 1;
            CompletedGray <= ((Completed + 1) >> 1) ^ (Completed + 1);
        end
    end

    AdcReader UAdc (
        .Clk(ACLK),
        .ResetN(ARESETn),
        .Run(Run && !TestMode && Configured && !ConfigError),
        .ClearStatus,
        .AdcData,
        .AdcBusy,
        .AdcFirst,
        .AdcCsN,
        .AdcReadN,
        .AdcConvst,
        .AdcReset,
        .MValid(AdcValid),
        .MReady(AdcReady),
        .Samples(AdcSamples),
        .FrameId(AdcFrame),
        .Busy(AdcActive),
        .Error(AdcError)
    );

    FirScheduler UFir (
        .Clk(ACLK),
        .ResetN(ARESETn),
        .Run(Run || AdcActive || InjectValid),
        .SValid(InputValid),
        .SReady(InputReady),
        .Samples(InputData),
        .SFrameId(InputFrame),
        .MValid(ResultValid),
        .MReady(ResultReady),
        .Results,
        .MChannels(ResultChannels),
        .MSaturated(ResultSaturated),
        .MFrameId(ResultFrame),
        .ChannelValid,
        .ChannelReady,
        .ChannelIndex,
        .ChannelEnable,
        .ChannelSegments,
        .CoeffValid,
        .CoeffReady,
        .CoeffChannel(ChannelIndex),
        .CoeffSegment,
        .CoeffIndex,
        .CoeffData,
        .StateClearValid,
        .StateClearReady,
        .StateClearChannel(ChannelIndex),
        .ClearStatus,
        .Configured,
        .ConfigError,
        .Busy(FirBusy)
    );

    NetworkConfig UConfig (
        .Clk(ACLK),
        .ResetN(ARESETn),
        .Commit(NetworkCommit),
        .Ready(NetworkReady),
        .ConfigData(NetworkData),
        .NetClk,
        .NetResetN,
        .NetConfig
    );

    FrameFifo UFrames (
        .SClk(ACLK),
        .SResetN(ARESETn),
        .SValid(QueueValid),
        .SReady(FifoSourceReady),
        .SData(QueueData),
        .MClk(NetClk),
        .MResetN(NetResetN),
        .MValid(FifoValid),
        .MReady(FifoReady),
        .MData(NetFrame)
    );

    UdpTransmitter #(.EnableConsole(1'b1)) UTransmitter (
        .Clk(NetClk),
        .ResetN(NetResetN),
        .SValid(FifoValid),
        .SReady(FifoReady),
        .SData(NetFrame),
        .ConfigData(NetConfig),
        .TxValid,
        .TxData,
        .Done(NetDone)
    );



    AppRegisters URegisters (
        .Clk(ACLK),
        .ResetN(ARESETn),
        .WriteValid(WriteValid && !ConsoleWrite && !SdWrite && !CommandWrite),
        .WriteAddr,
        .WriteData,
        .WriteError(RegisterWriteError),
        .ReadAddr,
        .ReadData(RegisterReadData),
        .ReadError(RegisterReadError),
        .Run,
        .TestMode,
        .Busy,
        .Configured,
        .ConfigError,
        .AdcError,
        .ClearStatus,
        .ChannelValid,
        .ChannelReady,
        .ChannelIndex,
        .ChannelEnable,
        .ChannelSegments,
        .CoeffValid,
        .CoeffReady,
        .CoeffSegment,
        .CoeffIndex,
        .CoeffData,
        .StateClearValid,
        .StateClearReady,
        .NetworkCommit,
        .NetworkReady,
        .NetworkData,
        .InjectValid,
        .InjectReady,
        .InjectData,
        .InjectFrame,
        .ResultValid(ResultValid && ResultReady),
        .Results,
        .ResultFrame,
        .ResultChannels,
        .ResultSaturated,
        .Sent,
        .Irq
    );

    AxiRegisterBus UBus (
        .Clk(ACLK),
        .ResetN(ARESETn),
        .SAwValid,
        .SAwReady,
        .SAwAddr,
        .SAwSize,
        .SAwBurst,
        .SAwLen,
        .SWValid,
        .SWReady,
        .SWData,
        .SWLast,
        .SBValid,
        .SBReady,
        .SBResp,
        .SArValid,
        .SArReady,
        .SArAddr,
        .SArSize,
        .SArBurst,
        .SArLen,
        .SRValid,
        .SRReady,
        .SRData,
        .SRResp,
        .SRLast,
        .WriteValid,
        .WriteAddr,
        .WriteData,
        .WriteError,
        .ReadAddr,
        .ReadData,
        .ReadError
    );

endmodule

`default_nettype wire

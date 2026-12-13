`default_nettype none

// 单套分段阵列：接收任务、同步预取、并行计算、输出。
// 当前任务持有通道/段/样本/标签直到输出完成，存储等待不改变历史语义。
module FirPool (
    input  logic                           Clk,
    input  logic                           ResetN,
    input  logic                           Run,
    input  logic        [4:0]              ChannelSegments [0:7],
    input  logic                           SValid,
    output logic                           SReady,
    input  logic        [2:0]              SChannel,
    input  logic                           SBank,
    input  logic signed [15:0]             SampleData,
    output logic                           MValid,
    input  logic                           MReady,
    output logic        [2:0]              MChannel,
    output logic                           MBank,
    output logic signed [15:0]             MData,
    output logic signed [42:0]             MRaw,
    output logic                           MSaturated,
    input  logic                           CoeffValid,
    output logic                           CoeffReady,
    input  logic        [2:0]              CoeffChannel,
    input  logic        [2:0]              CoeffSegment,
    input  logic        [5:0]              CoeffIndex,
    input  logic signed [15:0]             CoeffData,
    input  logic                           StateClearValid,
    output logic                           StateClearReady,
    input  logic        [2:0]              StateClearChannel,
    input  logic                           ClearStatus,
    output logic        [7:0]              ConfiguredChannels,
    output logic                           ConfigError,
    output logic                           Busy
);
    typedef enum logic [1:0] {Idle, Fetch, Launch, Result} StateT;
    StateT State;
    logic [4:0]              Segments;
    logic [2:0]              JobChannel;
    logic                    JobBank, InputFire;
    logic [4:0]              InputReady, OutputValid, UnitBusy;
    logic signed [39:0]      Partial [0:4];
    logic                    SampleFire, AllValid, SumReady, SumValid, SumBusy;
    logic                    QuantizeReady, BufferReady, BufferValid, BufferBusy;
    logic                    LoadValid;
    logic [2:0]              LoadSegment;
    logic [5:0]              LoadIndex;
    logic signed [15:0]      LoadSamples [0:3], LoadCoefficients [0:3];
    logic signed [42:0]      SumData;

    assign SReady = State == Idle && BufferReady;
    assign InputFire = SValid && SReady;
    assign SampleFire = State == Launch && BufferValid && (&InputReady);
    assign AllValid = &OutputValid;
    assign Busy = State != Idle || BufferBusy || (|UnitBusy) || SumBusy || MValid;
    assign MChannel = JobChannel;
    assign MBank = JobBank;

    FirBuffer UBuffer (
        .Clk, .ResetN, .Run (Run || State != Idle), .ChannelSegments,
        .SValid (InputFire), .SReady (BufferReady), .SChannel, .SampleData,
        .MValid (BufferValid), .MReady (SampleFire),
        .LoadValid, .LoadSegment, .LoadIndex, .LoadSamples, .LoadCoefficients,
        .CoeffValid, .CoeffReady, .CoeffChannel, .CoeffSegment, .CoeffIndex, .CoeffData,
        .StateClearValid, .StateClearReady, .StateClearChannel, .ClearStatus,
        .ConfiguredChannels, .ConfigError, .Busy (BufferBusy)
    );

    for (genvar Segment = 0; Segment < 5; Segment++) begin : GSegment
        localparam int unsigned Taps = Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
        FirSegment #(.TapCount(Taps)) UUnit (
            .Clk, .ResetN,
            .LoadValid        (LoadValid && LoadSegment == 3'(Segment)),
            .LoadIndex, .LoadSamples, .LoadCoefficients,
            .SValid           (SampleFire),
            .SReady           (InputReady[Segment]),
            .SActive          (Segments[Segment]),
            .MValid           (OutputValid[Segment]),
            .MReady           (SumReady && AllValid),
            .MData            (Partial[Segment]),
            .Busy             (UnitBusy[Segment])
        );
    end

    FirSum USum (
        .Clk         (Clk),
        .ResetN      (ResetN),
        .SValid      (AllValid),
        .SReady      (SumReady),
        .PartialData (Partial),
        .MValid      (SumValid),
        .MReady      (QuantizeReady),
        .MData       (SumData),
        .Busy        (SumBusy)
    );
    FirQuantize UOutput (
        .Clk        (Clk),
        .ResetN     (ResetN),
        .SValid     (SumValid),
        .SReady     (QuantizeReady),
        .RawData    (SumData),
        .MValid     (MValid),
        .MReady     (MReady),
        .MData      (MData),
        .MRaw       (MRaw),
        .MSaturated (MSaturated)
    );

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            State <= Idle;
            Segments <= 0;
            JobChannel <= 0;
            JobBank <= 0;
        end else begin
            case (State)
                Idle: if (InputFire) begin
                    Segments <= ChannelSegments[SChannel];
                    JobChannel <= SChannel;
                    JobBank <= SBank;
                    State <= Fetch;
                end
                Fetch: if (BufferValid && (&InputReady)) State <= Launch;
                Launch: if (SampleFire) State <= Result;
                Result: if (MValid && MReady) State <= Idle;
                default: State <= Idle;
            endcase
        end
    end

endmodule

`default_nettype wire

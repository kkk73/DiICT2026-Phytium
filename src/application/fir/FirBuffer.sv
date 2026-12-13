`default_nettype none

// 所有段从同一个同步缓冲取样。新样本每通道只写一次，不在段间搬运延迟样本。
// 四个bank每拍返回四对样本/系数；计算窗口装满后才允许发起原并行阵列。
module FirBuffer (
    input  logic                     Clk,
    input  logic                     ResetN,
    input  logic                     Run,
    input  logic [4:0]               ChannelSegments [0:7],
    input  logic                     SValid,
    output logic                     SReady,
    input  logic [2:0]               SChannel,
    input  logic signed [15:0]       SampleData,
    output logic                     MValid,
    input  logic                     MReady,
    output logic                     LoadValid,
    output logic [2:0]               LoadSegment,
    output logic [5:0]               LoadIndex,
    output logic signed [15:0]       LoadSamples [0:3],
    output logic signed [15:0]       LoadCoefficients [0:3],
    input  logic                     CoeffValid,
    output logic                     CoeffReady,
    input  logic [2:0]               CoeffChannel,
    input  logic [2:0]               CoeffSegment,
    input  logic [5:0]               CoeffIndex,
    input  logic signed [15:0]       CoeffData,
    input  logic                     StateClearValid,
    output logic                     StateClearReady,
    input  logic [2:0]               StateClearChannel,
    input  logic                     ClearStatus,
    output logic [7:0]               ConfiguredChannels,
    output logic                     ConfigError,
    output logic                     Busy
);
    // 四个长通道各128字，四个短通道各64字，共768字；系数使用同样的地址布局。
    localparam int unsigned Rows = 192;
    typedef enum logic [2:0] {Idle, Fetch, Drain, Store, Prepared} StateT;
    StateT State;
    logic [81:0] Written [0:7];
    logic [6:0] Head [0:7], Count [0:7];
    logic [2:0] JobChannel, IssueSegment, CaptureSegment, NextSegment, FirstSegment;
    logic [4:0] JobSegments;
    logic [6:0] JobHead, JobCount, IssuePosition, Remaining;
    logic [3:0] IssueGroup, CaptureGroup, CaptureLive;
    logic [4:0] IssueCoeffRow;
    logic [1:0] CaptureRotation;
    logic IssueFirst, CaptureFirst, LastGroup;
    logic [2:0] AdvanceWords;
    logic [7:0] JobRowBase, ConfigWord;
    logic [8:0] ConfigRow;
    logic signed [15:0] JobSample;
    logic ReadEn, ReadValid, HasNext, CoeffFire, CoeffLegal;
    logic [8:0] HistoryAddr [0:3], CoeffAddr [0:3], WriteAddr [0:3];
    logic signed [15:0] HistoryData [0:3], CoeffReadData [0:3], WriteData [0:3];
    logic [3:0] WriteEn;

    function automatic int unsigned Length(input int unsigned Segment);
        return Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
    endfunction
    function automatic int unsigned CoeffBase(input int unsigned Segment);
        return Segment == 0 ? 0 : Segment == 1 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 80;
    endfunction
    // 通道起点在bank内已按行对齐，不需要完整字地址的除法或逐lane寻址。
    function automatic logic [7:0] ChannelRow(input logic [2:0] Channel);
        return Channel[2] ? {2'b10, Channel[1:0], 4'b0000} : {1'b0, Channel[1:0], 5'b00000};
    endfunction
    function automatic logic [4:0] CoeffRow(input logic [2:0] Segment);
        case (Segment)
            0: return 0;
            1: return 2;
            2: return 5;
            3: return 10;
            default: return 20;
        endcase
    endfunction
    function automatic logic [3:0] FinalGroup(input logic [2:0] Segment);
        return Segment < 2 ? 4'd2 : Segment == 2 ? 4'd4 : Segment == 3 ? 4'd9 : 4'd0;
    endfunction

    assign Busy = State != Idle;
    assign SReady = Run && !Busy && ConfiguredChannels[SChannel];
    assign MValid = State == Prepared;
    assign ReadEn = State == Fetch;
    assign LoadValid = ReadValid;
    assign LoadSegment = CaptureSegment;
    assign LoadIndex = {CaptureGroup, 2'b00};
    assign StateClearReady = !Run && !Busy;
    assign CoeffReady = !Run && !Busy && !StateClearValid;
    assign CoeffFire = CoeffValid && CoeffReady;
    assign CoeffLegal = CoeffSegment < 5 && !(CoeffChannel[2] && CoeffSegment >= 3) &&
                        int'(CoeffIndex) < Length(int'(CoeffSegment));

    assign ConfigWord = 8'(CoeffBase(int'(CoeffSegment))) + {2'b00, CoeffIndex};
    assign ConfigRow = 9'(Rows) + 9'(ChannelRow(CoeffChannel)) + 9'(ConfigWord[7:2]);
    assign JobRowBase = ChannelRow(JobChannel);
    assign LastGroup = IssueGroup == FinalGroup(IssueSegment);
    // 10-tap段的最后一组只消耗两个字，下一段从真实tap偏移继续。
    assign AdvanceWords = LastGroup && IssueSegment < 2 ? 3'd2 : 3'd4;

    // 配置地址按物理段固定；读取样本的偏移只累计实际启用段。
    always_comb begin
        for (int Channel = 0; Channel < 8; Channel++) begin
            ConfiguredChannels[Channel] = ChannelSegments[Channel] != 0 &&
                                          !(Channel >= 4 && (|ChannelSegments[Channel][4:3]));
            for (int Segment = 0; Segment < 5; Segment++) begin
                for (int Tap = 0; Tap < 40; Tap++) begin
                    if (Tap < Length(Segment) && ChannelSegments[Channel][Segment] &&
                        !Written[Channel][CoeffBase(Segment)+Tap])
                        ConfiguredChannels[Channel] = 1'b0;
                end
            end
        end
        FirstSegment = 0;
        NextSegment = 0;
        HasNext = 0;
        for (int Segment = 4; Segment >= 0; Segment--) begin
            if (ChannelSegments[SChannel][Segment]) FirstSegment = 3'(Segment);
            if (Segment > int'(IssueSegment) && JobSegments[Segment]) begin
                NextSegment = 3'(Segment);
                HasNext = 1;
            end
        end
    end

    // 每个bank的地址和写使能固定连接。历史连续倒序读取，系数连续正序读取。
    // 同一段内只更新行指针，bank排列只取决于段起点的低两位。
    for (genvar Bank = 0; Bank < 4; Bank++) begin : GAddress
        logic [4:0] SampleRow, CoefficientRow;
        assign SampleRow = (IssuePosition[6:2] - 5'(Bank > int'(IssuePosition[1:0]))) &
                           (JobChannel[2] ? 5'd15 : 5'd31);
        assign CoefficientRow = IssueCoeffRow + 5'(IssueSegment == 1 && Bank < 2);
        assign HistoryAddr[Bank] = 9'(JobRowBase) + 9'(SampleRow);
        assign CoeffAddr[Bank] = 9'(Rows) + 9'(JobRowBase) + 9'(CoefficientRow);
        assign WriteEn[Bank] = CoeffFire && CoeffLegal
                            ? ConfigWord[1:0] == 2'(Bank)
                            : State == Store && JobHead[1:0] == 2'(Bank);
        assign WriteAddr[Bank] = CoeffFire ? ConfigRow : 9'(JobRowBase) + 9'(JobHead[6:2]);
        assign WriteData[Bank] = CoeffFire ? CoeffData : JobSample;
    end

    for (genvar Lane = 0; Lane < 4; Lane++) begin : GRead
        wire [1:0] SampleBank = CaptureRotation - 2'(Lane);
        // 仅10B系数起点不按四字对齐；其余四段无须系数bank旋转。
        assign LoadCoefficients[Lane] = CaptureSegment == 1 ? CoeffReadData[(Lane+2)%4] : CoeffReadData[Lane];
        assign LoadSamples[Lane] = CaptureFirst && Lane == 0 ? JobSample
                                : CaptureLive[Lane] ? HistoryData[SampleBank] : 16'sd0;
    end

    for (genvar Bank = 0; Bank < 4; Bank++) begin : GMemory
        FirMemory #(.Depth(2*Rows)) UMemory (
            .Clk, .ReadEn,
            .HistoryAddr (HistoryAddr[Bank]),
            .CoeffAddr   (CoeffAddr[Bank]),
            .HistoryData (HistoryData[Bank]),
            .CoeffData   (CoeffReadData[Bank]),
            .WriteEn     (WriteEn[Bank]),
            .WriteAddr   (WriteAddr[Bank]),
            .WriteData   (WriteData[Bank])
        );
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            State <= Idle;
            JobChannel <= 0;
            JobSegments <= 0;
            JobHead <= 0;
            JobCount <= 0;
            JobSample <= 0;
            IssueSegment <= 0;
            IssueGroup <= 0;
            IssuePosition <= 0;
            IssueCoeffRow <= 0;
            Remaining <= 0;
            IssueFirst <= 0;
            ReadValid <= 0;
            CaptureSegment <= 0;
            CaptureGroup <= 0;
            CaptureLive <= 0;
            CaptureRotation <= 0;
            CaptureFirst <= 0;
            ConfigError <= 0;
            for (int Channel = 0; Channel < 8; Channel++) begin
                Written[Channel] <= 0;
                Head[Channel] <= 0;
                Count[Channel] <= 0;
            end
        end else begin
            ReadValid <= ReadEn;
            if (ReadEn) begin
                CaptureSegment <= IssueSegment;
                CaptureGroup <= IssueGroup;
                CaptureRotation <= IssuePosition[1:0];
                CaptureFirst <= IssueFirst;
                for (int Lane = 0; Lane < 4; Lane++)
                    CaptureLive[Lane] <= Remaining > 7'(Lane);
            end
            case (State)
                Idle: if (SValid && SReady) begin
                    JobChannel <= SChannel;
                    JobSegments <= ChannelSegments[SChannel];
                    JobHead <= Head[SChannel];
                    JobCount <= Count[SChannel];
                    JobSample <= SampleData;
                    IssueSegment <= FirstSegment;
                    IssueGroup <= 0;
                    IssuePosition <= Head[SChannel];
                    IssueCoeffRow <= CoeffRow(FirstSegment);
                    Remaining <= Count[SChannel] + 7'd1;
                    IssueFirst <= 1;
                    State <= Fetch;
                end
                Fetch: begin
                    IssueFirst <= 0;
                    IssuePosition <= (IssuePosition - 7'(AdvanceWords)) &
                                     (JobChannel[2] ? 7'd63 : 7'd127);
                    Remaining <= Remaining > 7'(AdvanceWords) ? Remaining - 7'(AdvanceWords) : 7'd0;
                    if (LastGroup) begin
                        if (HasNext) begin
                            IssueSegment <= NextSegment;
                            IssueCoeffRow <= CoeffRow(NextSegment);
                            IssueGroup <= 0;
                        end else State <= Drain;
                    end else begin
                        IssueGroup <= IssueGroup + 1'b1;
                        IssueCoeffRow <= IssueCoeffRow + 1'b1;
                    end
                end
                Drain: State <= Store; // 最后一次同步读已返回并装入计算窗口。
                Store: begin
                    Head[JobChannel] <= 7'((int'(JobHead)+1) & (JobChannel[2] ? 63 : 127));
                    if (JobCount < (JobChannel[2] ? 7'd39 : 7'd81))
                        Count[JobChannel] <= JobCount + 1'b1;
                    State <= Prepared;
                end
                Prepared: if (MReady) State <= Idle;
                default: State <= Idle;
            endcase
            if (ClearStatus) ConfigError <= 0;
            if (CoeffFire) begin
                if (CoeffLegal) Written[CoeffChannel][CoeffBase(int'(CoeffSegment))+int'(CoeffIndex)] <= 1;
                else ConfigError <= 1;
            end
            if (StateClearValid && StateClearReady) begin
                Head[StateClearChannel] <= 0;
                Count[StateClearChannel] <= 0;
            end
        end
    end
endmodule

`default_nettype wire

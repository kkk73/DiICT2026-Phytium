`default_nettype none

// CPU 配置和测试入口。系数直接写各 FIR 段，不在寄存器层复制系数存储。
module AppRegisters (
    input  logic                Clk,
    input  logic                ResetN,
    input  logic                WriteValid,
    input  logic        [15:0]  WriteAddr,
    input  logic        [31:0]  WriteData,
    output logic                WriteError,
    input  logic        [15:0]  ReadAddr,
    output logic        [31:0]  ReadData,
    output logic                ReadError,
    output logic                Run,
    output logic                TestMode,
    input  logic                Busy,
    input  logic                Configured,
    input  logic                ConfigError,
    input  logic        [2:0]   AdcError,
    output logic                ClearStatus,
    output logic                ChannelValid,
    input  logic                ChannelReady,
    output logic        [2:0]   ChannelIndex,
    output logic                ChannelEnable,
    output logic        [4:0]   ChannelSegments,
    output logic                CoeffValid,
    input  logic                CoeffReady,
    output logic        [2:0]   CoeffSegment,
    output logic        [5:0]   CoeffIndex,
    output logic signed [15:0]  CoeffData,
    output logic                StateClearValid,
    input  logic                StateClearReady,
    output logic                NetworkCommit,
    input  logic                NetworkReady,
    output logic        [175:0] NetworkData,
    output logic                InjectValid,
    input  logic                InjectReady,
    output logic signed [15:0]  InjectData [0:7],
    output logic        [31:0]  InjectFrame,
    input  logic                ResultValid,
    input  logic signed [15:0]  Results [0:7],
    input  logic        [31:0]  ResultFrame,
    input  logic        [7:0]   ResultChannels,
    input  logic        [7:0]   ResultSaturated,
    input  logic        [31:0]  Sent,
    output logic                Irq
);
    logic [5:0] ChannelConfig [0:7];
    logic [8:0] CoeffAddress;
    logic [31:0] LastFrame;
    logic [15:0] LastFlags;
    logic signed [15:0] LastResults [0:7];
    logic [1:0] IrqPending, IrqEnable;
    logic [47:0] SourceMac, DestinationMac;
    logic [31:0] SourceIp, DestinationIp;
    logic [15:0] Port;
    logic NetworkDirty, CommandValid;
    logic ConfigAllowed, WriteKnown, WriteAllowed, BadChannel, BadCoefficient;

    assign ConfigAllowed = !Run && !Busy && NetworkReady;
    assign ChannelEnable = WriteData[0];
    assign ChannelSegments = WriteData[12:8];
    assign CoeffSegment = CoeffAddress[8:6];
    assign CoeffIndex = CoeffAddress[5:0];
    assign CoeffData = $signed(WriteData[15:0]);
    assign BadChannel = (WriteData & 32'hffffe0fe) != 0 ||
                        (WriteData[0] && WriteData[12:8] == 0) ||
                        (ChannelIndex[2] && (|WriteData[12:11]));

    assign BadCoefficient = CoeffSegment > 4 ||
        (ChannelIndex[2] && CoeffSegment >= 3) ||
        (CoeffSegment < 2 && CoeffIndex >= 10) ||
        (CoeffSegment == 2 && CoeffIndex >= 20) ||
        (CoeffSegment == 3 && CoeffIndex >= 40) ||
        (CoeffSegment == 4 && CoeffIndex >= 2);

    assign WriteError = !WriteKnown || !WriteAllowed;
    assign ChannelValid = WriteValid && WriteAddr == 16'h0014 && ConfigAllowed && !BadChannel;
    assign CoeffValid = WriteValid && WriteAddr == 16'h001c && ConfigAllowed && !BadCoefficient && WriteData[31:16] == 0;
    assign CommandValid = WriteValid && WriteAddr == 16'h0020 && ConfigAllowed &&
                          WriteData inside {32'd0, 32'd1, 32'd2, 32'd4};

    assign StateClearValid = CommandValid && WriteData[0];
    assign ClearStatus = CommandValid && WriteData[1];
    assign NetworkCommit = CommandValid && WriteData[2];
    assign NetworkData = {SourceMac, DestinationMac, SourceIp, DestinationIp, Port};
    assign Irq = |(IrqPending & IrqEnable);

    always_comb begin
        WriteKnown = 1'b1;
        WriteAllowed = 1'b1;
        case (WriteAddr)
            16'h0008: WriteAllowed = (WriteData & ~32'd3) == 0 &&
                (WriteData[1] == TestMode || ConfigAllowed) &&
                (!WriteData[0] || (Configured && NetworkReady && !NetworkDirty && !ConfigError && AdcError == 0));
            16'h0010: WriteAllowed = WriteData < 8;
            16'h0014: WriteAllowed = ConfigAllowed && ChannelReady && !BadChannel;
            16'h0018: WriteAllowed = WriteData < 512;
            16'h001c: WriteAllowed = ConfigAllowed && CoeffReady && !BadCoefficient && WriteData[31:16] == 0;
            16'h0020: WriteAllowed = ConfigAllowed && (WriteData & ~32'd7) == 0 &&
                ($countones(WriteData[2:0]) <= 1) && (!WriteData[0] || StateClearReady);
            16'h0024,16'h0028: WriteAllowed = WriteData < 4;
            16'h0048: WriteAllowed = ConfigAllowed && WriteData > 0 && WriteData < 65536;
            16'h004c,16'h0050,16'h0054,16'h005c: WriteAllowed = ConfigAllowed;
            16'h0058,16'h0060: WriteAllowed = ConfigAllowed && WriteData < 65536;
            16'h006c: WriteAllowed = TestMode && !InjectValid;
            16'h00b0: WriteAllowed = TestMode && Run && !InjectValid && WriteData == 1;
            default: begin
                WriteKnown = WriteAddr >= 16'h0070 && WriteAddr < 16'h0090 && WriteAddr[1:0] == 0;
                WriteAllowed = TestMode && !InjectValid && WriteData[31:16] == 0;
            end
        endcase
    end

    always_comb begin
        ReadData = 0;
        ReadError = 1'b0;
        case (ReadAddr)
            16'h0000: ReadData = 32'h41505031;
            16'h0004: ReadData = 32'h00010000;
            16'h0008: ReadData = {30'd0, TestMode, Run};
            16'h000c: ReadData = {26'd0, InjectValid, (NetworkReady && !NetworkDirty), (|AdcError), ConfigError, Busy, Configured};
            16'h0010: ReadData = {29'd0, ChannelIndex};
            16'h0014: ReadData = {19'd0, ChannelConfig[ChannelIndex][5:1], 7'd0, ChannelConfig[ChannelIndex][0]};
            16'h0018: ReadData = {23'd0, CoeffAddress};
            16'h001c,16'h0020,16'h00b0: ReadData = 0;
            16'h0024: ReadData = {30'd0, IrqPending};
            16'h0028: ReadData = {30'd0, IrqEnable};
            16'h002c: ReadData = 360;
            16'h0030: ReadData = LastFrame;
            16'h0034: ReadData = {16'd0, LastFlags};
            16'h0038: ReadData = 0; // 原统计地址保留，功能版读零。
            16'h003c: ReadData = 0; // 原统计地址保留，功能版读零。
            16'h0040: ReadData = 0; // 原统计地址保留，功能版读零。
            16'h0044: ReadData = Sent;
            16'h0048: ReadData = {16'd0, Port};
            16'h004c: ReadData = SourceIp;
            16'h0050: ReadData = DestinationIp;
            16'h0054: ReadData = SourceMac[31:0];
            16'h0058: ReadData = {16'd0, SourceMac[47:32]};
            16'h005c: ReadData = DestinationMac[31:0];
            16'h0060: ReadData = {16'd0, DestinationMac[47:32]};
            16'h0064: ReadData = 72000000;
            16'h0068: ReadData = {29'd0, AdcError};
            16'h006c: ReadData = InjectFrame;
            16'h00b4: ReadData = 0; // 原统计地址保留，功能版读零。
            default: begin
                if (ReadAddr >= 16'h0070 && ReadAddr < 16'h0090 && ReadAddr[1:0] == 0)
                    ReadData = {16'd0, InjectData[ReadAddr[4:2] ^ 3'd4]};
                else if (ReadAddr >= 16'h0090 && ReadAddr < 16'h00b0 && ReadAddr[1:0] == 0)
                    ReadData = {{16{LastResults[ReadAddr[4:2] ^ 3'd4][15]}}, LastResults[ReadAddr[4:2] ^ 3'd4]};
                else ReadError = 1'b1;
            end
        endcase
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Run <= 1'b0;
            TestMode <= 1'b0;
            ChannelIndex <= 0;
            CoeffAddress <= 0;
            InjectValid <= 1'b0;
            InjectFrame <= 0;
            LastFrame <= 0;
            LastFlags <= 0;
            IrqPending <= 0;
            IrqEnable <= 0;
            SourceMac <= 48'h001122334455;
            DestinationMac <= 48'hffffffffffff;
            SourceIp <= 32'hc0a80004;
            DestinationIp <= 32'hc0a800ff;
            Port <= 16'd8080;
            NetworkDirty <= 1'b0;
            for (int Index = 0; Index < 8; Index++) begin
                ChannelConfig[Index] <= 0;
                InjectData[Index] <= 0;
                LastResults[Index] <= 0;
            end
        end else begin
            if (InjectValid && InjectReady)
                InjectValid <= 1'b0;
            if (WriteValid && !WriteError) begin
                case (WriteAddr)
                    16'h0008: begin
                        Run <= WriteData[0];
                        TestMode <= WriteData[1];
                    end
                    16'h0010: ChannelIndex <= WriteData[2:0];
                    16'h0014: ChannelConfig[ChannelIndex] <= {WriteData[12:8], WriteData[0]};
                    16'h0018: CoeffAddress <= WriteData[8:0];
                    16'h0024: IrqPending <= IrqPending & ~WriteData[1:0];
                    16'h0028: IrqEnable <= WriteData[1:0];
                    16'h0048: Port <= WriteData[15:0];
                    16'h004c: SourceIp <= WriteData;
                    16'h0050: DestinationIp <= WriteData;
                    16'h0054: SourceMac[31:0] <= WriteData;
                    16'h0058: SourceMac[47:32] <= WriteData[15:0];
                    16'h005c: DestinationMac[31:0] <= WriteData;
                    16'h0060: DestinationMac[47:32] <= WriteData[15:0];
                    16'h006c: InjectFrame <= WriteData;
                    16'h00b0: InjectValid <= 1'b1;
                    default: if (WriteAddr >= 16'h0070 && WriteAddr < 16'h0090)
                        InjectData[WriteAddr[4:2] ^ 3'd4] <= $signed(WriteData[15:0]);
                endcase
            end
            if (WriteValid && !WriteError && WriteAddr >= 16'h0048 && WriteAddr <= 16'h0060)
                NetworkDirty <= 1'b1;
            if (NetworkCommit)
                NetworkDirty <= 1'b0;
            if (ResultValid) begin
                LastFrame <= ResultFrame;
                LastFlags <= {ResultSaturated, ResultChannels};
                for (int Index = 0; Index < 8; Index++)
                    LastResults[Index] <= Results[Index];
                IrqPending[0] <= 1'b1;
            end
            if (ConfigError || (|AdcError) || (WriteValid && WriteError))
                IrqPending[1] <= 1'b1;
        end
    end

endmodule

`default_nettype wire

`default_nettype none

// 六组待执行配置保持独立；payload期间不写回地址和长度。
// 当前任务用寄存的独热选择回报完成，避免通道编号穿过宽更新选择器。
module DmaRegisters #(parameter int DataBits = 32) (
    input  logic         Clk,
    input  logic         ResetN,
    input  logic [31:0]  ReadAddr,
    output logic [31:0]  ReadData,
    input  logic         WriteCommit,
    input  logic [31:0]  WriteAddr,
    input  logic [31:0]  WriteData,
    output logic         WriteAllowed,
    output logic [31:0]  Source [0:5],
    output logic [31:0]  Destination [0:5],
    output logic [31:0]  Length [0:5],
    output logic [31:0]  Config [0:5],
    output logic [31:0]  Descriptor [0:5],
    output logic [5:0]   Running,
    output logic         GlobalEnable,
    output logic         PerfClear,
    output logic         Irq,
    input  logic [2:0]   NextChannel,
    input  logic [2:0]   ActiveChannel,
    input  logic         Active,
    input  logic [5:0]   FinishSelect,
    input  logic         Finish,
    input  logic         FinishError,
    input  logic [3:0]   FinishCode,
    input  logic [31:0]  FinishNext,
    input  logic         FinishDoneIrq,
    input  logic         FinishErrorIrq,
    input  logic [31:0]  TotalPayload,
    input  logic [31:0]  TotalReadBeats,
    input  logic [31:0]  TotalWriteBeats,
    input  logic [31:0]  TotalWaitCycles,
    input  logic [31:0]  PerfCount [0:20]
);
    logic [5:0]        Done, Error, DonePending, ErrorPending, DoneEnable, ErrorEnable;
    logic [3:0]        ErrorCode [0:5];
    logic [2:0]        WriteChannel, ReadChannel;
    logic              WriteChannelValid, ReadChannelValid;
    logic [6:0]        WriteOffset, ReadOffset;

    assign WriteChannelValid = WriteAddr[31:10] == 22'(32'h4003_0000 >> 10) &&
                               WriteAddr[9:7] >= 2 && WriteAddr[1:0] == 0;
    assign ReadChannelValid = ReadAddr[31:10] == 22'(32'h4003_0000 >> 10) &&
                              ReadAddr[9:7] >= 2 && ReadAddr[1:0] == 0;
    assign WriteChannel = WriteChannelValid ? WriteAddr[9:7] - 3'd2 : 3'd0;
    assign ReadChannel = ReadChannelValid ? ReadAddr[9:7] - 3'd2 : 3'd0;
    assign WriteOffset = WriteAddr[6:0];
    assign ReadOffset = ReadAddr[6:0];
    assign PerfClear = WriteCommit && WriteAddr[11:0] == 12'h008 && WriteData[1];
    assign Irq = |(DonePending & DoneEnable) || |(ErrorPending & ErrorEnable);

    always_comb begin
        WriteAllowed = 1'b0;
        if (WriteChannelValid && !Running[WriteChannel]) begin
            case (WriteOffset)
                7'h00, 7'h04, 7'h08, 7'h0c, 7'h10: WriteAllowed = 1'b1;
                7'h20: WriteAllowed = WriteData == 0 || WriteData == 1 || WriteData == 8;
                default: begin end
            endcase
        end else if (WriteAddr[31:8] == 24'h400300 && WriteAddr[1:0] == 0) begin
            case (WriteAddr[7:0])
                8'h08, 8'h10, 8'h14, 8'h18, 8'h1c: WriteAllowed = 1'b1;
                default: begin end
            endcase
        end
    end

    always_comb begin
        ReadData = 0;
        if (ReadChannelValid) begin
            case (ReadOffset)
                7'h00, 7'h28: ReadData = Source[ReadChannel];
                7'h04, 7'h2c: ReadData = Destination[ReadChannel];
                7'h08, 7'h30: ReadData = Length[ReadChannel];
                7'h0c: ReadData = Config[ReadChannel];
                7'h10, 7'h34: ReadData = Descriptor[ReadChannel];
                7'h24: begin
                    ReadData[1] = Running[ReadChannel];
                    ReadData[4] = Done[ReadChannel];
                    ReadData[5] = Error[ReadChannel];
                    ReadData[6] = Config[ReadChannel][6];
                end
                7'h50: ReadData = {28'd0, ErrorCode[ReadChannel]};
                default: begin end // Removed loop, progress and descriptor-count fields read zero.
            endcase
        end else if (ReadAddr[31:8] == 24'h400300) begin
            case (ReadAddr[7:0])
                8'h00: ReadData = 32'h444d_4136;
                8'h04: ReadData = 32'h0004_0000;
                8'h08: ReadData = {30'd0, GlobalEnable, 1'b0};
                8'h0c: ReadData = {10'd0, Error, 10'd0, Running};
                8'h10: ReadData = {26'd0, DonePending};
                8'h14: ReadData = {26'd0, ErrorPending};
                8'h18: ReadData = {26'd0, DoneEnable};
                8'h1c: ReadData = {26'd0, ErrorEnable};
                8'h20: ReadData = {18'd0, (ErrorPending & ErrorEnable), 2'd0,
                                  (DonePending & DoneEnable)};
                8'h24: ReadData = {15'd0, Active, 5'd0, NextChannel, 5'd0, ActiveChannel};
                8'h28: ReadData = TotalPayload;
                8'h2c: ReadData = TotalReadBeats;
                8'h30: ReadData = TotalWriteBeats;
                8'h34: ReadData = TotalWaitCycles;
                8'h8c: ReadData = 32'(DataBits);
                default: if (ReadAddr[7:0] >= 8'h38 && ReadAddr[7:0] <= 8'h88 &&
                             ReadAddr[1:0] == 0)
                    ReadData = PerfCount[5'((ReadAddr[7:0] - 8'h38) >> 2)];
            endcase
        end
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            GlobalEnable <= 0;
            Running <= 0; Done <= 0; Error <= 0;
            DonePending <= 0; ErrorPending <= 0;
            DoneEnable <= 0; ErrorEnable <= 0;
            for (int Channel = 0; Channel < 6; Channel++) begin
                Source[Channel] <= 0; Destination[Channel] <= 0;
                Length[Channel] <= 0; Config[Channel] <= 0; Descriptor[Channel] <= 0;
                ErrorCode[Channel] <= 0;
            end
        end else begin
            if (WriteCommit) begin
                case (WriteAddr[11:0])
                    12'h008: if (WriteData[0]) GlobalEnable <= 1;
                    12'h010: DonePending <= DonePending & ~WriteData[5:0];
                    12'h014: ErrorPending <= ErrorPending & ~WriteData[5:0];
                    12'h018: DoneEnable <= WriteData[5:0];
                    12'h01c: ErrorEnable <= WriteData[5:0];
                    default: begin end
                endcase
            end
            for (int Channel = 0; Channel < 6; Channel++) begin
                if (WriteCommit && WriteChannelValid && WriteChannel == 3'(Channel)) begin
                    case (WriteOffset)
                        7'h00: Source[Channel] <= WriteData;
                        7'h04: Destination[Channel] <= WriteData;
                        7'h08: Length[Channel] <= WriteData;
                        7'h0c: Config[Channel] <= WriteData;
                        7'h10: Descriptor[Channel] <= WriteData;
                        7'h20: begin
                            if (WriteData == 1) begin
                                Running[Channel] <= 1;
                                Done[Channel] <= 0; Error[Channel] <= 0; ErrorCode[Channel] <= 0;
                            end else if (WriteData == 8) begin
                                Done[Channel] <= 0; Error[Channel] <= 0; ErrorCode[Channel] <= 0;
                            end
                        end
                        default: begin end
                    endcase
                end
                // Completion wins over a simultaneous W1C acknowledgement.
                if (Finish && FinishSelect[Channel]) begin
                    if (!FinishError && FinishNext != 0) begin
                        Descriptor[Channel] <= FinishNext;
                    end else begin
                        Running[Channel] <= 0;
                        if (FinishError) begin
                            Error[Channel] <= 1;
                            ErrorCode[Channel] <= FinishCode;
                            if (FinishErrorIrq) ErrorPending[Channel] <= 1;
                        end else begin
                            Done[Channel] <= 1;
                            if (FinishDoneIrq) DonePending[Channel] <= 1;
                        end
                    end
                end
            end
        end
    end
endmodule

`default_nettype wire

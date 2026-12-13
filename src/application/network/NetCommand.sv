`default_nettype none

// 一条命令先完整验证，再经小型异步FIFO送到CPU域的命令RAM。
// CPU读完确认前不接收下一条，防止坏包、半包或新命令覆盖当前内容。
module NetCommand (
    input  logic        Clk,
    input  logic        ResetN,
    input  logic        RxClk,
    input  logic        RxResetN,
    input  logic        RxValid,
    input  logic        RxError,
    input  logic [7:0]  RxData,
    input  logic        WriteValid,
    input  logic [15:0] WriteAddr,
    input  logic [31:0] WriteData,
    output logic        WriteError,
    input  logic [15:0] ReadAddr,
    output logic [31:0] ReadData,
    output logic        ReadError
);
    (* ram_style = "distributed" *) logic [7:0] RxMemory [0:255];
    (* ram_style = "distributed" *) logic [7:0] CpuMemory [0:255];
    logic Request, Acknowledge, PayloadWrite, PacketValid, Sending, Ready;
    logic [7:0] PayloadAddr, PayloadData, PacketLength, Length, ReadIndex, SendIndex, FillIndex, SendLength;
    (* ASYNC_REG = "TRUE" *) logic AcknowledgeMeta, AcknowledgeSync;
    logic ByteValid, ByteReady, SourceReady, BytePending;
    logic [8:0] ByteData, ByteHold;
    wire Available = Request == AcknowledgeSync && !Sending;
    wire SourceLast = SendIndex + 1'b1 == SendLength;

    UdpReceiver UReceiver (
        .Clk(RxClk), .ResetN(RxResetN), .RxValid, .RxError, .RxData, .Available,
        .PayloadWrite, .PayloadAddr, .PayloadData, .PacketValid, .PacketLength
    );
    FrameFifo #(.Width(9), .AddrBits(4)) UBytes (
        .SClk(RxClk), .SResetN(RxResetN), .SValid(Sending), .SReady(SourceReady),
        .SData({SourceLast, RxMemory[SendIndex]}),
        .MClk(Clk), .MResetN(ResetN), .MValid(ByteValid), .MReady(ByteReady), .MData(ByteData)
    );
    assign ByteReady = !Ready;
    always_ff @(posedge RxClk) begin
        if (PayloadWrite) RxMemory[PayloadAddr] <= PayloadData;
    end
    // FIFO出口先在CPU时钟下锁存，后级RAM写入和Last控制只使用本域寄存器。
    always_ff @(posedge Clk) begin
        if (ByteValid && ByteReady) ByteHold <= ByteData;
        if (BytePending) CpuMemory[FillIndex] <= ByteHold[7:0];
    end
    always_ff @(posedge RxClk or negedge RxResetN) begin
        if (!RxResetN) begin
            Request <= 0;
            SendLength <= 0;
            Sending <= 0;
            SendIndex <= 0;
            AcknowledgeMeta <= 0;
            AcknowledgeSync <= 0;
        end else begin
            AcknowledgeMeta <= Acknowledge;
            AcknowledgeSync <= AcknowledgeMeta;
            if (PacketValid) begin
                SendLength <= PacketLength;
                SendIndex <= 0;
                Sending <= 1;
                Request <= !Request;
            end else if (Sending && SourceReady) begin
                if (SourceLast) Sending <= 0;
                else SendIndex <= SendIndex + 1'b1;
            end
        end
    end
    always_comb begin
        ReadError = !(ReadAddr inside {16'h0140,16'h0144,16'h0148,16'h014c});
        ReadData = 0;
        case (ReadAddr)
            16'h0140: ReadData = {16'd0, Ready ? Length : 8'd0, 7'd0, Ready};
            16'h0144: ReadData = {24'd0, ReadIndex};
            16'h0148: ReadData = Ready && ReadIndex < Length ? {24'd0, CpuMemory[ReadIndex]} : 0;
            default: begin end
        endcase
        WriteError = 1;
        case (WriteAddr)
            16'h0144: WriteError = WriteData >= 192;
            16'h014c: WriteError = !Ready || WriteData != 1;
            default: begin end
        endcase
    end
    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Acknowledge <= 0;
            BytePending <= 0;
            Ready <= 0;
            Length <= 0;
            ReadIndex <= 0;
            FillIndex <= 0;
        end else begin
            BytePending <= ByteValid && ByteReady;
            if (BytePending) begin
                if (ByteHold[8]) begin
                    Length <= FillIndex + 1'b1;
                    FillIndex <= 0;
                    Ready <= 1;
                end else FillIndex <= FillIndex + 1'b1;
            end
            if (WriteValid && !WriteError) begin
                if (WriteAddr == 16'h0144) ReadIndex <= WriteData[7:0];
                if (WriteAddr == 16'h014c) begin
                    Acknowledge <= !Acknowledge;
                    Ready <= 0;
                end
            end
        end
    end
endmodule
`default_nettype wire

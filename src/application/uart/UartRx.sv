// UART synchronizer and 16x oversampling receiver. Frame completion and
// framing/parity events are combinational from the same state as the FIFO
// push, preserving their original cycle alignment.
module UartRx (
    input logic         Clk,
    input logic         ResetN,
    input logic         EnableLocal,
    input logic  [15:0] BaudDivLocal,
    input logic         ParityEnable,
    input logic         ParityOdd,
    input logic         RxLocal,
    output logic        Busy,
    output logic        FrameValid,
    output logic [7:0]  FrameData,
    output logic        FrameErrorEvt,
    output logic        ParityErrorEvt
);
    typedef enum logic [2:0] {RxIdle, RxStart, RxData, RxParity, RxStop} RxStateT;
    RxStateT RxState;

    logic               Sync1;
    logic               Sync2;
    logic               Sync2D;
    logic               RxActive;
    logic        [15:0] BaudCount;
    logic        [3:0]  OsCount;
    logic        [2:0]  BitIndex;
    logic        [7:0]  DataReg;
    logic               ParityError;
    logic               ParityEnLatched;
    logic               ParityOddLatched;
    logic               Tick;
    logic               StartEdge;

    assign Busy = RxActive;
    assign FrameData = DataReg;
    assign Tick = EnableLocal && (BaudCount == BaudDivLocal);
    assign StartEdge = Sync2D && !Sync2;
    assign FrameValid = RxActive && (RxState == RxStop) && Tick &&
                         (OsCount == 4'd15);
    assign FrameErrorEvt = FrameValid && !Sync2;
    assign ParityErrorEvt = FrameValid && ParityError;

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            Sync1 <= 1'b1;
            Sync2 <= 1'b1;
            Sync2D <= 1'b1;
        end else begin
            Sync1 <= RxLocal;
            Sync2 <= Sync1;
            Sync2D <= Sync2;
        end
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            RxActive <= 1'b0;
            BaudCount <= 16'b0;
            OsCount <= 4'b0;
            BitIndex <= 3'b0;
            DataReg <= 8'b0;
            ParityError <= 1'b0;
            ParityEnLatched <= 1'b0;
            ParityOddLatched <= 1'b0;
            RxState <= RxIdle;
        end else if (!EnableLocal) begin
            RxActive <= 1'b0;
            BaudCount <= 16'b0;
            OsCount <= 4'b0;
            RxState <= RxIdle;
        end else begin
            if (BaudCount == BaudDivLocal) BaudCount <= 16'b0;
            else BaudCount <= BaudCount + 1'b1;

            if (!RxActive) begin
                if (StartEdge) begin
                    RxActive <= 1'b1;
                    RxState <= RxStart;
                    OsCount <= 4'd0;
                    // Align the oversampling phase to the detected start edge.
                    BaudCount <= 16'b0;
                    ParityError <= 1'b0;
                    ParityEnLatched <= ParityEnable;
                    ParityOddLatched <= ParityOdd;
                end
            end else if (Tick) begin
                case (RxState)
                    RxStart: begin
                        if (OsCount == 4'd7) begin
                            if (Sync2) begin
                                RxActive <= 1'b0;
                                RxState <= RxIdle;
                            end else begin
                                RxState <= RxData;
                                BitIndex <= 3'd0;
                            end
                            OsCount <= 4'd0;
                        end else OsCount <= OsCount + 1'b1;
                    end
                    RxData: begin
                        if (OsCount == 4'd15) begin
                            DataReg[BitIndex] <= Sync2;
                            OsCount <= 4'd0;
                            if (BitIndex == 3'd7)
                                RxState <= ParityEnLatched ? RxParity : RxStop;
                            else
                                BitIndex <= BitIndex + 1'b1;
                        end else OsCount <= OsCount + 1'b1;
                    end
                    RxParity: begin
                        if (OsCount == 4'd15) begin
                            if (Sync2 != (ParityOddLatched ? ~(^DataReg) : ^DataReg))
                                ParityError <= 1'b1;
                            OsCount <= 4'd0;
                            RxState <= RxStop;
                        end else OsCount <= OsCount + 1'b1;
                    end
                    RxStop: begin
                        if (OsCount == 4'd15) begin
                            RxActive <= 1'b0;
                            RxState <= RxIdle;
                            OsCount <= 4'd0;
                        end else OsCount <= OsCount + 1'b1;
                    end
                    default: begin
                        RxActive <= 1'b0;
                        RxState <= RxIdle;
                        OsCount <= 4'b0;
                    end
                endcase
            end
        end
    end
endmodule

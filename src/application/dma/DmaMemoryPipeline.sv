`default_nettype none

// Two-bank memory-to-memory copier.  This module owns every fill/drain
// register and both 64-byte banks; start and event interfaces are combinational
// around the existing AXI handshakes, so they add no transaction latency.
module DmaMemoryPipeline (
    input logic         ACLK,
    input logic         ARESETn,
    input logic         Start,
    input logic         Active,
    input logic  [2:0]  StartChan,
    input logic  [31:0] StartSrc,
    input logic  [31:0] StartDst,
    input logic  [31:0] StartLen,
    input logic         StartSrcInc,
    input logic         StartDstInc,
    input logic         Stop,
    output logic [2:0]  Chan,
    output logic [31:0] SrcCursor,
    output logic [31:0] DstCursor,
    output logic [31:0] SrcRemaining,
    output logic [31:0] DstRemaining,
    output logic        Finish,
    output logic        StopFinish,
    output logic        ServiceEvt,
    output logic        WriteEvt,
    output logic [6:0]  WriteBytes,
    output logic        FailEvt,
    output logic [3:0]  FailCode,
    output logic        RdCmdValid,
    output logic [31:0] RdCmdAddr,
    output logic [2:0]  RdCmdSize,
    output logic [7:0]  RdCmdLen,
    input logic         RdBeatEvt,
    input logic  [3:0]  RdBeat,
    input logic  [31:0] RdDataLocal,
    input logic         RdDone,
    input logic         RdError,
    output logic        WrCmdValid,
    output logic [31:0] WrCmdAddr,
    output logic [2:0]  WrCmdSize,
    output logic [7:0]  WrCmdLen,
    output logic        WrDataValid,
    output logic [31:0] WrDataLocal,
    input logic         WrAwEvt,
    input logic         WrBeatEvt,
    input logic  [4:0]  WrBeat,
    input logic         WrDone,
    input logic         WrError
);
    logic               FillBusy, DrainBusy, ReadEvt;
    // The two 64-byte staging banks use a simple dual-port
    // (one write, one synchronous read) RAM. Keeping the storage out of
    // flip-flops is important here: each bank otherwise costs sixteen
    // 32-bit words of registers before the surrounding control logic is
    // counted.
    logic        [31:0] RamRdData;
    logic               RamRdEn;
    logic               RamWrEn;
    logic               RamWrBank;
    logic        [3:0]  RamWrAddr;
    logic        [31:0] RamWrData;
    logic               RamRdBank;
    logic        [3:0]  RamRdAddr;
    logic        [1:0]  BankState [0:1];
    logic        [6:0]  ChunkBytes [0:1];
    logic        [4:0]  ChunkBeats [0:1];
    logic        [2:0]  ChunkAxsize [0:1];
    logic        [31:0] FillAddr;
    logic        [11:0] DstFillOffset;
    logic               FillBank, DrainBank;
    logic               SrcInc, DstInc;

    DmaBuffer #(.Banks(2)) DataRam (
        .Clk     (ACLK),
        .WrEn   (RamWrEn),
        .WrBank (RamWrBank),
        .WrAddr (RamWrAddr),
        .WrDataLocal (RamWrData),
        .RdEn   (RamRdEn),
        .RdBank (RamRdBank),
        .RdAddr (RamRdAddr),
        .RdDataLocal (RamRdData)
    );

    // A chunk is capped at 64 bytes, so a 4 KiB boundary can constrain it
    // only in the final 64-byte region of a page.  Keep all min/rounding
    // arithmetic at seven bits instead of extending it to the cursor width.
    function automatic logic [6:0] NextChunkSize(
        input logic  [31:0] Remain,
        input logic  [11:0] SrcAddress,
        input logic  [11:0] DstAddress,
        input logic         SrcIncrement,
        input logic         DstIncrement
    );
        logic        [6:0]  Limit;
        logic        [6:0]  Boundary;
        begin
            Limit = (Remain[31:6] != 0) ? 7'd64 :
                                               {1'b0, Remain[5:0]};
            if (SrcIncrement && SrcAddress[11:6] == 6'h3f) begin
                Boundary = 7'd64 - {1'b0, SrcAddress[5:0]};
                if (Boundary < Limit) Limit = Boundary;
            end
            if (DstIncrement && DstAddress[11:6] == 6'h3f) begin
                Boundary = 7'd64 - {1'b0, DstAddress[5:0]};
                if (Boundary < Limit) Limit = Boundary;
            end
            if (Limit > 7'd4) Limit = {Limit[6:2], 2'b00};
            else if (Limit == 7'd3) Limit = 7'd2;
            if (Limit == 0) Limit = 7'd1;
            NextChunkSize = Limit;
        end
    endfunction

    // Valid chunk lengths are 1, 2, or a multiple of four through 64.
    // Decode each bank once and share the result across AXI generation,
    // RLAST checks, BRAM prefetch and performance reporting.
    always_comb begin
        for (int Bank = 0; Bank < 2; Bank++) begin
            ChunkBeats[Bank] = (ChunkBytes[Bank][6:2] != 0) ?
                                ChunkBytes[Bank][6:2] : 5'd1;
            ChunkAxsize[Bank] = (ChunkBytes[Bank][6:2] != 0) ? 3'd2 :
                                 (ChunkBytes[Bank][1] ? 3'd1 : 3'd0);
        end
    end

    assign WrCmdValid = Active && DrainBusy;
    assign WrCmdAddr = DstCurReg;
    assign WrCmdSize = ChunkAxsize[DrainBank];
    assign WrCmdLen = {3'd0, ChunkBeats[DrainBank]} - 8'd1;
    assign WrDataValid = Active && DrainBusy;
    always_comb begin
        // ram_rd_data is prefetched on the AW handshake and after every W
        // handshake.  Consequently it remains stable for the whole time a
        // stalled W channel is presented.
        WrDataLocal = RamRdData;
        if (ChunkAxsize[DrainBank] == 3'd1) begin
            WrDataLocal = DstCurReg[1] ? {RamRdData[15:0], 16'd0} :
                                      {16'd0, RamRdData[15:0]};
        end else if (ChunkAxsize[DrainBank] == 3'd0) begin
            case (DstCurReg[1:0])
                2'd0: WrDataLocal = {24'd0, RamRdData[7:0]};
                2'd1: WrDataLocal = {16'd0, RamRdData[7:0], 8'd0};
                2'd2: WrDataLocal = {8'd0, RamRdData[7:0], 16'd0};
                default: WrDataLocal = {RamRdData[7:0], 24'd0};
            endcase
        end
    end
    assign RdCmdValid = Active && FillBusy;
    assign RdCmdAddr = FillAddr;
    assign RdCmdSize = ChunkAxsize[FillBank];
    assign RdCmdLen = {3'd0, ChunkBeats[FillBank]} - 8'd1;

    // dma_input_ram has a registered read output.  Start the first read on
    // the AW handshake (the cycle before D_W becomes visible), then advance
    // only when the current W beat is accepted.  This is the key to keeping
    // AXI WDATA/WLAST stable under backpressure without adding a bubble.
    always_comb begin
        RamWrEn   = ReadEvt;
        RamWrBank = FillBank;
        RamWrAddr = RdBeat[3:0];
        RamWrData = RdDataLocal;
        RamRdEn   = 1'b0;
        RamRdBank = DrainBank;
        RamRdAddr = WrBeat[3:0];
        if (WrAwEvt) begin
            RamRdEn   = 1'b1;
            RamRdBank = DrainBank;
            RamRdAddr = 4'd0;
        end else if (WrBeatEvt && WrBeat + 5'd1 < ChunkBeats[DrainBank]) begin
            RamRdEn   = 1'b1;
            RamRdBank = DrainBank;
            RamRdAddr = WrBeat[3:0] + 4'd1;
        end
    end

    assign Chan = Start ? StartChan : ChanReg;
    logic        [2:0]  ChanReg;
    assign SrcCursor = SrcCurReg;
    assign DstCursor = DstCurReg;
    assign SrcRemaining = SrcRemReg;
    assign DstRemaining = DstRemReg;
    logic        [31:0] SrcCurReg, DstCurReg, SrcRemReg, DstRemReg;
    assign ServiceEvt = Active && (!FillBusy || (RdDone && !RdError)) &&
        !Stop && SrcRemReg != 0 &&
        (BankState[0] == 0 || BankState[1] == 0);
    assign ReadEvt = Active && RdBeatEvt;
    assign WriteEvt = Active && WrDone && !WrError;
    assign WriteBytes = ChunkBytes[DrainBank];
    assign FailEvt = Active && ((RdDone && RdError) || (WrDone && WrError));
    assign FailCode = (WrDone && WrError) ? 4'd7 : 4'd6;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            FillBusy <= 1'b0;
            DrainBusy <= 1'b0;
            ChanReg <= 0;
            SrcCurReg <= 0;
            DstCurReg <= 0;
            SrcRemReg <= 0;
            DstRemReg <= 0;
            SrcInc <= 0;
            DstInc <= 0;
            FillAddr <= 0;
            DstFillOffset <= 0;

            FillBank <= 0;
            DrainBank <= 0;
            BankState[0] <= 0;
            BankState[1] <= 0;
            ChunkBytes[0] <= 0;
            ChunkBytes[1] <= 0;
            Finish <= 0;
            StopFinish <= 0;
        end else if (Start) begin
            // Capture the new memory-copy context without adding a pipeline stage.
            ChanReg <= StartChan;
            SrcCurReg <= StartSrc;
            DstCurReg <= StartDst;
            DstFillOffset <= StartDst[11:0];
            SrcRemReg <= StartLen;
            DstRemReg <= StartLen;
            SrcInc <= StartSrcInc;
            DstInc <= StartDstInc;
            FillBusy <= 1'b0;
            DrainBusy <= 1'b0;
            BankState[0] <= 0;
            BankState[1] <= 0;
            Finish <= 0;
            StopFinish <= 0;
        end else begin
            if (Finish) begin
                Finish <= 0;
                if (StopFinish) StopFinish <= 0;
            end
            if (Active) begin
                // Fill path: reserve a bank, issue AR, and consume R through RLAST.
                if (RdDone) begin
                    FillBusy <= 1'b0;
                    if (RdError)
                        BankState[FillBank] <= 0;
                    else
                        BankState[FillBank] <= 2;
                end
                if (ServiceEvt) begin
                    logic               Fb;
                    logic        [6:0]  Cb;
                    Fb = (BankState[0] == 0) ? 1'b0 : 1'b1;
                    Cb = NextChunkSize(SrcRemReg, SrcCurReg[11:0],
                                         DstFillOffset, SrcInc, DstInc);
                    FillBank <= Fb;
                    FillAddr <= SrcCurReg;
                    ChunkBytes[Fb] <= Cb;
                    FillBusy <= 1'b1;
                    BankState[Fb] <= 1;
                    if (SrcInc) SrcCurReg <= SrcCurReg + {25'd0, Cb};
                    if (DstInc) DstFillOffset <= DstFillOffset + {5'd0, Cb};
                    SrcRemReg <= SrcRemReg - {25'd0, Cb};
                end
                // Drain path: select a filled bank and complete AW/W/B before release.
                if (!DrainBusy && (BankState[0] == 2 || BankState[1] == 2)) begin
                    logic               Db;
                    Db = (BankState[0] == 2) ? 1'b0 : 1'b1;
                    DrainBank <= Db;
                    DrainBusy <= 1'b1;
                    BankState[Db] <= 3;
                end
                if (WrDone) begin
                    DrainBusy <= 1'b0;
                    if (!WrError) begin
                        if (DstInc) DstCurReg <= DstCurReg + {25'd0, ChunkBytes[DrainBank]};
                        DstRemReg <= DstRemReg - {25'd0, ChunkBytes[DrainBank]};
                        BankState[DrainBank] <= 0;
                        if (((DstRemReg <= ChunkBytes[DrainBank] && SrcRemReg == 0) ||
                             (Stop && SrcRemReg != 0)) && !FillBusy) begin
                            Finish <= 1;
                            StopFinish <= Stop;
                        end else if (SrcRemReg != 0 && !FillBusy &&
                                     BankState[1-DrainBank] == 0) begin
                            Finish <= 1;
                            StopFinish <= 0;
                        end
                    end else begin
                        BankState[DrainBank] <= 0;
                    end
                end
                if (Stop && !FillBusy && !DrainBusy &&
                    BankState[0] == 0 && BankState[1] == 0) begin
                    Finish <= 1;
                    StopFinish <= 1;
                end
            end
        end
    end
endmodule

`default_nettype wire

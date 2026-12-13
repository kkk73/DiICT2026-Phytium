`default_nettype none

// 对齐数据BRAM复制专用宽口，仍由原六通道/描述符执行器启动。
// 两个16-beat bank使用小LUTRAM；数据位数增加时不复制全套控制逻辑。
module DmaWideCopy #(
    parameter int DataBits = 128
) (
    input  logic                Clk,
    input  logic                ResetN,
    input  logic                Start,
    input  logic                Active,
    input  logic [31:0]         Source,
    input  logic [31:0]         Destination,
    input  logic [31:0]         Length,
    output logic                Finish,
    output logic                Error,
    output logic [3:0]          FailCode,
    output WideTypes::RequestT  Request,
    /* verilator lint_off UNUSEDSIGNAL */
    input  WideTypes::ResponseT Response,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [20:0]         Events,
    output logic                ReadEvent,
    output logic                WriteEvent,
    output logic [4:0]          WriteBeats,
    output logic [8:0]          WriteBytes
);
    localparam int WordShift = $clog2(DataBits/8);
    logic [31:0] SourceCursor, DestCursor, Remaining, FillAddr;
    logic [11:0] DestFillOffset;
    logic [4:0]  Prepared, Beats [0:1];
    logic        PreparedValid, FillBusy, DrainBusy;
    logic        FillBank, DrainBank, FillNext, DrainNext;
    logic [1:0]  BankState [0:1];
    logic [7:0]  FillLen, DrainLen;
    logic        Failed, ReadFail, WriteFail;
    logic        ReadService, DrainService;
    logic [DataBits-1:0] BufferData;
    (* ram_style = "distributed" *) logic [DataBits-1:0] Buffer [0:31];
    logic        BufferRead;
    logic [4:0]  BufferAddress;
    logic        RdPhase, RdSeen, WPhase, BPhase, AwEvent;
    logic        RdDone, WrDone, RdError, WrError;
    logic [4:0]  RdBeat, WrBeat;
    logic        WEvent;
    logic [31:0] ArAddr, AwAddr;
    logic [DataBits-1:0] WData;
    logic        ArValid, RReady, AwValid, WValid, WLast, BReady;
    logic [2:0]  ArSize, AwSize;
    logic [1:0]  ArBurst, AwBurst;
    logic [7:0]  ArLen, AwLen;

    function automatic logic [4:0] NextBeats(
        input logic [31:WordShift] Left,
        input logic [11:WordShift] Src,
        input logic [11:WordShift] Dst
    );
        logic [4:0] Limit, ToPage;
        Limit = |Left[31:WordShift+4] ? 5'd16 : {1'b0,Left[WordShift +: 4]};
        if (&Src[11:WordShift+4]) begin
            ToPage = 5'd16 - {1'b0,Src[WordShift +: 4]};
            if (ToPage < Limit) Limit=ToPage;
        end
        if (&Dst[11:WordShift+4]) begin
            ToPage = 5'd16 - {1'b0,Dst[WordShift +: 4]};
            if (ToPage < Limit) Limit=ToPage;
        end
        return Limit;
    endfunction

    assign ReadFail = RdDone && RdError;
    assign WriteFail = WrDone && WrError;
    assign ReadService = Active && PreparedValid && Remaining!=0 &&
                         !Failed && !ReadFail && !WriteFail &&
                         (!FillBusy || RdDone) && BankState[FillNext]==0;
    assign DrainService = Active && !DrainBusy && !Failed && !ReadFail && !WriteFail &&
                          BankState[DrainNext]==2;
    assign Finish = Active && !FillBusy && !DrainBusy &&
                    BankState[0]==0 && BankState[1]==0 && (Remaining==0 || Failed);
    assign Error = Failed;
    assign WriteEvent = WrDone && !WrError;
    assign WriteBeats = Beats[DrainBank];
    assign WriteBytes = 9'(Beats[DrainBank]) << WordShift;

    always_comb begin
        Request='0;
        Request.ArValid=ArValid; Request.ArAddr=ArAddr; Request.ArSize=ArSize;
        Request.ArBurst=ArBurst; Request.ArLen=ArLen; Request.RReady=RReady;
        Request.AwValid=AwValid; Request.AwAddr=AwAddr; Request.AwSize=AwSize;
        Request.AwBurst=AwBurst; Request.AwLen=AwLen;
        Request.WValid=WValid; Request.WData=128'(WData); Request.WLast=WLast;
        Request.BReady=BReady;
        Events=0;
        Events[1]=RdPhase && !RdSeen && !Response.RValid;
        Events[2]=RdPhase && RdSeen && !Response.RValid;
        Events[3]=ReadEvent;
        Events[4]=ArValid && !Response.ArReady;
        Events[5]=AwValid && !Response.AwReady;
        Events[6]=WEvent;
        Events[7]=WPhase && WValid && !Response.WReady;
        Events[8]=BPhase && !Response.BValid;
        Events[14]=RdPhase && Response.RValid && !RReady;
        Events[16]=WPhase && !WValid;
        Events[17]=RdPhase && (RdSeen || Response.RValid);
        Events[18]=WPhase;
        Events[19]=Events[17] || Events[18];
        Events[20]=Events[17] && Events[18];
        BufferRead=0;
        BufferAddress={DrainBank,WrBeat[3:0]+4'd1};
        if (AwEvent) begin BufferRead=1; BufferAddress={DrainBank,4'd0}; end
        else if (WEvent && WrBeat+5'd1<Beats[DrainBank]) BufferRead=1;
    end

    always_ff @(posedge Clk) begin
        if (ReadEvent && RdBeat < Beats[FillBank])
            Buffer[{FillBank,RdBeat[3:0]}] <= Response.RData[DataBits-1:0];
        if (BufferRead) BufferData <= Buffer[BufferAddress];
    end

    /* verilator lint_off PINCONNECTEMPTY */
    DmaAxiMaster #(.DataBits(DataBits)) UMaster (
        .Clk, .ResetN,
        .RdCmdValid(FillBusy), .RdCmdReady(), .RdCmdOwner(1'b0),
        .RdCmdAddr(FillAddr), .RdCmdSize(3'(WordShift)), .RdCmdLen(FillLen),
        .RdOwner(), .RdPhase, .RdSeen, .RdBeatEvt(ReadEvent), .RdBeat,
        .RdDone, .RdError,
        .WrCmdValid(DrainBusy), .WrCmdReady(), .WrCmdOwner(1'b0),
        .WrCmdAddr(DestCursor), .WrCmdSize(3'(WordShift)), .WrCmdLen(DrainLen),
        .WrDataValid(DrainBusy), .WrDataLocal(BufferData),
        .WrOwner(), .WrDataPhase(WPhase), .WrRespPhase(BPhase),
        .WrAwEvt(AwEvent), .WrBeatEvt(WEvent), .WrBeat, .WrDone, .WrError,
        .MAwValid(AwValid), .MAwReady(Response.AwReady), .MAwAddr(AwAddr),
        .MAwSize(AwSize), .MAwBurst(AwBurst), .MAwLen(AwLen),
        .MWValid(WValid), .MWReady(Response.WReady), .MWData(WData), .MWLast(WLast),
        .MBValid(Response.BValid), .MBReady(BReady), .MBResp(Response.BResp),
        .MArValid(ArValid), .MArReady(Response.ArReady), .MArAddr(ArAddr),
        .MArSize(ArSize), .MArBurst(ArBurst), .MArLen(ArLen),
        .MRValid(Response.RValid), .MRReady(RReady), .MRResp(Response.RResp), .MRLast(Response.RLast)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            SourceCursor<=0; DestCursor<=0; Remaining<=0; DestFillOffset<=0;
            Prepared<=0; PreparedValid<=0; FillBusy<=0; DrainBusy<=0;
            FillBank<=0; DrainBank<=0; FillNext<=0; DrainNext<=0;
            FillAddr<=0; FillLen<=0; DrainLen<=0; Failed<=0; FailCode<=0;
            BankState[0]<=0; BankState[1]<=0; Beats[0]<=0; Beats[1]<=0;
        end else if (Start) begin
            SourceCursor<=Source; DestCursor<=Destination; Remaining<=Length;
            DestFillOffset<=Destination[11:0];
            Prepared<=NextBeats(Length[31:WordShift],Source[11:WordShift],Destination[11:WordShift]); PreparedValid<=1;
            FillBusy<=0; DrainBusy<=0; Failed<=0; FailCode<=0;
            FillNext<=0; DrainNext<=0; BankState[0]<=0; BankState[1]<=0;
        end else if (Active) begin
            if (!PreparedValid && Remaining!=0) begin
                Prepared<=NextBeats(Remaining[31:WordShift],SourceCursor[11:WordShift],DestFillOffset[11:WordShift]);
                PreparedValid<=1;
            end
            if (ReadFail || WriteFail) begin
                Failed<=1;
                if (!Failed) FailCode<=WriteFail ? 4'd7 : 4'd6;
            end
            if (Failed) begin
                for (int Bank=0; Bank<2; Bank++) if (BankState[Bank]==2) BankState[Bank]<=0;
            end
            if (RdDone) begin
                FillBusy<=0;
                BankState[FillBank]<=RdError ? 2'd0 : 2'd2;
            end
            if (ReadService) begin
                FillBank<=FillNext; FillNext<=!FillNext;
                FillAddr<=SourceCursor; FillLen<={3'd0,Prepared}-8'd1;
                Beats[FillNext]<=Prepared; BankState[FillNext]<=1;
                FillBusy<=1; PreparedValid<=0;
                SourceCursor<=SourceCursor+(32'(Prepared)<<WordShift);
                DestFillOffset<=DestFillOffset+(12'(Prepared)<<WordShift);
                Remaining<=Remaining-(32'(Prepared)<<WordShift);
            end
            if (DrainService) begin
                DrainBank<=DrainNext; DrainNext<=!DrainNext;
                DrainLen<={3'd0,Beats[DrainNext]}-8'd1;
                BankState[DrainNext]<=3; DrainBusy<=1;
            end
            if (WrDone) begin
                DrainBusy<=0; BankState[DrainBank]<=0;
                if (!WrError) DestCursor<=DestCursor+(32'(Beats[DrainBank])<<WordShift);
            end
        end
    end

endmodule
`default_nettype wire

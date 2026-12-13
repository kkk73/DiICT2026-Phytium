`default_nettype none

// Select memory-copy bursts or the descriptor/UART engine. The application
// profile has no FIR ports; scalar transfers always carry one UART byte.
module DmaBusMux (
    input  DmaTypes::EngineStateT EngState,
    input  logic                 EngValid,
    input  logic                 MemActive,
    input  logic        [31:0]   ActSrc,
    input  logic        [31:0]   ActDst,
    input  logic        [31:0]   ActDescAddr,
    input  logic        [7:0]    UnitData,
    input  logic                 BusAwValid,
    input  logic        [31:0]   BusAwAddr,
    input  logic        [2:0]    BusAwSize,
    input  logic        [1:0]    BusAwBurst,
    input  logic        [7:0]    BusAwLen,
    input  logic                 BusWValid,
    input  logic        [31:0]   BusWData,
    input  logic                 BusWLast,
    input  logic                 BusArValid,
    input  logic        [31:0]   BusArAddr,
    input  logic        [2:0]    BusArSize,
    input  logic        [1:0]    BusArBurst,
    input  logic        [7:0]    BusArLen,
    output logic                 MAwValid,
    output logic        [31:0]   MAwAddr,
    output logic        [2:0]    MAwSize,
    output logic        [1:0]    MAwBurst,
    output logic        [7:0]    MAwLen,
    output logic                 MWValid,
    output logic        [31:0]   MWData,
    output logic                 MWLast,
    output logic                 MArValid,
    output logic        [31:0]   MArAddr,
    output logic        [2:0]    MArSize,
    output logic        [1:0]    MArBurst,
    output logic        [7:0]    MArLen,
    output logic                 UartTxValid,
    output logic        [7:0]    UartTxData,
    output logic                 UartRxReady
);
    import DmaTypes::*;
    always_comb begin
        MAwValid = 1'b0;
        MAwAddr = ActDst;
        MAwSize = 3'd0;
        MAwBurst = 2'b01;
        MAwLen = 0;
        MWValid = 1'b0;
        MWData = DmaTypes::PlaceWData(ActDst[1:0],3'd0,{24'd0,UnitData});
        MWLast = 1'b1;
        MArValid = 1'b0;
        MArAddr = ActSrc;
        MArSize = 3'd0;
        MArBurst = 2'b01;
        MArLen = 0;
        UartTxValid = 1'b0;
        UartTxData = UnitData;
        UartRxReady = 1'b0;
        if (MemActive) begin
            MAwValid = BusAwValid;
            MAwAddr = BusAwAddr;
            MAwSize = BusAwSize;
            MAwBurst = BusAwBurst;
            MAwLen = BusAwLen;
            MWValid = BusWValid;
            MWData = BusWData;
            MWLast = BusWLast;
            MArValid = BusArValid;
            MArAddr = BusArAddr;
            MArSize = BusArSize;
            MArBurst = BusArBurst;
            MArLen = BusArLen;
        end else if (EngValid) begin
            case (EngState)
                EDescAr: begin
                    MArValid = 1'b1;
                    MArAddr = ActDescAddr;
                    MArSize = 3'd2;
                    MArLen = 8'd5;
                end
                ESrcAr: MArValid = 1'b1;
                EDstAw: MAwValid = 1'b1;
                EDstW: MWValid = 1'b1;
                ESrcStream: UartRxReady = 1'b1;
                EDstStream: UartTxValid = 1'b1;
                default: begin end
            endcase
        end
    end
endmodule

`default_nettype wire

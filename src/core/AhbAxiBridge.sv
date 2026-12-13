`default_nettype none

// Project-owned single-outstanding AHB-Lite slave-side to AXI-subset master
// adapter for Cortex-M0.  Each AHB transfer is deliberately emitted as one
// AXI beat; this removes any dependency on AHB prefetch/burst response order.
module AhbAxiBridge (
    input logic         ACLK,
    input logic         ARESETn,
    input logic  [1:0]  HtransI,
    input logic  [2:0]  HsizeI,
    input logic         HwriteI,
    input logic  [31:0] HaddrI,
    input logic  [31:0] HwdataI,
    output logic        HreadyO,
    output logic [31:0] HrdataO,
    output logic        HrespO,

    output logic        AwValid,
    input logic         AwReady,
    output logic [2:0]  AwSize,
    output logic [1:0]  AwBurst,
    output logic [7:0]  AwLen,
    output logic [31:0] AwAddr,
    output logic        WValid,
    input logic         WReady,
    output logic        WLast,
    output logic [31:0] WDataLocal,
    input logic         BValid,
    output logic        BReady,
    input logic  [1:0]  BResp,
    output logic        ArValid,
    input logic         ArReady,
    output logic [2:0]  ArSize,
    output logic [1:0]  ArBurst,
    output logic [7:0]  ArLen,
    output logic [31:0] ArAddr,
    input logic         RValid,
    output logic        RReady,
    input logic         RLast,
    input logic  [31:0] RDataLocal,
    input logic  [1:0]  RResp
);
    typedef enum logic [3:0] {
        Idle, ReadAr, ReadWait, ReadResp,
        WriteAw, WriteData, WriteBwait, WriteResp
    } StateT;
    StateT State;
    logic        [31:0] AddrQ, WDataQLocal, RDataQLocal;
    logic        [2:0]  SizeQ;
    logic               RespErrorQ;

    wire                AhbTransfer = HreadyO &&
                        ((HtransI == 2'b10) || (HtransI == 2'b11));

    function automatic logic [31:0] AxiReadAhb(
        input logic  [31:0] Data,
        input logic  [2:0]  Size,
        input logic  [1:0]  AddressLane
    );
        begin
            case (Size)
                3'd0: AxiReadAhb = Data << ({3'd0, AddressLane} << 3);
                3'd1: AxiReadAhb = Data << ({4'd0, AddressLane[1]} << 4);
                default: AxiReadAhb = Data;
            endcase
        end
    endfunction

    always_comb begin
        HreadyO = (State == Idle) || (State == ReadResp) || (State == WriteResp);
        HrdataO = RDataQLocal;
        HrespO  = ((State == ReadResp) || (State == WriteResp)) &&
                   RespErrorQ;

        AwValid = (State == WriteAw);
        AwSize  = SizeQ;
        AwBurst = 2'b01; // AXI INCR, one beat
        AwLen   = 8'd0;
        AwAddr  = AddrQ;
        WValid  = (State == WriteData);
        WLast   = WValid;
        WDataLocal   = WDataQLocal;
        BReady  = (State == WriteBwait);

        ArValid = (State == ReadAr);
        ArSize  = SizeQ;
        ArBurst = 2'b01; // AXI INCR, one beat
        ArLen   = 8'd0;
        ArAddr  = AddrQ;
        RReady  = (State == ReadWait);
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            State  <= Idle;
            AddrQ <= '0;
            WDataQLocal <= '0;
            RDataQLocal <= '0;
            SizeQ <= '0;
            RespErrorQ <= 1'b0;
        end else begin
            case (State)
                Idle: begin
                    if (AhbTransfer) begin
                        AddrQ <= HaddrI;
                        SizeQ <= HsizeI;
                        if (HwriteI)
                            State <= WriteAw;
                        else
                            State <= ReadAr;
                    end
                end
                ReadAr: begin
                    if (ArValid && ArReady)
                        State <= ReadWait;
                end
                ReadWait: begin
                    if (RValid && RReady) begin
                        // Project AXI returns sub-word reads right-aligned;
                        // AHB-Lite places them in the address-selected byte
                        // lanes.  Normalize at the CPU boundary.
                        RDataQLocal <= AxiReadAhb(RDataLocal, SizeQ, AddrQ[1:0]);
                        RespErrorQ <= (RResp != 2'b00) || !RLast;
                        State <= ReadResp;
                    end
                end
                ReadResp: begin
                    // HREADY is high in this state and the core consumes the
                    // prior response at this edge.  Capture a pipelined next
                    // AHB address without opening a second AXI transaction.
                    if (AhbTransfer) begin
                        AddrQ <= HaddrI;
                        SizeQ <= HsizeI;
                        State <= HwriteI ? WriteAw : ReadAr;
                    end else begin
                        State <= Idle;
                    end
                end
                WriteAw: begin
                    if (AwValid && AwReady) begin
                        // AHB write data belongs to the prior address phase
                        // and is stable while HREADY is low.  Registering it
                        // here guarantees AXI WDATA remains stable under
                        // arbitrary W-channel backpressure.
                        WDataQLocal <= HwdataI;
                        State <= WriteData;
                    end
                end
                WriteData: begin
                    if (WValid && WReady)
                        State <= WriteBwait;
                end
                WriteBwait: begin
                    if (BValid && BReady) begin
                        RespErrorQ <= (BResp != 2'b00);
                        State <= WriteResp;
                    end
                end
                WriteResp: begin
                    if (AhbTransfer) begin
                        AddrQ <= HaddrI;
                        SizeQ <= HsizeI;
                        State <= HwriteI ? WriteAw : ReadAr;
                    end else begin
                        State <= Idle;
                    end
                end
                default: State <= Idle;
            endcase
        end
    end
endmodule

`default_nettype wire

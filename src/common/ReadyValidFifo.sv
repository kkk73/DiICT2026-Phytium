// Reusable single-clock ready/valid FIFO.
// The depth is intentionally restricted to a power of two so the pointers
// wrap naturally and no implementation-specific arithmetic is required.
module ReadyValidFifo #(
    parameter int unsigned DataWidth = 8,
    parameter int unsigned Depth      = 8
) (
    input logic                        Clk,
    input logic                        ResetN,

    input logic                        SValid,
    output logic                       SReady,
    input logic  [DataWidth-1:0]       SData,

    output logic                       MValid,
    input logic                        MReady,
    output logic [DataWidth-1:0]       MData,

    output logic [$clog2(Depth+1)-1:0] Level
);
    localparam int unsigned PtrWidth = (Depth <= 2) ? 1 : $clog2(Depth);
    localparam int unsigned LevelWidth = (Depth < 2) ? 1 : $clog2(Depth + 1);
    localparam logic [LevelWidth-1:0] DepthCount = LevelWidth'(Depth);

    // A shallow, asynchronously read FIFO is a better fit for distributed
    // RAM than for block RAM's registered read port.
    (* ram_style = "distributed" *) logic [DataWidth-1:0] Storage [0:Depth-1];
    logic        [PtrWidth-1:0]        RdPtr;
    logic        [PtrWidth-1:0]        WrPtr;
    logic        [LevelWidth-1:0]      Count;
    logic                              Push;
    logic                              Pop;

    // A full FIFO can still accept a word when its current word is removed
    // in the same cycle.  This preserves one-word-per-cycle throughput.
    always_comb begin
        MValid = (Count != '0);
        MData  = Storage[RdPtr];
        SReady = (Count < DepthCount) || MReady;
        Push    = SValid && SReady;
        Pop     = MValid && MReady;
        Level   = Count;
    end

    always_ff @(posedge Clk or negedge ResetN) begin
        if (!ResetN) begin
            RdPtr <= '0;
            WrPtr <= '0;
            Count  <= '0;
        end else begin
            if (Push) begin
                WrPtr <= WrPtr + {{(PtrWidth-1){1'b0}}, 1'b1};
            end
            if (Pop) begin
                RdPtr <= RdPtr + {{(PtrWidth-1){1'b0}}, 1'b1};
            end
            case ({Push, Pop})
                2'b10: Count <= Count + {{(LevelWidth-1){1'b0}}, 1'b1};
                2'b01: Count <= Count - {{(LevelWidth-1){1'b0}}, 1'b1};
                default: Count <= Count;
            endcase
        end
    end

    // Keeping payload storage in a reset-free clocked process allows Vivado
    // to infer LUTRAM; reset only the pointers and occupancy above. A write
    // during reset is unobservable because count stays zero and the next
    // accepted push overwrites that slot.
    always_ff @(posedge Clk) begin
        if (Push)
            Storage[WrPtr] <= SData;
    end

    initial begin
        if (DataWidth == 0) $error("rv_fifo DATA_WIDTH must be greater than zero");
        if (Depth < 2 || (Depth & (Depth - 1)) != 0) begin
            $error("rv_fifo DEPTH must be a power of two and at least two");
        end
    end
endmodule

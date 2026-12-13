`default_nettype none

// Software-visible global DMA performance counters.  dma_6ch normalizes the
// mutually-exclusive scalar/memory/FIR-pipe sources before they reach this
// leaf block.  Legacy per-channel performance CSR addresses are retained by
// dma_6ch as fixed-zero compatibility registers.
module DmaPerfCounter (
    input logic         ACLK,
    input logic         ARESETn,
    input logic         ClearGlobal,

    input logic         WaitEvt,
    input logic         ReadEvt,
    input logic         WriteEvt,
    input logic  [4:0]  WriteBeats,
    input logic         PayloadEvt,
    input logic  [8:0]  PayloadBytes,

    output logic [31:0] TotalPayload,
    output logic [31:0] TotalReadBeats,
    output logic [31:0] TotalWriteBeats,
    output logic [31:0] TotalWaitCycles
);
    logic ClearPending, WaitPending, ReadPending, WritePending, PayloadPending;
    logic [4:0] WriteBeatsPending;
    logic [8:0] PayloadBytesPending;

    // 事件先寄存，避免 AXI ready/地址译码一直连到 32-bit 计数器的使能端。
    // 统计整体晚一拍可见，清零与同拍事件的原有优先顺序保持不变。
    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            ClearPending        <= 1'b0;
            WaitPending         <= 1'b0;
            ReadPending         <= 1'b0;
            WritePending        <= 1'b0;
            PayloadPending      <= 1'b0;
            WriteBeatsPending   <= '0;
            PayloadBytesPending <= '0;
        end else begin
            ClearPending        <= ClearGlobal;
            WaitPending         <= WaitEvt;
            ReadPending         <= ReadEvt;
            WritePending        <= WriteEvt;
            PayloadPending      <= PayloadEvt;
            WriteBeatsPending   <= WriteBeats;
            PayloadBytesPending <= PayloadBytes;
        end
    end

    function automatic logic [31:0] SatAdd32(
        input logic  [31:0] A,
        input logic  [31:0] B
    );
        logic        [32:0] Sum;
        begin
            Sum = {1'b0, A} + {1'b0, B};
            SatAdd32 = Sum[32] ? 32'hffff_ffff : Sum[31:0];
        end
    endfunction

    function automatic logic [31:0] SatInc32(input logic [31:0] Value);
        SatInc32 = (&Value) ? Value : Value + 32'd1;
    endfunction

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            TotalPayload <= 0;
            TotalReadBeats <= 0;
            TotalWriteBeats <= 0;
            TotalWaitCycles <= 0;
        end else begin
            // GLOBAL_CONTROL[1] only clears global counters.  Later event
            // assignments intentionally win on the same edge, as before.
            if (ClearPending) begin
                TotalPayload <= 0;
                TotalReadBeats <= 0;
                TotalWriteBeats <= 0;
                TotalWaitCycles <= 0;
            end

            if (WaitPending)
                TotalWaitCycles <= SatInc32(TotalWaitCycles);
            if (ReadPending)
                TotalReadBeats <= SatInc32(TotalReadBeats);
            if (WritePending)
                TotalWriteBeats <= SatAdd32(TotalWriteBeats, {27'd0, WriteBeatsPending});
            if (PayloadPending)
                TotalPayload <= SatAdd32(TotalPayload, {23'd0, PayloadBytesPending});
        end
    end
endmodule

`default_nettype wire

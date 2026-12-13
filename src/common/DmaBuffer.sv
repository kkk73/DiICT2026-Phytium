`default_nettype none

// Small reusable DMA payload store with one synchronous read and one write
// port. Each logical bank contains sixteen 32-bit words (64 bytes); callers
// may use it for input, output, or memory-copy staging.
module DmaBuffer #(
    parameter int unsigned Banks = 2
) (
    input logic                      Clk,
    input logic                      WrEn,
    input logic  [$clog2(Banks)-1:0] WrBank,
    input logic  [3:0]               WrAddr,
    input logic  [31:0]              WrDataLocal,
    input logic                      RdEn,
    input logic  [$clog2(Banks)-1:0] RdBank,
    input logic  [3:0]               RdAddr,
    output logic [31:0]              RdDataLocal
);
    localparam int unsigned BankWidth = $clog2(Banks);
    localparam int unsigned Depth = Banks * 16;

    (* ram_style = "block" *) logic [31:0] Mem [0:Depth-1];

    always_ff @(posedge Clk) begin
        if (WrEn)
            Mem[{WrBank, WrAddr}] <= WrDataLocal;
        if (RdEn)
            RdDataLocal <= Mem[{RdBank, RdAddr}];
    end

    initial begin
        if ((Banks != 2) && (Banks != 4))
            $error("dma_input_ram BANKS must be 2 or 4");
        if (BankWidth == 0)
            $error("dma_input_ram BANKS must be greater than one");
    end
endmodule

`default_nettype wire

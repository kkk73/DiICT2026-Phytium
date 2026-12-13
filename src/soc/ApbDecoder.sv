`default_nettype none

// APB slot decoder for the low-speed peripheral subsystem.
//
// The bridge supplies a complete system address.  Only slot 4
// (0x4000_4000..0x4000_4fff, identified by PADDR[15:12]) is connected to
// the project UART.  All other selected slots terminate locally with an
// APB error so that an unmapped access cannot hang the bridge.
module ApbDecoder (
    input logic  [31:0] Paddr,
    input logic         Pwrite,
    input logic  [31:0] Pwdata,
    input logic  [3:0]  Pstrb,
    input logic         Psel,
    input logic         Penable,
    output logic        Pready,
    output logic [31:0] Prdata,
    output logic        Pslverr,

    output logic [31:0] UartPaddr,
    output logic        UartPwrite,
    output logic [31:0] UartPwdata,
    output logic [3:0]  UartPstrb,
    output logic        UartPsel,
    output logic        UartPenable,
    input logic         UartPready,
    input logic  [31:0] UartPrdata,
    input logic         UartPslverr
);

    logic               UartSelected;

    always_comb begin
        UartSelected = (Paddr[15:12] == 4'h4);

        // APB payload is a shared bus payload.  It is deliberately not
        // rewritten or offset-adjusted by the decoder; apb_uart itself
        // consumes PADDR[11:0] as its slot-local register offset.
        UartPaddr   = Paddr;
        UartPwrite  = Pwrite;
        UartPwdata  = Pwdata;
        UartPstrb   = Pstrb;
        UartPsel    = Psel && UartSelected;
        UartPenable = Penable;

        // No selected APB transfer has a meaningful response.  In
        // particular, do not leak a UART's PREADY/PRDATA/PSLVERR while the
        // upstream bridge is idle.
        Pready  = 1'b0;
        Prdata  = 32'h0000_0000;
        Pslverr = 1'b0;
        if (Psel) begin
            if (UartSelected) begin
                Pready  = UartPready;
                Prdata  = UartPrdata;
                Pslverr = UartPslverr;
            end else begin
                Pready  = 1'b1;
                Prdata  = 32'h0000_0000;
                Pslverr = 1'b1;
            end
        end
    end

endmodule

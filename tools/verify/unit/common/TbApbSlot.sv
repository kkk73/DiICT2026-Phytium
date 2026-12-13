/* verilator lint_off TIMESCALEMOD */
`default_nettype none

module TbApbSlot;
    logic   [31:0] Paddr;
    logic          Pwrite;
    logic   [31:0] Pwdata;
    logic   [3:0]  Pstrb;
    logic          Psel;
    logic          Penable;
    logic          Pready;
    logic   [31:0] Prdata;
    logic          Pslverr;

    logic   [31:0] UartPaddr;
    logic          UartPwrite;
    logic   [31:0] UartPwdata;
    logic   [3:0]  UartPstrb;
    logic          UartPsel;
    logic          UartPenable;
    logic          UartPready;
    logic   [31:0] UartPrdata;
    logic          UartPslverr;

    integer        Checks;
    integer        Failures;

    ApbDecoder Dut (
        .Paddr(Paddr), .Pwrite(Pwrite), .Pwdata(Pwdata), .Pstrb(Pstrb),
        .Psel(Psel), .Penable(Penable), .Pready(Pready), .Prdata(Prdata),
        .Pslverr(Pslverr),
        .UartPaddr(UartPaddr), .UartPwrite(UartPwrite),
        .UartPwdata(UartPwdata), .UartPstrb(UartPstrb),
        .UartPsel(UartPsel), .UartPenable(UartPenable),
        .UartPready(UartPready), .UartPrdata(UartPrdata),
        .UartPslverr(UartPslverr)
    );

    task automatic Check(input bit Condition, input string Message);
        begin
            Checks = Checks + 1;
            if (!Condition) begin
                Failures = Failures + 1;
                $display("FAIL: %s", Message);
            end
        end
    endtask

    task automatic DriveIdle;
        begin
            Paddr = 32'd0;
            Pwrite = 1'b0;
            Pwdata = 32'd0;
            Pstrb = 4'd0;
            Psel = 1'b0;
            Penable = 1'b0;
            UartPready = 1'b0;
            UartPrdata = 32'd0;
            UartPslverr = 1'b0;
            #1;
        end
    endtask

    task automatic CheckUartPayload;
        begin
            Check(UartPaddr === Paddr, "UART PADDR was not passed through");
            Check(UartPwrite === Pwrite, "UART PWRITE was not passed through");
            Check(UartPwdata === Pwdata, "UART PWDATA was not passed through");
            Check(UartPstrb === Pstrb, "UART PSTRB was not passed through");
        end
    endtask

    initial begin
        Checks = 0;
        Failures = 0;
        DriveIdle();

        // Idle must not select UART or expose an unconnected UART response.
        Check(!UartPsel, "idle unexpectedly selected UART");
        Check(!UartPenable, "idle unexpectedly asserted UART PENABLE");
        Check(!Pready && (Prdata === 32'd0) && !Pslverr,
              "idle response is not the safe value");

        // APB setup phase for UART slot 4: payload is unchanged and only
        // the UART select is asserted.
        Paddr = 32'h4000_4020;
        Pwrite = 1'b1;
        Pwdata = 32'h1234_5678;
        Pstrb = 4'b1011;
        Psel = 1'b1;
        Penable = 1'b0;
        UartPready = 1'b1;
        UartPrdata = 32'hdead_beef;
        UartPslverr = 1'b0;
        #1;
        Check(UartPsel && !UartPenable, "UART setup phase was not routed");
        CheckUartPayload();
        Check(Pready && (Prdata === 32'hdead_beef) && !Pslverr,
              "UART setup response was not routed");

        // Access wait: selected path must keep the same routing and pass the
        // UART wait response without inventing a local completion.
        Penable = 1'b1;
        UartPready = 1'b0;
        UartPrdata = 32'h0000_1111;
        UartPslverr = 1'b0;
        #1;
        Check(UartPsel && UartPenable, "UART access phase was not routed");
        Check(!Pready, "UART wait was incorrectly completed locally");
        Check(Prdata === 32'h0000_1111 && !Pslverr,
              "UART wait response payload was not routed");
        CheckUartPayload();

        // Completion with a UART error and read data.
        UartPready = 1'b1;
        UartPrdata = 32'ha5a5_5a5a;
        UartPslverr = 1'b1;
        #1;
        Check(Pready && (Prdata === 32'ha5a5_5a5a) && Pslverr,
              "UART completion/error was not routed");

        // Every non-UART slot must terminate immediately with an APB error,
        // and must never assert UART PSEL.
        Psel = 1'b1;
        Penable = 1'b1;
        Pwrite = 1'b0;
        Pwdata = 32'hcafe_babe;
        Pstrb = 4'b1111;
        for (integer Slot = 0; Slot < 16; Slot = Slot + 1) begin
            if (Slot != 4) begin
                Paddr = {16'h4000, Slot[3:0], 12'h080};
                UartPready = 1'b0;
                UartPrdata = 32'hfeed_face;
                UartPslverr = 1'b0;
                #1;
                Check(!UartPsel, "non-UART slot selected UART");
                Check(Pready && (Prdata === 32'd0) && Pslverr,
                      "non-UART slot did not return immediate error");
                CheckUartPayload();
            end
        end

        // A setup transfer to an unmapped slot is also terminated, while the
        // downstream remains deselected.
        Paddr = 32'h4000_3000;
        Psel = 1'b1;
        Penable = 1'b0;
        #1;
        Check(!UartPsel && Pready && (Prdata === 32'd0) && Pslverr,
              "non-UART setup did not return immediate error");

        // PSEL low must suppress a stale UART response even with PENABLE high.
        Psel = 1'b0;
        Penable = 1'b1;
        UartPready = 1'b1;
        UartPrdata = 32'hface_cafe;
        UartPslverr = 1'b1;
        #1;
        Check(!UartPsel && !Pready && (Prdata === 32'd0) && !Pslverr,
              "idle leaked stale UART response");

        if (Failures != 0) begin
            $display("FAIL: %0d/%0d checks failed", Failures, Checks);
            $fatal(1);
        end
        $display("PASS: apb_slot_decoder checks=%0d", Checks);
        $finish;
    end
endmodule


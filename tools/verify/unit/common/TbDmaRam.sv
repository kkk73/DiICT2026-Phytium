/* verilator lint_off TIMESCALEMOD */
/* verilator lint_off DECLFILENAME */
`default_nettype none

module RamCase #(
    parameter int unsigned Banks = 2,
    parameter logic [31:0] Seed = 32'h1357_9bdf
) (
    input logic                  Clk,
    output logic                 Done
);
    localparam int unsigned BankWidth = $clog2(Banks);

    logic                        WrEn;
    logic        [BankWidth-1:0] WrBank;
    logic        [3:0]           WrAddr;
    logic        [31:0]          WrDataLocal;
    logic                        RdEn;
    logic        [BankWidth-1:0] RdBank;
    logic        [3:0]           RdAddr;
    logic        [31:0]          RdDataLocal;

    logic        [31:0]          ExpectedMem [0:Banks*16-1];
    logic        [31:0]          ExpectedQ;
    bit                          ExpectedQValid;
    logic        [31:0]          RngState;
    int                          unsigned Cycle;

    DmaBuffer #(.Banks(Banks)) Dut (
        .Clk(Clk),
        .WrEn(WrEn),
        .WrBank(WrBank),
        .WrAddr(WrAddr),
        .WrDataLocal(WrDataLocal),
        .RdEn(RdEn),
        .RdBank(RdBank),
        .RdAddr(RdAddr),
        .RdDataLocal(RdDataLocal)
    );

    function automatic logic [31:0] PrngNext(input logic [31:0] Value);
        logic        [31:0]          X;
        begin
            X = Value;
            X = X ^ (X << 13);
            X = X ^ (X >> 17);
            X = X ^ (X << 5);
            PrngNext = X;
        end
    endfunction

    function automatic int unsigned FlatAddr(
        input int                    unsigned Bank,
        input int                    unsigned Address
    );
        FlatAddr = Bank * 16 + Address;
    endfunction

    task automatic Fail(input string Message);
        begin
            $display("FAIL BANKS=%0d @%0t: %s", Banks, $time, Message);
            $fatal(1, "tb_dma_ram failed");
        end
    endtask

    // Drive away from the active edge and compare the registered read result
    // both before and after the sampling edge. Read-during-write collisions
    // are excluded by construction, so no vendor-specific collision mode is
    // assumed by this test.
    task automatic Step(
        input logic                  DoWrite,
        input int                    unsigned WriteBank,
        input int                    unsigned WriteAddress,
        input logic  [31:0]          WriteValue,
        input logic                  DoRead,
        input int                    unsigned ReadBank,
        input int                    unsigned ReadAddress
    );
        begin
            @(negedge Clk);
            WrEn = DoWrite;
            WrBank = BankWidth'(WriteBank);
            WrAddr = 4'(WriteAddress);
            WrDataLocal = WriteValue;
            RdEn = DoRead;
            RdBank = BankWidth'(ReadBank);
            RdAddr = 4'(ReadAddress);
            #1;
            if (ExpectedQValid && (RdDataLocal !== ExpectedQ))
                Fail("read output changed before active clock edge");

            @(posedge Clk);
            if (DoRead) begin
                ExpectedQ = ExpectedMem[FlatAddr(ReadBank, ReadAddress)];
                ExpectedQValid = 1'b1;
            end
            if (DoWrite)
                ExpectedMem[FlatAddr(WriteBank, WriteAddress)] = WriteValue;
            #1;
            if (ExpectedQValid && (RdDataLocal !== ExpectedQ))
                Fail($sformatf("read mismatch got 0x%08x expected 0x%08x",
                               RdDataLocal, ExpectedQ));
        end
    endtask

    initial begin
        Done = 1'b0;
        WrEn = 1'b0;
        WrBank = '0;
        WrAddr = '0;
        WrDataLocal = '0;
        RdEn = 1'b0;
        RdBank = '0;
        RdAddr = '0;
        ExpectedQ = '0;
        ExpectedQValid = 1'b0;
        RngState = Seed;
        Cycle = 0;

        // Initialize every physical word through the write port, including
        // the first and last words in each bank.
        for (int unsigned Bank = 0; Bank < Banks; Bank++) begin
            for (int unsigned Address = 0; Address < 16; Address++) begin
                Step(1'b1, Bank, Address,
                     32'hc001_0000 ^ (Bank << 8) ^ Address,
                     1'b0, 0, 0);
            end
        end

        // Read all words in address order to check the bank boundaries.
        for (int unsigned Bank = 0; Bank < Banks; Bank++) begin
            for (int unsigned Address = 0; Address < 16; Address++) begin
                Step(1'b0, 0, 0, 32'd0, 1'b1, Bank, Address);
            end
        end

        // Simultaneous access to distinct banks and distinct addresses.
        Step(1'b1, 0, 0, 32'h1234_5678, 1'b1, Banks-1, 15);
        Step(1'b1, Banks-1, 15, 32'h89ab_cdef, 1'b1, 0, 0);

        // Randomized independent-port traffic. For any same-bank/same-word
        // pair, move the read address to avoid undefined collision semantics.
        for (Cycle = 0; Cycle < 600; Cycle++) begin
            logic                        DoWrite;
            logic                        DoRead;
            int                          unsigned WriteBank;
            int                          unsigned WriteAddress;
            int                          unsigned ReadBank;
            int                          unsigned ReadAddress;
            logic        [31:0]          WriteValue;

            RngState = PrngNext(RngState);
            DoWrite = RngState[0] | RngState[2];
            DoRead = RngState[1] | RngState[3];
            WriteBank = int'(RngState[6 +: BankWidth]);
            WriteAddress = int'(RngState[10 +: 4]);
            ReadBank = int'(RngState[14 +: BankWidth]);
            ReadAddress = int'(RngState[18 +: 4]);
            WriteValue = PrngNext(RngState ^ 32'ha5a5_5a5a);
            if (DoWrite && DoRead && WriteBank == ReadBank &&
                WriteAddress == ReadAddress)
                ReadAddress = (ReadAddress + 1) % 16;
            Step(DoWrite, WriteBank, WriteAddress, WriteValue,
                 DoRead, ReadBank, ReadAddress);
        end

        // rd_en low must preserve the last registered output despite writes.
        Step(1'b1, 0, 1, 32'hfeed_face, 1'b0, 0, 0);
        Step(1'b0, 0, 0, 32'd0, 1'b0, 0, 0);
        Step(1'b1, Banks-1, 14, 32'hdead_beef, 1'b0, 0, 0);

        // Confirm words changed by simultaneous and random traffic.
        Step(1'b0, 0, 0, 32'd0, 1'b1, 0, 0);
        Step(1'b0, 0, 0, 32'd0, 1'b1, Banks-1, 15);
        Step(1'b0, 0, 0, 32'd0, 1'b1, Banks-1, 14);
        Done = 1'b1;
        $display("PASS dma_input_ram BANKS=%0d", Banks);
    end
endmodule

module TbDmaRam;
    logic                        Clk;
    logic                        DoneTwo;
    logic                        DoneFour;

    RamCase #(.Banks(2), .Seed(32'h1357_9bdf)) TwoBanks (
        .Clk(Clk), .Done(DoneTwo)
    );
    RamCase #(.Banks(4), .Seed(32'h2468_ace1)) FourBanks (
        .Clk(Clk), .Done(DoneFour)
    );

    initial begin
        Clk = 1'b0;
        forever #5 Clk = ~Clk;
    end

    initial begin
        wait(DoneTwo && DoneFour);
        $display("PASS tb_dma_ram");
        $finish;
    end
endmodule

`default_nettype wire

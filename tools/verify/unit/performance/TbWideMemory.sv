`timescale 1ns/1ps
`default_nettype none
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off BLKSEQ */
module TbWideMemory #(parameter int DataBits=128);
    localparam int Bytes=DataBits/8;
    localparam int Shift=$clog2(Bytes);
    logic Clk=0, ResetN=0;
    WideTypes::RequestT Request;
    WideTypes::ResponseT Response;
    logic [127:0] FirstWord;
    integer Ticks=0;
    always #5 Clk=~Clk;
    always @(posedge Clk) Ticks++;
    WideDataMemory #(.DataBits(DataBits),.MemBytes(16384)) Dut (.Clk,.ResetN,.Request,.Response);

    function automatic logic [127:0] Pattern(input int Index);
        logic [127:0] Value;
        Value=0;
        for (int Lane=0; Lane<Bytes; Lane++) Value[Lane*8 +: 8]=8'(Index*23+Lane*17+3);
        return Value;
    endfunction

    task automatic Write(input logic [31:0] Addr,input logic [2:0] Size,input int Count,
                         input logic [127:0] Data,input bit UsePattern,input logic [1:0] Expected);
        Request.AwAddr=Addr; Request.AwSize=3'(Size); Request.AwLen=8'(Count-1);
        Request.AwBurst=1; Request.AwValid=1;
        do @(posedge Clk); while (!Response.AwReady);
        @(negedge Clk); Request.AwValid=0;
        for (int Index=0; Index<Count; Index++) begin
            Request.WValid=1; Request.WData=UsePattern ? Pattern(Index) : Data;
            Request.WLast=Index==Count-1;
            do @(posedge Clk); while (!Response.WReady);
            @(negedge Clk);
        end
        Request.WValid=0; Request.WLast=0;
        while (!Response.BValid) @(negedge Clk);
        repeat(3) begin
            assert (Response.BValid && Response.BResp==Expected) else $fatal(1,"wide B response changed");
            @(negedge Clk);
        end
        Request.BReady=1; @(posedge Clk); @(negedge Clk); Request.BReady=0;
    endtask

    task automatic Read(input logic [31:0] Addr,input logic [2:0] Size,input int Count,
                        input logic [127:0] Data,input bit UsePattern,input bit Hold,input logic [1:0] Expected);
        logic [127:0] Held;
        integer Previous, Longest, Run;
        Previous=-1; Longest=0; Run=0;
        Request.ArAddr=Addr; Request.ArSize=3'(Size); Request.ArLen=8'(Count-1);
        Request.ArBurst=1; Request.ArValid=1; Request.RReady=!Hold;
        do @(posedge Clk); while (!Response.ArReady);
        @(negedge Clk); Request.ArValid=0;
        if (Hold) begin
            while (!Response.RValid) @(negedge Clk);
            Held=Response.RData;
            repeat(5) begin
                assert (Response.RValid && Response.RData==Held && Response.RResp==Expected);
                @(negedge Clk);
            end
            Request.RReady=1;
        end
        for (int Index=0; Index<Count; Index++) begin
            do @(posedge Clk); while (!Response.RValid);
            assert (Response.RResp==Expected && Response.RLast==(Index==Count-1)) else $fatal(1,"wide R shape");
            assert (Response.RData==(UsePattern ? Pattern(Index) : Data)) else $fatal(1,"wide R data index=%0d",Index);
            Run=Previous==Ticks-1 ? Run+1 : 1;
            if (Run>Longest) Longest=Run;
            Previous=Ticks;
        end
        @(negedge Clk); Request.RReady=0;
        if (Count==256 && !Hold) begin
            assert (Longest==256) else $fatal(1,"wide BRAM inserted read bubbles");
            $display("WIDE_MEMORY_STREAM bits=%0d beats=256 payload_cycles=256",DataBits);
        end
    endtask

    initial begin
        Request='0;
        repeat(3) @(negedge Clk); ResetN=1;
        Write(32'h60000000,3'(Shift),256,0,1,0);
        Read(32'h60000000,3'(Shift),256,0,1,0,0);
        FirstWord=Pattern(0);
        for (int Lane=0; Lane<Bytes; Lane++) begin
            Write(32'h60000000+Lane,0,1,128'(8'h80+8'(Lane))<<(Lane*8),0,0);
            FirstWord[Lane*8 +: 8]=8'h80+8'(Lane);
            Read(32'h60000000+Lane,0,1,128'(8'h80+8'(Lane)),0,1,0);
        end
        for (int Lane=0; Lane<Bytes; Lane+=2) begin
            Write(32'h60000000+Lane,1,1,128'(16'h6200+16'(Lane))<<(Lane*8),0,0);
            FirstWord[Lane*8 +: 16]=16'h6200+16'(Lane);
            Read(32'h60000000+Lane,1,1,128'(16'h6200+16'(Lane)),0,1,0);
        end
        Read(32'h60000000,3'(Shift),1,FirstWord,0,1,0);
        Read(32'h60001000-Bytes,3'(Shift),2,0,0,1,2'b10);
        Read(32'h60004000,3'(Shift),3,0,0,0,2'b11);
        Write(32'h60004000,3'(Shift),2,'1,0,2'b11);
        Read(32'h60000000,3'(Shift),1,FirstWord,0,1,0);
        // Reset drops pending protocol state, while the BRAM data remains intact.
        Request.ArAddr=32'h60000000; Request.ArSize=3'(Shift); Request.ArLen=3; Request.ArValid=1;
        do @(posedge Clk); while (!Response.ArReady);
        @(negedge Clk); Request.ArValid=0;
        while (!Response.RValid) @(negedge Clk);
        ResetN=0; Request='0; repeat(3) @(negedge Clk); ResetN=1;
        assert (!Response.RValid && !Response.BValid);
        Read(32'h60000000,3'(Shift),1,FirstWord,0,1,0);
        $display("PASS WideMemory bits=%0d byte_lanes=%0d narrow_full_errors_reset",DataBits,Bytes);
        $finish;
    end
    initial begin #1000000; $fatal(1,"wide memory timeout"); end
endmodule
`default_nettype wire

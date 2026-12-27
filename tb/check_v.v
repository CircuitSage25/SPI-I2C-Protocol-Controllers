`timescale 1ns/1ps
module check_v;

    reg clk,rst,go,hold,ack;
    wire scl_low,sda_low,busy,done,nack,cs_n,sclk,mosi,miso,md,sd;
    wire [7:0] mr,sr;
    wire scl=!(scl_low || hold);
    wire sda=!(sda_low || ack);
    wire timeout;
    wire [7:0] unused;
    serial_bus_ext dut(clk,rst,go,go,8'h96,8'h3c,8'hb5,7'h52,
                   scl,sda,scl_low,sda_low,busy,done,nack,cs_n,sclk,mosi,miso,md,sd,mr,sr,8'b0,1'b0,1'b0,timeout,unused);
    integer t,edges,waits,masters,slaves;
    reg last_scl,stopped,prev_sda;
    reg [15:0] bits;
    task tick;
        begin #5 clk=1; #5 clk=0; end
    endtask
    initial begin
        clk=0; rst=1; go=0; hold=0; ack=0;
        waits=0; edges=0; masters=0; slaves=0; stopped=0;
        repeat (2) tick;
        rst=0; go=1; tick; go=0;
        for (t=0;t<180 && !done;t=t+1) begin
            if (scl_low) begin
                ack=(edges==8 || edges==17);
                if (edges==18 && waits==0) hold=1;
            end
            #1; last_scl=scl; prev_sda=sda;
            #4 clk=1; #4;
            if (hold && !scl_low) begin
                if (sda!==0 || done!==0 || busy!==1) begin
                    $display("FAIL premature STOP"); $stop;
                end
                waits=waits+1;
                if (waits==12) hold=0;
            end
            #1 clk=0;
            if (md) masters=masters+1;
            if (sd) slaves=slaves+1;
            if (!last_scl && scl) begin
                if (edges<8 || (edges>8 && edges<17)) bits={bits[14:0],sda};
                edges=edges+1;
            end
            if (last_scl && scl && !prev_sda && sda) stopped=1;
        end
        if (timeout!==0 || done!==1 || busy!==0 || nack!==0 || bits!==16'ha4b5 || edges!=19 ||
            waits!=12 || !stopped || mr!==8'h3c || sr!==8'h96 || masters!=1 || slaves!=1) begin
            $display("FAIL simultaneous buses bits=%h edges=%d SPI=%h/%h waits=%d",bits,edges,mr,sr,waits);
            $stop;
        end
        $display("PASS concurrent SPI and I2C | 12 samples with SCL held low before STOP");
        $finish;
    end
endmodule

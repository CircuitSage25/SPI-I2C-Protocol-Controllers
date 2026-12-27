`timescale 1ns/1ps
module bench;

    reg clk=0,rst=1,spi_start=0,i2c_start=0;
    reg [7:0] master_tx=0,slave_tx=0,payload=0;
    reg [6:0] address=0;
    wire scl_low,sda_low,busy,done,nack,cs_n,sclk,mosi,miso,master_done,slave_done;
    wire [7:0] master_rx,slave_rx;
    reg stretch=0,ack=0;
    wire scl_i=!(scl_low || stretch);
    wire sda_i=!(sda_low || ack);
    serial_bus dut(.*);
    integer i,t,edges,slave_pulses,stretch_ticks,stretched=0,acks=0,rejects=0;
    reg prev_clk,prev_data,started,stopped;
    reg [7:0] observed,expected;
    task automatic tick;
        begin #5 clk=1; #5 clk=0; end
    endtask
    initial begin
        `ifndef VERILATOR
        $dumpfile("build/trace.vcd");
        $dumpvars(1,bench);
`endif
        repeat(3) tick();
        rst=0;
        for(i=0;i<256;i=i+1) begin
            master_tx=i[7:0]^8'ha5; slave_tx=~i[7:0]^8'h3c;
            spi_start=1; tick(); spi_start=0;
            edges=0; slave_pulses=0;
            for(t=1;t<=64;t=t+1) begin
                tick();
                assert(sclk===((t/4)%2==1) && cs_n===(t==64) && master_done===(t==64))
                    else $fatal(1,"SPI timing %d",t);
                if(t%8==4) begin
                    assert(mosi===master_tx[7-edges] && miso===slave_tx[7-edges])
                        else $fatal(1,"SPI pin order bit=%d",edges);
                    edges=edges+1;
                end
                if(slave_done) slave_pulses=slave_pulses+1;
            end
            assert(slave_pulses==1 && edges==8 && master_rx===slave_tx && slave_rx===master_tx)
                else $fatal(1,"SPI byte=%h master=%h slave=%h",master_tx,master_rx,slave_rx);
            tick();
        end
        for(i=0;i<48;i=i+1) begin
            address=7'h50+i[6:0]%7'd16;
            payload=i[7:0]^8'h5a;
            i2c_start=1; tick(); i2c_start=0;
            assert(busy && !done) else $fatal(1,"I2C did not start");
            started=0; stopped=0; edges=0; stretch_ticks=0;
            for(t=0;t<100 && !done;t=t+1) begin
                // Target controls ACK and clock stretching only while SCL is low.
                if(scl_low) begin
                    ack=(edges==8 && i%3!=1) || (edges==17 && i%3==0);
                    if(edges==3 && i%2==0 && stretch_ticks==0) begin
                        stretch=1; stretch_ticks=4;
                    end
                end
                #1;
                prev_clk=scl_i; prev_data=sda_i;
                #4 clk=1; #4;
                if(stretch && !scl_low) begin
                    stretch_ticks=stretch_ticks-1;
                    stretched=stretched+1;
                    assert(!scl_i && sda_i===prev_data) else $fatal(1,"stretch stability");
                    if(stretch_ticks==0) stretch=0;
                end
                #1 clk=0;
                if(prev_clk && scl_i && sda_i!=prev_data) begin
                    if(!sda_i && !started) started=1;
                    else if(sda_i && started && !stopped) stopped=1;
                    else $fatal(1,"SDA changed while SCL high");
                end
                if(!prev_clk && scl_i) begin
                    assert(started && !stopped) else $fatal(1,"I2C clock outside transfer");
                    if(edges==8 || edges==17) begin
                        assert(!sda_low && sda_i===!ack) else $fatal(1,"ACK turnaround");
                    end else if(edges<8 || (edges>=9 && edges<17 && i%3!=1)) begin
                        observed={observed[6:0],sda_i};
                        if(edges==7 || edges==16) begin
                            expected=(edges==7) ? {address,1'b0} : payload;
                            assert(observed===expected) else $fatal(1,"bus got=%h expected=%h",observed,expected);
                        end
                    end
                    edges=edges+1;
                end
            end
            // The last rising edge prepares STOP.
            assert(done && !busy && started && stopped && scl_i && sda_i &&
                   edges==((i%3==1)?10:19) && nack===(i%3!=0))
                else $fatal(1,"I2C case=%d edges=%d stop=%b nack=%b",i,edges,stopped,nack);
            if(nack) rejects=rejects+1; else acks=acks+1;
            tick();
        end
        assert(stretched==96 && acks==16 && rejects==32) else $fatal(1,"I2C coverage");
        $display("COVER 256 SPI byte values per direction | 16 address NACKs | 16 data NACKs");
        $display("PASS 256 SPI exchanges | 48 I2C writes attempted | 24 stretched clocks");
        $finish;
    end

endmodule

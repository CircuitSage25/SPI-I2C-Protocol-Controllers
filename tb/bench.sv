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
    reg [7:0] reg_addr=0;
    reg use_reg=0,read_reg=0;
    wire timeout;
    wire [7:0] read_data;
    serial_bus_ext dut(.*);
    reg [7:0] memory [0:255];
    reg [7:0] pointer,shifted;
    integer which,starts,clocks,readbacks=0;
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
        // A pin-level target with 256 byte registers. First populate it
        // from the wire, then request the registers in reverse order.
        use_reg=1;
        address=7'h52;
        for(which=0;which<513;which=which+1) begin
            read_reg=(which>=256);
            reg_addr=read_reg ? ~which[7:0] : which[7:0];
            payload=reg_addr^8'h5a;
            if(read_reg) payload=0;
            i2c_start=1; tick(); i2c_start=0;
            starts=0; clocks=0; stopped=0;
            for(t=0;t<210 && !done;t=t+1) begin
                if(scl_low) begin
                    // At the repeated address only, the last trial refuses ACK.
                    ack=(starts==1 && (clocks==8 || clocks==17 || (!read_reg && clocks==26)))
                        || (starts==2 && clocks==8 && which!=512);
                    if(starts==2 && clocks>=9 && clocks<17 && which!=512)
                        ack=!memory[pointer][16-clocks];
                end
                #1;
                prev_clk=scl_i; prev_data=sda_i;
                #4 clk=1; #5 clk=0;
                if(prev_clk && scl_i && prev_data!=sda_i) begin
                    if(!sda_i) begin
                        if(starts==1) assert(read_reg && clocks==19)
                            else $fatal(1,"misplaced restart");
                        starts=starts+1; clocks=0;
                    end else stopped=1;
                end
                if(!prev_clk && scl_i) begin
                    if(clocks%9!=8) shifted={shifted[6:0],sda_i};
                    if(clocks==7) assert(shifted===((starts==1)?8'ha4:8'ha5))
                        else $fatal(1,"address or direction %h",shifted);
                    if(starts==1 && clocks==16) begin
                        pointer=shifted;
                        assert(pointer===reg_addr) else $fatal(1,"register index");
                    end
                    if(starts==1 && clocks==25) begin
                        assert(!read_reg && shifted===payload) else $fatal(1,"write data");
                        memory[pointer]=shifted;
                    end
                    if(starts==2 && clocks==17) assert(sda_i && !sda_low)
                        else $fatal(1,"missing final controller NACK");
                    clocks=clocks+1;
                end
            end
            assert(done && stopped && !busy && !timeout && nack===(which==512) &&
                   starts==(read_reg?2:1) && clocks==((which==512)?10:(read_reg?19:28)))
                else $fatal(1,"transaction %d starts=%d clocks=%d",which,starts,clocks);
            if(read_reg && which<512) begin
                assert(read_data===(reg_addr^8'h5a))
                    else $fatal(1,"register %h got=%h",reg_addr,read_data);
                readbacks=readbacks+1;
            end
            tick();
        end
        // Hold SCL low beyond the watchdog, then recover without reset.
        i2c_start=1; tick(); i2c_start=0;
        repeat(3) tick();
        stretch=1;
        for(t=0;t<280 && !done;t=t+1) tick();
        assert(done && timeout && !busy && !scl_low && !sda_low && t>=255)
            else $fatal(1,"stuck SCL timeout");
        stretch=0; tick();
        use_reg=0; read_reg=0; i2c_start=1; tick(); i2c_start=0;
        for(t=0;t<60 && !done;t=t+1) tick();
        assert(done && nack && !timeout && !busy && scl_i && sda_i && readbacks==256)
            else $fatal(1,"bus recovery");
        $display("COVER 256 SPI values each way | address, data and read address NACK | SCL timeout");
        $display("PASS 256 SPI exchanges | 48 raw attempts | 256 register writes | 256 repeated-START reads");
        $finish;
    end
endmodule
